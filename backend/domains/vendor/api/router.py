from __future__ import annotations

import json
import asyncpg
import hashlib
import re
from datetime import datetime, timezone
from decimal import Decimal
from typing import Any, Literal
from uuid import UUID

from fastapi import APIRouter, Depends, Header, HTTPException, Query, Request
from pydantic import field_validator, BaseModel, ConfigDict, Field, model_validator

from shared.security import Actor, db_connection, public_db_connection, public_rate_limit, rate_limit, require_actor, require_permission
from shared.i18n import localize_notification, request_locale
from domains.organizations.api.router import VerificationInput, submit_verification

from domains.global_ops.rules import check_timezone  # noqa: E402
router = APIRouter(tags=["vendor portal and project catalog"])

_REQUIREMENT_STATES = {"required", "optional", "not_applicable"}

def _validate_requirement_markers(value: Any, path: str="specification") -> None:
    if isinstance(value, dict):
        requirement=value.get("requirement")
        if requirement is not None:
            if requirement not in _REQUIREMENT_STATES:
                raise ValueError(f"{path}.requirement must be required, optional or not_applicable")
            return
        for key,item in value.items():
            if not isinstance(item,(dict,list)):
                raise ValueError(f"{path}.{key} must include value and requirement")
            _validate_requirement_markers(item,f"{path}.{key}")
    elif isinstance(value,list):
        for index,item in enumerate(value):
            if not isinstance(item,(dict,list)):
                raise ValueError(f"{path}[{index}] must declare a requirement state")
            _validate_requirement_markers(item,f"{path}[{index}]")

class VendorProfilePatch(BaseModel):
    model_config = ConfigDict(extra="forbid")
    legal_name: str | None = Field(default=None, min_length=3, max_length=180)
    registration_identifier: str | None = Field(default=None, min_length=3, max_length=120)
    country_code: str | None = Field(default=None, pattern=r'^[A-Z]{2}$')
    website: str | None = Field(default=None, max_length=500)
    business_email: str | None = Field(default=None, max_length=254)
    address: dict[str, Any] | None = None
    industry: str | None = Field(default=None, max_length=120)
    contact_person: str | None = Field(default=None, max_length=160)
    authorized_representative: str | None = Field(default=None, max_length=180)
    business_purpose: str | None = Field(default=None, max_length=3000)
    business_description: str | None = Field(default=None, max_length=5000)
    operational_capabilities: dict[str, Any] | None = None
    authorized_representative_user_id: UUID | None = None

    @model_validator(mode="after")
    def required_legal_fields_cannot_be_cleared(self):
        for field in ("legal_name","registration_identifier","country_code"):
            if field in self.model_fields_set and getattr(self,field) is None:
                raise ValueError(f"{field} cannot be cleared")
        return self

class ProjectInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    slug: str = Field(min_length=3, max_length=160, pattern=r"^[a-z0-9]+(?:-[a-z0-9]+)*$")
    title: str = Field(min_length=5, max_length=180)
    summary: str = Field(min_length=20, max_length=700)
    description: str = Field(min_length=30, max_length=10000)
    activity_category: str = Field(min_length=2, max_length=100)
    activity_subcategory: str | None = Field(default=None, max_length=100)
    collection_requirements: dict[str, Any] = Field(default_factory=dict)
    target_quantity: Decimal | None = Field(default=None, gt=0, le=1000000000)
    quantity_unit: str = Field(default="clips", min_length=1, max_length=40)
    target_duration_days: int | None = Field(default=None, ge=1, le=3650)
    geography: dict[str, Any] = Field(default_factory=dict)
    location_constraints: dict[str, Any] = Field(default_factory=dict)
    capture_specification: dict[str, Any] = Field(default_factory=dict)
    privacy_consent_requirements: dict[str, Any] = Field(default_factory=dict)
    annotation_qa_requirements: dict[str, Any] = Field(default_factory=dict)
    milestones: list[dict[str, Any]] = Field(default_factory=list, max_length=100)
    acceptance_criteria: list[str] = Field(min_length=1, max_length=100)
    device_requirements: dict[str, Any] = Field(default_factory=dict)
    deadline: datetime | None = None
    application_closes_at: datetime | None = None
    budget_disclosure: dict[str, Any] | None = None
    # Phase 16: a restricted production listing of an Official Project operated by this organization (never public).
    official_project_id: UUID | None = None
    # Phase 19: project timezone (IANA); dates are stored in UTC and shown in this timezone. Null = organization country default.
    timezone: str | None = Field(default=None, max_length=64)

    @field_validator("timezone")
    @classmethod
    def _timezone(cls, value):
        return check_timezone(value)

    @model_validator(mode="after")
    def validate_spec(self):
        if not self.capture_specification:
            raise ValueError("Capture specification cannot be empty")
        for field_name in ("capture_specification","device_requirements","privacy_consent_requirements","annotation_qa_requirements"):
            _validate_requirement_markers(getattr(self,field_name),field_name)
        for value in (self.deadline, self.application_closes_at):
            if value and value.tzinfo is None:
                raise ValueError("Project dates must include a timezone")
        if self.deadline and self.application_closes_at and self.application_closes_at > self.deadline:
            raise ValueError("Application closing date cannot be after the project deadline")
        if any(len(str(x)) > 2000 for x in self.acceptance_criteria):
            raise ValueError("Acceptance criteria item is too long")
        return self

class ProjectPatch(BaseModel):
    model_config = ConfigDict(extra="forbid")
    title: str | None = Field(default=None, min_length=5, max_length=180)
    summary: str | None = Field(default=None, min_length=20, max_length=700)
    description: str | None = Field(default=None, min_length=30, max_length=10000)
    activity_category: str | None = Field(default=None, min_length=2, max_length=100)
    activity_subcategory: str | None = None
    collection_requirements: dict[str, Any] | None = None
    target_quantity: float | None = Field(default=None, gt=0, le=1000000000)
    quantity_unit: str | None = None
    target_duration_days: int | None = Field(default=None, ge=1, le=3650)
    geography: dict[str, Any] | None = None
    location_constraints: dict[str, Any] | None = None
    capture_specification: dict[str, Any] | None = None
    privacy_consent_requirements: dict[str, Any] | None = None
    annotation_qa_requirements: dict[str, Any] | None = None
    milestones: list[dict[str, Any]] | None = None
    acceptance_criteria: list[str] | None = None
    device_requirements: dict[str, Any] | None = None
    deadline: datetime | None = None
    application_closes_at: datetime | None = None
    budget_disclosure: dict[str, Any] | None = None
    timezone: str | None = Field(default=None, max_length=64)

    @field_validator("timezone")
    @classmethod
    def _timezone(cls, value):
        return check_timezone(value)

    @model_validator(mode="after")
    def validate_patch_dates(self):
        for field_name in ("capture_specification","device_requirements","privacy_consent_requirements","annotation_qa_requirements"):
            value=getattr(self,field_name)
            if value is not None:
                if field_name=="capture_specification" and not value: raise ValueError("Capture specification cannot be empty")
                _validate_requirement_markers(value,field_name)
        for value in (self.deadline, self.application_closes_at):
            if value and value.tzinfo is None:
                raise ValueError("Project dates must include a timezone")
        if self.deadline and self.application_closes_at and self.application_closes_at > self.deadline:
            raise ValueError("Application closing date cannot be after the project deadline")
        return self

class ApplicationInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    capability_summary: str = Field(min_length=10, max_length=3000)
    availability: dict[str, Any] = Field(default_factory=dict)
    location: dict[str, Any] = Field(default_factory=dict)
    equipment: dict[str, Any] = Field(default_factory=dict)
    experience_summary: str = Field(default="", max_length=3000)
    screening_answers: dict[str, Any] = Field(default_factory=dict)

class ApplicationDecision(BaseModel):
    model_config = ConfigDict(extra="forbid")
    status: Literal["viewed", "rejected"]
    reason: str | None = Field(default=None, max_length=2000)

class InvitationInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    freelancer_user_id: UUID
    invitation_note: str = Field(default="", max_length=2000)
    expires_in_days: int = Field(default=7, ge=1, le=30)

class InvitationResponseInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    decision: Literal["accept", "decline"]

class ModerationDecision(BaseModel):
    model_config = ConfigDict(extra="forbid")
    decision: Literal["start_review", "approve", "publish", "reject", "request_revision", "suspend", "unpublish", "archive"]
    reason: str | None = Field(default=None, max_length=2000)
    internal_notes: str | None = Field(default=None, max_length=4000)

    @model_validator(mode="after")
    def require_reason(self):
        if self.decision in {"reject", "request_revision", "suspend", "unpublish", "archive"} and not (self.reason or "").strip():
            raise ValueError("A reason is required for this moderation decision")
        return self

class VerificationDecision(BaseModel):
    model_config = ConfigDict(extra="forbid")
    decision: Literal["approve", "reject", "request_revision", "suspend"]
    reason: str = Field(min_length=3, max_length=2000)
    expires_in_days: int | None = Field(default=365, ge=1, le=1095)

class PublicProjectDTO(BaseModel):
    id: str
    slug: str
    title: str
    summary: str
    description: str
    activity_category: str
    collection_requirements: dict[str, Any]
    activity_subcategory: str | None = None
    target_quantity: float | None = None
    quantity_unit: str
    target_duration_days: int | None = None
    geography: dict[str, Any]
    location_constraints: dict[str, Any]
    capture_specification: dict[str, Any]
    privacy_consent_requirements: dict[str, Any]
    annotation_qa_requirements: dict[str, Any]
    acceptance_criteria: list[str]
    device_requirements: dict[str, Any]
    deadline: datetime | None = None
    application_closes_at: datetime | None = None
    published_at: datetime | None = None
    published_version: int
    vendor_name: str
    vendor_country: str
    vendor_verified: bool
    expired: bool
    applications_open: bool

class PublicProjectListDTO(BaseModel):
    items: list[PublicProjectDTO]
    limit: int
    offset: int

_PROJECT_TRANSITIONS = {
    ("submitted", "start_review"): "under_review",
    ("under_review", "approve"): "approved",
    ("approved", "publish"): "published",
    ("under_review", "request_revision"): "changes_requested",
    ("under_review", "reject"): "rejected",
    ("published", "suspend"): "suspended",
    ("active", "suspend"): "suspended",
    ("published", "unpublish"): "archived",
    ("active", "unpublish"): "archived",
    ("suspended", "archive"): "archived",
}
_APPLICATION_TRANSITIONS = {
    "submitted": {"viewed", "rejected"},
    "viewed": {"rejected"},
}

def _project_transition(current: str, action: str) -> str | None:
    return _PROJECT_TRANSITIONS.get((current, action))

def _application_transition(current: str, target: str) -> bool:
    return target in _APPLICATION_TRANSITIONS.get(current, set())

def _snapshot(data: dict[str, Any]) -> dict[str, Any]:
    fields = ("title","summary","description","activity_category","activity_subcategory","collection_requirements",
      "target_quantity","quantity_unit","target_duration_days","geography","location_constraints","capture_specification",
      "privacy_consent_requirements","annotation_qa_requirements","milestones","acceptance_criteria","device_requirements",
      "deadline","application_closes_at","budget_disclosure","timezone")
    return {key: data.get(key) for key in fields}

async def _vendor_org(db, actor: Actor, organization_id: UUID, permission: str) -> dict:
    await require_permission(db, actor, permission, str(organization_id))
    row = await db.fetchrow("""select id::text,kind,legal_name,trading_name,country_code,registration_identifier,website,business_email,address,industry,contact_person,authorized_representative,business_purpose,case when verification_status='approved' and verification_expires_at is not null and verification_expires_at<=now() then 'expired' else verification_status end verification_status,catalog_publishing_enabled,verification_expires_at,created_by::text from public.organizations where id=$1::uuid""", organization_id)
    if not row or row["kind"] != "vendor":
        raise HTTPException(404, "Vendor organization not found")
    return dict(row)

async def _project(db, actor: Actor, project_id: UUID, permission: str, lock: bool=False) -> dict:
    row = await db.fetchrow("""select p.id::text,p.organization_id::text,p.slug,p.status,p.current_version,p.published_version,
      p.title,p.application_closes_at,p.deadline,o.verification_status,o.catalog_publishing_enabled
      from public.project_listings p join public.organizations o on o.id=p.organization_id
      where p.id=$1::uuid""" + (" for update of p" if lock else ""), project_id)
    if not row:
        raise HTTPException(404, "Project not found")
    await require_permission(db, actor, permission, row["organization_id"])
    if row["verification_status"] == "suspended":
        raise HTTPException(403, "Vendor verification is suspended")
    return dict(row)

async def _notify(db, recipient: str, event_type: str, title: str, body: str, resource_type: str, resource_id: UUID, actor_id: str):
    await db.execute("""insert into public.notifications(recipient_user_id,event_type,title,body,resource_type,resource_id,actor_user_id)
      values($1::uuid,$2,$3,$4,$5,$6::uuid,$7::uuid)""", recipient,event_type,title,body,resource_type,resource_id,actor_id)

@router.get("/vendor/organizations/{organization_id}")
async def get_vendor_profile(organization_id: UUID, actor: Actor=Depends(require_actor), db=Depends(db_connection)):
    org=await _vendor_org(db,actor,organization_id,"vendor.profile.read")
    profile=await db.fetchrow("""select business_description,operational_capabilities,authorized_representative_user_id::text,
      profile_completion,updated_at from public.vendor_profiles where organization_id=$1::uuid""",organization_id)
    return {"organization":org,"vendor_profile":dict(profile) if profile else None}

@router.patch("/vendor/organizations/{organization_id}")
async def patch_vendor_profile(organization_id: UUID,payload: VendorProfilePatch,_rate=Depends(rate_limit("vendor.profile_write",30,3600)),actor: Actor=Depends(require_actor),db=Depends(db_connection)):
    org_current=await _vendor_org(db,actor,organization_id,"vendor.profile.write")
    values=payload.model_dump(exclude_unset=True)
    org_keys={"legal_name","registration_identifier","country_code","trading_name","website","business_email","address","industry","contact_person","authorized_representative","business_purpose"}
    org_values={k:values.pop(k) for k in list(values) if k in org_keys}
    rep=values.get("authorized_representative_user_id")
    existing_rep=await db.fetchval("select authorized_representative_user_id::text from public.vendor_profiles where organization_id=$1::uuid",organization_id)
    rep_changed="authorized_representative_user_id" in values and rep is not None and str(rep)!=existing_rep
    sensitive_fields={"legal_name","registration_identifier","country_code","address","authorized_representative"}
    sensitive_change=False
    for key in sensitive_fields:
        if key in org_values:
            current=org_current.get(key)
            if key=="address" and isinstance(current,str):
                try: current=json.loads(current)
                except ValueError: current={}
            if org_values[key]!=current: sensitive_change=True
    sensitive_change=sensitive_change or rep_changed
    if rep:
        member=await db.fetchval("select exists(select 1 from public.organization_members where organization_id=$1::uuid and user_id=$2::uuid and status='active')",organization_id,rep)
        if not member: raise HTTPException(422,"Authorized representative must be an active organization member")
    async with db.transaction():
        if org_values:
            args=[str(organization_id)];sets=[]
            for key,value in org_values.items():
                args.append(json.dumps(value) if key=="address" else value)
                sets.append(key+"=$"+str(len(args))+("::jsonb" if key=="address" else ""))
            sets.append("updated_at=now()")
            await db.execute("update public.organizations set "+",".join(sets)+" where id=$1::uuid",*args)
        await db.execute("""insert into public.vendor_profiles(organization_id,business_description,operational_capabilities,authorized_representative_user_id)
          values($1::uuid,$2,$3::jsonb,$4::uuid)
          on conflict(organization_id) do update set
          business_description=coalesce($2,public.vendor_profiles.business_description),
          operational_capabilities=coalesce($3::jsonb,public.vendor_profiles.operational_capabilities),
          authorized_representative_user_id=coalesce($4::uuid,public.vendor_profiles.authorized_representative_user_id),updated_at=now()""",
          organization_id,values.get("business_description"),
          json.dumps(values["operational_capabilities"]) if values.get("operational_capabilities") is not None else None,
          str(rep) if rep else None)
        if sensitive_change:
            active_case=await db.fetchval("""select exists(select 1 from public.verification_cases where subject_type='organization'
              and subject_id=$1::uuid and case_type='vendor_kyb' and status in ('submitted','under_review'))""",organization_id)
            if active_case: raise HTTPException(409,"Legal identity cannot be changed while KYB is under review")
            await db.execute("update public.organizations set verification_status='changes_requested',catalog_publishing_enabled=false,updated_at=now() where id=$1::uuid",organization_id)
        completion=await db.fetchval("""select
          (case when nullif(trim(o.legal_name),'') is not null then 10 else 0 end +
           case when nullif(trim(o.registration_identifier),'') is not null then 15 else 0 end +
           case when nullif(trim(o.country_code),'') is not null then 5 else 0 end +
           case when nullif(trim(o.trading_name),'') is not null then 5 else 0 end +
           case when nullif(trim(o.website),'') is not null then 5 else 0 end +
           case when nullif(trim(o.business_email),'') is not null then 10 else 0 end +
           case when o.address<>'{}'::jsonb then 10 else 0 end +
           case when nullif(trim(o.contact_person),'') is not null then 10 else 0 end +
           case when nullif(trim(o.authorized_representative),'') is not null then 10 else 0 end +
           case when nullif(trim(coalesce(v.business_description,'')),'') is not null then 10 else 0 end +
           case when v.authorized_representative_user_id is not null then 10 else 0 end)::int
          from public.organizations o left join public.vendor_profiles v on v.organization_id=o.id where o.id=$1::uuid""",organization_id)
        await db.execute("update public.vendor_profiles set profile_completion=$2,updated_at=now() where organization_id=$1::uuid",organization_id,completion)
        await db.execute("select public.write_vendor_audit_event('vendor.profile_updated','organization',$1::uuid,jsonb_build_object('verification_reset',$2::boolean))",organization_id,sensitive_change)
    return await get_vendor_profile(organization_id,actor,db)

@router.get("/vendor/organizations/{organization_id}/verification/history")
async def vendor_verification_history(organization_id: UUID,actor: Actor=Depends(require_actor),db=Depends(db_connection)):
    await _vendor_org(db,actor,organization_id,"vendor.verification.read")
    rows=await db.fetch("""select c.id::text,c.case_type,case when c.status='approved' and c.expires_at is not null and c.expires_at<=now() then 'expired' else c.status end status,c.notes,c.review_reason,c.submitted_at,c.reviewed_at,c.expires_at,
      (select count(*)::int from public.verification_documents d where d.case_id=c.id) document_count
      from public.verification_cases c where c.subject_type='organization' and c.subject_id=$1::uuid
      and c.case_type='vendor_kyb' order by c.created_at desc""",organization_id)
    return {"items":[dict(r) for r in rows]}

@router.post("/vendor/organizations/{organization_id}/verification/submit",status_code=201)
async def submit_vendor_verification(
    organization_id: UUID,
    idempotency_key: str | None = Header(default=None,alias="Idempotency-Key"),
    _rate=Depends(rate_limit("vendor.verification_submit",5,3600)),
    actor: Actor=Depends(require_actor),
    db=Depends(db_connection),
):
    org=await _vendor_org(db,actor,organization_id,"vendor.verification.submit")
    if org["verification_status"]=="suspended": raise HTTPException(403,"A suspended Vendor must be reinstated by platform review before resubmission")
    if not idempotency_key or not re.fullmatch(r"[A-Za-z0-9._:-]{8,128}",idempotency_key):
        raise HTTPException(428,"A valid Idempotency-Key header is required")
    key_hash=hashlib.sha256(idempotency_key.encode()).hexdigest()
    latest=await db.fetchrow("""select id::text,status,idempotency_key_hash from public.verification_cases
      where subject_type='organization' and subject_id=$1::uuid and case_type='vendor_kyb'
      order by created_at desc limit 1""",organization_id)
    if latest and latest["status"] in {"submitted","under_review"}:
        if latest["idempotency_key_hash"]==key_hash:
            return await submit_verification(
                VerificationInput(subject_type="organization",subject_id=organization_id,case_type="vendor_kyb",notes="Vendor KYB submission"),
                idempotency_key=idempotency_key,_rate=None,a=actor,db=db)
        raise HTTPException(409,"A vendor KYB submission is already under review")
    result=await submit_verification(
        VerificationInput(subject_type="organization",subject_id=organization_id,case_type="vendor_kyb",notes="Vendor KYB submission"),
        idempotency_key=idempotency_key,_rate=None,a=actor,db=db)
    await db.execute("update public.organizations set verification_status='submitted',catalog_publishing_enabled=false,updated_at=now() where id=$1::uuid",organization_id)
    await db.execute("select public.write_vendor_audit_event('vendor.kyb_submitted','verification_case',$1::uuid,jsonb_build_object('organization_id',$2::uuid))",result["id"],organization_id)
    return result

@router.get("/admin/vendors/verification")
async def vendor_verification_queue(limit: int=Query(default=50,ge=1,le=200),actor: Actor=Depends(require_actor),db=Depends(db_connection)):
    await require_permission(db,actor,"vendor.verification.moderate")
    rows=await db.fetch("""select c.id::text,c.subject_id::text organization_id,c.status,c.case_type,c.notes,c.review_reason,
      c.submitted_at,c.reviewed_at,o.legal_name,o.country_code,o.registration_identifier,o.business_email,
      o.authorized_representative,o.created_by::text vendor_owner
      from public.verification_cases c join public.organizations o on o.id=c.subject_id
      where c.subject_type='organization' and c.case_type='vendor_kyb'
      and c.status in ('submitted','under_review','changes_requested') order by c.submitted_at limit $1""",limit)
    return {"items":[dict(r) for r in rows]}

@router.post("/admin/vendors/{organization_id}/verification/decision")
async def decide_vendor_verification(organization_id: UUID,payload: VerificationDecision,_rate=Depends(rate_limit("vendor.verification_decision",40,3600)),actor: Actor=Depends(require_actor),db=Depends(db_connection)):
    await require_permission(db,actor,"vendor.verification.moderate")
    async with db.transaction():
        org=await db.fetchrow("select id::text,created_by::text from public.organizations where id=$1::uuid and kind='vendor' for update",organization_id)
        if not org: raise HTTPException(404,"Vendor organization not found")
        member=await db.fetchval("select exists(select 1 from public.organization_members where organization_id=$1::uuid and user_id=$2::uuid and status='active')",organization_id,actor.user_id)
        if member or org["created_by"]==actor.user_id: raise HTTPException(403,"Vendor members cannot review their own KYB")
        case=await db.fetchrow("""select id::text,status from public.verification_cases where subject_type='organization'
          and subject_id=$1::uuid and case_type='vendor_kyb' order by created_at desc limit 1 for update""",organization_id)
        if not case or case["status"] not in {"submitted","under_review","changes_requested"}:
            raise HTTPException(409,"Vendor KYB case is not reviewable")
        try:
            if payload.decision=="suspend":
                await db.fetchrow("select * from public.suspend_vendor_verification($1::uuid,$2)",case["id"],payload.reason)
                status="suspended"
            else:
                status={"approve":"approved","reject":"rejected","request_revision":"changes_requested"}[payload.decision]
                if payload.decision=="approve":
                    evidence=await db.fetch("select document_type from public.verification_documents where case_id=$1::uuid",case["id"])
                    evidence_types={row["document_type"] for row in evidence}
                    if "business_registration" not in evidence_types or "authorized_representative_identity" not in evidence_types:
                        raise HTTPException(409,"KYB approval requires business registration and authorized representative identity evidence")
                    rep=await db.fetchrow("""select vp.authorized_representative_user_id::text rep_user_id,o.created_by::text owner_user_id
                      from public.vendor_profiles vp join public.organizations o on o.id=vp.organization_id where vp.organization_id=$1::uuid""",organization_id)
                    if not rep or not rep["rep_user_id"]:
                        raise HTTPException(409,"An authorized representative must be selected before KYB approval")
                    active_rep=await db.fetchval("select exists(select 1 from public.organization_members where organization_id=$1::uuid and user_id=$2::uuid and status='active')",organization_id,rep["rep_user_id"])
                    if not active_rep: raise HTTPException(409,"Authorized representative must be an active organization member")
                    if rep["rep_user_id"]!=rep["owner_user_id"] and "authorized_representative_authorization" not in evidence_types:
                        raise HTTPException(409,"Non-owner representative requires an authorization letter")
                await db.fetchrow("select * from public.review_verification_case($1::uuid,$2,$3)",case["id"],status,payload.reason)
                if payload.decision=="approve":
                    expiry_days=payload.expires_in_days or 365
                    await db.execute("update public.verification_cases set expires_at=now()+make_interval(days => $2) where id=$1::uuid",case["id"],expiry_days)
                    await db.execute("""update public.organizations set catalog_publishing_enabled=true,
                      verification_expires_at=now()+make_interval(days => $2),verification_suspended_at=null,
                      verification_suspension_reason=null,updated_at=now() where id=$1::uuid""",organization_id,expiry_days)
                else:
                    await db.execute("update public.organizations set catalog_publishing_enabled=false,updated_at=now() where id=$1::uuid",organization_id)
        except asyncpg.PostgresError as exc:
            if exc.sqlstate=="42501": raise HTTPException(403,"Recent MFA AAL2 verification review permission is required") from exc
            if exc.sqlstate=="P0002": raise HTTPException(404,"Vendor KYB case is not reviewable") from exc
            if exc.sqlstate=="22023": raise HTTPException(422,"Invalid verification decision or missing reason") from exc
            if exc.sqlstate=="23514": raise HTTPException(422,"KYB evidence documents are required before approval") from exc
            raise
        await db.execute("select public.write_vendor_audit_event('vendor.kyb_decision','organization',$1::uuid,jsonb_build_object('decision',$2::text,'case_id',$3::uuid,'reason',$4::text))",organization_id,payload.decision,case["id"],payload.reason)
    return {"organization_id":str(organization_id),"verification_status":status,"case_id":case["id"]}

@router.get("/vendor/dashboard")
async def vendor_dashboard(organization_id: UUID,actor: Actor=Depends(require_actor),db=Depends(db_connection)):
    org=await _vendor_org(db,actor,organization_id,"vendor.project.read")
    counts=await db.fetchrow("""select count(*) filter(where status='draft')::int drafts,
      count(*) filter(where status in ('submitted','under_review'))::int awaiting_moderation,
      count(*) filter(where status in ('published','active'))::int published,
      count(*) filter(where status in ('changes_requested','rejected'))::int needs_revision,
      count(*) filter(where status in ('suspended','archived','expired','closed'))::int inactive
      from public.project_listings where organization_id=$1::uuid""",organization_id)
    apps=await db.fetchrow("""select count(*)::int total,count(*) filter(where status in ('submitted','viewed'))::int pending,
      count(*) filter(where status='shortlisted')::int shortlisted,count(*) filter(where status='screening_invited')::int invited
      from public.project_applications a join public.project_listings p on p.id=a.project_id where p.organization_id=$1::uuid""",organization_id)
    invitations=await db.fetchrow("""select count(*)::int total,count(*) filter(where status='pending' and expires_at>now())::int pending,
      count(*) filter(where status='accepted')::int accepted,count(*) filter(where status='declined')::int declined
      from public.project_invitations i join public.project_listings p on p.id=i.project_id where p.organization_id=$1::uuid""",organization_id)
    return {"organization":org,"projects":dict(counts),"applications":dict(apps),"invitations":dict(invitations)}

@router.get("/vendor/projects")
async def vendor_projects(organization_id: UUID,limit: int=Query(default=50,ge=1,le=100),offset: int=Query(default=0,ge=0,le=10000),actor: Actor=Depends(require_actor),db=Depends(db_connection)):
    await _vendor_org(db,actor,organization_id,"vendor.project.read")
    rows=await db.fetch("""select id::text,slug,title,summary,activity_category,target_quantity,quantity_unit,status,
      current_version,published_version,application_closes_at,deadline,updated_at,official_project_id::text from public.project_listings
      where organization_id=$1::uuid order by updated_at desc limit $2 offset $3""",organization_id,limit,offset)
    return {"items":[dict(r) for r in rows],"limit":limit,"offset":offset}

@router.get("/vendor/projects/{project_id}")
async def vendor_project_detail(project_id: UUID,actor: Actor=Depends(require_actor),db=Depends(db_connection)):
    p=await _project(db,actor,project_id,"vendor.project.read")
    version=await db.fetchrow("select version_number,snapshot,created_by::text,created_at from public.project_listing_versions where project_id=$1::uuid and version_number=$2",project_id,p["current_version"])
    return {"project":p,"version":dict(version) if version else None}

@router.post("/vendor/projects",status_code=201)
async def create_vendor_project(organization_id: UUID,payload: ProjectInput,_rate=Depends(rate_limit("vendor.project_write",30,3600)),actor: Actor=Depends(require_actor),db=Depends(db_connection)):
    await _vendor_org(db,actor,organization_id,"vendor.project.write")
    data=payload.model_dump()
    if data["official_project_id"] is not None:
        operated=await db.fetchval("select public.is_official_operating_org($1::uuid)",organization_id)
        if not operated: raise HTTPException(403,"Only the platform operating organization creates Official Project production listings")
    try:
      async with db.transaction():
        row=await db.fetchrow("""insert into public.project_listings(organization_id,created_by,slug,title,summary,description,activity_category,activity_subcategory,
          collection_requirements,target_quantity,quantity_unit,target_duration_days,geography,location_constraints,capture_specification,
          privacy_consent_requirements,annotation_qa_requirements,milestones,acceptance_criteria,device_requirements,deadline,application_closes_at,budget_disclosure,official_project_id,timezone)
          values($1::uuid,$2::uuid,$3,$4,$5,$6,$7,$8,$9::jsonb,$10,$11,$12,$13::jsonb,$14::jsonb,$15::jsonb,$16::jsonb,$17::jsonb,$18::jsonb,$19::jsonb,$20::jsonb,$21::timestamptz,$22::timestamptz,$23::jsonb,$24::uuid,$25)
          returning id::text,slug,status,current_version,official_project_id::text""",organization_id,actor.user_id,data["slug"],data["title"],data["summary"],data["description"],data["activity_category"],data["activity_subcategory"],
          json.dumps(data["collection_requirements"]),data["target_quantity"],data["quantity_unit"],data["target_duration_days"],json.dumps(data["geography"]),json.dumps(data["location_constraints"]),
          json.dumps(data["capture_specification"]),json.dumps(data["privacy_consent_requirements"]),json.dumps(data["annotation_qa_requirements"]),json.dumps(data["milestones"]),
          json.dumps(data["acceptance_criteria"]),json.dumps(data["device_requirements"]),data["deadline"],data["application_closes_at"],json.dumps(data["budget_disclosure"]) if data["budget_disclosure"] is not None else None,data["official_project_id"],data["timezone"])
        await db.execute("insert into public.project_listing_versions(project_id,version_number,snapshot,created_by) values($1::uuid,1,$2::jsonb,$3::uuid)",row["id"],json.dumps(_snapshot(data),default=str),actor.user_id)
        await db.execute("select public.write_vendor_audit_event('vendor.project_created','project',$1::uuid,jsonb_build_object('organization_id',$2::uuid,'version',1))",row["id"],organization_id)
    except (asyncpg.RaiseError,asyncpg.CheckViolationError) as exc:
        raise HTTPException(409,str(getattr(exc,"message","") or exc).split("\n")[0]) from exc
    return dict(row)

@router.patch("/vendor/projects/{project_id}")
async def update_vendor_project(project_id: UUID,payload: ProjectPatch,_rate=Depends(rate_limit("vendor.project_write",30,3600)),actor: Actor=Depends(require_actor),db=Depends(db_connection)):
    p=await _project(db,actor,project_id,"vendor.project.write",True)
    if p["status"] not in {"draft","changes_requested","published","active"}:
        raise HTTPException(409,"Project cannot be edited in its current lifecycle state")
    patch=payload.model_dump(exclude_unset=True)
    if not patch: return {"id":str(project_id),"status":p["status"],"version":p["current_version"]}
    current=await db.fetchrow("select snapshot from public.project_listing_versions where project_id=$1::uuid and version_number=$2",project_id,p["current_version"])
    merged=dict(current["snapshot"] if current else {})
    merged.update(patch)
    next_version=int(p["current_version"])+1
    json_fields={"collection_requirements","geography","location_constraints","capture_specification","privacy_consent_requirements","annotation_qa_requirements","milestones","acceptance_criteria","device_requirements","budget_disclosure"}
    args=[str(project_id)];sets=[]
    for key,value in patch.items():
        args.append(json.dumps(value,default=str) if key in json_fields else value)
        sets.append(key+"=$"+str(len(args))+("::jsonb" if key in json_fields else ""))
    args.append(next_version);sets.extend(["current_version=$"+str(len(args)),"status='draft'","review_reason=null","reviewed_by=null","reviewed_at=null","updated_at=now()"])
    async with db.transaction():
        await db.execute("update public.project_listings set "+",".join(sets)+" where id=$1::uuid",*args)
        await db.execute("insert into public.project_listing_versions(project_id,version_number,snapshot,created_by) values($1::uuid,$2,$3::jsonb,$4::uuid)",project_id,next_version,json.dumps(_snapshot(merged),default=str),actor.user_id)
        await db.execute("select public.write_vendor_audit_event('vendor.project_version_created','project',$1::uuid,jsonb_build_object('version',$2::int))",project_id,next_version)
    return {"id":str(project_id),"status":"draft","version":next_version}

@router.get("/vendor/projects/{project_id}/invitations")
async def vendor_project_invitations(project_id: UUID,actor: Actor=Depends(require_actor),db=Depends(db_connection)):
    await _project(db,actor,project_id,"vendor.project.invite")
    rows=await db.fetch("""select i.id::text,i.freelancer_user_id::text,i.invitation_note,
      case when i.status='pending' and i.expires_at<=now() then 'expired' else i.status end status,
      i.expires_at,i.created_at,fp.public_handle
      from public.project_invitations i join public.freelancer_profiles fp on fp.user_id=i.freelancer_user_id
      where i.project_id=$1::uuid order by i.created_at desc""",project_id)
    return {"items":[dict(r) for r in rows]}

@router.get("/vendor/projects/{project_id}/versions")
async def vendor_project_versions(project_id: UUID,actor: Actor=Depends(require_actor),db=Depends(db_connection)):
    await _project(db,actor,project_id,"vendor.project.read")
    rows=await db.fetch("""select version_number,snapshot,created_by::text,created_at from public.project_listing_versions
      where project_id=$1::uuid order by version_number desc""",project_id)
    return {"items":[dict(r) for r in rows]}

@router.get("/vendor/projects/{project_id}/moderation-history")
async def vendor_project_moderation_history(project_id: UUID,actor: Actor=Depends(require_actor),db=Depends(db_connection)):
    await _project(db,actor,project_id,"vendor.project.read")
    rows=await db.fetch("""select version_number,action,reason,actor_user_id::text,created_at
      from public.project_moderation_events where project_id=$1::uuid order by created_at desc""",project_id)
    return {"items":[dict(r) for r in rows]}

@router.post("/vendor/projects/{project_id}/submit")
async def submit_project(project_id: UUID,_rate=Depends(rate_limit("vendor.project_submit",20,3600)),actor: Actor=Depends(require_actor),db=Depends(db_connection)):
    p=await _project(db,actor,project_id,"vendor.project.submit",True)
    if p["status"] not in {"draft","changes_requested"}: raise HTTPException(409,"Project is not eligible for submission")
    org=await db.fetchrow("select verification_status,catalog_publishing_enabled,verification_expires_at from public.organizations where id=$1::uuid",p["organization_id"])
    if not org or org["verification_status"]!="approved" or not org["catalog_publishing_enabled"] or (org["verification_expires_at"] and org["verification_expires_at"]<=datetime.now(timezone.utc)):
        raise HTTPException(403,"Valid approved vendor KYB is required before project publication")
    await db.execute("update public.project_listings set status='submitted',review_reason=null,updated_at=now() where id=$1::uuid",project_id)
    await db.execute("insert into public.project_moderation_events(project_id,version_number,actor_user_id,action) values($1::uuid,$2,$3::uuid,'submitted')",project_id,p["current_version"],actor.user_id)
    await db.execute("select public.write_vendor_audit_event('vendor.project_submitted','project',$1::uuid,jsonb_build_object('version',$2::int))",project_id,p["current_version"])
    return {"id":str(project_id),"status":"submitted","version":p["current_version"]}

@router.post("/vendor/projects/{project_id}/archive")
async def archive_project(project_id: UUID,_rate=Depends(rate_limit("vendor.project_archive",20,3600)),actor: Actor=Depends(require_actor),db=Depends(db_connection)):
    p=await _project(db,actor,project_id,"vendor.project.write",True)
    if p["status"] not in {"archived","closed"}:
        await db.execute("update public.project_listings set status='archived',updated_at=now() where id=$1::uuid",project_id)
        await db.execute("select public.write_vendor_audit_event('vendor.project_archived','project',$1::uuid,'{}'::jsonb)",project_id)
    return {"id":str(project_id),"status":"archived"}

_PUBLIC_JSON=("collection_requirements","geography","location_constraints","capture_specification","privacy_consent_requirements",
  "annotation_qa_requirements","acceptance_criteria","device_requirements")

def _public_project(row) -> dict[str, Any]:
    """jsonb columns arrive as text from asyncpg (no codec); decode them for the typed public DTO."""
    out=dict(row)
    for key in _PUBLIC_JSON:
        if isinstance(out.get(key),str):
            out[key]=json.loads(out[key])
    return out

@router.get("/public/projects",response_model=PublicProjectListDTO)
async def public_projects(q: str|None=Query(default=None,max_length=120),category: str|None=Query(default=None,max_length=100),country: str|None=Query(default=None,pattern=r"^[A-Za-z]{2}$"),subcategory: str|None=Query(default=None,max_length=100),open_only: bool=Query(default=False),limit: int=Query(default=24,ge=1,le=100),offset: int=Query(default=0,ge=0,le=10000),_rate=Depends(public_rate_limit("project.public_catalog",120,60)),db=Depends(public_db_connection)):
    rows=await db.fetch("""select p.id::text,p.slug,p.title,p.summary,p.description,p.activity_category,p.activity_subcategory,p.collection_requirements,
      p.target_quantity,p.quantity_unit,p.target_duration_days,p.geography,p.location_constraints,p.capture_specification,
      p.privacy_consent_requirements,p.annotation_qa_requirements,p.acceptance_criteria,p.device_requirements,p.deadline,
      p.application_closes_at,p.published_at,p.published_version,o.legal_name vendor_name,o.country_code vendor_country,true as vendor_verified,
      (p.deadline is not null and p.deadline<=now()) as expired,
      (coalesce(p.deadline>now(),true) and coalesce(p.application_closes_at>now(),true)) as applications_open
      from public.project_listings p join public.organizations o on o.id=p.organization_id where p.status in ('published','active') and p.published_version is not null
      and p.official_project_id is null and o.kind='vendor' and o.verification_status='approved' and o.catalog_publishing_enabled=true
      and (o.verification_expires_at is null or o.verification_expires_at>now())
      and ($1::text is null or lower(p.activity_category)=lower($1))
      and ($2::text is null or p.title ilike '%'||$2||'%' or p.summary ilike '%'||$2||'%' or p.description ilike '%'||$2||'%'
           or p.activity_category ilike '%'||$2||'%' or coalesce(p.activity_subcategory,'') ilike '%'||$2||'%')
      and ($5::text is null or o.country_code=$5 or upper(coalesce(p.geography->>'country',''))=$5
           or exists(select 1 from jsonb_array_elements_text(case jsonb_typeof(p.geography->'countries') when 'array' then p.geography->'countries' else '[]'::jsonb end) c where upper(c)=$5))
      and ($6::text is null or lower(coalesce(p.activity_subcategory,''))=lower($6))
      and (not $7::boolean or (coalesce(p.deadline>now(),true) and coalesce(p.application_closes_at>now(),true)))
      order by p.published_at desc,p.id limit $3 offset $4""",category,q,limit,offset,country.upper() if country else None,subcategory,open_only)
    return {"items":[_public_project(r) for r in rows],"limit":limit,"offset":offset}

@router.get("/public/projects/{slug}",response_model=PublicProjectDTO)
async def public_project_detail(slug: str,_rate=Depends(public_rate_limit("project.public_detail",120,60)),db=Depends(public_db_connection)):
    row=await db.fetchrow("""select p.id::text,p.slug,p.title,p.summary,p.description,p.activity_category,p.activity_subcategory,p.collection_requirements,
      p.target_quantity,p.quantity_unit,p.target_duration_days,p.geography,p.location_constraints,p.capture_specification,
      p.privacy_consent_requirements,p.annotation_qa_requirements,p.acceptance_criteria,p.device_requirements,p.deadline,
      p.application_closes_at,p.published_at,p.published_version,o.legal_name vendor_name,o.country_code vendor_country,true as vendor_verified,
      (p.deadline is not null and p.deadline<=now()) as expired,
      (coalesce(p.deadline>now(),true) and coalesce(p.application_closes_at>now(),true)) as applications_open
      from public.project_listings p join public.organizations o on o.id=p.organization_id where p.slug=$1
      and p.official_project_id is null and p.status in ('published','active') and p.published_version is not null and o.kind='vendor'
      and o.verification_status='approved' and o.catalog_publishing_enabled=true
      and (o.verification_expires_at is null or o.verification_expires_at>now())""",slug)
    if not row: raise HTTPException(404,"Project not found")
    return _public_project(row)

@router.get("/admin/projects/moderation")
async def project_moderation_queue(limit: int=Query(default=50,ge=1,le=200),actor: Actor=Depends(require_actor),db=Depends(db_connection)):
    await require_permission(db,actor,"project.moderation.read")
    rows=await db.fetch("""select p.id::text,p.organization_id::text,p.slug,p.title,p.summary,p.activity_category,p.status,
      p.current_version,p.published_version,p.created_at,p.updated_at,o.legal_name vendor_name,o.verification_status,v.snapshot specification
      from public.project_listings p join public.organizations o on o.id=p.organization_id
      left join public.project_listing_versions v on v.project_id=p.id and v.version_number=p.current_version
      where p.status in ('submitted','under_review','approved','changes_requested','suspended','published','active') order by p.updated_at limit $1""",limit)
    return {"items":[dict(r) for r in rows]}

@router.post("/admin/projects/{project_id}/decision")
async def decide_project(project_id: UUID,payload: ModerationDecision,_rate=Depends(rate_limit("project.moderation_decision",60,3600)),actor: Actor=Depends(require_actor),db=Depends(db_connection)):
    await require_permission(db,actor,"project.moderation.decide")
    async with db.transaction():
        p=await db.fetchrow("select id::text,organization_id::text,status,current_version,created_by::text,deadline,application_closes_at from public.project_listings where id=$1::uuid for update",project_id)
        if not p: raise HTTPException(404,"Project not found")
        member=await db.fetchval("select exists(select 1 from public.organization_members where organization_id=$1::uuid and user_id=$2::uuid and status='active')",p["organization_id"],actor.user_id)
        if member or p["created_by"]==actor.user_id: raise HTTPException(403,"Vendor members cannot moderate their own project")
        target=_project_transition(p["status"],payload.decision)
        if not target: raise HTTPException(409,"Project moderation transition is not allowed")
        if payload.decision=="publish":
            if (p["deadline"] and p["deadline"]<=datetime.now(timezone.utc)) or (p["application_closes_at"] and p["application_closes_at"]<=datetime.now(timezone.utc)):
                raise HTTPException(409,"Expired project cannot be published")
            eligible=await db.fetchval("""select exists(select 1 from public.organizations where id=$1::uuid and kind='vendor'
              and verification_status='approved' and catalog_publishing_enabled=true and (verification_expires_at is null or verification_expires_at>now()))""",p["organization_id"])
            if not eligible: raise HTTPException(409,"Vendor KYB is not currently eligible")
            await db.execute("update public.project_listings set status='published',published_version=current_version,published_at=now(),reviewed_by=$2::uuid,reviewed_at=now(),review_reason=null,updated_at=now() where id=$1::uuid",project_id,actor.user_id)
        else:
            await db.execute("update public.project_listings set status=$2,reviewed_by=$3::uuid,reviewed_at=now(),review_reason=$4,updated_at=now() where id=$1::uuid",project_id,target,actor.user_id,payload.reason)
        action={"start_review":"start_review","approve":"approved","publish":"published","reject":"rejected","request_revision":"request_revision","suspend":"suspended","unpublish":"unpublished","archive":"archived"}[payload.decision]
        await db.execute("""insert into public.project_moderation_events(project_id,version_number,actor_user_id,action,reason,internal_notes)
          values($1::uuid,$2,$3::uuid,$4,$5,$6)""",project_id,p["current_version"],actor.user_id,action,payload.reason,payload.internal_notes)
        await db.execute("select public.write_vendor_audit_event('project.moderation_'||$2,'project',$1::uuid,jsonb_build_object('status',$3::text,'version',$4::int,'reason',$5::text))",project_id,payload.decision,target,p["current_version"],payload.reason)
        owner=await db.fetchval("select created_by::text from public.organizations where id=$1::uuid",p["organization_id"])
        await _notify(db,owner,"project.moderation",f"Project {target}",payload.reason or f"Your project is now {target}.","project",project_id,actor.user_id)
    return {"id":str(project_id),"status":target,"version":p["current_version"]}

@router.post("/projects/{project_id}/express-interest",status_code=201)
async def express_interest(project_id: UUID,payload: ApplicationInput,_rate=Depends(rate_limit("project.application_submit",10,3600)),actor: Actor=Depends(require_actor),db=Depends(db_connection)):
    await require_permission(db,actor,"project.application.apply")
    eligible=await db.fetchval("""select exists(select 1 from public.freelancer_profiles fp join public.freelancer_profile_roles fr on fr.user_id=fp.user_id
      join public.user_role_assignments ura on ura.user_id=fp.user_id and ura.role_id=fr.role_id and ura.organization_id is null and ura.status='active'
      join public.service_listings sl on sl.freelancer_user_id=fp.user_id and sl.role_id=fr.role_id and sl.status='published'
      where fp.user_id=$1::uuid and fp.profile_status='approved')""",actor.user_id)
    if not eligible: raise HTTPException(403,"An approved freelancer profile and published capability listing are required")
    async with db.transaction():
        p=await db.fetchrow("select id::text,organization_id::text,title,application_closes_at,deadline,status,official_project_id from public.project_listings where id=$1::uuid for update",project_id)
        if not p or p["status"] not in {"published","active"} or p["official_project_id"] is not None: raise HTTPException(404,"Project is not accepting applications")
        if (p["application_closes_at"] and p["application_closes_at"]<=datetime.now(timezone.utc)) or (p["deadline"] and p["deadline"]<=datetime.now(timezone.utc)): raise HTTPException(409,"Project deadline or application period has closed")
        row=await db.fetchrow("""insert into public.project_applications(project_id,freelancer_user_id,capability_summary,availability,location,equipment,experience_summary,screening_answers)
          values($1::uuid,$2::uuid,$3,$4::jsonb,$5::jsonb,$6::jsonb,$7,$8::jsonb)
          on conflict(project_id,freelancer_user_id) do nothing returning id::text,status,created_at""",project_id,actor.user_id,payload.capability_summary,json.dumps(payload.availability),json.dumps(payload.location),json.dumps(payload.equipment),payload.experience_summary,json.dumps(payload.screening_answers))
        if not row: raise HTTPException(409,"An application already exists for this project")
        owner=await db.fetchval("select created_by::text from public.organizations where id=$1::uuid",p["organization_id"])
        await _notify(db,owner,"project.application_received","New project application",f"A freelancer applied to {p['title']}.","project_application",UUID(row["id"]),actor.user_id)
        await db.execute("select public.write_vendor_audit_event('project.application_submitted','project_application',$1::uuid,jsonb_build_object('project_id',$2::uuid))",row["id"],project_id)
    return dict(row)

@router.get("/vendor/projects/{project_id}/applications")
async def vendor_applications(project_id: UUID,actor: Actor=Depends(require_actor),db=Depends(db_connection)):
    await _project(db,actor,project_id,"vendor.project.application.read")
    rows=await db.fetch("""select a.id::text,a.freelancer_user_id::text,a.capability_summary,a.availability,a.location,a.equipment,
      a.experience_summary,a.screening_answers,a.status,a.vendor_reason,a.created_at,a.updated_at,fp.public_handle,fp.headline,fp.country_code,fp.city
      from public.project_applications a join public.project_listings p on p.id=a.project_id join public.freelancer_profiles fp on fp.user_id=a.freelancer_user_id
      where a.project_id=$1::uuid order by a.created_at desc""",project_id)
    return {"items":[dict(r) for r in rows]}

@router.patch("/vendor/applications/{application_id}")
async def update_application(application_id: UUID,payload: ApplicationDecision,_rate=Depends(rate_limit("vendor.application_manage",60,3600)),actor: Actor=Depends(require_actor),db=Depends(db_connection)):
    row=await db.fetchrow("""select a.id::text,a.project_id::text,a.freelancer_user_id::text,a.status,p.organization_id::text,p.title
      from public.project_applications a join public.project_listings p on p.id=a.project_id where a.id=$1::uuid for update of a""",application_id)
    if not row: raise HTTPException(404,"Application not found")
    await require_permission(db,actor,"vendor.project.application.manage",row["organization_id"])
    if not _application_transition(row["status"],payload.status): raise HTTPException(409,"Application transition is not allowed")
    await db.execute("update public.project_applications set status=$2,vendor_reason=$3,updated_at=now() where id=$1::uuid",application_id,payload.status,payload.reason)
    await _notify(db,row["freelancer_user_id"],"project.application_status","Application status updated",payload.reason or f"Your application is now {payload.status}.","project_application",application_id,actor.user_id)
    await db.execute("select public.write_vendor_audit_event('project.application_status_changed','project_application',$1::uuid,jsonb_build_object('status',$2::text,'reason',$3::text))",application_id,payload.status,payload.reason)
    return {"id":str(application_id),"status":payload.status}

@router.post("/vendor/projects/{project_id}/invitations",status_code=201)
async def invite_freelancer(project_id: UUID,payload: InvitationInput,_rate=Depends(rate_limit("vendor.project_invite",30,3600)),actor: Actor=Depends(require_actor),db=Depends(db_connection)):
    p=await _project(db,actor,project_id,"vendor.project.invite")
    if p["status"] not in {"published","active"}: raise HTTPException(409,"Only published projects can invite freelancers")
    if (p["application_closes_at"] and p["application_closes_at"]<=datetime.now(timezone.utc)) or (p["deadline"] and p["deadline"]<=datetime.now(timezone.utc)): raise HTTPException(409,"Project deadline or application period has closed")
    # Another user's role assignments are not readable under RLS; the Phase 06 signals function returns only the
    # invitee's active persona roles and conflict codes after checking the inviter's project permission.
    eligible=await db.fetchval("""select exists(select 1 from public.freelancer_profiles fp join public.service_listings sl on sl.freelancer_user_id=fp.user_id
      cross join lateral public.discovery_candidate_signals($2::uuid,array[$1::uuid]) sig
      where fp.user_id=$1::uuid and fp.profile_status='approved' and sl.status='published'
        and sl.role_id=any(sig.persona_roles) and cardinality(sig.conflict_reasons)=0)""",payload.freelancer_user_id,project_id)
    if not eligible: raise HTTPException(422,"Freelancer must have an approved profile, an active persona with a published capability listing and no conflict with this Vendor")
    row=await db.fetchrow("""insert into public.project_invitations(project_id,freelancer_user_id,invited_by,invitation_note,expires_at)
      values($1::uuid,$2::uuid,$3::uuid,$4,now()+make_interval(days => $5))
      on conflict(project_id,freelancer_user_id) do nothing returning id::text,status,expires_at""",project_id,payload.freelancer_user_id,actor.user_id,payload.invitation_note,payload.expires_in_days)
    if not row: raise HTTPException(409,"An invitation already exists for this freelancer")
    await _notify(db,str(payload.freelancer_user_id),"project.invitation","Project invitation",f"You have been invited to {p['title']}.","project_invitation",UUID(row["id"]),actor.user_id)
    await db.execute("select public.write_vendor_audit_event('project.invitation_sent','project_invitation',$1::uuid,jsonb_build_object('project_id',$2::uuid))",row["id"],project_id)
    return dict(row)

@router.get("/freelancer/project-invitations")
async def freelancer_invitations(actor: Actor=Depends(require_actor),db=Depends(db_connection)):
    await require_permission(db,actor,"project.invitation.read")
    rows=await db.fetch("""select i.id::text,i.project_id::text,i.invitation_note,case when i.status='pending' and i.expires_at<=now() then 'expired' else i.status end status,i.expires_at,i.created_at,p.title,p.slug,o.legal_name vendor_name
      from public.project_invitations i join public.project_listings p on p.id=i.project_id join public.organizations o on o.id=p.organization_id
      where i.freelancer_user_id=$1::uuid order by i.created_at desc""",actor.user_id)
    return {"items":[dict(r) for r in rows]}

@router.post("/freelancer/project-invitations/{invitation_id}/respond")
async def respond_invitation(invitation_id: UUID,payload: InvitationResponseInput,_rate=Depends(rate_limit("freelancer.project_invitation_respond",30,3600)),actor: Actor=Depends(require_actor),db=Depends(db_connection)):
    await require_permission(db,actor,"project.invitation.respond")
    row=await db.fetchrow("select id::text,project_id::text,invited_by::text,status,expires_at from public.project_invitations where id=$1::uuid and freelancer_user_id=$2::uuid for update",invitation_id,actor.user_id)
    if not row: raise HTTPException(404,"Invitation not found")
    if row["status"]!="pending" or row["expires_at"]<=datetime.now(timezone.utc): raise HTTPException(409,"Invitation is no longer active")
    target="accepted" if payload.decision=="accept" else "declined"
    await db.execute("update public.project_invitations set status=$2,responded_at=now() where id=$1::uuid",invitation_id,target)
    await _notify(db,row["invited_by"],"project.invitation_response","Project invitation response",f"Freelancer {target} the invitation.","project_invitation",invitation_id,actor.user_id)
    await db.execute("select public.write_vendor_audit_event('project.invitation_responded','project_invitation',$1::uuid,jsonb_build_object('status',$2::text))",invitation_id,target)
    return {"id":str(invitation_id),"status":target}

@router.get("/notifications")
async def list_notifications(request: Request,limit: int=Query(default=50,ge=1,le=100),actor: Actor=Depends(require_actor),db=Depends(db_connection)):
    rows=await db.fetch("""select id::text,event_type,title,body,resource_type,resource_id::text,read_at,created_at
      from public.notifications where recipient_user_id=$1::uuid order by created_at desc limit $2""",actor.user_id,limit)
    # Stored notification text stays English (audit); Indonesian clients receive the translated system copy.
    locale=request_locale(request)
    return {"items":[localize_notification(dict(r),locale) for r in rows]}

@router.post("/notifications/{notification_id}/read")
async def mark_notification_read(notification_id: UUID,actor: Actor=Depends(require_actor),db=Depends(db_connection)):
    result=await db.execute("update public.notifications set read_at=coalesce(read_at,now()) where id=$1::uuid and recipient_user_id=$2::uuid",notification_id,actor.user_id)
    if result.endswith(" 0"): raise HTTPException(404,"Notification not found")
    return {"id":str(notification_id),"read":True}


# Phase 05 gap closed in Phase 07: freelancers can list, inspect and withdraw their own applications (PRD §17.4).
_WITHDRAWABLE = {"submitted", "viewed", "shortlisted", "screening_invited", "qualified"}


@router.get("/freelancer/project-applications")
async def freelancer_applications(actor: Actor=Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "project.application.apply")
    rows = await db.fetch("""select a.id::text,a.project_id::text,a.status,a.capability_summary,a.vendor_reason,a.created_at,a.updated_at,
      p.title project_title,p.slug project_slug,o.legal_name vendor_name from public.project_applications a
      join public.project_listings p on p.id=a.project_id join public.organizations o on o.id=p.organization_id
      where a.freelancer_user_id=$1::uuid order by a.created_at desc limit 200""", actor.user_id)
    return {"items": [dict(r) for r in rows]}


@router.get("/applications/{application_id}")
async def get_application(application_id: UUID, actor: Actor=Depends(require_actor), db=Depends(db_connection)):
    row = await db.fetchrow("""select a.id::text,a.project_id::text,a.freelancer_user_id::text,a.status,a.capability_summary,a.availability,a.location,
      a.equipment,a.experience_summary,a.screening_answers,a.vendor_reason,a.created_at,a.updated_at,p.title project_title,p.organization_id::text
      from public.project_applications a join public.project_listings p on p.id=a.project_id where a.id=$1::uuid""", application_id)
    if not row:
        raise HTTPException(404, "Application not found")
    if row["freelancer_user_id"] != actor.user_id:
        await require_permission(db, actor, "vendor.project.application.read", row["organization_id"])
    return dict(row)


@router.post("/applications/{application_id}/withdraw")
async def withdraw_application(application_id: UUID, _rate=Depends(rate_limit("freelancer.application_withdraw", 20, 3600)),
                               actor: Actor=Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "project.application.apply")
    row = await db.fetchrow("""select a.id::text,a.status,p.title,o.created_by::text vendor_owner from public.project_applications a
      join public.project_listings p on p.id=a.project_id join public.organizations o on o.id=p.organization_id
      where a.id=$1::uuid and a.freelancer_user_id=$2::uuid for update of a""", application_id, actor.user_id)
    if not row:
        raise HTTPException(404, "Application not found")
    if row["status"] not in _WITHDRAWABLE:
        raise HTTPException(409, "This application can no longer be withdrawn")
    await db.execute("update public.project_applications set status='withdrawn',updated_at=now() where id=$1::uuid", application_id)
    await _notify(db, row["vendor_owner"], "project.application_withdrawn", "Application withdrawn", f"A freelancer withdrew their application to {row['title']}.",
                  "project_application", application_id, actor.user_id)
    await db.execute("select public.write_phase07_audit_event('recruitment.application_withdrawn','project_application',$1::uuid,'{}'::jsonb)", str(application_id))
    return {"id": str(application_id), "status": "withdrawn"}
