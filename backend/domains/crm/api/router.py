"""Phase 14 — Enterprise Partnership & CRM (Master PRD §11.1-11.2, Phase 14).

Enterprises submit data requests from their workspace (or EgvoX converts a qualified public inquiry). Platform sales
qualify the lead, record structured internal discovery notes, publish immutable requirement versions that the enterprise
confirms, and send versioned proposals/quotations priced in integer minor units. An accepted proposal becomes a contract
draft with SLA, commercial and procurement/PO terms; once frozen for signature it is signed by an EgvoX signatory with
contract approval authority and by an owner of the verified enterprise organization, converting the request into an
approved contract. Official Projects, workforce allocation, invoicing and funding follow in Phases 15-16; enterprises
never recruit marketplace freelancers directly.
"""
from __future__ import annotations

import json
from datetime import date
from typing import Any, Literal
from uuid import UUID

import asyncpg
from fastapi import APIRouter, Depends, Header, HTTPException, Query
from pydantic import BaseModel, ConfigDict, Field, model_validator

from domains.contracts.api.router import _remember, _replay, _require_key
from domains.crm.rules import CLOSED, MANUAL_TRANSITIONS, QuoteError, contract_terms, new_code, price_lines, sha256_of, signing_digest
from domains.discovery.api.router import _loads
from shared.security import Actor, db_connection, rate_limit, require_actor, require_permission

router = APIRouter(tags=["enterprise crm"])
JSON_KEYS = ("target_locations", "capture_requirements", "annotation_requirements", "metadata_requirements", "documents", "specification",
             "deliverables", "line_items", "payment_schedule", "sla_terms", "commercial_terms", "terms", "metadata")


# --------------------------------------------------------------------------------------------------- contracts
class DocumentRef(BaseModel):
    model_config = ConfigDict(extra="forbid")
    name: str = Field(min_length=1, max_length=200)
    sha256: str = Field(pattern=r"^[0-9a-f]{64}$")


class RequestInput(BaseModel):
    """PRD §11.1 enterprise request form. Budget is a private range for the platform, never public."""
    model_config = ConfigDict(extra="forbid")
    company_legal_name: str = Field(min_length=2, max_length=200)
    country_code: str = Field(pattern=r"^[A-Z]{2}$")
    website: str | None = Field(default=None, max_length=500)
    business_email: str = Field(min_length=3, max_length=254, pattern=r"^[^@\s]+@[^@\s]+\.[^@\s]+$")
    contact_person: str = Field(min_length=2, max_length=160)
    contact_role: str = Field(default="", max_length=120)
    use_case: str = Field(min_length=20, max_length=5000)
    activity_categories: list[str] = Field(default_factory=list, max_length=20)
    estimated_quantity: float | None = Field(default=None, gt=0, le=10**9)
    quantity_unit: Literal["video_hours", "clips", "sessions", "tasks", "frames"] = "video_hours"
    target_locations: list[str] = Field(default_factory=list, max_length=50)
    capture_requirements: dict[str, Any] = Field(default_factory=dict)
    annotation_requirements: dict[str, Any] = Field(default_factory=dict)
    metadata_requirements: dict[str, Any] = Field(default_factory=dict)
    delivery_format: str = Field(default="", max_length=300)
    security_requirements: str = Field(default="", max_length=3000)
    deadline: date | None = None
    budget_currency: Literal["USD", "IDR"] | None = None
    budget_min_minor: int | None = Field(default=None, ge=0, le=10**15)
    budget_max_minor: int | None = Field(default=None, ge=0, le=10**15)
    procurement_requirements: str = Field(default="", max_length=3000)
    legal_compliance_needs: str = Field(default="", max_length=3000)
    documents: list[DocumentRef] = Field(default_factory=list, max_length=20)

    @model_validator(mode="after")
    def budget(self):
        if (self.budget_min_minor is not None or self.budget_max_minor is not None) and not self.budget_currency:
            raise ValueError("A budget range needs a currency")
        if self.budget_min_minor is not None and self.budget_max_minor is not None and self.budget_min_minor > self.budget_max_minor:
            raise ValueError("Budget minimum cannot exceed the maximum")
        return self


class ConvertInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    country_code: str = Field(pattern=r"^[A-Z]{2}$")
    organization_id: UUID | None = None
    use_case: str | None = Field(default=None, min_length=20, max_length=5000)


class LinkInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    organization_id: UUID


class StatusInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    status: Literal["qualification", "discovery", "requirements_defined", "disqualified"]
    reason: str = Field(default="", max_length=1000)
    assign_to_me: bool = False


class NoteInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    topic: Literal["use_case", "data_scope", "capture", "annotation", "quality", "security", "legal", "procurement", "timeline", "budget", "risk", "other"]
    body: str = Field(min_length=5, max_length=5000)
    source: Literal["meeting", "call", "email", "document", "internal"] = "meeting"
    occurred_on: date | None = None


class RequirementInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    specification: dict[str, Any]
    change_note: str = Field(default="", max_length=2000)

    @model_validator(mode="after")
    def not_empty(self):
        if not self.specification or len(json.dumps(self.specification)) > 200_000:
            raise ValueError("Specification must be a non-empty object up to 200 KB")
        return self


class LineInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    description: str = Field(min_length=3, max_length=300)
    unit: str = Field(default="unit", min_length=1, max_length=40)
    quantity: float = Field(gt=0, le=10**9)
    unit_price_minor: int = Field(ge=0, le=10**13)


class ScheduleInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    title: str = Field(min_length=2, max_length=200)
    due: str = Field(default="", max_length=120)
    amount_minor: int = Field(gt=0, le=10**15)


class ProposalInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    requirement_version_id: UUID
    title: str = Field(min_length=3, max_length=200)
    scope: str = Field(min_length=20, max_length=10000)
    deliverables: list[str] = Field(min_length=1, max_length=50)
    currency: Literal["USD", "IDR"]
    line_items: list[LineInput] = Field(min_length=1, max_length=100)
    tax_minor: int = Field(default=0, ge=0, le=10**15)
    payment_schedule: list[ScheduleInput] = Field(min_length=1, max_length=24)
    sla_terms: dict[str, Any] = Field(default_factory=dict)
    commercial_terms: dict[str, Any] = Field(default_factory=dict)
    valid_until: date


class DecisionInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    decision: Literal["accepted", "declined"]
    reason: str = Field(default="", max_length=2000)

    @model_validator(mode="after")
    def reason_needed(self):
        if self.decision == "declined" and len(self.reason.strip()) < 5:
            raise ValueError("Declining needs a reason")
        return self


class ContractInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    effective_date: date | None = None
    end_date: date | None = None
    po_required: bool = False
    payment_terms_days: int = Field(default=30, ge=0, le=180)
    clauses: list[str] = Field(default_factory=list, max_length=60)
    governing_law: str = Field(default="", max_length=200)


class ContractPatch(BaseModel):
    model_config = ConfigDict(extra="forbid")
    effective_date: date | None = None
    end_date: date | None = None
    po_required: bool | None = None
    payment_terms_days: int | None = Field(default=None, ge=0, le=180)
    billing_entity: str | None = Field(default=None, max_length=300)
    billing_address: str | None = Field(default=None, max_length=1000)
    tax_id: str | None = Field(default=None, max_length=80)
    procurement_contact_name: str | None = Field(default=None, max_length=160)
    procurement_contact_email: str | None = Field(default=None, max_length=254)
    supplier_registration_ref: str | None = Field(default=None, max_length=200)


class SignInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    signer_name: str = Field(min_length=2, max_length=160)
    signer_title: str = Field(min_length=2, max_length=160)
    terms_sha256: str = Field(pattern=r"^[0-9a-f]{64}$")


class PurchaseOrderInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    po_number: str = Field(min_length=1, max_length=120)
    po_amount_minor: int | None = Field(default=None, gt=0, le=10**15)


class ReasonInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    reason: str = Field(default="", max_length=1000)


# ----------------------------------------------------------------------------------------------------- helpers
def _row(r) -> dict[str, Any]:
    out: dict[str, Any] = {}
    for k, v in dict(r).items():
        if isinstance(v, UUID):
            v = str(v)
        elif k in JSON_KEYS and isinstance(v, str):
            v = _loads(v, [] if k in ("target_locations", "documents", "deliverables", "line_items", "payment_schedule") else {})
        elif k in ("currency", "budget_currency") and isinstance(v, str):
            v = v.strip()
        out[k] = v
    return out


async def _has(db, permission: str, org_id: str | None = None) -> bool:
    return bool(await db.fetchval("select public.has_permission($1,$2::uuid)", permission, org_id))


async def _event(db, actor: Actor, request_id: str, action: str, from_status: str | None = None, to_status: str | None = None, metadata: dict | None = None):
    await db.execute("""insert into public.crm_events(request_id,actor_user_id,action,from_status,to_status,metadata) values($1::uuid,$2::uuid,$3,$4,$5,$6::jsonb)""",
                     request_id, actor.user_id, action, from_status, to_status, json.dumps(metadata or {}, default=str))


async def _notify(db, actor: Actor, recipients, event: str, title: str, body: str, resource_type: str, resource_id: str) -> None:
    for uid in {str(u) for u in recipients if u} - {actor.user_id}:
        await db.execute("""insert into public.notifications(recipient_user_id,event_type,title,body,resource_type,resource_id,actor_user_id)
          values($1::uuid,$2,$3,$4,$5,$6::uuid,$7::uuid)""", uid, event, title, body[:1000], resource_type, resource_id, actor.user_id)


async def _recipients(db, request_id: str) -> dict[str, list[str]]:
    data = _loads(await db.fetchval("select public.crm_notification_recipients($1::uuid)", request_id), {}) or {}
    return {"enterprise_owners": [str(x) for x in data.get("enterprise_owners", [])], "sales": [str(x) for x in data.get("sales", [])]}


async def _enterprise_owners(db, request_id: str) -> list[str]:
    return (await _recipients(db, request_id))["enterprise_owners"]


async def _platform_staff(db, request_id: str) -> list[str]:
    return (await _recipients(db, request_id))["sales"]


async def _request(db, request_id, lock: bool = False) -> dict:
    r = await db.fetchrow(f"select * from public.enterprise_requests where id=$1::uuid {'for update' if lock else ''}", request_id)
    if not r:
        raise HTTPException(404, "Enterprise request not found")
    return _row(r)


async def _crm(db, actor: Actor) -> None:
    await require_permission(db, actor, "crm.manage")


async def _set_status(db, actor: Actor, req: dict, status: str, reason: str | None = None) -> None:
    if req["status"] == status:
        return
    try:
        async with db.transaction():
            await db.execute("update public.enterprise_requests set status=$2,status_reason=$3 where id=$1::uuid", req["id"], status, reason or None)
    except (asyncpg.CheckViolationError, asyncpg.RaiseError) as exc:
        raise HTTPException(409, str(exc).split("\n")[0]) from exc
    await _event(db, actor, req["id"], "crm.status.changed", req["status"], status, {"reason": reason} if reason else None)
    req["status"] = status


def _db_error(exc: Exception) -> HTTPException:
    msg = str(getattr(exc, "message", "") or exc).split("\n")[0]
    return HTTPException(403 if isinstance(exc, asyncpg.InsufficientPrivilegeError) else 409, msg or "The request conflicts with the current state")


async def _insert_request(db, actor: Actor, payload: RequestInput, organization_id: str | None, source: str, inquiry_id: str | None = None) -> str:
    return await db.fetchval("""insert into public.enterprise_requests(code,organization_id,inquiry_id,source,company_legal_name,country_code,website,business_email,
      contact_person,contact_role,use_case,activity_categories,estimated_quantity,quantity_unit,target_locations,capture_requirements,annotation_requirements,
      metadata_requirements,delivery_format,security_requirements,deadline,budget_currency,budget_min_minor,budget_max_minor,procurement_requirements,
      legal_compliance_needs,documents,created_by) values($1,$2::uuid,$3::uuid,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15::jsonb,$16::jsonb,$17::jsonb,$18::jsonb,
      $19,$20,$21,$22,$23,$24,$25,$26,$27::jsonb,$28::uuid) returning id::text""",
      new_code("ER"), organization_id, inquiry_id, source, payload.company_legal_name.strip(), payload.country_code, payload.website, payload.business_email,
      payload.contact_person.strip(), payload.contact_role.strip(), payload.use_case.strip(), payload.activity_categories, payload.estimated_quantity,
      payload.quantity_unit, json.dumps(payload.target_locations), json.dumps(payload.capture_requirements), json.dumps(payload.annotation_requirements),
      json.dumps(payload.metadata_requirements), payload.delivery_format.strip(), payload.security_requirements.strip(), payload.deadline,
      payload.budget_currency, payload.budget_min_minor, payload.budget_max_minor, payload.procurement_requirements.strip(),
      payload.legal_compliance_needs.strip(), json.dumps([d.model_dump() for d in payload.documents]), actor.user_id)


# ------------------------------------------------------------------------------------------------- enterprise
@router.post("/enterprise/organizations/{organization_id}/requests", status_code=201)
async def submit_request(organization_id: UUID, payload: RequestInput, _rate=Depends(rate_limit("crm.request", 30, 3600)),
                         actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "enterprise.request.submit", str(organization_id))
    kind = await db.fetchval("select kind from public.organizations where id=$1::uuid", organization_id)
    if kind != "enterprise":
        raise HTTPException(409, "Enterprise requests are submitted by enterprise organizations")
    try:
        async with db.transaction():
            rid = await _insert_request(db, actor, payload, str(organization_id), "enterprise_workspace")
    except (asyncpg.CheckViolationError, asyncpg.RaiseError) as exc:
        raise _db_error(exc) from exc
    await _event(db, actor, rid, "crm.request.submitted", None, "lead_submitted")
    await _notify(db, actor, await _platform_staff(db, rid), "crm.request.submitted", "New enterprise request",
                  f"{payload.company_legal_name.strip()} submitted an enterprise data request.", "enterprise_request", rid)
    return {"id": rid, "status": "lead_submitted"}


@router.get("/enterprise/organizations/{organization_id}/requests")
async def org_requests(organization_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "enterprise.request.read", str(organization_id))
    rows = await db.fetch("""select r.id,r.code,r.status,r.company_legal_name,r.use_case,r.estimated_quantity,r.quantity_unit,r.deadline,r.created_at,r.updated_at,
      (select status from public.enterprise_proposals p where p.request_id=r.id and p.status<>'draft' order by version desc limit 1) proposal_status,
      (select status from public.enterprise_contracts c where c.request_id=r.id and c.status<>'canceled' limit 1) contract_status
      from public.enterprise_requests r where r.organization_id=$1::uuid order by r.created_at desc limit 200""", organization_id)
    return {"items": [_row(r) for r in rows]}


@router.get("/crm/requests/{request_id}")
async def get_request(request_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    if not await db.fetchval("select public.enterprise_request_visible($1::uuid)", request_id):
        raise HTTPException(404, "Enterprise request not found")
    req = await _request(db, request_id)
    crm = await _has(db, "crm.manage")
    approver = await _has(db, "crm.contract.approve")
    org = req["organization_id"]
    decide = bool(org) and await _has(db, "enterprise.proposal.decide", org)
    sign = bool(org) and await _has(db, "enterprise.contract.sign", org)
    reqs = [_row(v) for v in await db.fetch("select * from public.enterprise_requirement_versions where request_id=$1::uuid order by version desc", request_id)]
    props = [_row(p) for p in await db.fetch("select * from public.enterprise_proposals where request_id=$1::uuid order by version desc", request_id)]
    contract = await db.fetchrow("select * from public.enterprise_contracts where request_id=$1::uuid order by created_at desc limit 1", request_id)
    notes = [_row(n) for n in await db.fetch("""select n.id,n.topic,n.body,n.source,n.occurred_on,n.created_at,p.display_name author from public.enterprise_discovery_notes n
      left join public.profiles p on p.id=n.created_by where n.request_id=$1::uuid order by n.created_at desc""", request_id)] if crm else []
    events = [_row(e) for e in await db.fetch("select action,from_status,to_status,created_at from public.crm_events where request_id=$1::uuid order by created_at",
                                              request_id)] if crm else []
    org_name = await db.fetchval("select legal_name from public.organizations where id=$1::uuid", org) if org and crm else None
    c = _row(contract) if contract else None
    return {**req, "organization_name": org_name, "requirements": reqs, "proposals": props, "contract": c, "notes": notes, "events": events,
            "viewer": {"crm": crm, "approver": approver, "decide": decide, "sign": sign},
            "budget_visible": crm or bool(org and await _has(db, "enterprise.request.read", org))}


@router.post("/crm/requests/{request_id}/withdraw")
async def withdraw_request(request_id: UUID, payload: ReasonInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    req = await _request(db, request_id, lock=True)
    if not (req["organization_id"] and await _has(db, "enterprise.request.submit", req["organization_id"])):
        raise HTTPException(404, "Enterprise request not found")
    if req["status"] in CLOSED:
        raise HTTPException(409, "This request is already closed")
    await _set_status(db, actor, req, "withdrawn", payload.reason.strip() or "Withdrawn by the enterprise")
    return {"id": str(request_id), "status": "withdrawn"}


@router.post("/enterprise/requirements/{version_id}/confirm")
async def confirm_requirements(version_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    v = await db.fetchrow("select id::text,request_id::text,version,confirmed_at from public.enterprise_requirement_versions where id=$1::uuid for update", version_id)
    if not v:
        raise HTTPException(404, "Requirement version not found")
    req = await _request(db, v["request_id"], lock=True)
    if not req["organization_id"]:
        raise HTTPException(409, "The request is not linked to an enterprise organization yet")
    await require_permission(db, actor, "enterprise.proposal.decide", req["organization_id"])
    if v["confirmed_at"]:
        raise HTTPException(409, "This requirement version is already confirmed")
    latest = await db.fetchval("select max(version) from public.enterprise_requirement_versions where request_id=$1::uuid", v["request_id"])
    if v["version"] != latest:
        raise HTTPException(409, "Only the latest requirement version can be confirmed")
    await db.execute("update public.enterprise_requirement_versions set confirmed_by=$2::uuid,confirmed_at=now() where id=$1::uuid", version_id, actor.user_id)
    await _event(db, actor, req["id"], "crm.requirements.confirmed", metadata={"version": v["version"]})
    if req["status"] in ("discovery", "negotiation"):
        await _set_status(db, actor, req, "requirements_defined")
    await _notify(db, actor, [req["owner_user_id"]] + await _platform_staff(db, req["id"]), "crm.requirements.confirmed", "Requirements confirmed",
                  f"{req['code']}: requirement version {v['version']} was confirmed.", "enterprise_request", req["id"])
    return {"id": str(version_id), "confirmed": True, "request_status": req["status"]}


@router.post("/enterprise/proposals/{proposal_id}/decision")
async def decide_proposal(proposal_id: UUID, payload: DecisionInput, idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
                          actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    key = _require_key(idempotency_key)
    body = payload.model_dump()
    replay = await _replay(db, actor, "crm.proposal.decision", str(proposal_id), key, body)
    if replay:
        return replay
    p = await db.fetchrow("select id::text,request_id::text,version,status,valid_until from public.enterprise_proposals where id=$1::uuid for update", proposal_id)
    if not p:
        raise HTTPException(404, "Proposal not found")
    req = await _request(db, p["request_id"], lock=True)
    if not req["organization_id"]:
        raise HTTPException(404, "Proposal not found")
    await require_permission(db, actor, "enterprise.proposal.decide", req["organization_id"])
    if p["status"] != "sent":
        raise HTTPException(409, "Only sent proposals can be decided")
    try:
        async with db.transaction():
            await db.execute("update public.enterprise_proposals set status=$2,decided_by=$3::uuid,decided_at=now(),decision_reason=$4 where id=$1::uuid",
                             proposal_id, payload.decision, actor.user_id, payload.reason.strip() or None)
    except (asyncpg.CheckViolationError, asyncpg.RaiseError) as exc:
        raise _db_error(exc) from exc
    await _event(db, actor, req["id"], f"crm.proposal.{payload.decision}", metadata={"version": p["version"]})
    await _set_status(db, actor, req, "contract_pending" if payload.decision == "accepted" else "negotiation", payload.reason.strip() or None)
    await _notify(db, actor, [req["owner_user_id"]] + await _platform_staff(db, req["id"]), f"crm.proposal.{payload.decision}",
                  "Proposal accepted" if payload.decision == "accepted" else "Proposal declined",
                  f"{req['code']}: proposal v{p['version']}" + (f" — {payload.reason.strip()[:300]}" if payload.reason.strip() else ""), "enterprise_request", req["id"])
    response = {"id": str(proposal_id), "status": payload.decision, "request_status": req["status"]}
    await _remember(db, actor, "crm.proposal.decision", str(proposal_id), key, body, response)
    return response


ENTERPRISE_CONTRACT_FIELDS = ("billing_entity", "billing_address", "tax_id", "procurement_contact_name", "procurement_contact_email", "supplier_registration_ref")


@router.patch("/crm/contracts/{contract_id}")
async def patch_contract(contract_id: UUID, payload: ContractPatch, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    """Draft contract editing: EgvoX sets dates, PO requirement and payment terms; the enterprise owner provides billing and
    procurement details. Terms freeze when the contract is sent for signature."""
    c = await db.fetchrow("select id::text,organization_id::text,status,request_id::text from public.enterprise_contracts where id=$1::uuid for update", contract_id)
    if not c:
        raise HTTPException(404, "Contract not found")
    crm = await _has(db, "crm.manage")
    enterprise = await _has(db, "enterprise.contract.sign", c["organization_id"])
    if not (crm or enterprise):
        raise HTTPException(404, "Contract not found")
    if crm:
        await _crm(db, actor)
    else:
        await require_permission(db, actor, "enterprise.contract.sign", c["organization_id"])
    if c["status"] != "draft":
        raise HTTPException(409, "Only draft contracts can be edited")
    data = {k: v for k, v in payload.model_dump(exclude_unset=True).items()}
    if not crm:
        if set(data) - set(ENTERPRISE_CONTRACT_FIELDS):
            raise HTTPException(403, "The enterprise can update billing and procurement details only")
    if not data:
        raise HTTPException(422, "Nothing to update")
    sets = ", ".join(f"{k}=${i + 2}" for i, k in enumerate(data))
    try:
        async with db.transaction():
            await db.execute(f"update public.enterprise_contracts set {sets} where id=$1::uuid", contract_id, *data.values())
    except (asyncpg.CheckViolationError, asyncpg.RaiseError) as exc:
        raise _db_error(exc) from exc
    await _event(db, actor, c["request_id"], "crm.contract.updated", metadata={"fields": sorted(data)})
    return {"id": str(contract_id), "updated": sorted(data)}


@router.post("/crm/contracts/{contract_id}/sign")
async def sign_contract(contract_id: UUID, payload: SignInput, idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
                        actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    key = _require_key(idempotency_key)
    body = payload.model_dump()
    replay = await _replay(db, actor, "crm.contract.sign", str(contract_id), key, body)
    if replay:
        return replay
    c = await db.fetchrow("select * from public.enterprise_contracts where id=$1::uuid for update", contract_id)
    if not c:
        raise HTTPException(404, "Contract not found")
    c = _row(c)
    if await _has(db, "crm.contract.approve") and not await _has(db, "enterprise.contract.sign", c["organization_id"]):
        await require_permission(db, actor, "crm.contract.approve")
        party = "platform"
    elif await _has(db, "enterprise.contract.sign", c["organization_id"]):
        await require_permission(db, actor, "enterprise.contract.sign", c["organization_id"])
        party = "enterprise"
    else:
        raise HTTPException(404, "Contract not found")
    if c["status"] != "pending_signature":
        raise HTTPException(409, "Only contracts pending signature can be signed")
    if payload.terms_sha256 != c["terms_sha256"]:
        raise HTTPException(409, "The contract terms changed; review the current version before signing")
    if c[f"{party}_signed_at"]:
        raise HTTPException(409, "This party has already signed")
    other = "enterprise" if party == "platform" else "platform"
    both = c[f"{other}_signed_at"] is not None
    try:
        async with db.transaction():
            await db.execute(f"""update public.enterprise_contracts set {party}_signed_by=$2::uuid,{party}_signer_name=$3,{party}_signer_title=$4,{party}_signed_at=now()
              {", status='signed'" if both else ""} where id=$1::uuid""", contract_id, actor.user_id, payload.signer_name.strip(), payload.signer_title.strip())
            if both:
                await db.execute("update public.enterprise_requests set status='contract_signed' where id=$1::uuid", c["request_id"])
    except (asyncpg.InsufficientPrivilegeError, asyncpg.CheckViolationError, asyncpg.RaiseError) as exc:
        raise _db_error(exc) from exc
    await _event(db, actor, c["request_id"], f"crm.contract.signed_{party}", metadata={"terms_sha256": c["terms_sha256"]})
    if both:
        await _event(db, actor, c["request_id"], "crm.status.changed", "contract_pending", "contract_signed")
    req = await _request(db, c["request_id"])
    recipients = await _enterprise_owners(db, c["request_id"]) + [req["owner_user_id"]] + await _platform_staff(db, c["request_id"])
    await _notify(db, actor, recipients, "crm.contract.signed" if both else f"crm.contract.signed_{party}",
                  "Contract signed by both parties" if both else "Contract signature recorded",
                  f"{c['contract_number']} ({req['code']})", "enterprise_request", c["request_id"])
    response = {"id": str(contract_id), "party": party, "status": "signed" if both else "pending_signature", "request_status": "contract_signed" if both else req["status"]}
    await _remember(db, actor, "crm.contract.sign", str(contract_id), key, body, response)
    return response


@router.post("/crm/contracts/{contract_id}/purchase-order")
async def record_po(contract_id: UUID, payload: PurchaseOrderInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    c = await db.fetchrow("select id::text,organization_id::text,status,request_id::text,po_number,total_minor from public.enterprise_contracts where id=$1::uuid for update",
                          contract_id)
    if not c:
        raise HTTPException(404, "Contract not found")
    if await _has(db, "crm.manage"):
        await _crm(db, actor)
    elif await _has(db, "enterprise.contract.sign", c["organization_id"]):
        await require_permission(db, actor, "enterprise.contract.sign", c["organization_id"])
    else:
        raise HTTPException(404, "Contract not found")
    if c["status"] not in ("pending_signature", "signed"):
        raise HTTPException(409, "Purchase orders are recorded for contracts sent for signature or signed")
    if c["po_number"]:
        raise HTTPException(409, "A purchase order is already recorded")
    try:
        async with db.transaction():
            await db.execute("update public.enterprise_contracts set po_number=$2,po_amount_minor=$3,po_received_at=now() where id=$1::uuid",
                             contract_id, payload.po_number.strip(), payload.po_amount_minor)
    except (asyncpg.CheckViolationError, asyncpg.RaiseError) as exc:
        raise _db_error(exc) from exc
    await _event(db, actor, c["request_id"], "crm.contract.po_recorded", metadata={"po_number": payload.po_number.strip()})
    return {"id": str(contract_id), "po_number": payload.po_number.strip()}


# ---------------------------------------------------------------------------------------------------- platform
@router.get("/crm/requests")
async def pipeline(status: str | None = Query(default=None, max_length=40), mine: bool = False, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _crm(db, actor)
    rows = await db.fetch("""select r.id,r.code,r.status,r.company_legal_name,r.country_code,r.source,r.estimated_quantity,r.quantity_unit,r.deadline,r.budget_currency,
      r.budget_min_minor,r.budget_max_minor,r.owner_user_id,p.display_name owner_name,r.organization_id,r.created_at,r.updated_at
      from public.enterprise_requests r left join public.profiles p on p.id=r.owner_user_id
      where ($1::text is null or r.status=$1) and (not $2 or r.owner_user_id=$3::uuid) order by r.updated_at desc limit 300""", status, mine, actor.user_id)
    counts = {r["status"]: r["n"] for r in await db.fetch("select status,count(*)::int n from public.enterprise_requests group by status")}
    inquiries = [_row(i) for i in await db.fetch("""select id,company_name,country,business_email,contact_person,domain_category,estimated_volume,status,created_at
      from public.enterprise_inquiries where converted_request_id is null and status in ('submitted','reviewing','contacted','qualified') order by created_at desc limit 100""")]
    return {"items": [_row(r) for r in rows], "counts": counts, "open_inquiries": inquiries}


@router.post("/crm/inquiries/{inquiry_id}/convert", status_code=201)
async def convert_inquiry(inquiry_id: UUID, payload: ConvertInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _crm(db, actor)
    i = await db.fetchrow("select * from public.enterprise_inquiries where id=$1::uuid for update", inquiry_id)
    if not i:
        raise HTTPException(404, "Inquiry not found")
    if i["converted_request_id"]:
        raise HTTPException(409, "This inquiry was already converted")
    use_case = payload.use_case or i["requirement_summary"]
    form = RequestInput(company_legal_name=i["company_name"], country_code=payload.country_code, website=i["company_website"],
                        business_email=i["business_email"], contact_person=i["contact_person"], use_case=use_case if len(use_case) >= 20 else use_case.ljust(20, "."),
                        activity_categories=[i["domain_category"]], delivery_format=i["delivery_format"] or "")
    org = str(payload.organization_id) if payload.organization_id else None
    try:
        async with db.transaction():
            rid = await _insert_request(db, actor, form, org, "public_inquiry", str(inquiry_id))
            await db.execute("update public.enterprise_inquiries set converted_request_id=$2::uuid where id=$1::uuid", inquiry_id, rid)
            await db.execute("update public.enterprise_requests set owner_user_id=$2::uuid where id=$1::uuid", rid, actor.user_id)
    except (asyncpg.CheckViolationError, asyncpg.RaiseError, asyncpg.UniqueViolationError) as exc:
        raise _db_error(exc) from exc
    await _event(db, actor, rid, "crm.request.converted_from_inquiry", None, "lead_submitted", {"inquiry_id": str(inquiry_id)})
    return {"id": rid, "status": "lead_submitted"}


@router.post("/crm/requests/{request_id}/link-organization")
async def link_org(request_id: UUID, payload: LinkInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _crm(db, actor)
    req = await _request(db, request_id, lock=True)
    if req["organization_id"]:
        raise HTTPException(409, "The request is already linked to an enterprise organization")
    try:
        async with db.transaction():
            await db.execute("update public.enterprise_requests set organization_id=$2::uuid where id=$1::uuid", request_id, payload.organization_id)
    except (asyncpg.CheckViolationError, asyncpg.RaiseError) as exc:
        raise _db_error(exc) from exc
    await _event(db, actor, req["id"], "crm.request.organization_linked", metadata={"organization_id": str(payload.organization_id)})
    return {"id": str(request_id), "organization_id": str(payload.organization_id)}


@router.post("/crm/requests/{request_id}/status")
async def change_status(request_id: UUID, payload: StatusInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _crm(db, actor)
    req = await _request(db, request_id, lock=True)
    if payload.status not in MANUAL_TRANSITIONS.get(req["status"], set()):
        raise HTTPException(409, f"Cannot move a {req['status']} request to {payload.status} manually")
    if payload.status == "disqualified" and len(payload.reason.strip()) < 5:
        raise HTTPException(422, "Disqualification needs a reason")
    if payload.assign_to_me or not req["owner_user_id"]:
        await db.execute("update public.enterprise_requests set owner_user_id=$2::uuid where id=$1::uuid", request_id, actor.user_id)
    await _set_status(db, actor, req, payload.status, payload.reason.strip() or None)
    if req["organization_id"]:
        await _notify(db, actor, await _enterprise_owners(db, req["id"]), "crm.request.status", "Enterprise request updated",
                      f"{req['code']} is now {payload.status.replace('_', ' ')}.", "enterprise_request", req["id"])
    return {"id": str(request_id), "status": payload.status}


@router.post("/crm/requests/{request_id}/notes", status_code=201)
async def add_note(request_id: UUID, payload: NoteInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _crm(db, actor)
    req = await _request(db, request_id)
    if req["status"] in CLOSED:
        raise HTTPException(409, "This request is already closed")
    nid = await db.fetchval("""insert into public.enterprise_discovery_notes(request_id,topic,body,source,occurred_on,created_by)
      values($1::uuid,$2,$3,$4,$5,$6::uuid) returning id::text""", request_id, payload.topic, payload.body.strip(), payload.source, payload.occurred_on, actor.user_id)
    await _event(db, actor, req["id"], "crm.note.added", metadata={"topic": payload.topic})
    return {"id": nid}


@router.post("/crm/requests/{request_id}/requirements", status_code=201)
async def add_requirements(request_id: UUID, payload: RequirementInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _crm(db, actor)
    req = await _request(db, request_id, lock=True)
    if req["status"] not in ("discovery", "requirements_defined", "negotiation"):
        raise HTTPException(409, "Requirement versions are published during discovery, requirement definition or negotiation")
    digest = sha256_of(payload.specification)
    last = await db.fetchrow("select version,specification_sha256 from public.enterprise_requirement_versions where request_id=$1::uuid order by version desc limit 1",
                             request_id)
    if last and last["specification_sha256"] == digest:
        raise HTTPException(409, "This specification is identical to the latest version")
    version = (last["version"] if last else 0) + 1
    vid = await db.fetchval("""insert into public.enterprise_requirement_versions(request_id,version,specification,specification_sha256,change_note,created_by)
      values($1::uuid,$2,$3::jsonb,$4,$5,$6::uuid) returning id::text""", request_id, version, json.dumps(payload.specification), digest,
      payload.change_note.strip(), actor.user_id)
    await _event(db, actor, req["id"], "crm.requirements.published", metadata={"version": version, "sha256": digest})
    if req["status"] == "requirements_defined":
        await _set_status(db, actor, req, "discovery", "New requirement version awaiting confirmation")
    await _notify(db, actor, await _enterprise_owners(db, req["id"]), "crm.requirements.published", "Requirements ready for confirmation",
                  f"{req['code']}: requirement version {version} needs your confirmation.", "enterprise_request", req["id"])
    return {"id": vid, "version": version, "sha256": digest}


@router.post("/crm/requests/{request_id}/proposals", status_code=201)
async def create_proposal(request_id: UUID, payload: ProposalInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _crm(db, actor)
    req = await _request(db, request_id, lock=True)
    if req["status"] not in ("requirements_defined", "negotiation"):
        raise HTTPException(409, "Proposals are drafted after the enterprise confirms requirements")
    try:
        lines, subtotal = price_lines([li.model_dump() for li in payload.line_items])
    except QuoteError as exc:
        raise HTTPException(422, str(exc)) from exc
    total = subtotal + payload.tax_minor
    if sum(s.amount_minor for s in payload.payment_schedule) != total:
        raise HTTPException(422, "Payment schedule must add up exactly to the total")
    version = int(await db.fetchval("select coalesce(max(version),0)+1 from public.enterprise_proposals where request_id=$1::uuid", request_id))
    try:
        async with db.transaction():
            pid = await db.fetchval("""insert into public.enterprise_proposals(request_id,version,requirement_version_id,title,scope,deliverables,currency,line_items,
              subtotal_minor,tax_minor,total_minor,payment_schedule,sla_terms,commercial_terms,valid_until,created_by) values($1::uuid,$2,$3::uuid,$4,$5,$6::jsonb,$7,$8::jsonb,
              $9,$10,$11,$12::jsonb,$13::jsonb,$14::jsonb,$15,$16::uuid) returning id::text""", request_id, version, payload.requirement_version_id,
              payload.title.strip(), payload.scope.strip(), json.dumps(payload.deliverables), payload.currency, json.dumps(lines), subtotal, payload.tax_minor,
              total, json.dumps([s.model_dump() for s in payload.payment_schedule]), json.dumps(payload.sla_terms), json.dumps(payload.commercial_terms),
              payload.valid_until, actor.user_id)
    except (asyncpg.CheckViolationError, asyncpg.RaiseError, asyncpg.UniqueViolationError) as exc:
        raise _db_error(exc) from exc
    await _event(db, actor, req["id"], "crm.proposal.drafted", metadata={"version": version, "total_minor": total, "currency": payload.currency})
    await _set_status(db, actor, req, "proposal_draft")
    return {"id": pid, "version": version, "subtotal_minor": subtotal, "total_minor": total, "line_items": lines}


@router.post("/crm/proposals/{proposal_id}/send")
async def send_proposal(proposal_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _crm(db, actor)
    p = await db.fetchrow("select id::text,request_id::text,version,status,total_minor,currency from public.enterprise_proposals where id=$1::uuid for update", proposal_id)
    if not p:
        raise HTTPException(404, "Proposal not found")
    req = await _request(db, p["request_id"], lock=True)
    if p["status"] != "draft":
        raise HTTPException(409, "Only draft proposals can be sent")
    try:
        async with db.transaction():
            await db.execute("update public.enterprise_proposals set status='sent',sent_by=$2::uuid,sent_at=now() where id=$1::uuid", proposal_id, actor.user_id)
    except (asyncpg.CheckViolationError, asyncpg.RaiseError) as exc:
        raise _db_error(exc) from exc
    await _event(db, actor, req["id"], "crm.proposal.sent", metadata={"version": p["version"]})
    await _set_status(db, actor, req, "proposal_sent")
    await _notify(db, actor, await _enterprise_owners(db, req["id"]), "crm.proposal.sent", "Proposal ready for review",
                  f"{req['code']}: proposal v{p['version']} is ready for your decision.", "enterprise_request", req["id"])
    return {"id": str(proposal_id), "status": "sent"}


@router.post("/crm/proposals/{proposal_id}/withdraw")
async def withdraw_proposal(proposal_id: UUID, payload: ReasonInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _crm(db, actor)
    p = await db.fetchrow("select id::text,request_id::text,version,status from public.enterprise_proposals where id=$1::uuid for update", proposal_id)
    if not p:
        raise HTTPException(404, "Proposal not found")
    req = await _request(db, p["request_id"], lock=True)
    if p["status"] not in ("draft", "sent"):
        raise HTTPException(409, "Only open proposals can be withdrawn")
    await db.execute("update public.enterprise_proposals set status='withdrawn' where id=$1::uuid", proposal_id)
    await _event(db, actor, req["id"], "crm.proposal.withdrawn", metadata={"version": p["version"], "reason": payload.reason[:500]})
    if req["status"] == "proposal_sent":
        await _set_status(db, actor, req, "negotiation", payload.reason.strip() or "Proposal withdrawn for revision")
    elif req["status"] == "proposal_draft":
        await _set_status(db, actor, req, "requirements_defined")
    return {"id": str(proposal_id), "status": "withdrawn", "request_status": req["status"]}


@router.post("/crm/requests/{request_id}/contract", status_code=201)
async def create_contract(request_id: UUID, payload: ContractInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _crm(db, actor)
    req = await _request(db, request_id, lock=True)
    if req["status"] != "contract_pending":
        raise HTTPException(409, "Contracts are drafted after the enterprise accepts a proposal")
    p = await db.fetchrow("select * from public.enterprise_proposals where request_id=$1::uuid and status='accepted' order by version desc limit 1", request_id)
    if not p:
        raise HTTPException(409, "No accepted proposal")
    p = _row(p)
    rv = _row(await db.fetchrow("select * from public.enterprise_requirement_versions where id=$1::uuid", p["requirement_version_id"]))
    terms = contract_terms(req, rv, p, payload.model_dump())
    try:
        async with db.transaction():
            cid = await db.fetchval("""insert into public.enterprise_contracts(contract_number,request_id,organization_id,proposal_id,requirement_version_id,currency,total_minor,
              terms,sla_terms,commercial_terms,effective_date,end_date,po_required,payment_terms_days,created_by) values($1,$2::uuid,$3::uuid,$4::uuid,$5::uuid,$6,$7,
              $8::jsonb,$9::jsonb,$10::jsonb,$11,$12,$13,$14,$15::uuid) returning id::text""", new_code("EC"), request_id, req["organization_id"], p["id"],
              p["requirement_version_id"], p["currency"], p["total_minor"], json.dumps(terms), json.dumps(p["sla_terms"]), json.dumps(p["commercial_terms"]),
              payload.effective_date, payload.end_date, payload.po_required, payload.payment_terms_days, actor.user_id)
    except (asyncpg.CheckViolationError, asyncpg.RaiseError, asyncpg.UniqueViolationError) as exc:
        raise _db_error(exc) from exc
    await _event(db, actor, req["id"], "crm.contract.drafted", metadata={"contract_id": cid})
    await _notify(db, actor, await _enterprise_owners(db, req["id"]), "crm.contract.drafted", "Contract draft ready",
                  f"{req['code']}: add billing and procurement details before the contract is sent for signature.", "enterprise_request", req["id"])
    return {"id": cid, "status": "draft"}


@router.post("/crm/contracts/{contract_id}/send-for-signature")
async def send_for_signature(contract_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _crm(db, actor)
    c = await db.fetchrow("select * from public.enterprise_contracts where id=$1::uuid for update", contract_id)
    if not c:
        raise HTTPException(404, "Contract not found")
    c = _row(c)
    if c["status"] != "draft":
        raise HTTPException(409, "Only draft contracts can be sent for signature")
    missing = [k for k in ("billing_entity", "billing_address", "procurement_contact_email") if not (c.get(k) or "").strip()]
    if missing or not c["effective_date"]:
        raise HTTPException(409, "Complete the effective date, billing entity, billing address and procurement contact first")
    digest = signing_digest(c)
    try:
        async with db.transaction():
            await db.execute("update public.enterprise_contracts set status='pending_signature',terms_sha256=$2 where id=$1::uuid", contract_id, digest)
    except (asyncpg.CheckViolationError, asyncpg.RaiseError) as exc:
        raise _db_error(exc) from exc
    await _event(db, actor, c["request_id"], "crm.contract.sent_for_signature", metadata={"terms_sha256": digest})
    await _notify(db, actor, await _enterprise_owners(db, c["request_id"]), "crm.contract.sent", "Contract ready for signature",
                  f"{c['contract_number']} is ready for signature.", "enterprise_request", c["request_id"])
    return {"id": str(contract_id), "status": "pending_signature", "terms_sha256": digest}


@router.post("/crm/contracts/{contract_id}/cancel")
async def cancel_contract(contract_id: UUID, payload: ReasonInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _crm(db, actor)
    c = await db.fetchrow("select id::text,request_id::text,status from public.enterprise_contracts where id=$1::uuid for update", contract_id)
    if not c:
        raise HTTPException(404, "Contract not found")
    if c["status"] not in ("draft", "pending_signature"):
        raise HTTPException(409, "Signed contracts cannot be canceled here")
    if len(payload.reason.strip()) < 5:
        raise HTTPException(422, "Cancellation needs a reason")
    req = await _request(db, c["request_id"], lock=True)
    try:
        async with db.transaction():
            await db.execute("update public.enterprise_contracts set status='canceled',cancel_reason=$2 where id=$1::uuid", contract_id, payload.reason.strip())
    except (asyncpg.CheckViolationError, asyncpg.RaiseError) as exc:
        raise _db_error(exc) from exc
    await _event(db, actor, req["id"], "crm.contract.canceled", metadata={"reason": payload.reason.strip()[:500]})
    await _set_status(db, actor, req, "negotiation", payload.reason.strip())
    return {"id": str(contract_id), "status": "canceled", "request_status": "negotiation"}


@router.get("/crm/overview")
async def overview(actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _crm(db, actor)
    row = await db.fetchrow("""select (select count(*) from public.enterprise_requests where status not in ('contract_signed','disqualified','withdrawn'))::int open_leads,
      (select count(*) from public.enterprise_requests where status='proposal_sent')::int proposals_awaiting_decision,
      (select count(*) from public.enterprise_contracts where status='pending_signature')::int contracts_pending_signature,
      (select count(*) from public.enterprise_contracts where status='signed')::int contracts_signed,
      (select count(*) from public.enterprise_inquiries where converted_request_id is null and status in ('submitted','reviewing','contacted','qualified'))::int open_inquiries""")
    return dict(row)
