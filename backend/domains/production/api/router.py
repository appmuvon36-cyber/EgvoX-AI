"""Phase 16 — Enterprise Dataset Production (Master PRD Phase 16, Scenario E steps 7-13).

Official Project production runs inside the platform-designated operating organization (EgvoX's own approved vendor
organization) through the existing pipeline: restricted production listings (never public), recruitment limited to
freelancers who accepted a Phase 15 allocation, binding offers funded only from provider-settled enterprise invoice
payments, then collection, QA, annotation, review and packaging. Enterprises pay milestone invoices through the regional
provider, review delivered dataset packages against milestone gates and accept or request changes within the contract
review window. Platform finance reconciles invoices, settlements, production funding, commitments and recognised
managed-service revenue. Enterprises never recruit freelancers or see their identities.
"""
from __future__ import annotations

import hashlib
import json
import secrets
from datetime import datetime, timezone
from typing import Any, Literal
from uuid import UUID

import asyncpg
from fastapi import APIRouter, Depends, Header, HTTPException
from fastapi.responses import JSONResponse
from pydantic import BaseModel, ConfigDict, Field, model_validator

from domains.contracts.api.router import _remember, _replay, _require_key
from domains.delivery.api.router import CriterionResult, GrantInput
from domains.delivery.rules import ACCEPTANCE_CRITERIA, acceptance_ok
from domains.discovery.api.router import _loads
from domains.payments.api.router import _web_base
from domains.payments.providers import ProviderError, ProviderUnavailable, midtrans_adapter, provider_configured, stripe_adapter
from domains.global_ops.rules import payment_region_for
from domains.payments.regions import REGIONS
from shared.security import Actor, db_connection, rate_limit, require_actor, require_permission, require_recent_mfa

router = APIRouter(tags=["enterprise dataset production"])
CURRENCY_REGION = {"USD": "international", "IDR": "indonesia"}
DEFAULT_REVIEW_DAYS = 10
JSON_KEYS = ("lines", "criteria_results", "metadata", "progress", "reconciliation", "sla_terms")
PAYMENT_NOTICE = ("The invoice is paid only when the regional payment provider confirms settlement. Returning from the payment page does "
                  "not pay the invoice. EgvoX holds settled amounts as enterprise prepaid funds for this contract; it is not escrow.")


# ----------------------------------------------------------------------------------------------------------- inputs
class DesignateInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    organization_id: UUID
    currency: Literal["USD", "IDR"]
    reason: str = Field(min_length=5, max_length=1000)


class ReasonInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    reason: str = Field(min_length=5, max_length=1000)


class InvoiceInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    due_in_days: int = Field(default=14, ge=1, le=90)


class FundingInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    amount_minor: int = Field(gt=0, le=10**15)
    reason: str = Field(default="", max_length=1000)


class ReleaseInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    amount_minor: int = Field(gt=0, le=10**15)
    reason: str = Field(min_length=5, max_length=1000)


class SubmitDeliveryInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    milestone_id: UUID
    note: str = Field(default="", max_length=2000)


class DeliveryDecisionInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    decision: Literal["accepted", "changes_requested"]
    criteria_results: list[CriterionResult] = Field(min_length=1, max_length=len(ACCEPTANCE_CRITERIA))
    notes: str = Field(default="", max_length=4000)

    @model_validator(mode="after")
    def notes_needed(self):
        if self.decision == "changes_requested" and len(self.notes.strip()) < 10:
            raise ValueError("Change requests need notes (at least 10 characters)")
        return self


# ---------------------------------------------------------------------------------------------------------- helpers
def _row(r) -> dict[str, Any]:
    out: dict[str, Any] = {}
    for k, v in dict(r).items():
        if isinstance(v, UUID):
            v = str(v)
        elif k in JSON_KEYS and isinstance(v, str):
            v = _loads(v, {} if k in ("metadata", "progress", "reconciliation", "sla_terms") else [])
        elif k == "currency" and isinstance(v, str):
            v = v.strip()
        out[k] = v
    return out


def _hash(value: str) -> str:
    return hashlib.sha256(value.encode()).hexdigest()


def _db_error(exc: Exception) -> HTTPException:
    msg = str(getattr(exc, "message", "") or exc).split("\n")[0]
    return HTTPException(403 if isinstance(exc, asyncpg.InsufficientPrivilegeError) else 409, msg or "The request conflicts with the current state")


DB_ERRORS = (asyncpg.CheckViolationError, asyncpg.RaiseError, asyncpg.InsufficientPrivilegeError, asyncpg.UniqueViolationError)


async def _has(db, permission: str, org_id: str | None = None) -> bool:
    return bool(await db.fetchval("select public.has_permission($1,$2::uuid)", permission, org_id))


async def _event(db, actor: Actor, project_id: str, action: str, target_type: str, target_id: str, metadata: dict | None = None) -> None:
    await db.execute("""insert into public.official_project_events(project_id,actor_user_id,action,target_type,target_id,metadata)
      values($1::uuid,$2::uuid,$3,$4,$5,$6::jsonb)""", project_id, actor.user_id, action, target_type, target_id, json.dumps(metadata or {}, default=str))


async def _recipients(db, project_id: str) -> dict[str, list[str]]:
    data = _loads(await db.fetchval("select public.official_production_recipients($1::uuid)", project_id), {}) or {}
    return {k: [str(x) for x in (v or []) if x] for k, v in data.items()}


async def _notify(db, actor: Actor, recipients, event: str, title: str, body: str, resource_type: str, resource_id: str) -> None:
    for uid in {str(u) for u in recipients if u} - {actor.user_id}:
        await db.execute("""insert into public.notifications(recipient_user_id,event_type,title,body,resource_type,resource_id,actor_user_id)
          values($1::uuid,$2,$3,$4,$5,$6::uuid,$7::uuid)""", uid, event, title, body[:1000], resource_type, resource_id, actor.user_id)


async def _project(db, project_id) -> dict:
    p = await db.fetchrow("select * from public.official_projects where id=$1::uuid", project_id)
    if not p:
        raise HTTPException(404, "Official Project not found")
    return _row(p)


async def _platform_reader(db, actor: Actor) -> None:
    for perm in ("official_project.manage", "official_project.read", "enterprise.invoice.manage", "official.production.fund", "finance.payments.read"):
        if await _has(db, perm):
            await require_permission(db, actor, perm)
            return
    raise HTTPException(403, "Insufficient permission")


def review_days(sla_terms: dict | None) -> int:
    """Contract review window for enterprise acceptance (SLA term ``acceptance_review_days``; default 10, bounded 1-60)."""
    try:
        days = int((sla_terms or {}).get("acceptance_review_days", DEFAULT_REVIEW_DAYS))
    except (TypeError, ValueError):
        days = DEFAULT_REVIEW_DAYS
    return max(1, min(60, days))


async def _invoices(db, project_id: str) -> list[dict]:
    rows = await db.fetch("""select i.id,i.number,i.milestone_id,m.sequence milestone_sequence,m.title milestone_title,i.currency,i.subtotal_minor,i.tax_minor,
      i.total_minor,i.lines,i.purchase_order_number,i.due_date,i.status,i.paid_at,i.void_reason,i.created_at,
      (i.status='issued' and i.due_date<current_date) overdue,
      (select o.status from public.payment_orders o where o.enterprise_invoice_id=i.id order by o.created_at desc limit 1) payment_status
      from public.enterprise_invoices i join public.official_project_milestones m on m.id=i.milestone_id where i.project_id=$1::uuid order by m.sequence,i.created_at""",
      project_id)
    return [_row(r) for r in rows]


async def _deliveries(db, project_id: str) -> list[dict]:
    rows = await db.fetch("""select d.id,d.milestone_id,m.sequence milestone_sequence,m.title milestone_title,d.package_id,k.title package_title,k.version package_version,
      k.file_count,k.total_bytes,k.license_terms,d.manifest_sha256,d.status,d.review_due_at,d.note,d.submitted_at,d.decided_at,d.decision_notes,d.criteria_results,
      (d.status='submitted' and d.review_due_at<now()) review_overdue
      from public.enterprise_deliveries d join public.official_project_milestones m on m.id=d.milestone_id left join public.dataset_packages k on k.id=d.package_id
      where d.project_id=$1::uuid order by d.submitted_at desc""", project_id)
    out = []
    for r in rows:
        d = _row(r)
        d["license_terms"] = _loads(d.get("license_terms"), {})
        out.append(d)
    return out


# ------------------------------------------------------------------------------------------- operating organization
@router.get("/admin/official/operating-organizations")
async def operating_organizations(actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "official.operating_org.manage")
    rows = await db.fetch("""select d.id,d.organization_id,o.legal_name,d.currency,d.status,d.reason,d.created_at,d.retired_at
      from public.official_operating_organizations d join public.organizations o on o.id=d.organization_id order by d.created_at desc""")
    candidates = await db.fetch("""select o.id,o.legal_name,o.country_code,b.region from public.organizations o join public.billing_profiles b on b.organization_id=o.id
      where o.kind='vendor' and o.verification_status='approved' order by o.legal_name limit 200""")
    return {"items": [_row(r) for r in rows],
            "candidates": [{**_row(c), "currency": REGIONS[c["region"]].currency} for c in candidates]}


@router.post("/admin/official/operating-organizations", status_code=201)
async def designate(payload: DesignateInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "official.operating_org.manage")
    require_recent_mfa(actor)
    try:
        async with db.transaction():
            did = await db.fetchval("""insert into public.official_operating_organizations(organization_id,currency,reason,designated_by)
              values($1::uuid,$2,$3,$4::uuid) returning id::text""", payload.organization_id, payload.currency, payload.reason.strip(), actor.user_id)
    except DB_ERRORS as exc:
        if isinstance(exc, asyncpg.UniqueViolationError):
            raise HTTPException(409, "An operating organization is already active for this currency; retire it first") from exc
        raise _db_error(exc) from exc
    await db.execute("select public.write_production_audit_event('official.operating_org.designated',$1::uuid,$2::jsonb)",
                     did, json.dumps({"organization_id": str(payload.organization_id), "currency": payload.currency}))
    return {"id": did, "status": "active"}


@router.post("/admin/official/operating-organizations/{designation_id}/retire")
async def retire(designation_id: UUID, payload: ReasonInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "official.operating_org.manage")
    require_recent_mfa(actor)
    try:
        async with db.transaction():
            n = await db.execute("""update public.official_operating_organizations set status='retired',retired_by=$2::uuid,retired_at=now()
              where id=$1::uuid and status='active'""", designation_id, actor.user_id)
    except DB_ERRORS as exc:
        raise _db_error(exc) from exc
    if n.endswith(" 0"):
        raise HTTPException(409, "Only an active designation can be retired")
    await db.execute("select public.write_production_audit_event('official.operating_org.retired',$1::uuid,$2::jsonb)",
                     str(designation_id), json.dumps({"reason": payload.reason}))
    return {"id": str(designation_id), "status": "retired"}


@router.post("/official/projects/{project_id}/operating-organization")
async def assign_operating_org(project_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "official_project.manage")
    p = await _project(db, project_id)
    if p.get("operating_organization_id"):
        return {"id": p["id"], "operating_organization_id": p["operating_organization_id"], "replayed": True}
    org = await db.fetchval("select organization_id::text from public.official_operating_organizations where currency=$1 and status='active'", p["currency"])
    if not org:
        raise HTTPException(409, f"No operating organization is designated for {p['currency']} yet; a Super Admin designates it first.")
    try:
        async with db.transaction():
            await db.execute("update public.official_projects set operating_organization_id=$2::uuid where id=$1::uuid", project_id, org)
    except DB_ERRORS as exc:
        raise _db_error(exc) from exc
    await _event(db, actor, p["id"], "official.production.operating_org_assigned", "operating_organization", org)
    return {"id": p["id"], "operating_organization_id": org}


@router.get("/vendor/organizations/{organization_id}/official-projects")
async def operated_projects(organization_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    """Official Projects this operating organization runs (for production listings and enterprise deliveries)."""
    await require_permission(db, actor, "vendor.project.read", str(organization_id))
    if not await db.fetchval("select public.is_official_operating_org($1::uuid)", organization_id):
        return {"items": [], "operating": False}
    rows = await db.fetch("""select p.id,p.code,p.title,p.status,p.currency,p.specification,
      (select coalesce(jsonb_agg(jsonb_build_object('id',m.id,'sequence',m.sequence,'title',m.title,'status',m.status) order by m.sequence),'[]'::jsonb)
        from public.official_project_milestones m where m.project_id=p.id) milestones,
      public.official_funded_net(p.id) funded_net_minor,public.official_reserved_total(p.id) reserved_minor
      from public.official_projects p where p.operating_organization_id=$1::uuid and p.status in ('planning','active','paused') order by p.created_at desc""",
      organization_id)
    items = []
    for r in rows:
        d = _row(r)
        d["specification"] = _loads(d.get("specification"), {})
        d["milestones"] = _loads(d.get("milestones"), [])
        d["unreserved_funding_minor"] = int(d["funded_net_minor"]) - int(d["reserved_minor"])
        items.append(d)
    return {"items": items, "operating": True}


# ------------------------------------------------------------------------------------------- platform overview per project
@router.get("/official/projects/{project_id}/production")
async def production_detail(project_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _platform_reader(db, actor)
    p = await _project(db, project_id)
    operating = None
    if p.get("operating_organization_id"):
        operating = await db.fetchval("select legal_name from public.organizations where id=$1::uuid", p["operating_organization_id"])
    links = _loads(await db.fetchval("select public.official_production_links($1::uuid)", project_id), {}) or {}
    listings, engagements = links.get("listings", []), links.get("engagements", [])
    fundings = [_row(r) for r in await db.fetch("""select f.id,f.kind,f.amount_minor,f.currency,f.reason,f.created_at,i.number invoice_number
      from public.official_production_fundings f join public.enterprise_invoices i on i.id=f.invoice_id where f.project_id=$1::uuid order by f.created_at""", project_id)]
    progress = _loads(await db.fetchval("select public.official_production_progress($1::uuid)", project_id), {})
    reconciliation = _loads(await db.fetchval("select public.official_production_reconciliation($1::uuid)", project_id), None)
    return {"project": {k: p[k] for k in ("id", "code", "title", "status", "currency", "budget_minor", "planned_cost_minor", "organization_id",
                                          "operating_organization_id")},
            "operating_organization": operating, "production_listings": listings, "engagements": engagements, "invoices": await _invoices(db, p["id"]),
            "fundings": fundings, "deliveries": await _deliveries(db, p["id"]), "progress": progress, "reconciliation": reconciliation,
            "permissions": {"invoice": await _has(db, "enterprise.invoice.manage"), "fund": await _has(db, "official.production.fund"),
                            "manage": await _has(db, "official_project.manage")}}


# ---------------------------------------------------------------------------------------------------------- invoices
@router.post("/official/milestones/{milestone_id}/invoice", status_code=201)
async def issue_invoice(milestone_id: UUID, payload: InvoiceInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "enterprise.invoice.manage")
    m = await db.fetchrow("""select m.id::text,m.sequence,m.title,m.amount_minor,p.id::text project_id,p.code,p.currency,p.organization_id::text,c.po_number,c.contract_number
      from public.official_project_milestones m join public.official_projects p on p.id=m.project_id join public.enterprise_contracts c on c.id=p.contract_id
      where m.id=$1::uuid""", milestone_id)
    if not m:
        raise HTTPException(404, "Milestone gate not found")
    region = CURRENCY_REGION[m["currency"].strip()]
    lines = [{"description": f"{m['code']} milestone {m['sequence']}: {m['title']} (contract {m['contract_number']})", "amount_minor": int(m["amount_minor"])}]
    try:
        async with db.transaction():
            number = await db.fetchval("select public.next_enterprise_invoice_number($1)", region)
            iid = await db.fetchval("""insert into public.enterprise_invoices(number,project_id,milestone_id,organization_id,region,currency,subtotal_minor,total_minor,
              lines,purchase_order_number,due_date,issued_by) values($1,$2::uuid,$3::uuid,$4::uuid,$5,$6,$7,$7,$8::jsonb,$9,current_date+$10::int,$11::uuid)
              returning id::text""", number, m["project_id"], m["id"], m["organization_id"], region, m["currency"].strip(), int(m["amount_minor"]),
              json.dumps(lines), m["po_number"], payload.due_in_days, actor.user_id)
    except DB_ERRORS as exc:
        if isinstance(exc, asyncpg.UniqueViolationError):
            raise HTTPException(409, "This milestone already has an open invoice") from exc
        raise _db_error(exc) from exc
    await _event(db, actor, m["project_id"], "official.invoice.issued", "invoice", iid, {"number": number, "total_minor": int(m["amount_minor"])})
    await _notify(db, actor, (await _recipients(db, m["project_id"])).get("enterprise_owners", []), "official.invoice.issued", "Invoice issued",
                  f"{number} for {m['code']} milestone {m['sequence']} is ready for payment.", "enterprise_invoice", iid)
    return {"id": iid, "number": number, "status": "issued", "total_minor": int(m["amount_minor"])}


@router.post("/official/invoices/{invoice_id}/void")
async def void_invoice(invoice_id: UUID, payload: ReasonInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "enterprise.invoice.manage")
    i = await db.fetchrow("select id::text,project_id::text,number,status from public.enterprise_invoices where id=$1::uuid for update", invoice_id)
    if not i:
        raise HTTPException(404, "Invoice not found")
    if i["status"] != "issued":
        raise HTTPException(409, "Only an unpaid issued invoice can be voided")
    try:
        async with db.transaction():
            await db.execute("update public.enterprise_invoices set status='void',void_reason=$2 where id=$1::uuid", invoice_id, payload.reason.strip())
    except DB_ERRORS as exc:
        raise _db_error(exc) from exc
    await _event(db, actor, i["project_id"], "official.invoice.voided", "invoice", i["id"], {"reason": payload.reason})
    return {"id": i["id"], "status": "void"}


@router.get("/enterprise/organizations/{organization_id}/invoices")
async def enterprise_invoices(organization_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "enterprise.project.read", str(organization_id))
    rows = await db.fetch("""select i.id,i.number,p.code project_code,p.title project_title,m.sequence milestone_sequence,m.title milestone_title,i.currency,i.total_minor,
      i.lines,i.purchase_order_number,i.due_date,i.status,i.paid_at,i.created_at,(i.status='issued' and i.due_date<current_date) overdue,
      (select o.status from public.payment_orders o where o.enterprise_invoice_id=i.id order by o.created_at desc limit 1) payment_status
      from public.enterprise_invoices i join public.official_projects p on p.id=i.project_id join public.official_project_milestones m on m.id=i.milestone_id
      where i.organization_id=$1::uuid order by i.created_at desc limit 200""", organization_id)
    return {"items": [_row(r) for r in rows], "can_pay": await _has(db, "enterprise.invoice.pay", str(organization_id)),
            "providers": {r: provider_configured(r) for r in REGIONS}, "notice": PAYMENT_NOTICE}


@router.post("/enterprise/invoices/{invoice_id}/checkout", status_code=201)
async def invoice_checkout(invoice_id: UUID, idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
                           _rate=Depends(rate_limit("enterprise.invoice_checkout", 20, 3600)), actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    key = _require_key(idempotency_key)
    i = await db.fetchrow("select * from public.enterprise_invoices where id=$1::uuid", invoice_id)
    if not i:
        raise HTTPException(404, "Invoice not found")
    i = _row(i)
    await require_permission(db, actor, "enterprise.invoice.pay", i["organization_id"])
    existing = await db.fetchrow("""select id::text,status,provider_order_id from public.payment_orders where enterprise_invoice_id=$1::uuid
      and status in ('created','pending_provider','settled') order by created_at desc limit 1""", invoice_id)
    if i["status"] == "paid" or (existing and existing["status"] == "settled"):
        raise HTTPException(409, "This invoice is already paid")
    if i["status"] != "issued":
        raise HTTPException(409, "Only issued invoices can be paid")
    region, cfg = i["region"], REGIONS[i["region"]]
    profile = await db.fetchval("select region from public.billing_profiles where organization_id=$1::uuid", i["organization_id"])
    if profile is None:
        country = (await db.fetchval("select country_code from public.organizations where id=$1::uuid", i["organization_id"]) or "").strip()
        country_region = await payment_region_for(db, country)
        if country_region is None:
            raise HTTPException(409, "Billing is not available for this organization country")
        if country_region != region:
            raise HTTPException(409, f"This organization bills in the {country_region} region but the invoice settles in {cfg.currency}; contact EgvoX finance.")
        await db.execute("""insert into public.billing_profiles(organization_id,region,country_code,created_by) values($1::uuid,$2,$3,$4::uuid)
          on conflict do nothing""", i["organization_id"], region, country, actor.user_id)
    elif profile != region:
        raise HTTPException(409, f"This organization's billing region is {profile}; the invoice settles in {cfg.currency}. Contact EgvoX finance.")
    if existing:
        if existing["status"] == "pending_provider":
            return {"id": existing["id"], "status": "pending_provider", "provider_order_id": existing["provider_order_id"], "checkout_url": None, "replayed": True,
                    "notice": "A payment is already in progress for this invoice; wait for the provider confirmation."}
    if not provider_configured(region):
        raise HTTPException(503, f"{cfg.provider.title()} is not configured for the {region} region; no payment was created.")
    order_id = ("EGX-INT-" if region == "international" else "EGX-ID-") + secrets.token_hex(10).upper()
    try:
        async with db.transaction():
            row = await db.fetchrow("""insert into public.payment_orders(organization_id,region,provider,currency,amount_minor,purpose,enterprise_invoice_id,
              provider_order_id,idempotency_key_hash,created_by) values($1::uuid,$2,$3,$4,$5,'enterprise_invoice',$6::uuid,$7,$8,$9::uuid)
              returning id::text""", i["organization_id"], region, cfg.provider, cfg.currency, int(i["total_minor"]), str(invoice_id), order_id,
              _hash(f"invoice:{invoice_id}:{key}"), actor.user_id)
    except DB_ERRORS as exc:
        if isinstance(exc, asyncpg.UniqueViolationError):
            raise HTTPException(409, "A payment is already in progress for this invoice") from exc
        raise _db_error(exc) from exc
    return_url = f"{_web_base(region)}/enterprise?invoice={invoice_id}"
    try:
        if region == "international":
            result = await stripe_adapter().create_checkout(order_id, int(i["total_minor"]), cfg.currency, return_url + "&result=returned",
                                                            return_url + "&result=canceled", "invoice-" + row["id"])
        else:
            result = await midtrans_adapter().create_checkout(order_id, int(i["total_minor"]), return_url + "&result=returned", actor.email)
    except (ProviderError, ProviderUnavailable) as exc:
        await db.execute("update public.payment_orders set status='failed',failure_reason=$2,updated_at=now() where id=$1::uuid", row["id"], str(exc)[:500])
        return JSONResponse(status_code=502, content={"error": {"code": "PROVIDER_ERROR", "message": "The payment provider rejected the request; nothing was charged.",
                                                                 "details": {"order_id": row["id"]}}})
    await db.execute("update public.payment_orders set status='pending_provider',provider_session_id=$2,updated_at=now() where id=$1::uuid", row["id"], result.session_ref)
    return {"id": row["id"], "status": "pending_provider", "provider": cfg.provider, "provider_order_id": order_id, "checkout_url": result.redirect_url,
            "notice": PAYMENT_NOTICE}


# ----------------------------------------------------------------------------------------------- production funding
async def _funding(db, actor: Actor, invoice_id: UUID, kind: str, amount: int, reason: str, key: str) -> dict:
    await require_permission(db, actor, "official.production.fund")
    i = await db.fetchrow("""select i.id::text,i.project_id::text,i.number,i.status,i.currency,p.operating_organization_id::text,p.code
      from public.enterprise_invoices i join public.official_projects p on p.id=i.project_id where i.id=$1::uuid""", invoice_id)
    if not i:
        raise HTTPException(404, "Invoice not found")
    if not i["operating_organization_id"]:
        raise HTTPException(409, "Assign the operating organization before funding production")
    key_hash = _hash(f"{kind}:{invoice_id}:{key}")
    prior = await db.fetchrow("select id::text,amount_minor,kind from public.official_production_fundings where idempotency_key_hash=$1", key_hash)
    if prior:
        if int(prior["amount_minor"]) != amount:
            raise HTTPException(409, "Idempotency-Key was already used for a different amount")
        return {"id": prior["id"], "kind": prior["kind"], "amount_minor": amount, "replayed": True}
    try:
        async with db.transaction():
            fid = await db.fetchval("""insert into public.official_production_fundings(project_id,invoice_id,operating_organization_id,kind,currency,amount_minor,reason,
              idempotency_key_hash,created_by) values($1::uuid,$2::uuid,$3::uuid,$4,$5,$6,$7,$8,$9::uuid) returning id::text""", i["project_id"], str(invoice_id),
              i["operating_organization_id"], kind, i["currency"].strip(), amount, reason.strip(), key_hash, actor.user_id)
    except DB_ERRORS as exc:
        raise _db_error(exc) from exc
    await _event(db, actor, i["project_id"], f"official.production.{kind}", "funding", fid, {"invoice": i["number"], "amount_minor": amount})
    rec = await _recipients(db, i["project_id"])
    await _notify(db, actor, rec.get("operating_delivery", []) + rec.get("project_team", []), f"official.production.{kind}",
                  "Production funding available" if kind == "funding" else "Production funding released",
                  f"{i['code']}: {amount} {i['currency'].strip()} minor units ({i['number']}).", "official_project", i["project_id"])
    return {"id": fid, "kind": kind, "amount_minor": amount}


@router.post("/official/invoices/{invoice_id}/fundings", status_code=201)
async def fund_production(invoice_id: UUID, payload: FundingInput, idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
                          _rate=Depends(rate_limit("official.production_funding", 60, 3600)), actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    return await _funding(db, actor, invoice_id, "funding", payload.amount_minor, payload.reason, _require_key(idempotency_key))


@router.post("/official/invoices/{invoice_id}/releases", status_code=201)
async def release_funding(invoice_id: UUID, payload: ReleaseInput, idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
                          _rate=Depends(rate_limit("official.production_funding", 60, 3600)), actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    return await _funding(db, actor, invoice_id, "release", payload.amount_minor, payload.reason, _require_key(idempotency_key))


# -------------------------------------------------------------------------------------------- deliveries (operating org)
@router.post("/delivery/packages/{package_id}/enterprise-delivery", status_code=201)
async def submit_delivery(package_id: UUID, payload: SubmitDeliveryInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    k = await db.fetchrow("""select k.id::text,k.organization_id::text,k.status,k.manifest_sha256,k.title,k.version,l.official_project_id::text official_project_id
      from public.dataset_packages k join public.project_listings l on l.id=k.project_id where k.id=$1::uuid""", package_id)
    if not k:
        raise HTTPException(404, "Dataset package not found")
    await require_permission(db, actor, "vendor.delivery.manage", k["organization_id"])
    if not k["official_project_id"]:
        raise HTTPException(409, "Only packages of an Official Project production listing are delivered to an enterprise")
    if k["status"] != "delivered":
        raise HTTPException(409, "Validate and deliver the package before submitting it to the enterprise")
    p = await db.fetchrow("select id::text,code,organization_id::text,public.official_contract_sla(id) sla_terms from public.official_projects where id=$1::uuid",
                          k["official_project_id"])
    if not p:
        raise HTTPException(404, "Official Project not found")
    days = review_days(_loads(p["sla_terms"], {}))
    try:
        async with db.transaction():
            did = await db.fetchval("""insert into public.enterprise_deliveries(project_id,milestone_id,package_id,organization_id,manifest_sha256,review_due_at,note,submitted_by)
              values($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5,now()+make_interval(days=>$6),$7,$8::uuid) returning id::text""", p["id"], payload.milestone_id,
              str(package_id), p["organization_id"], k["manifest_sha256"], days, payload.note.strip(), actor.user_id)
    except DB_ERRORS as exc:
        if isinstance(exc, asyncpg.UniqueViolationError):
            raise HTTPException(409, "This milestone already has a delivery under review, or this package was already submitted") from exc
        raise _db_error(exc) from exc
    await _event(db, actor, p["id"], "official.delivery.submitted", "delivery", did, {"package_id": str(package_id), "manifest_sha256": k["manifest_sha256"]})
    rec = await _recipients(db, p["id"])
    await _notify(db, actor, rec.get("enterprise_owners", []) + rec.get("project_team", []), "official.delivery.submitted", "Dataset delivery ready for review",
                  f"{p['code']}: {k['title']} v{k['version']} — review within {days} day(s).", "enterprise_delivery", did)
    return {"id": did, "status": "submitted", "review_days": days}


@router.post("/official/deliveries/{delivery_id}/withdraw")
async def withdraw_delivery(delivery_id: UUID, payload: ReasonInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    d = await db.fetchrow("""select d.id::text,d.project_id::text,d.status,p.operating_organization_id::text from public.enterprise_deliveries d
      join public.official_projects p on p.id=d.project_id where d.id=$1::uuid""", delivery_id)
    if not d:
        raise HTTPException(404, "Delivery not found")
    if not (await _has(db, "official_project.manage") or await _has(db, "vendor.delivery.manage", d["operating_organization_id"])):
        raise HTTPException(403, "Insufficient permission")
    if await _has(db, "official_project.manage"):
        await require_permission(db, actor, "official_project.manage")
    if d["status"] != "submitted":
        raise HTTPException(409, "Only a delivery under review can be withdrawn")
    try:
        async with db.transaction():
            await db.execute("update public.enterprise_deliveries set status='withdrawn',withdraw_reason=$2 where id=$1::uuid", delivery_id, payload.reason.strip())
    except DB_ERRORS as exc:
        raise _db_error(exc) from exc
    await _event(db, actor, d["project_id"], "official.delivery.withdrawn", "delivery", d["id"], {"reason": payload.reason})
    return {"id": d["id"], "status": "withdrawn"}


# ------------------------------------------------------------------------------------------------ enterprise portal
async def _enterprise_project(db, actor: Actor, project_id: UUID) -> dict:
    p = await _project(db, project_id)
    await require_permission(db, actor, "enterprise.project.read", p["organization_id"])
    return p


@router.get("/enterprise/projects/{project_id}/progress")
async def enterprise_progress(project_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    p = await _enterprise_project(db, actor, project_id)
    milestones = [_row(r) for r in await db.fetch("""select id,sequence,title,amount_minor,due_date,status,status_reason from public.official_project_milestones
      where project_id=$1::uuid order by sequence""", project_id)]
    progress = _loads(await db.fetchval("select public.official_production_progress($1::uuid)", project_id), {}) or {}
    invoices = await _invoices(db, p["id"])
    return {"project": {k: p[k] for k in ("id", "code", "title", "status", "currency", "budget_minor", "start_date", "end_date")},
            "milestones": milestones, "progress": progress,
            "billing": {"invoiced_minor": sum(int(i["total_minor"]) for i in invoices if i["status"] != "void"),
                        "paid_minor": sum(int(i["total_minor"]) for i in invoices if i["status"] == "paid"),
                        "overdue": sum(1 for i in invoices if i.get("overdue"))},
            "notice": "Aggregates only: EgvoX manages the workforce for this contract; individual contributors are not disclosed."}


@router.get("/enterprise/projects/{project_id}/deliveries")
async def enterprise_deliveries(project_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    p = await _enterprise_project(db, actor, project_id)
    items = [d for d in await _deliveries(db, p["id"]) if d["status"] != "withdrawn"]
    return {"items": items, "criteria": list(ACCEPTANCE_CRITERIA), "can_decide": await _has(db, "enterprise.delivery.accept", p["organization_id"])}


@router.post("/enterprise/deliveries/{delivery_id}/decision")
async def decide_delivery(delivery_id: UUID, payload: DeliveryDecisionInput, idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
                          actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    key = _require_key(idempotency_key)
    body = payload.model_dump()
    replay = await _replay(db, actor, "official.delivery.decision", str(delivery_id), key, body)
    if replay:
        return replay
    d = await db.fetchrow("select id::text,project_id::text,organization_id::text,status from public.enterprise_deliveries where id=$1::uuid", delivery_id)
    if not d:
        raise HTTPException(404, "Delivery not found")
    await require_permission(db, actor, "enterprise.delivery.accept", d["organization_id"])
    results = [r.model_dump() for r in payload.criteria_results]
    ok, msg = acceptance_ok(payload.decision, results)
    if not ok:
        raise HTTPException(422, msg)
    try:
        async with db.transaction():
            out = _loads(await db.fetchval("select public.official_decide_delivery($1::uuid,$2,$3::jsonb,$4)", delivery_id, payload.decision,
                                           json.dumps(results), payload.notes.strip()), {})
    except DB_ERRORS as exc:
        raise _db_error(exc) from exc
    rec = await _recipients(db, d["project_id"])
    code = await db.fetchval("select code from public.official_projects where id=$1::uuid", d["project_id"])
    await _notify(db, actor, rec.get("project_team", []) + rec.get("operating_delivery", []) + rec.get("finance", []), f"official.delivery.{payload.decision}",
                  "Enterprise accepted a delivery" if payload.decision == "accepted" else "Enterprise requested changes",
                  f"{code}" + ("" if payload.decision == "accepted" else f": {payload.notes.strip()[:400]}"), "enterprise_delivery", d["id"])
    response = {"id": d["id"], "status": payload.decision, "invoice_id": out.get("invoice_id"), "revenue_recognition_id": out.get("revenue_recognition_id")}
    await _remember(db, actor, "official.delivery.decision", str(delivery_id), key, body, response)
    return response


@router.post("/enterprise/deliveries/{delivery_id}/grants", status_code=201)
async def enterprise_grant(delivery_id: UUID, payload: GrantInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    d = await db.fetchrow("""select d.id::text,d.package_id::text,d.organization_id::text,d.status,d.project_id::text,k.title,k.version
      from public.enterprise_deliveries d join public.dataset_packages k on k.id=d.package_id where d.id=$1::uuid""", delivery_id)
    if not d:
        raise HTTPException(404, "Delivery not found")
    await require_permission(db, actor, "enterprise.delivery.accept", d["organization_id"])
    if d["status"] not in ("submitted", "accepted"):
        raise HTTPException(409, "Download access is granted for deliveries under review or accepted")
    try:
        async with db.transaction():
            gid = await db.fetchval("""insert into public.delivery_grants(package_id,grantee_user_id,granted_by,expires_at,max_downloads,transfer_basis)
              values($1::uuid,$2::uuid,$3::uuid,now()+make_interval(days=>$4),$5,$6) returning id::text""", d["package_id"], payload.grantee_user_id,
              actor.user_id, payload.expires_in_days, payload.max_downloads, payload.transfer_basis.strip() if payload.transfer_basis else None)
    except DB_ERRORS as exc:
        raise _db_error(exc) from exc
    await _event(db, actor, d["project_id"], "official.delivery.grant", "delivery", d["id"], {"grant_id": gid, "days": payload.expires_in_days})
    await _notify(db, actor, [str(payload.grantee_user_id)], "delivery.grant.created", "Dataset download access granted",
                  f"You can download {d['title']} v{d['version']} for {payload.expires_in_days} day(s).", "dataset_package", d["package_id"])
    return {"id": gid, "status": "active", "package_id": d["package_id"]}


@router.get("/enterprise/organizations/{organization_id}/members")
async def enterprise_members(organization_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    """Active members who can receive dataset download access (display names of the caller's own organization only)."""
    await require_permission(db, actor, "enterprise.delivery.accept", str(organization_id))
    rows = await db.fetch("""select m.user_id,p.display_name,m.role_id from public.organization_members m join public.profiles p on p.id=m.user_id
      where m.organization_id=$1::uuid and m.status='active' order by p.display_name""", organization_id)
    return {"items": [_row(r) for r in rows]}


# ---------------------------------------------------------------------------------------------------- reconciliation
@router.get("/official/projects/{project_id}/reconciliation")
async def project_reconciliation(project_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _platform_reader(db, actor)
    data = _loads(await db.fetchval("select public.official_production_reconciliation($1::uuid)", project_id), None)
    if data is None:
        raise HTTPException(404, "Official Project not found")
    return data


@router.get("/official/finance/reconciliation")
async def finance_reconciliation(actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _platform_reader(db, actor)
    ids = [r["id"] for r in await db.fetch("""select p.id from public.official_projects p where exists(select 1 from public.enterprise_invoices i where i.project_id=p.id)
      order by p.created_at desc limit 200""")]
    items = []
    for pid in ids:
        r = _loads(await db.fetchval("select public.official_production_reconciliation($1::uuid)", pid), None)
        if r:
            r.pop("invoices", None)
            items.append(r)
    totals: dict[str, dict[str, int]] = {}
    for r in items:
        t = totals.setdefault(r["currency"], {"invoiced_minor": 0, "paid_minor": 0, "funded_net_minor": 0, "committed_minor": 0, "revenue_recognized_minor": 0,
                                              "prepaid_unallocated_minor": 0})
        for k in t:
            t[k] += int(r.get(k) or 0)
    return {"items": items, "totals": totals, "unbalanced": sum(1 for r in items if not r.get("balanced")),
            "generated_at": datetime.now(timezone.utc).isoformat()}
