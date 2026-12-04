import hashlib,secrets,re,json
import asyncpg
from datetime import datetime,timedelta,timezone
from uuid import UUID,uuid4
from fastapi import Header
from fastapi import APIRouter,Depends,HTTPException,File,Form,UploadFile
from pydantic import ConfigDict, BaseModel,Field,EmailStr,AnyUrl,field_validator
from shared.countries import normalize_country
import httpx
from shared.config import settings
from shared.security import Actor,db_connection,require_actor,require_permission,rate_limit
from shared.email_delivery import default_email_provider, deliver_with_retry, invitation_email, invitation_link
from shared.i18n import request_locale
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError
from fastapi import Request
from domains.global_ops.rules import address_problem, country_config, registration_problem, required_terms_version

router=APIRouter(tags=["organizations"])
class OrgInput(BaseModel):
    model_config = ConfigDict(extra="forbid")

    @field_validator("country_code")
    @classmethod
    def _country(cls, value: str) -> str:
        return normalize_country(value)
    kind:str=Field(pattern="^(vendor|enterprise)$")
    legal_name:str=Field(min_length=2,max_length=200)
    trading_name:str|None=None
    country_code:str=Field(pattern="^[A-Za-z]{2}$")
    registration_identifier:str=Field(min_length=2,max_length=100)
    website:AnyUrl|None=None
    business_email:EmailStr
    address:dict=Field(default_factory=dict)
    industry:str=Field(min_length=2,max_length=120)
    contact_person:str=Field(min_length=2,max_length=160)
    authorized_representative:str=Field(min_length=2,max_length=160)
    business_purpose:str=Field(min_length=10,max_length=3000)
    terms_accepted:bool
    terms_version:str=Field(pattern=r"^[0-9]{4}-[0-9]{2}-[0-9]{2}(\.[0-9]{1,3})?$")
class OrganizationResponse(BaseModel):
    id: str
    kind: str
    legal_name: str
    verification_status: str
    created_at: datetime
    role_id: str | None = None
    membership_status: str | None = None

class OrganizationListResponse(BaseModel):
    items: list[OrganizationResponse]

class MemberResponse(BaseModel):
    id: str
    user_id: str
    display_name: str | None = None
    role_id: str
    status: str
    created_at: datetime

class MemberListResponse(BaseModel):
    items: list[MemberResponse]

class InvitationResponse(BaseModel):
    id: str
    email: str
    role_id: str
    status: str
    expires_at: datetime
    created_at: datetime | None = None
    delivery_status: str | None = None
    delivery_attempts: int | None = None

class InvitationListResponse(BaseModel):
    items: list[InvitationResponse]

class VerificationSubmissionResponse(BaseModel):
    id: str
    status: str
    created_at: datetime
    submitted_at: datetime | None = None

class VerificationStatusItem(BaseModel):
    id: str
    subject_type: str
    subject_id: str
    case_type: str
    status: str
    review_reason: str | None = None
    created_at: datetime
    submitted_at: datetime | None = None
    reviewed_at: datetime | None = None

class VerificationStatusResponse(BaseModel):
    items: list[VerificationStatusItem]

class VerificationDocumentResponse(BaseModel):
    id: str
    document_type: str
    original_filename: str
    mime_type: str
    size_bytes: int
    created_at: datetime | None = None

class VerificationDocumentListResponse(BaseModel):
    items: list[VerificationDocumentResponse]

class InviteInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    email:EmailStr
    role_id:str
    expires_in_days:int=Field(default=7,ge=1,le=30)
class TokenInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    token:str=Field(min_length=32,max_length=128)
class MemberStatus(BaseModel):
    model_config = ConfigDict(extra="forbid")
    status:str=Field(pattern="^(active|suspended|removed)$")
class VerificationInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    subject_type:str=Field(pattern="^(freelancer|organization)$")
    subject_id:UUID|None=None
    case_type:str=Field(min_length=3,max_length=80)
    notes:str|None=None
class DecisionInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    status:str=Field(pattern="^(under_review|changes_requested|approved|rejected)$")
    reason:str|None=None

@router.post("/onboarding/organizations",status_code=201,response_model=OrganizationResponse)
async def onboard_org(p:OrgInput,request:Request,_rate=Depends(rate_limit("organization.onboard",5,3600)),a:Actor=Depends(require_actor),db=Depends(db_connection)):
    if not p.terms_accepted: raise HTTPException(422,"Organization terms must be accepted")
    if await db.fetchval("select status from public.profiles where id=$1::uuid",a.user_id)!="active": raise HTTPException(403,"Active profile required")
    # Phase 19: country-specific onboarding rules come from configuration (country_configurations / country_legal_documents).
    cfg=await country_config(db,p.country_code)
    if cfg["onboarding_status"]!="open": raise HTTPException(422,"Onboarding is not available for this country yet")
    problem=registration_problem(cfg,p.registration_identifier) or address_problem(cfg,p.address)
    if problem: raise HTTPException(422,problem)
    required,_doc=await required_terms_version(db,"organization_terms",p.country_code,request_locale(request))
    if p.terms_version!=required: raise HTTPException(409,"The organization terms were updated; review and accept the current version")
    existing=await db.fetchrow("""select id::text,kind,legal_name,verification_status,created_at
        from public.organizations where created_by=$1::uuid and country_code=$2
        and upper(registration_identifier)=upper($3)""",a.user_id,p.country_code.upper(),p.registration_identifier.strip())
    if existing:
        if existing['kind']!=p.kind:
            raise HTTPException(409,'This registration identifier is already associated with another organization type')
        return dict(existing)
    oid=str(uuid4()); owner="vendor_owner" if p.kind=="vendor" else "enterprise_owner"
    try:
        await db.execute("""insert into public.organizations(id,kind,legal_name,trading_name,country_code,registration_identifier,website,business_email,address,industry,contact_person,authorized_representative,business_purpose,terms_accepted_at,terms_version,verification_status,catalog_publishing_enabled,created_by) values($1::uuid,$2,$3,$4,$5,$6,$7,$8,$9::jsonb,$10,$11,$12,$13,now(),$14,'submitted',false,$15::uuid)""",oid,p.kind,p.legal_name,p.trading_name,p.country_code.upper(),p.registration_identifier.strip().upper(),str(p.website) if p.website else None,str(p.business_email).lower(),json.dumps(p.address),p.industry,p.contact_person,p.authorized_representative,p.business_purpose,p.terms_version,a.user_id)
    except asyncpg.UniqueViolationError as exc:
        raise HTTPException(409,"This registration identifier is already registered") from exc
    except (asyncpg.RaiseError,asyncpg.CheckViolationError) as exc:
        raise HTTPException(422,str(getattr(exc,"message","") or exc).split("\n")[0]) from exc
    # No RETURNING on the organization insert: the creator can read the row only once the owner membership exists (RLS).
    await db.execute("insert into public.organization_members(organization_id,user_id,role_id,status,created_by) values($1::uuid,$2::uuid,$3,'active',$2::uuid)",oid,a.user_id,owner)
    row=await db.fetchrow("select id::text,kind,legal_name,verification_status,created_at from public.organizations where id=$1::uuid",oid)
    await db.execute("select public.write_audit_event('organization.created','organization',$1::uuid,'{}'::jsonb)",oid)
    return dict(row)
@router.get("/organizations",response_model=OrganizationListResponse)
async def orgs(a:Actor=Depends(require_actor),db=Depends(db_connection)):
    rows=await db.fetch("""select o.id::text,o.kind,o.legal_name,o.verification_status,o.created_at,m.role_id,m.status membership_status
        from public.organizations o left join public.organization_members m
          on m.organization_id=o.id and m.user_id=$1::uuid and m.status='active'
        where m.id is not null or public.has_permission('organization.read',o.id) or exists(select 1 from public.resource_assignments ra where ra.user_id=$1::uuid and ra.organization_id=o.id and ra.status='active')
        order by o.created_at desc""",a.user_id)
    return {"items":[dict(r) for r in rows]}
@router.post("/organizations/{oid}/context")
async def switch_org(oid:UUID,_rate=Depends(rate_limit("organization.context_switch",60,3600)),a:Actor=Depends(require_actor),db=Depends(db_connection)):
    ok=await db.fetchval("""select exists(select 1 from public.organization_members where organization_id=$1::uuid and user_id=$2::uuid and status='active')
        or public.has_permission('organization.read',$1::uuid)
        or exists(select 1 from public.resource_assignments ra where ra.user_id=$2::uuid and ra.organization_id=$1::uuid and ra.status='active')""",oid,a.user_id)
    if not ok: raise HTTPException(403,"Active organization membership required")
    await db.execute("""insert into public.user_preferences(user_id,active_organization_id) values($1::uuid,$2::uuid) on conflict(user_id) do update set active_organization_id=$2::uuid,updated_at=now()""",a.user_id,oid)
    return {"active_organization_id":oid}
@router.get("/organizations/{oid}/members",response_model=MemberListResponse)
async def members(oid:UUID,a:Actor=Depends(require_actor),db=Depends(db_connection)):
    await require_permission(db,a,"organization.members.read",str(oid))
    rows=await db.fetch("""select m.id::text,m.user_id::text,p.display_name,m.role_id,m.status,m.created_at from public.organization_members m join public.profiles p on p.id=m.user_id where m.organization_id=$1::uuid order by m.created_at""",oid)
    return {"items":[dict(r) for r in rows]}
async def _send_invitation_email(db, invitation: dict, organization_id: UUID, raw_token: str) -> dict:
    org = await db.fetchrow(
        "select legal_name,country_code from public.organizations where id=$1::uuid", organization_id
    )
    org_name = org["legal_name"] if org else None
    if not org_name:
        raise HTTPException(404, "Organization not found")
    # The outbox stores status only. Raw tokens and invitation URLs never enter PostgreSQL.
    await db.execute(
        """insert into public.organization_invitation_deliveries(invitation_id,status,attempt_count,last_error_code,last_attempt_at,sent_at)
        values($1::uuid,'pending',0,null,null,null)
        on conflict(invitation_id) do update set status='pending',attempt_count=0,
          last_error_code=null,last_attempt_at=null,sent_at=null,updated_at=now()""",
        invitation["id"],
    )
    # Phase 19: the invitation is written in the organization country's default language and timezone.
    cfg = await country_config(db, org["country_code"])
    locale = cfg["default_locale"]
    try:
        expires = invitation["expires_at"].astimezone(ZoneInfo(cfg["default_timezone"]))
    except ZoneInfoNotFoundError:
        expires = invitation["expires_at"]
    url = invitation_link(settings.public_web_url, raw_token, locale)
    message = invitation_email(
        invitation["email"], org_name, invitation["role_id"], url,
        expires.strftime("%Y-%m-%d %H:%M %Z"), locale,
    )
    status, attempts, error_code = await deliver_with_retry(default_email_provider(), message, max_attempts=3)
    await db.execute(
        """update public.organization_invitation_deliveries
        set status=$2,attempt_count=$3,last_error_code=$4,last_attempt_at=now(),
            sent_at=case when $2='sent' then now() else null end,updated_at=now()
        where invitation_id=$1::uuid""",
        invitation["id"], status, attempts, error_code,
    )
    return {"status": status, "attempts": attempts, "error_code": error_code}


@router.get("/organizations/{oid}/invitations",response_model=InvitationListResponse)
async def list_invitations(oid: UUID, a: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, a, "organization.members.read", str(oid))
    rows = await db.fetch("""select i.id::text,i.email,i.role_id,
        case when i.status='pending' and i.expires_at<=now() then 'expired' else i.status end status,
        i.expires_at,i.created_at,d.status delivery_status,d.attempt_count delivery_attempts
        from public.organization_invitations i
        left join public.organization_invitation_deliveries d on d.invitation_id=i.id
        where i.organization_id=$1::uuid order by i.created_at desc""", oid)
    return {"items": [dict(row) for row in rows]}


@router.post("/organizations/{oid}/invitations",status_code=201)
async def invite(oid: UUID, p: InviteInput, _rate=Depends(rate_limit("organization.invite",10,3600)), a: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, a, "organization.members.invite", str(oid))
    org_kind = await db.fetchval("select kind from public.organizations where id=$1::uuid", oid)
    if org_kind is None:
        raise HTTPException(404, "Organization not found")
    assignable_roles = {
        "vendor": {"vendor_admin", "vendor_project_manager"},
        "enterprise": {"enterprise_member"},
    }
    if p.role_id not in assignable_roles.get(org_kind, set()):
        raise HTTPException(422, "Invitation role is not assignable for this organization type")
    raw = secrets.token_urlsafe(40)
    digest = hashlib.sha256(raw.encode()).hexdigest()
    try:
        row = await db.fetchrow("""insert into public.organization_invitations
            (organization_id,email,role_id,token_hash,status,expires_at,invited_by)
            values($1::uuid,$2,$3,$4,'pending',$5,$6::uuid)
            returning id::text,email,role_id,status,expires_at""",
            oid, str(p.email).lower(), p.role_id, digest,
            datetime.now(timezone.utc) + timedelta(days=p.expires_in_days), a.user_id)
    except asyncpg.UniqueViolationError as exc:
        raise HTTPException(409, "A pending invitation already exists for this email") from exc
    await db.execute("select public.write_audit_event('organization.invitation_created','invitation',$1::uuid,'{}'::jsonb)",row["id"])
    delivery = await _send_invitation_email(db, dict(row), oid, raw)
    await db.execute(
        "select public.write_audit_event('organization.invitation_delivery_'||$2,'invitation',$1::uuid,jsonb_build_object('attempts',$3::int,'error_code',$4::text))",
        row["id"], delivery["status"], delivery["attempts"], delivery["error_code"],
    )
    return {"invitation": dict(row), "delivery": delivery}


@router.post("/organizations/invitations/accept")
async def accept(p:TokenInput,_rate=Depends(rate_limit("organization.invitation_accept",10,3600)),a:Actor=Depends(require_actor),db=Depends(db_connection)):
    digest=hashlib.sha256(p.token.encode()).hexdigest()
    try:
        org_id=await db.fetchval("select public.accept_org_invitation($1)",digest)
    except asyncpg.PostgresError as exc:
        if exc.sqlstate in {"42501","22023"}:
            raise HTTPException(403,"Invitation is invalid, expired, or not addressed to this account") from exc
        if exc.sqlstate=="23505": raise HTTPException(409,"This account is already a member of the organization") from exc
        raise
    return {"status":"accepted","organization_id":str(org_id)}
@router.post("/organizations/{oid}/members",status_code=201)
async def accept_org_member(oid:UUID,p:TokenInput,_rate=Depends(rate_limit("organization.invitation_accept",10,3600)),a:Actor=Depends(require_actor),db=Depends(db_connection)):
    digest=hashlib.sha256(p.token.encode()).hexdigest()
    try:
        # The expected organization is checked inside the locked SQL transition
        # before membership creation; never accept first and compare afterwards.
        org_id=await db.fetchval("select public.accept_org_invitation($1,$2::uuid)",digest,oid)
    except asyncpg.PostgresError as exc:
        if exc.sqlstate in {"42501","22023"}: raise HTTPException(403,"Invitation is invalid, expired, or not addressed to this account") from exc
        if exc.sqlstate=="23505": raise HTTPException(409,"This account is already a member of the organization") from exc
        raise
    return {"status":"accepted","organization_id":str(org_id)}

@router.post("/organizations/invitations/reject")
async def reject(p:TokenInput,_rate=Depends(rate_limit("organization.invitation_reject",10,3600)),a:Actor=Depends(require_actor),db=Depends(db_connection)):
    digest=hashlib.sha256(p.token.encode()).hexdigest()
    try: await db.fetchval("select public.reject_org_invitation($1)",digest)
    except asyncpg.PostgresError as exc:
        if exc.sqlstate in {"42501","22023"}:
            raise HTTPException(403,"Invitation is invalid or addressed to another account") from exc
        raise
    return {"status":"rejected"}
@router.post("/organizations/{oid}/invitations/{iid}/revoke")
async def revoke(oid:UUID,iid:UUID,_rate=Depends(rate_limit("organization.invitation_revoke",20,3600)),a:Actor=Depends(require_actor),db=Depends(db_connection)):
    try:
        ok=await db.fetchval("select public.mutate_org_invitation($1::uuid,$2::uuid,'revoke',null)",oid,iid)
    except asyncpg.PostgresError as exc:
        if exc.sqlstate=="42501": raise HTTPException(403,"Invitation management permission denied") from exc
        raise
    if not ok: raise HTTPException(404,"Pending invitation not found")
    return {"status":"revoked"}
@router.post("/organizations/{oid}/invitations/{iid}/resend")
async def resend(oid:UUID,iid:UUID,_rate=Depends(rate_limit("organization.invitation_resend",5,3600)),a:Actor=Depends(require_actor),db=Depends(db_connection)):
    raw=secrets.token_urlsafe(40); digest=hashlib.sha256(raw.encode()).hexdigest()
    try:
        ok=await db.fetchval("select public.mutate_org_invitation($1::uuid,$2::uuid,'resend',$3)",oid,iid,digest)
    except asyncpg.PostgresError as exc:
        if exc.sqlstate=="42501": raise HTTPException(403,"Invitation management permission denied") from exc
        if exc.sqlstate=="22023": raise HTTPException(422,"Invalid invitation action") from exc
        raise
    if not ok: raise HTTPException(404,"Invitation cannot be resent")
    row=await db.fetchrow("""select id::text,email,role_id,expires_at,organization_id::text
        from public.organization_invitations where id=$1::uuid and organization_id=$2::uuid""",iid,oid)
    if not row: raise HTTPException(404,"Invitation not found")
    delivery=await _send_invitation_email(db,dict(row),oid,raw)
    await db.execute(
        "select public.write_audit_event('organization.invitation_delivery_'||$2,'invitation',$1::uuid,jsonb_build_object('attempts',$3::int,'error_code',$4::text))",
        iid,delivery["status"],delivery["attempts"],delivery["error_code"],
    )
    return {"invitation":{"id":row["id"],"email":row["email"],"role_id":row["role_id"],"expires_at":row["expires_at"]},"delivery":delivery}
@router.patch("/organizations/{oid}/members/{mid}")
async def member_status(oid:UUID,mid:UUID,p:MemberStatus,_rate=Depends(rate_limit("organization.membership_update",30,3600)),a:Actor=Depends(require_actor),db=Depends(db_connection)):
    await require_permission(db,a,"organization.members.manage",str(oid))
    result=await db.execute("update public.organization_members set status=$3,updated_at=now() where id=$1::uuid and organization_id=$2::uuid and role_id not in ('vendor_owner','enterprise_owner')",mid,oid,p.status)
    if result.endswith(" 0"): raise HTTPException(404,"Member not found or owner cannot be changed")
    await db.execute("""select public.write_audit_event('organization.membership_status_updated','organization_member',$1::uuid,
        jsonb_build_object('organization_id',$2::uuid,'status',$3::text))""",mid,oid,p.status)
    return {"status":p.status}
@router.post("/verification/submissions",status_code=201,response_model=VerificationSubmissionResponse)
async def submit_verification(
    p:VerificationInput,
    idempotency_key:str|None=Header(default=None,alias="Idempotency-Key"),
    _rate=Depends(rate_limit("verification.submit",5,3600)),
    a:Actor=Depends(require_actor),
    db=Depends(db_connection),
):
    if not idempotency_key or not re.fullmatch(r"[A-Za-z0-9._:-]{8,128}",idempotency_key):
        raise HTTPException(428,"A valid Idempotency-Key header is required")
    sid=a.user_id if p.subject_type=="freelancer" else p.subject_id
    if not sid: raise HTTPException(422,"Organization subject_id is required")
    if p.subject_type=="freelancer" and p.subject_id and str(p.subject_id)!=a.user_id: raise HTTPException(403,"Cannot submit for another user")
    if p.subject_type=="organization": await require_permission(db,a,"verification.submit",str(sid))
    # One open case per subject and case type: a repeated submit (double click, page reload, revisit of the onboarding
    # form) returns the case already waiting for review instead of queuing a duplicate for the reviewers.
    open_case=await db.fetchrow("""select id::text,status,created_at,submitted_at from public.verification_cases
        where subject_type=$1 and subject_id=$2::uuid and case_type=$3 and status in ('submitted','under_review')
        order by created_at desc limit 1""",p.subject_type,sid,p.case_type)
    if open_case: return dict(open_case)
    request_json=json.dumps(p.model_dump(mode="json"),sort_keys=True,separators=(",",":"))
    key_hash=hashlib.sha256(idempotency_key.encode()).hexdigest()
    request_hash=hashlib.sha256(request_json.encode()).hexdigest()
    try:
        row=await db.fetchrow("""insert into public.verification_cases(
            subject_type,subject_id,case_type,status,notes,submitted_by,submitted_at,idempotency_key_hash,request_hash
            ) values($1,$2::uuid,$3,'submitted',$4,$5::uuid,now(),$6,$7)
            on conflict(submitted_by,idempotency_key_hash) where idempotency_key_hash is not null do nothing
            returning id::text,status,created_at,submitted_at,request_hash""",
            p.subject_type,sid,p.case_type,p.notes,a.user_id,key_hash,request_hash)
    except asyncpg.UniqueViolationError:
        # A concurrent submit created the open case first (verification_cases_one_open_uidx): return that case.
        open_case=await db.fetchrow("""select id::text,status,created_at,submitted_at from public.verification_cases
            where subject_type=$1 and subject_id=$2::uuid and case_type=$3 and status in ('submitted','under_review')
            limit 1""",p.subject_type,sid,p.case_type)
        if not open_case: raise HTTPException(409,"Verification submission conflicted; try again") from None
        return dict(open_case)
    if not row:
        row=await db.fetchrow("""select id::text,status,created_at,submitted_at,request_hash
            from public.verification_cases where submitted_by=$1::uuid and idempotency_key_hash=$2""",
            a.user_id,key_hash)
        if not row: raise HTTPException(409,"Idempotency request could not be resolved")
        if row["request_hash"]!=request_hash:
            raise HTTPException(409,"Idempotency-Key was already used with a different request")
        return {k:v for k,v in dict(row).items() if k!="request_hash"}
    await db.execute("select public.write_audit_event('verification.submitted','verification_case',$1::uuid,'{}'::jsonb)",row["id"])
    result=dict(row)
    result.pop("request_hash",None)
    return result
@router.post("/verification/drafts",status_code=201,response_model=VerificationSubmissionResponse)
async def create_verification_draft(p:VerificationInput,_rate=Depends(rate_limit("verification.draft",10,3600)),a:Actor=Depends(require_actor),db=Depends(db_connection)):
    sid=a.user_id if p.subject_type=="freelancer" else p.subject_id
    if not sid: raise HTTPException(422,"Organization subject_id is required")
    if p.subject_type=="freelancer" and p.subject_id and str(p.subject_id)!=a.user_id: raise HTTPException(403,"Cannot create a draft for another user")
    if p.subject_type=="organization": await require_permission(db,a,"verification.submit",str(sid))
    row=await db.fetchrow("""insert into public.verification_cases(subject_type,subject_id,case_type,status,notes,submitted_by)
        values($1,$2::uuid,$3,'draft',$4,$5::uuid) returning id::text,status,created_at""",p.subject_type,sid,p.case_type,p.notes,a.user_id)
    return dict(row)

@router.post("/verification/{case_id}/submit")
async def submit_verification_draft(case_id:UUID,_rate=Depends(rate_limit("verification.draft_submit",5,3600)),a:Actor=Depends(require_actor),db=Depends(db_connection)):
    try:
        row=await db.fetchrow("select * from public.submit_verification_case($1::uuid)",case_id)
    except asyncpg.PostgresError as exc:
        if exc.sqlstate=="42501": raise HTTPException(403,"Verification submission permission denied") from exc
        if exc.sqlstate=="P0002": raise HTTPException(404,"Verification draft not found") from exc
        if exc.sqlstate=="23505": raise HTTPException(409,"A verification case for this subject is already waiting for review") from exc
        raise
    return dict(row)

@router.get("/verification/status",response_model=VerificationStatusResponse)
async def verification_status(a:Actor=Depends(require_actor),db=Depends(db_connection)):
    rows=await db.fetch("""select id::text,subject_type,subject_id::text,case_type,status,review_reason,created_at,submitted_at,reviewed_at from public.verification_cases where submitted_by=$1::uuid or subject_id=$1::uuid or (subject_type='organization' and exists(select 1 from public.organization_members m join public.user_preferences up on up.user_id=m.user_id and up.active_organization_id=m.organization_id where m.organization_id=verification_cases.subject_id and m.user_id=$1::uuid and m.status='active')) order by created_at desc""",a.user_id)
    return {"items":[dict(r) for r in rows]}
@router.post("/verification/{case_id}/documents",status_code=201)
async def upload_document(case_id:UUID,file:UploadFile=File(...),document_type:str=Form(default='supporting_document'),_rate=Depends(rate_limit("verification.document_upload",20,3600)),a:Actor=Depends(require_actor),db=Depends(db_connection)):
    if document_type not in {'business_registration','tax_certificate','business_address','authorized_representative_identity','authorized_representative_authorization','supporting_document'}: raise HTTPException(422,'Unsupported verification evidence type')
    key=settings.supabase_service_role_key
    if not key: raise HTTPException(503,"Private storage is not configured")
    if file.content_type not in {"application/pdf","image/jpeg","image/png"}: raise HTTPException(415,"Only PDF, JPEG and PNG are accepted")
    data=await file.read(settings.verification_max_upload_bytes+1)
    if len(data)>settings.verification_max_upload_bytes: raise HTTPException(413,"Document too large")
    signatures={"application/pdf":data.startswith(b"%PDF-"),"image/jpeg":data.startswith(bytes.fromhex("ffd8ff")),"image/png":data.startswith(bytes.fromhex("89504e470d0a1a0a"))}
    if not signatures.get(file.content_type,False): raise HTTPException(415,"File signature does not match its declared MIME type")
    case=await db.fetchrow("""select c.id from public.verification_cases c where c.id=$1::uuid and c.status in ('draft','submitted')
        and (c.submitted_by=$2::uuid or (c.subject_type='organization'
          and exists(select 1 from public.user_preferences up where up.user_id=$2::uuid and up.active_organization_id=c.subject_id)
          and public.has_permission('verification.submit',c.subject_id)))""",case_id,a.user_id)
    if not case: raise HTTPException(404,"Verification case not found")
    name=re.sub(r"[^A-Za-z0-9._-]+","_",(file.filename or "document")).strip("._")[:80] or "document"
    path=f"{a.user_id}/{case_id}/{uuid4()}-{name}"; base=str(settings.supabase_url).rstrip("/")
    async with httpx.AsyncClient(timeout=30) as client:
        res=await client.post(f"{base}/storage/v1/object/verification-private/{path}",content=data,headers={"Authorization":f"Bearer {key}","apikey":key,"Content-Type":file.content_type,"x-upsert":"false"})
    if res.status_code>=300: raise HTTPException(502,"Private upload failed")
    try:
        row=await db.fetchrow("""insert into public.verification_documents(case_id,storage_path,original_filename,mime_type,size_bytes,uploaded_by,document_type) values($1::uuid,$2,$3,$4,$5,$6::uuid,$7) returning id::text,document_type,original_filename,mime_type,size_bytes""",case_id,path,name,file.content_type,len(data),a.user_id,document_type)
        await db.execute("""select public.write_audit_event('verification.document_uploaded','verification_document',$1::uuid,
            jsonb_build_object('case_id',$2::uuid,'document_type',$5::text,'mime_type',$3::text,'size_bytes',$4::bigint))""",row["id"],case_id,file.content_type,len(data),document_type)
    except Exception:
        async with httpx.AsyncClient(timeout=15) as cleanup:
            await cleanup.delete(f"{base}/storage/v1/object/verification-private/{path}",
                headers={"Authorization":f"Bearer {key}","apikey":key})
        raise
    return dict(row)
@router.get("/verification/{case_id}/documents",response_model=VerificationDocumentListResponse)
async def list_verification_documents(case_id:UUID,a:Actor=Depends(require_actor),db=Depends(db_connection)):
    rows=await db.fetch("""select d.id::text,d.document_type,d.original_filename,d.mime_type,d.size_bytes,d.created_at
        from public.verification_documents d
        join public.verification_cases c on c.id=d.case_id
        where d.case_id=$1::uuid and (
          c.submitted_by=$2::uuid
          or (c.subject_type='freelancer' and c.subject_id=$2::uuid)
          or (c.subject_type='organization'
            and exists(select 1 from public.user_preferences up where up.user_id=$2::uuid and up.active_organization_id=c.subject_id)
            and public.has_permission('verification.read',c.subject_id))
          or public.has_permission('verification.review',null)
        ) order by d.created_at desc""",case_id,a.user_id)
    return {"items":[dict(row) for row in rows]}

@router.get("/verification/{case_id}/documents/{document_id}/download")
async def download_document(case_id:UUID,document_id:UUID,a:Actor=Depends(require_actor),db=Depends(db_connection)):
    key=settings.supabase_service_role_key
    if not key: raise HTTPException(503,"Private storage is not configured")
    row=await db.fetchrow("""select d.storage_path from public.verification_documents d
        join public.verification_cases c on c.id=d.case_id
        where d.id=$1::uuid and c.id=$2::uuid and (
          c.submitted_by=$3::uuid
          or (c.subject_type='freelancer' and c.subject_id=$3::uuid)
          or (c.subject_type='organization'
            and exists(select 1 from public.user_preferences up where up.user_id=$3::uuid and up.active_organization_id=c.subject_id)
            and public.has_permission('verification.read',c.subject_id))
          or public.has_permission('verification.review',null)
        )""",document_id,case_id,a.user_id)
    if not row: raise HTTPException(404,"Verification document not found")
    base=str(settings.supabase_url).rstrip("/")
    async with httpx.AsyncClient(timeout=20) as client:
        response=await client.post(f"{base}/storage/v1/object/sign/verification-private/{row['storage_path']}",
            json={"expiresIn":300},headers={"Authorization":f"Bearer {key}","apikey":key})
    if response.status_code>=300: raise HTTPException(502,"Could not create a private download link")
    signed=response.json().get("signedURL")
    if not signed: raise HTTPException(502,"Storage did not return a signed URL")
    return {"url":base+"/storage/v1"+signed,"expires_in":300}

@router.patch("/verification/{case_id}/decision")
async def decision(case_id:UUID,p:DecisionInput,_rate=Depends(rate_limit("verification.decision",30,3600)),a:Actor=Depends(require_actor),db=Depends(db_connection)):
    try:
        row=await db.fetchrow("select * from public.review_verification_case($1::uuid,$2,$3)",case_id,p.status,p.reason)
    except asyncpg.PostgresError as exc:
        if exc.sqlstate == "42501": raise HTTPException(403,"Recent AAL2 privileged reviewer permission is required") from exc
        if exc.sqlstate == "P0002": raise HTTPException(404,"Verification case not found") from exc
        if exc.sqlstate == "22023": raise HTTPException(422,"Invalid verification decision") from exc
        if exc.sqlstate == "23514": raise HTTPException(422,"Required verification documents must be uploaded before approval") from exc
        raise
    return dict(row)
