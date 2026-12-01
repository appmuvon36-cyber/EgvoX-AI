"""Phase 17 — compliance block of the control plane (Master PRD Phase 17, §10.1–10.3, §20.7).

Retention policies per data category (versioned, statutory floors, owner approval), retention sweeps that respect legal
holds and evidence supporting granted rights, legal holds, data subject requests (self-service and operator-recorded) with
identity verification, statutory due dates, personal data export and erasure with documented retained records, and
evidence rescans. Retention periods and response windows are configuration awaiting owner/legal review, not legal advice.
"""
from __future__ import annotations

import hashlib
import json
import secrets
from datetime import datetime, timedelta, timezone
from typing import Any, Literal
from uuid import UUID

import asyncpg
from fastapi import APIRouter, Depends, HTTPException, Query
from fastapi.responses import Response
from pydantic import BaseModel, ConfigDict, Field, model_validator

from domains.discovery.api.router import _loads
from shared.security import Actor, db_connection, rate_limit, require_actor, require_permission, require_recent_mfa

router = APIRouter(tags=["compliance and privacy"])
CATEGORIES = Literal["rejected_media", "superseded_media", "rights_evidence", "portfolio_media", "verification_documents", "dsr_exports",
                     "financial_records", "audit_logs"]
REQUEST_TYPES = Literal["access", "correction", "deletion", "restriction", "objection", "portability", "consent_withdrawal"]
HOLD_SUBJECTS = Literal["user", "organization", "work_order", "media_file", "dispute", "official_project"]
EXPORT_DAYS = 7
DB_ERRORS = (asyncpg.CheckViolationError, asyncpg.RaiseError, asyncpg.InsufficientPrivilegeError, asyncpg.UniqueViolationError,
             asyncpg.InvalidParameterValueError)
PRIVACY_NOTICE = ("EgvoX answers privacy requests within the configured response window for your jurisdiction. Contract, payment "
                  "and rights records that the law or granted licences require us to keep are retained and listed in the outcome.")


# ----------------------------------------------------------------------------------------------------------- inputs
class RetentionInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    retention_days: int = Field(ge=1, le=36500)
    action: Literal["purge", "retain"]
    legal_basis: str = Field(min_length=5, max_length=1000)
    automated: bool
    reason: str = Field(min_length=5, max_length=1000)

    @model_validator(mode="after")
    def automated_purge_only(self):
        if self.automated and self.action != "purge":
            raise ValueError("Only purge policies can run automatically")
        return self


class ApproveInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    reason: str = Field(default="Approved by owner", max_length=1000)


class HoldInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    subject_type: HOLD_SUBJECTS
    subject_id: UUID
    reason: str = Field(min_length=10, max_length=2000)
    case_reference: str | None = Field(default=None, min_length=2, max_length=120)


class ReleaseInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    reason: str = Field(min_length=10, max_length=2000)


class PrivacyRequestInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    request_type: REQUEST_TYPES
    jurisdiction: Literal["ID_PDP", "GDPR", "OTHER"] = "ID_PDP"
    description: str = Field(min_length=10, max_length=4000)


class OperatorRequestInput(PrivacyRequestInput):
    subject_user_id: UUID | None = None
    external_subject_reference: str | None = Field(default=None, min_length=3, max_length=300)
    related_resources: list[dict[str, str]] = Field(default_factory=list, max_length=50)

    @model_validator(mode="after")
    def subject_needed(self):
        if not self.subject_user_id and not self.external_subject_reference:
            raise ValueError("Identify the data subject (account or external reference)")
        return self


class VerifyInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    method: Literal["authenticated_session", "document_check", "other"]
    note: str = Field(min_length=5, max_length=2000)


class StatusInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    status: Literal["identity_verification", "in_progress", "awaiting_subject", "rejected"]
    note: str = Field(min_length=5, max_length=4000)


class CloseInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    outcome_summary: str = Field(min_length=10, max_length=4000)
    exceptions: list[dict[str, str]] = Field(default_factory=list, max_length=20)


class ExtendInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    reason: str = Field(min_length=10, max_length=1000)


# ---------------------------------------------------------------------------------------------------------- helpers
def _row(r) -> dict[str, Any]:
    out: dict[str, Any] = {}
    for k, v in dict(r).items():
        if isinstance(v, UUID):
            v = str(v)
        elif k in ("related_resources", "exceptions", "details", "metadata") and isinstance(v, str):
            v = _loads(v, [] if k in ("related_resources", "exceptions") else {})
        out[k] = v
    return out


def _db_error(exc: Exception) -> HTTPException:
    msg = str(getattr(exc, "message", "") or exc).split("\n")[0]
    return HTTPException(403 if isinstance(exc, asyncpg.InsufficientPrivilegeError) else 409, msg or "The request conflicts with the current state")


async def _event(db, actor: Actor, request_id: str, action: str, note: str = "", metadata: dict | None = None) -> None:
    await db.execute("""insert into public.dsr_events(request_id,actor_user_id,action,note,metadata) values($1::uuid,$2::uuid,$3,$4,$5::jsonb)""",
                     request_id, actor.user_id, action, note[:4000], json.dumps(metadata or {}, default=str))


async def _notify(db, actor: Actor, recipient: str | None, event: str, title: str, body: str, resource_id: str) -> None:
    if recipient and recipient != actor.user_id:
        await db.execute("""insert into public.notifications(recipient_user_id,event_type,title,body,resource_type,resource_id,actor_user_id)
          values($1::uuid,$2,$3,$4,'data_subject_request',$5::uuid,$6::uuid)""", recipient, event, title, body[:1000], resource_id, actor.user_id)


async def _due(db, jurisdiction: str) -> datetime:
    days = await db.fetchval("select response_days from public.privacy_jurisdictions where code=$1", jurisdiction)
    if not days:
        raise HTTPException(422, "Unknown privacy jurisdiction")
    return datetime.now(timezone.utc) + timedelta(days=int(days))


def _code() -> str:
    return f"DSR-{datetime.now(timezone.utc):%Y%m%d}-{secrets.token_hex(3).upper()}"


async def _request(db, request_id, lock: bool = False) -> dict:
    r = await db.fetchrow(f"select * from public.data_subject_requests where id=$1::uuid {'for update' if lock else ''}", request_id)
    if not r:
        raise HTTPException(404, "Privacy request not found")
    return _row(r)


async def _manage(db, actor: Actor) -> None:
    await require_permission(db, actor, "compliance.dsr.manage")


async def _update(db, sql: str, *args) -> None:
    try:
        async with db.transaction():
            await db.execute(sql, *args)
    except DB_ERRORS as exc:
        raise _db_error(exc) from exc


# --------------------------------------------------------------------------------------------- overview & retention
@router.get("/compliance/overview")
async def overview(actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "compliance.read")
    return _loads(await db.fetchval("select public.compliance_overview()"), {}) or {}


@router.get("/compliance/retention-policies")
async def retention_policies(actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "compliance.read")
    rows = await db.fetch("select * from public.retention_policies order by category")
    runs = await db.fetch("select id,category,policy_version,evaluated,scheduled,skipped_hold,skipped_protected,created_at from public.retention_runs order by created_at desc limit 50")
    return {"items": [_row(r) for r in rows], "runs": [_row(r) for r in runs],
            "notice": "Retention periods are configuration awaiting owner/legal review; they are not legal advice."}


@router.put("/compliance/retention-policies/{category}")
async def set_retention(category: CATEGORIES, payload: RetentionInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "compliance.retention.manage")
    require_recent_mfa(actor)
    try:
        async with db.transaction():
            out = await db.fetchval("select public.compliance_set_retention($1,$2,$3,$4,$5,$6)", category, payload.retention_days, payload.action,
                                    payload.legal_basis.strip(), payload.automated, payload.reason.strip())
    except DB_ERRORS as exc:
        raise _db_error(exc) from exc
    return _loads(out, {})


@router.post("/compliance/retention-policies/{category}/approve")
async def approve_retention(category: CATEGORIES, payload: ApproveInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "compliance.retention.approve")
    require_recent_mfa(actor)
    try:
        async with db.transaction():
            out = await db.fetchval("select public.compliance_approve_retention($1,$2)", category, payload.reason.strip())
    except DB_ERRORS as exc:
        raise _db_error(exc) from exc
    return _loads(out, {})


@router.post("/compliance/retention-runs", status_code=201)
async def run_retention(category: CATEGORIES = Query(...), _rate=Depends(rate_limit("compliance.retention_run", 30, 3600)),
                        actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "compliance.retention.manage")
    try:
        async with db.transaction():
            out = await db.fetchval("select public.compliance_run_retention($1)", category)
    except DB_ERRORS as exc:
        raise _db_error(exc) from exc
    return _loads(out, {})


# ------------------------------------------------------------------------------------------------------- legal holds
@router.get("/compliance/legal-holds")
async def legal_holds(status: Literal["active", "released"] | None = None, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "compliance.read")
    rows = await db.fetch("""select id,subject_type,subject_id,reason,case_reference,status,placed_by,placed_at,released_at,release_reason
      from public.legal_holds where ($1::text is null or status=$1) order by placed_at desc limit 200""", status)
    return {"items": [_row(r) for r in rows]}


@router.post("/compliance/legal-holds", status_code=201)
async def place_hold(payload: HoldInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "compliance.legal_hold.manage")
    require_recent_mfa(actor)
    try:
        async with db.transaction():
            hid = await db.fetchval("""insert into public.legal_holds(subject_type,subject_id,reason,case_reference,placed_by) values($1,$2::uuid,$3,$4,$5::uuid)
              returning id::text""", payload.subject_type, payload.subject_id, payload.reason.strip(), payload.case_reference, actor.user_id)
            await db.execute("select public.write_compliance_audit_event('compliance.legal_hold.placed','legal_hold',$1::uuid,$2::jsonb)", hid,
                             json.dumps({"subject_type": payload.subject_type, "subject_id": str(payload.subject_id)}))
    except DB_ERRORS as exc:
        raise _db_error(exc) from exc
    return {"id": hid, "status": "active"}


@router.post("/compliance/legal-holds/{hold_id}/release")
async def release_hold(hold_id: UUID, payload: ReleaseInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "compliance.legal_hold.manage")
    require_recent_mfa(actor)
    h = await db.fetchrow("select status from public.legal_holds where id=$1::uuid", hold_id)
    if not h:
        raise HTTPException(404, "Legal hold not found")
    if h["status"] != "active":
        raise HTTPException(409, "This legal hold was already released")
    await _update(db, """update public.legal_holds set status='released',released_by=$2::uuid,released_at=now(),release_reason=$3 where id=$1::uuid""",
                  hold_id, actor.user_id, payload.reason.strip())
    await db.execute("select public.write_compliance_audit_event('compliance.legal_hold.released','legal_hold',$1::uuid,'{}'::jsonb)", str(hold_id))
    return {"id": str(hold_id), "status": "released"}


# ---------------------------------------------------------------------------------------------- evidence rescans
@router.get("/compliance/evidence/awaiting-scan")
async def evidence_awaiting_scan(actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "rights.review")
    rows = await db.fetch("""select id,evidence_type,document_version,original_filename,size_bytes,scan_result,created_at from public.rights_evidence_documents
      where scan_result in ('pending','unavailable') and purged_at is null order by created_at limit 200""")
    return {"items": [_row(r) for r in rows]}


@router.post("/compliance/evidence/{document_id}/rescan")
async def rescan_evidence(document_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    from domains.freelancer.api.rights_documents import _storage_read
    from domains.media.storage import ScanUnavailable, clamd_scan, scanner_configured
    await require_permission(db, actor, "rights.review")
    d = await db.fetchrow("select storage_path,checksum_sha256,scan_result,purged_at from public.rights_evidence_documents where id=$1::uuid", document_id)
    if not d:
        raise HTTPException(404, "Evidence document not found")
    if d["purged_at"]:
        raise HTTPException(410, "Evidence object has been purged under retention policy")
    if not scanner_configured():
        raise HTTPException(503, "The malware scanner is not configured; evidence stays unusable until it can be scanned")
    data = await _storage_read(d["storage_path"])
    if hashlib.sha256(data).hexdigest() != d["checksum_sha256"]:
        raise HTTPException(409, "Stored evidence no longer matches its recorded fingerprint")
    try:
        result = await clamd_scan([data])
    except ScanUnavailable as exc:
        raise HTTPException(503, "The malware scan did not complete; try again later") from exc
    outcome = "clean" if result.clean else "infected"
    await _update(db, """update public.rights_evidence_documents set scan_result=$2,scanned_at=now(),
      document_status=case when $2='infected' then 'rejected' else document_status end,
      reviewer_reason=case when $2='infected' then 'Malware detected during rescan' else reviewer_reason end,updated_at=now() where id=$1::uuid""",
                  document_id, outcome)
    return {"id": str(document_id), "scan_result": outcome}


# ----------------------------------------------------------------------------------------- privacy (self-service)
@router.get("/privacy/jurisdictions")
async def jurisdictions(actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    rows = await db.fetch("select code,name,response_days,extension_days,review_status from public.privacy_jurisdictions order by code")
    return {"items": [_row(r) for r in rows], "notice": PRIVACY_NOTICE}


@router.get("/privacy/requests")
async def my_requests(actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    rows = await db.fetch("""select q.id,q.code,q.request_type,q.jurisdiction,q.status,q.description,q.due_at,q.extended_due_at,q.outcome_summary,q.exceptions,
      q.created_at,q.closed_at,(select x.id from public.dsr_exports x where x.request_id=q.id and x.purged_at is null and x.expires_at>now()
        order by x.created_at desc limit 1) export_id
      from public.data_subject_requests q where q.subject_user_id=$1::uuid and q.received_via='self_service' order by q.created_at desc""", actor.user_id)
    return {"items": [_row(r) for r in rows], "notice": PRIVACY_NOTICE}


@router.post("/privacy/requests", status_code=201)
async def submit_request(payload: PrivacyRequestInput, _rate=Depends(rate_limit("privacy.request_submit", 5, 86400)),
                         actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    open_same = await db.fetchval("""select count(*) from public.data_subject_requests where subject_user_id=$1::uuid and request_type=$2
      and closed_at is null""", actor.user_id, payload.request_type)
    if open_same:
        raise HTTPException(409, "You already have an open request of this type")
    due = await _due(db, payload.jurisdiction)
    code = _code()
    try:
        async with db.transaction():
            rid = await db.fetchval("""insert into public.data_subject_requests(code,subject_user_id,request_type,jurisdiction,received_via,description,due_at,
              identity_verified_at,identity_method,created_by) values($1,$2::uuid,$3,$4,'self_service',$5,$6,now(),'authenticated_session',$2::uuid)
              returning id::text""", code, actor.user_id, payload.request_type, payload.jurisdiction, payload.description.strip(), due)
            await _event(db, actor, rid, "dsr.submitted", "Submitted from an authenticated session", {"type": payload.request_type})
    except DB_ERRORS as exc:
        raise _db_error(exc) from exc
    return {"id": rid, "code": code, "status": "received", "due_at": due.isoformat(), "notice": PRIVACY_NOTICE}


@router.post("/privacy/requests/{request_id}/withdraw")
async def withdraw_request(request_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    r = await _request(db, request_id)
    if r["subject_user_id"] != actor.user_id or r["received_via"] != "self_service":
        raise HTTPException(404, "Privacy request not found")
    if r["status"] not in ("received", "identity_verification", "awaiting_subject"):
        raise HTTPException(409, "This request can no longer be withdrawn")
    await _update(db, "update public.data_subject_requests set status='withdrawn',closed_at=now() where id=$1::uuid", request_id)
    await _event(db, actor, str(request_id), "dsr.withdrawn")
    return {"id": str(request_id), "status": "withdrawn"}


@router.get("/privacy/requests/{request_id}/export")
async def download_export(request_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    x = await db.fetchrow("""select x.id,x.content,x.sha256,x.download_count,q.code from public.dsr_exports x join public.data_subject_requests q on q.id=x.request_id
      where x.request_id=$1::uuid and x.subject_user_id=$2::uuid and x.purged_at is null and x.expires_at>now() order by x.created_at desc limit 1""",
                          request_id, actor.user_id)
    if not x:
        raise HTTPException(404, "No export is available for this request")
    if x["download_count"] >= 20:
        raise HTTPException(429, "Download limit reached for this export")
    await db.execute("update public.dsr_exports set download_count=download_count+1 where id=$1::uuid", x["id"])
    body = x["content"] if isinstance(x["content"], str) else json.dumps(x["content"])
    return Response(content=body, media_type="application/json", headers={"Content-Disposition": f'attachment; filename="{x["code"]}-personal-data.json"',
                                                                          "X-Content-SHA256": x["sha256"], "Cache-Control": "private, no-store"})


# ------------------------------------------------------------------------------------------- compliance processing
@router.get("/compliance/dsr")
async def dsr_queue(status: str | None = Query(default=None, max_length=30), actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "compliance.read")
    rows = await db.fetch("""select q.id,q.code,q.request_type,q.jurisdiction,q.received_via,q.status,q.due_at,q.extended_due_at,q.assigned_to,q.created_at,
      (q.closed_at is null and coalesce(q.extended_due_at,q.due_at)<now()) overdue,p.display_name subject_name,q.external_subject_reference
      from public.data_subject_requests q left join public.profiles p on p.id=q.subject_user_id
      where ($1::text is null or q.status=$1) order by (q.closed_at is null) desc,coalesce(q.extended_due_at,q.due_at) limit 200""", status)
    return {"items": [_row(r) for r in rows]}


@router.get("/compliance/dsr/{request_id}")
async def dsr_detail(request_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "compliance.read")
    r = await _request(db, request_id)
    events = [_row(e) for e in await db.fetch("select action,note,metadata,actor_user_id,created_at from public.dsr_events where request_id=$1::uuid order by created_at", request_id)]
    exports = [_row(e) for e in await db.fetch("select id,sha256,expires_at,download_count,purged_at,created_at from public.dsr_exports where request_id=$1::uuid order by created_at desc", request_id)]
    assessment = None
    if r["subject_user_id"] and await db.fetchval("select public.has_permission('compliance.dsr.manage',null)"):
        assessment = _loads(await db.fetchval("select public.dsr_erasure_assessment($1::uuid)", request_id), None)
        r["subject_name"] = await db.fetchval("select display_name from public.profiles where id=$1::uuid", r["subject_user_id"])
    return {**r, "events": events, "exports": exports, "erasure_assessment": assessment}


@router.post("/compliance/dsr", status_code=201)
async def record_request(payload: OperatorRequestInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _manage(db, actor)
    due = await _due(db, payload.jurisdiction)
    code = _code()
    try:
        async with db.transaction():
            rid = await db.fetchval("""insert into public.data_subject_requests(code,subject_user_id,external_subject_reference,request_type,jurisdiction,received_via,
              description,related_resources,due_at,created_by) values($1,$2::uuid,$3,$4,$5,'operator',$6,$7::jsonb,$8,$9::uuid) returning id::text""",
              code, payload.subject_user_id, payload.external_subject_reference, payload.request_type, payload.jurisdiction, payload.description.strip(),
              json.dumps(payload.related_resources), due, actor.user_id)
            await _event(db, actor, rid, "dsr.recorded", "Recorded by compliance", {"type": payload.request_type})
    except DB_ERRORS as exc:
        if isinstance(exc, asyncpg.ForeignKeyViolationError):
            raise HTTPException(422, "Unknown account") from exc
        raise _db_error(exc) from exc
    return {"id": rid, "code": code, "status": "received", "due_at": due.isoformat()}


@router.post("/compliance/dsr/{request_id}/assign")
async def assign(request_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _manage(db, actor)
    r = await _request(db, request_id)
    if r["closed_at"]:
        raise HTTPException(409, "Closed requests are final")
    await _update(db, "update public.data_subject_requests set assigned_to=$2::uuid where id=$1::uuid", request_id, actor.user_id)
    await _event(db, actor, str(request_id), "dsr.assigned")
    return {"id": str(request_id), "assigned_to": actor.user_id}


@router.post("/compliance/dsr/{request_id}/verify-identity")
async def verify_identity(request_id: UUID, payload: VerifyInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _manage(db, actor)
    r = await _request(db, request_id)
    if r["identity_verified_at"]:
        return {"id": str(request_id), "identity_verified": True, "replayed": True}
    if r["closed_at"]:
        raise HTTPException(409, "Closed requests are final")
    await _update(db, """update public.data_subject_requests set identity_verified_at=now(),identity_verified_by=$2::uuid,identity_method=$3 where id=$1::uuid""",
                  request_id, actor.user_id, payload.method)
    await _event(db, actor, str(request_id), "dsr.identity_verified", payload.note, {"method": payload.method})
    return {"id": str(request_id), "identity_verified": True}


@router.post("/compliance/dsr/{request_id}/status")
async def set_status(request_id: UUID, payload: StatusInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _manage(db, actor)
    r = await _request(db, request_id)
    if payload.status == "rejected":
        await _update(db, "update public.data_subject_requests set status='rejected',outcome_summary=$2,closed_at=now() where id=$1::uuid", request_id, payload.note.strip())
    else:
        await _update(db, "update public.data_subject_requests set status=$2 where id=$1::uuid", request_id, payload.status)
    await _event(db, actor, str(request_id), f"dsr.status.{payload.status}", payload.note)
    await _notify(db, actor, r["subject_user_id"] if r["received_via"] == "self_service" else None, "privacy.request.updated",
                  "Privacy request updated", f"{r['code']} is now {payload.status}.", str(request_id))
    return {"id": str(request_id), "status": payload.status}


@router.post("/compliance/dsr/{request_id}/extend")
async def extend(request_id: UUID, payload: ExtendInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _manage(db, actor)
    r = await _request(db, request_id)
    days = await db.fetchval("select extension_days from public.privacy_jurisdictions where code=$1", r["jurisdiction"])
    if not days:
        raise HTTPException(409, "This jurisdiction allows no extension of the response window")
    if r["extended_due_at"] or r["closed_at"]:
        raise HTTPException(409, "The response window can be extended once, before closing")
    await _update(db, "update public.data_subject_requests set extended_due_at=due_at+make_interval(days=>$2),extension_reason=$3 where id=$1::uuid",
                  request_id, int(days), payload.reason.strip())
    await _event(db, actor, str(request_id), "dsr.extended", payload.reason, {"days": int(days)})
    return {"id": str(request_id), "extended_by_days": int(days)}


@router.post("/compliance/dsr/{request_id}/export", status_code=201)
async def generate_export(request_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _manage(db, actor)
    r = await _request(db, request_id)
    if r["request_type"] not in ("access", "portability"):
        raise HTTPException(409, "Exports are generated for access and portability requests")
    if r["status"] != "in_progress":
        raise HTTPException(409, "Process the request before generating the export")
    try:
        async with db.transaction():
            content = await db.fetchval("select public.dsr_build_export($1::uuid)", request_id)
            text = content if isinstance(content, str) else json.dumps(content)
            digest = hashlib.sha256(text.encode()).hexdigest()
            xid = await db.fetchval("""insert into public.dsr_exports(request_id,subject_user_id,content,sha256,expires_at,created_by)
              values($1::uuid,$2::uuid,$3::jsonb,$4,now()+make_interval(days=>$5),$6::uuid) returning id::text""", request_id, r["subject_user_id"], text, digest,
              EXPORT_DAYS, actor.user_id)
            await _event(db, actor, str(request_id), "dsr.export_generated", "", {"export_id": xid, "sha256": digest})
            await db.execute("select public.write_compliance_audit_event('compliance.dsr.export_generated','data_subject_request',$1::uuid,$2::jsonb)",
                             str(request_id), json.dumps({"sha256": digest}))
    except DB_ERRORS as exc:
        raise _db_error(exc) from exc
    return {"id": xid, "sha256": digest, "expires_in_days": EXPORT_DAYS}


@router.post("/compliance/dsr/{request_id}/erasure")
async def apply_erasure(request_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _manage(db, actor)
    require_recent_mfa(actor)
    try:
        async with db.transaction():
            out = await db.fetchval("select public.dsr_apply_erasure($1::uuid)", request_id)
    except DB_ERRORS as exc:
        raise _db_error(exc) from exc
    return _loads(out, {})


@router.post("/compliance/dsr/{request_id}/close")
async def close_request(request_id: UUID, payload: CloseInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _manage(db, actor)
    r = await _request(db, request_id)
    if r["request_type"] == "deletion" and r["subject_user_id"] and not r["erasure_applied_at"]:
        raise HTTPException(409, "Apply the erasure before closing a deletion request, or reject it with reasons")
    if r["request_type"] in ("access", "portability") and r["subject_user_id"] and not await db.fetchval(
            "select exists(select 1 from public.dsr_exports where request_id=$1::uuid)", request_id):
        raise HTTPException(409, "Generate the personal data export before closing an access request")
    exceptions = payload.exceptions or (r["exceptions"] or [])
    status = "partially_fulfilled" if exceptions else "fulfilled"
    await _update(db, """update public.data_subject_requests set status=$2,outcome_summary=$3,exceptions=$4::jsonb,closed_at=now() where id=$1::uuid""",
                  request_id, status, payload.outcome_summary.strip(), json.dumps(exceptions))
    await _event(db, actor, str(request_id), f"dsr.{status}", payload.outcome_summary)
    await _notify(db, actor, r["subject_user_id"] if r["received_via"] == "self_service" else None, "privacy.request.closed",
                  "Privacy request completed", f"{r['code']}: {payload.outcome_summary.strip()[:400]}", str(request_id))
    return {"id": str(request_id), "status": status}
