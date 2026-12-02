"""Phase 07 — Negotiation, Work Order & Contract Engine (fail-closed funding).

Binding offers are sent only after recruiter KYB, authorized-recruiter permission, candidate eligibility, a funds check
and a provider-confirmed reservation all pass. The default funding gateway is unconfigured, so sending fails closed with
recorded reasons until a Phase 08 provider adapter exists. Negotiation is structured: immutable offer versions,
typed clarifications, no free-form messaging.
"""
from __future__ import annotations

import hashlib

import asyncpg
import json
import secrets
from datetime import datetime, timedelta, timezone
from typing import Any, Literal
from uuid import UUID

from fastapi import APIRouter, Depends, Header, HTTPException, Query, Request
from fastapi.responses import JSONResponse
from pydantic import BaseModel, ConfigDict, Field, model_validator

from domains.contracts.fees import CommissionPolicy, compute_waterfall
from domains.contracts.funding import FundingGateway, get_funding_gateway
from domains.global_ops.rules import payment_region_for
from domains.payments.regions import CURRENCY_REGION, REGIONS
from domains.discovery.api.router import _active_policy, _evaluate_one, _loads, _project_for_discovery
from domains.freelancer.api.common import _contains_commercial_text
from shared.security import Actor, db_connection, rate_limit, require_actor, require_permission, require_recent_mfa

router = APIRouter(tags=["negotiation, work orders and contracts"])

PriceBasis = Literal["fixed", "hourly", "accepted_video_hour", "session", "task", "frame", "clip", "annotation_unit", "qa_unit", "project", "milestone"]
OFFER_OPEN = ("sent", "viewed")
FAIL_CLOSED_NOTICE = ("Binding offers require provider-settled Recruitment Balance in the organization's regional ledger "
                      "(Stripe/USD or Midtrans/IDR). Requirements are not met, so the offer stays in draft and nothing was reserved.")


# ---------------------------------------------------------------------------------------------- input contracts
class MilestoneInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    title: str = Field(min_length=2, max_length=200)
    due_at: datetime | None = None
    amount_minor: int = Field(ge=0, le=10**13)

    @model_validator(mode="after")
    def tz(self):
        if self.due_at and self.due_at.tzinfo is None:
            raise ValueError("Milestone dates must include a timezone")
        return self


class RightsTerms(BaseModel):
    model_config = ConfigDict(extra="forbid")
    license: str = Field(min_length=2, max_length=300)
    territory: str = Field(min_length=2, max_length=200)
    duration: str = Field(min_length=2, max_length=200)
    permitted_use: str = Field(min_length=2, max_length=1000)


class OfferTerms(BaseModel):
    """Full private offer terms (PRD §6.2). Prices are integer minor units; never visible publicly."""
    model_config = ConfigDict(extra="forbid")
    scope: str = Field(min_length=20, max_length=5000)
    deliverables: list[str] = Field(min_length=1, max_length=50)
    volume: float = Field(gt=0, le=10**9)
    units: str = Field(min_length=1, max_length=40)
    assumptions: str = Field(default="", max_length=3000)
    price_basis: PriceBasis
    currency: str = Field(pattern=r"^[A-Z]{3}$")
    freelancer_gross_minor: int = Field(gt=0, le=10**13)
    milestones: list[MilestoneInput] = Field(min_length=1, max_length=20)
    deadline: datetime
    sla_response_hours: int = Field(ge=1, le=720)
    revision_limit: int = Field(ge=0, le=20)
    acceptance_criteria: list[str] = Field(min_length=1, max_length=50)
    rights: RightsTerms
    consent_duties: str = Field(min_length=5, max_length=3000)
    cancellation_terms: str = Field(min_length=5, max_length=3000)
    dispute_terms: str = Field(min_length=5, max_length=3000)

    @model_validator(mode="after")
    def consistent(self):
        if self.deadline.tzinfo is None:
            raise ValueError("Deadline must include a timezone")
        if sum(m.amount_minor for m in self.milestones) != self.freelancer_gross_minor:
            raise ValueError("Milestone amounts must add up exactly to the freelancer gross amount")
        return self


class CreateOfferInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    freelancer_user_id: UUID
    terms: OfferTerms
    expires_in_days: int = Field(default=7, ge=1, le=30)


class ReviseOfferInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    terms: OfferTerms
    reason: str = Field(min_length=3, max_length=2000)


class CounterofferInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    freelancer_gross_minor: int | None = Field(default=None, gt=0, le=10**13)
    milestones: list[MilestoneInput] | None = Field(default=None, min_length=1, max_length=20)
    deadline: datetime | None = None
    volume: float | None = Field(default=None, gt=0, le=10**9)
    assumptions: str | None = Field(default=None, max_length=3000)
    revision_limit: int | None = Field(default=None, ge=0, le=20)
    reason: str = Field(min_length=5, max_length=2000)

    @model_validator(mode="after")
    def something_changes(self):
        if not (self.model_fields_set - {"reason"}):
            raise ValueError("A counteroffer must change at least one term")
        if self.deadline and self.deadline.tzinfo is None:
            raise ValueError("Deadline must include a timezone")
        return self


class DecisionInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    reason: str = Field(default="", max_length=2000)


class ClarificationInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    topic: Literal["scope", "specification", "deadline", "acceptance_criteria", "rights", "milestones", "data_security", "other"]
    question: str = Field(min_length=5, max_length=1000)


class ClarificationAnswer(BaseModel):
    model_config = ConfigDict(extra="forbid")
    answer: str = Field(min_length=1, max_length=2000)


class OpenRequestInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    acceptance_criteria: list[str] = Field(min_length=1, max_length=50)
    revision_limit: int = Field(default=2, ge=0, le=20)
    rights_terms: RightsTerms
    consent_responsibilities: str = Field(min_length=5, max_length=3000)
    data_security_terms: str = Field(min_length=5, max_length=3000)
    cancellation_terms: str = Field(min_length=5, max_length=3000)
    offer_expiry_days: int = Field(default=7, ge=1, le=30)

    @model_validator(mode="after")
    def no_prices(self):
        if _contains_commercial_text([self.acceptance_criteria, self.consent_responsibilities, self.data_security_terms]):
            raise ValueError("Recruitment request terms cannot contain prices; commercial terms belong in private offers")
        return self


class ChangeRequestInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    change_type: Literal["scope", "deadline", "milestones", "volume", "acceptance_criteria", "other"]
    scope: str | None = Field(default=None, min_length=20, max_length=5000)
    deadline: datetime | None = None
    milestones: list[MilestoneInput] | None = Field(default=None, min_length=1, max_length=20)
    volume: float | None = Field(default=None, gt=0, le=10**9)
    acceptance_criteria: list[str] | None = Field(default=None, min_length=1, max_length=50)
    reason: str = Field(min_length=5, max_length=2000)

    @model_validator(mode="after")
    def changes(self):
        if not (self.model_fields_set - {"change_type", "reason"}):
            raise ValueError("A Change Request must propose at least one term change")
        if self.deadline and self.deadline.tzinfo is None:
            raise ValueError("Deadline must include a timezone")
        return self


class ChangeDecisionInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    decision: Literal["accept", "reject", "withdraw"]
    reason: str = Field(default="", max_length=2000)


class CommissionPolicyInput(BaseModel):
    """Freelancer-borne fee schedule (ADR-0003): service + admin + transaction fees, plus statutory withholding."""
    model_config = ConfigDict(extra="forbid")
    currency: Literal["USD", "IDR"]
    service_fee_bps: int = Field(ge=0, le=5000)
    admin_fee_bps: int = Field(default=0, ge=0, le=2000)
    admin_fee_fixed_minor: int = Field(default=0, ge=0, le=10**10)
    transaction_fee_bps: int = Field(default=0, ge=0, le=2000)
    transaction_fee_fixed_minor: int = Field(default=0, ge=0, le=10**10)
    withholding_bps: int = Field(default=0, ge=0, le=5000)
    description: str = Field(min_length=10, max_length=2000)


# ---------------------------------------------------------------------------------------------- pure helpers
def apply_counter(terms: dict, counter: CounterofferInput) -> tuple[dict, list[str]]:
    updated = {k: v for k, v in json.loads(json.dumps(terms)).items() if k != "expires_in_days"}
    changed: list[str] = []
    for key in ("freelancer_gross_minor", "volume", "assumptions", "revision_limit"):
        value = getattr(counter, key)
        if key in counter.model_fields_set and value is not None and updated.get(key) != value:
            updated[key] = value
            changed.append(key)
    if counter.deadline is not None:
        updated["deadline"] = counter.deadline.isoformat()
        changed.append("deadline")
    if counter.milestones is not None:
        updated["milestones"] = [m.model_dump(mode="json") for m in counter.milestones]
        changed.append("milestones")
    elif "freelancer_gross_minor" in changed:
        raise ValueError("Changing the gross amount requires an updated milestone schedule")
    validated = OfferTerms.model_validate(updated)  # re-validates milestone totals and dates
    return validated.model_dump(mode="json"), changed


def changed_fields(old: dict, new: dict) -> list[str]:
    return sorted(k for k in set(old) | set(new) if old.get(k) != new.get(k))


def terms_sha256(terms: dict, waterfall: dict) -> str:
    canonical = json.dumps({"terms": terms, "fees": waterfall}, sort_keys=True, separators=(",", ":"))
    return hashlib.sha256(canonical.encode()).hexdigest()


def _hash(value: str) -> str:
    return hashlib.sha256(value.encode()).hexdigest()


def _require_key(key: str | None) -> str:
    import re
    if not key or not re.fullmatch(r"[A-Za-z0-9._:-]{8,128}", key):
        raise HTTPException(428, "A valid Idempotency-Key header is required")
    return key


async def _replay(db, actor: Actor, command: str, resource_id: str, key: str, payload: dict) -> dict | None:
    row = await db.fetchrow("""select request_hash,response from public.command_idempotency
      where actor_user_id=$1::uuid and command=$2 and key_hash=$3""", actor.user_id, command, _hash(key))
    if not row:
        return None
    if row["request_hash"] != _hash(json.dumps({"r": resource_id, "p": payload}, sort_keys=True, default=str)):
        raise HTTPException(409, "Idempotency-Key was already used for a different request")
    return _loads(row["response"], {})


async def _remember(db, actor: Actor, command: str, resource_id: str, key: str, payload: dict, response: dict) -> None:
    await db.execute("""insert into public.command_idempotency(actor_user_id,command,resource_id,key_hash,request_hash,response)
      values($1::uuid,$2,$3::uuid,$4,$5,$6::jsonb) on conflict do nothing""", actor.user_id, command, resource_id, _hash(key),
      _hash(json.dumps({"r": resource_id, "p": payload}, sort_keys=True, default=str)), json.dumps(response, default=str))


def _fail(status: int, message: str, details: dict, request: Request) -> JSONResponse:
    """Return (not raise) so recorded eligibility/reservation evidence commits with the transaction."""
    return JSONResponse(status_code=status, content={"error": {"code": "FAIL_CLOSED", "message": message, "details": details},
                                                      "request_id": getattr(request.state, "request_id", None)})


async def _notify(db, recipient: str, event_type: str, title: str, body: str, resource_type: str, resource_id: str, actor_id: str):
    await db.execute("""insert into public.notifications(recipient_user_id,event_type,title,body,resource_type,resource_id,actor_user_id)
      values($1::uuid,$2,$3,$4,$5,$6::uuid,$7::uuid)""", recipient, event_type, title, body, resource_type, resource_id, actor_id)


async def _audit(db, action: str, target_type: str, target_id: str, metadata: dict) -> None:
    await db.execute("select public.write_phase07_audit_event($1,$2,$3::uuid,$4::jsonb)", action, target_type, target_id, json.dumps(metadata, default=str))


async def _policy(db, currency: str) -> CommissionPolicy:
    row = await db.fetchrow("""select version,currency,platform_fee_bps,platform_fee_payer,processing_fee_bps,withholding_bps,fee_model,
      admin_fee_bps,admin_fee_fixed_minor,transaction_fee_bps,transaction_fee_fixed_minor,region
      from public.commission_policies where currency=$1 and fee_model='freelancer_borne_v2' order by version desc limit 1""", currency)
    if not row:
        raise HTTPException(409, f"No freelancer-borne fee policy is configured for {currency}. A platform finance "
                                 "administrator must publish one before offers can be prepared.")
    return CommissionPolicy(row["version"], row["currency"].strip(), row["platform_fee_bps"], row["platform_fee_payer"],
                            row["processing_fee_bps"], row["withholding_bps"], row["fee_model"], row["admin_fee_bps"],
                            int(row["admin_fee_fixed_minor"]), row["transaction_fee_bps"], int(row["transaction_fee_fixed_minor"]), row["region"])


async def _request(db, actor: Actor, request_id: UUID, permission: str, lock: bool = False) -> dict:
    row = await db.fetchrow("select * from public.recruitment_requests where id=$1::uuid" + (" for update" if lock else ""), request_id)
    if not row:
        raise HTTPException(404, "Recruitment request not found")
    await require_permission(db, actor, permission, str(row["organization_id"]))
    out = dict(row)
    for key in ("id", "organization_id", "project_id", "created_by", "opened_by"):
        if out.get(key) is not None:
            out[key] = str(out[key])
    return out


async def _offer(db, offer_id: UUID, lock: bool = False) -> dict:
    row = await db.fetchrow("""select o.*,p.title project_title,org.legal_name vendor_name from public.offers o
      join public.project_listings p on p.id=o.project_id join public.organizations org on org.id=o.organization_id
      where o.id=$1::uuid""" + (" for update of o" if lock else ""), offer_id)
    if not row:
        raise HTTPException(404, "Offer not found")
    out = dict(row)
    for key in ("id", "request_id", "organization_id", "project_id", "freelancer_user_id", "listing_id", "created_by"):
        out[key] = str(out[key])
    out["currency"] = out["currency"].strip()
    if out["status"] in OFFER_OPEN and out["expires_at"] and out["expires_at"] <= datetime.now(timezone.utc):
        out["effective_status"] = "expired"
    else:
        out["effective_status"] = out["status"]
    return out


async def _party(db, actor: Actor, offer: dict) -> str:
    role = await db.fetchval("select public.offer_party_role($1::uuid)", offer["id"])
    if role is None:
        raise HTTPException(404, "Offer not found")
    if role == "recruiter":
        await require_permission(db, actor, "vendor.offer.manage", offer["organization_id"])
    else:
        await require_permission(db, actor, "freelancer.offer.respond")
    return role


async def _latest_version(db, offer_id: str) -> dict:
    row = await db.fetchrow("select * from public.offer_versions where offer_id=$1::uuid order by version_number desc limit 1", offer_id)
    out = dict(row)
    out["terms"] = _loads(out["terms"], {})
    out["currency"] = out["currency"].strip()
    return out


async def _insert_version(db, offer_id: str, number: int, actor: Actor, role: str, action: str, terms: dict, changed: list[str],
                          reason: str, policy: CommissionPolicy) -> dict:
    fees = compute_waterfall(int(terms["freelancer_gross_minor"]), policy)
    await db.execute("""insert into public.offer_versions(offer_id,version_number,author_user_id,author_role,action,terms,changed_fields,reason,
        currency,commission_policy_version,freelancer_gross_minor,platform_fee_minor,platform_fee_payer,processing_fee_minor,withholding_minor,
        recruiter_total_minor,freelancer_net_minor,admin_fee_minor,transaction_fee_minor)
      values($1::uuid,$2,$3::uuid,$4,$5,$6::jsonb,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18,$19)""",
      offer_id, number, actor.user_id, role, action, json.dumps(terms), changed, reason, fees.currency, fees.commission_policy_version,
      fees.freelancer_gross_minor, fees.platform_fee_minor, fees.platform_fee_payer, fees.processing_fee_minor, fees.withholding_minor,
      fees.recruiter_total_minor, fees.freelancer_net_minor, fees.admin_fee_minor, fees.transaction_fee_minor)
    return fees.as_dict()


async def _event(db, offer_id: str, version: int, actor: Actor, event: str, reason: str = "") -> None:
    await db.execute("insert into public.offer_events(offer_id,version_number,actor_user_id,event,reason) values($1::uuid,$2,$3::uuid,$4,$5)",
                     offer_id, version, actor.user_id, event, reason[:2000])


async def _reserved_total(db, offer_id: str) -> int:
    return int(await db.fetchval("select coalesce(public.offer_reserved_minor($1::uuid),0)", offer_id))


async def _funding_gate(db, actor: Actor, offer: dict, version: dict, gateway: FundingGateway, idempotency_key: str) -> list[str]:
    """Run recruiter eligibility + funds check + incremental reservation. Records evidence; returns failure reasons."""
    reasons: list[str] = []
    org = await db.fetchrow("""select verification_status,catalog_publishing_enabled,verification_expires_at from public.organizations
      where id=$1::uuid""", offer["organization_id"])
    now = datetime.now(timezone.utc)
    kyb = bool(org and org["verification_status"] == "approved" and org["catalog_publishing_enabled"]
               and (org["verification_expires_at"] is None or org["verification_expires_at"] > now))
    if not kyb:
        reasons.append("recruiter_kyb_not_valid")
    authorized = bool(await db.fetchval("select public.has_permission('vendor.offer.send',$1::uuid)", offer["organization_id"]))
    if not authorized:
        reasons.append("recruiter_not_authorized")
    project = await _project_for_discovery(db, actor, UUID(offer["project_id"]), "vendor.offer.manage")
    _, evaluation = await _evaluate_one(db, project, UUID(offer["listing_id"]), await _active_policy(db))
    if not evaluation.eligible:
        reasons.extend("candidate_" + r for r in evaluation.reasons)
    required = int(version["recruiter_total_minor"]) - await _reserved_total(db, offer["id"])
    funds_status = "not_checked"
    if required > 0 and not reasons:
        check = await gateway.check_available(offer["organization_id"], version["currency"], required)
        funds_status = check.status
        if check.status != "sufficient":
            reasons.append("funds_" + check.status)
    elif required <= 0:
        funds_status = "sufficient"
    await db.execute("""insert into public.recruitment_eligibility_checks(organization_id,offer_id,request_id,checked_by,kyb_passed,authorized_recruiter,
        candidate_eligible,funds_status,required_minor,currency,result,reasons)
      values($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5,$6,$7,$8,$9,$10,$11,$12)""",
      offer["organization_id"], offer["id"], offer["request_id"], actor.user_id, kyb, authorized, evaluation.eligible, funds_status,
      max(required, 0), version["currency"], "failed" if reasons else "passed", reasons)
    if reasons:
        event = "funds_check_failed" if any(r.startswith("funds_") for r in reasons) else "eligibility_failed"
        await _event(db, offer["id"], version["version_number"], actor, event, ",".join(reasons))
        return reasons
    if required > 0:
        result = await gateway.reserve(offer["organization_id"], version["currency"], required, idempotency_key, reference_id=offer["id"])
        confirmed = result.status in ("reserved", "authorized") and result.provider != "none" and result.provider_reference
        await db.execute("""insert into public.fund_reservations(organization_id,offer_id,offer_version,currency,amount_minor,status,provider,
            provider_reference,idempotency_key_hash,failure_reason,created_by) values($1::uuid,$2::uuid,$3,$4,$5,$6,$7,$8,$9,$10,$11::uuid)
          on conflict(idempotency_key_hash) do nothing""",
          offer["organization_id"], offer["id"], version["version_number"], version["currency"], required,
          result.status if confirmed else "failed", result.provider, result.provider_reference if confirmed else None,
          _hash(f"{offer['id']}:{version['version_number']}:{idempotency_key}"),
          None if confirmed else (result.failure_reason or "reservation_not_confirmed"), actor.user_id)
        if not confirmed:
            reasons.append("reservation_" + (result.failure_reason or "not_confirmed"))
            await _event(db, offer["id"], version["version_number"], actor, "reservation_failed", ",".join(reasons))
    return reasons


def _offer_out(offer: dict, version: dict | None = None) -> dict:
    out = {k: offer[k] for k in ("id", "request_id", "organization_id", "project_id", "freelancer_user_id", "listing_id", "offer_type",
                                  "current_version", "currency", "commission_policy_version", "sent_at", "viewed_at", "decided_at",
                                  "expires_at", "created_at", "updated_at", "project_title", "vendor_name")}
    out["status"] = offer["effective_status"]
    if version:
        out["latest_version"] = {k: version[k] for k in ("version_number", "author_role", "action", "terms", "changed_fields", "reason",
            "currency", "freelancer_gross_minor", "platform_fee_minor", "platform_fee_payer", "processing_fee_minor", "withholding_minor",
            "recruiter_total_minor", "freelancer_net_minor", "admin_fee_minor", "transaction_fee_minor", "created_at")}
    return out


# ---------------------------------------------------------------------------------------------- funding & policy
@router.get("/vendor/organizations/{organization_id}/recruitment-funding")
async def recruitment_funding(organization_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    """Funding readiness for binding offers in the organization's server-bound payment region (ADR-0003)."""
    from domains.payments import ledger
    from domains.payments.providers import provider_configured

    await require_permission(db, actor, "vendor.offer.manage", str(organization_id))
    profile_region = await db.fetchval("select region from public.billing_profiles where organization_id=$1::uuid", organization_id)
    country = await db.fetchval("select country_code from public.organizations where id=$1::uuid", organization_id)
    region = profile_region or await payment_region_for(db, country)
    if region is None:
        raise HTTPException(409, "Billing is not available for this organization country")
    cfg = REGIONS[region]
    available = (await ledger.balances(db, region, "organization", str(organization_id))).get("recruiter_available", 0) if profile_region else 0
    configured = provider_configured(region)
    return {"region": region, "provider": cfg.provider, "currency": cfg.currency, "provider_configured": configured,
            "billing_profile": bool(profile_region), "available_minor": available,
            "notice": None if configured and available > 0 else ("Fund the Recruitment Balance through " + cfg.provider.title() + " before sending binding offers."
                      if configured else cfg.provider.title() + " is not configured for this region yet; binding offers stay blocked.")}


@router.get("/commission-policies/current")
async def current_commission_policy(currency: str = Query(pattern=r"^[A-Z]{3}$"), actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    row = await db.fetchrow("""select version,currency,region,fee_model,platform_fee_bps as service_fee_bps,platform_fee_payer as fee_payer,
      admin_fee_bps,admin_fee_fixed_minor,transaction_fee_bps,transaction_fee_fixed_minor,withholding_bps,description,created_at
      from public.commission_policies where currency=$1 order by version desc limit 1""", currency)
    if not row:
        return {"policy": None}
    policy = {**dict(row), "currency": row["currency"].strip()}
    # Only the freelancer-borne schedule (ADR-0003) can price new offers; older versions are shown as superseded.
    return {"policy": policy, "usable": row["fee_model"] == "freelancer_borne_v2"}


@router.post("/admin/commission-policies", status_code=201)
async def publish_commission_policy(payload: CommissionPolicyInput, _rate=Depends(rate_limit("admin.commission_policy", 20, 3600)),
                                    actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "commission.policy.manage")
    require_recent_mfa(actor)
    version = int(await db.fetchval("select coalesce(max(version),0)+1 from public.commission_policies"))
    region = CURRENCY_REGION[payload.currency]
    await db.execute("""insert into public.commission_policies(version,currency,platform_fee_bps,platform_fee_payer,processing_fee_bps,withholding_bps,
        description,created_by,region,fee_model,admin_fee_bps,admin_fee_fixed_minor,transaction_fee_bps,transaction_fee_fixed_minor)
        values($1,$2,$3,'freelancer',0,$4,$5,$6::uuid,$7,'freelancer_borne_v2',$8,$9,$10,$11)""", version, payload.currency, payload.service_fee_bps,
        payload.withholding_bps, payload.description, actor.user_id, region, payload.admin_fee_bps, payload.admin_fee_fixed_minor,
        payload.transaction_fee_bps, payload.transaction_fee_fixed_minor)
    await db.execute("select public.write_phase07_audit_event('finance.commission_policy_published','commission_policy',$1::uuid,$2::jsonb)",
                     str(UUID(int=version)), json.dumps(payload.model_dump()))
    return {"version": version, "region": region, "fee_payer": "freelancer", **payload.model_dump()}


# ---------------------------------------------------------------------------------------------- recruitment requests
@router.post("/recruitment/requests/{request_id}/open")
async def open_request(request_id: UUID, payload: OpenRequestInput, _rate=Depends(rate_limit("vendor.recruitment_request_write", 30, 3600)),
                       actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    async with db.transaction():
        req = await _request(db, actor, request_id, "vendor.offer.manage", lock=True)
        if req["status"] != "draft":
            raise HTTPException(409, "Only draft recruitment requests can be opened")
        org = await db.fetchrow("select verification_status,catalog_publishing_enabled,verification_expires_at from public.organizations where id=$1::uuid", req["organization_id"])
        if not org or org["verification_status"] != "approved" or not org["catalog_publishing_enabled"] or (
                org["verification_expires_at"] and org["verification_expires_at"] <= datetime.now(timezone.utc)):
            raise HTTPException(403, "Valid approved Vendor KYB is required to open a recruitment request")
        await db.execute("""update public.recruitment_requests set status='open',acceptance_criteria=$2::jsonb,revision_limit=$3,rights_terms=$4::jsonb,
            consent_responsibilities=$5,data_security_terms=$6,cancellation_terms=$7,offer_expiry_days=$8,opened_at=now(),opened_by=$9::uuid,updated_at=now()
          where id=$1::uuid""", request_id, json.dumps(payload.acceptance_criteria), payload.revision_limit, json.dumps(payload.rights_terms.model_dump()),
          payload.consent_responsibilities, payload.data_security_terms, payload.cancellation_terms, payload.offer_expiry_days, actor.user_id)
        await _audit(db, "recruitment.request_opened", "recruitment_request", req["id"], {})
    return {"id": req["id"], "status": "open"}


@router.post("/recruitment/requests/{request_id}/close")
async def close_request(request_id: UUID, payload: DecisionInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    async with db.transaction():
        req = await _request(db, actor, request_id, "vendor.offer.manage", lock=True)
        if req["status"] not in {"open", "offer_preparation", "partially_filled", "filled"}:
            raise HTTPException(409, "Recruitment request cannot be closed in its current state")
        open_offers = await db.fetchval("select count(*) from public.offers where request_id=$1::uuid and status in ('sent','viewed','countered')", request_id)
        if open_offers:
            raise HTTPException(409, "Withdraw or resolve open offers before closing the request")
        await db.execute("update public.recruitment_requests set status='closed',updated_at=now() where id=$1::uuid", request_id)
        await _audit(db, "recruitment.request_closed", "recruitment_request", req["id"], {"reason": payload.reason})
    return {"id": req["id"], "status": "closed"}


# ---------------------------------------------------------------------------------------------- offers
@router.post("/recruitment/requests/{request_id}/offers", status_code=201)
async def create_offer(request_id: UUID, payload: CreateOfferInput, _rate=Depends(rate_limit("vendor.offer_write", 60, 3600)),
                       actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    async with db.transaction():
        req = await _request(db, actor, request_id, "vendor.offer.manage", lock=True)
        if req["status"] not in {"open", "offer_preparation", "partially_filled"}:
            raise HTTPException(409, "Open the recruitment request before preparing offers")
        cand = await db.fetchrow("""select listing_id::text from public.recruitment_request_candidates where request_id=$1::uuid and freelancer_user_id=$2::uuid""",
                                 request_id, payload.freelancer_user_id)
        if not cand:
            raise HTTPException(422, "Offers can only be prepared for candidates on this recruitment request")
        if payload.terms.deadline <= datetime.now(timezone.utc):
            raise HTTPException(422, "Offer deadline must be in the future")
        profile_region = await db.fetchval("select region from public.billing_profiles where organization_id=$1::uuid", req["organization_id"])
        org_country = await db.fetchval("select country_code from public.organizations where id=$1::uuid", req["organization_id"])
        expected_region = profile_region or await payment_region_for(db, org_country)
        if expected_region is None:
            raise HTTPException(409, "Billing is not available for this organization country")
        if REGIONS[expected_region].currency != payload.terms.currency:
            raise HTTPException(422, f"This organization transacts in the {expected_region} region; offers must be in {REGIONS[expected_region].currency}.")
        policy = await _policy(db, payload.terms.currency)
        row = await db.fetchrow("""insert into public.offers(request_id,organization_id,project_id,freelancer_user_id,listing_id,currency,
            commission_policy_version,created_by) values($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid,$6,$7,$8::uuid)
          on conflict do nothing returning id::text""", request_id, req["organization_id"], req["project_id"], payload.freelancer_user_id,
          cand["listing_id"], payload.terms.currency, policy.version, actor.user_id)
        if not row:
            raise HTTPException(409, "An open offer already exists for this candidate")
        terms = payload.terms.model_dump(mode="json")
        terms["expires_in_days"] = payload.expires_in_days
        fees = await _insert_version(db, row["id"], 1, actor, "recruiter", "created", terms, [], "", policy)
        await _event(db, row["id"], 1, actor, "created")
        if req["status"] == "open":
            await db.execute("update public.recruitment_requests set status='offer_preparation',updated_at=now() where id=$1::uuid", request_id)
        await _audit(db, "recruitment.offer_created", "offer", row["id"], {"request_id": str(request_id), "version": 1})
    return {"id": row["id"], "status": "draft", "version": 1, "fees": fees}


@router.get("/recruitment/offers")
async def list_offers(organization_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "vendor.offer.manage", str(organization_id))
    rows = await db.fetch("""select o.id from public.offers o where o.organization_id=$1::uuid order by o.updated_at desc limit 200""", organization_id)
    items = []
    for r in rows:
        offer = await _offer(db, r["id"])
        items.append(_offer_out(offer, await _latest_version(db, offer["id"])))
    return {"items": items}


@router.get("/recruitment/inbox")
async def recruitment_inbox(actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "freelancer.offer.respond")
    rows = await db.fetch("""select id from public.offers where freelancer_user_id=$1::uuid and status<>'draft' order by updated_at desc limit 200""", actor.user_id)
    items = []
    for r in rows:
        offer = await _offer(db, r["id"])
        items.append(_offer_out(offer, await _latest_version(db, offer["id"])))
    return {"items": items}


@router.get("/recruitment/offers/{offer_id}")
async def get_offer(offer_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    offer = await _offer(db, offer_id, lock=True)
    role = await _party(db, actor, offer)
    if offer["status"] in OFFER_OPEN and offer["effective_status"] == "expired":
        await db.execute("update public.offers set status='expired',decided_at=now(),updated_at=now() where id=$1::uuid", offer["id"])
        await db.fetchval("select public.transition_offer_reservations($1::uuid,'release')", offer["id"])
        await _event(db, offer["id"], offer["current_version"], actor, "expired")
        offer = await _offer(db, offer_id)
    if role == "freelancer" and offer["status"] == "sent" and offer["effective_status"] == "sent":
        await db.execute("update public.offers set status='viewed',viewed_at=now(),updated_at=now() where id=$1::uuid", offer["id"])
        await _event(db, offer["id"], offer["current_version"], actor, "viewed")
        await _notify(db, offer["created_by"], "recruitment.offer_viewed", "Offer viewed", f"The candidate viewed your offer for {offer['project_title']}.",
                      "offer", offer["id"], actor.user_id)
        offer = await _offer(db, offer_id)
    clar = await db.fetch("""select id::text,offer_version,asked_role,topic,question,answer,status,created_at,answered_at
      from public.structured_clarifications where offer_id=$1::uuid order by created_at""", offer_id)
    agreement = await db.fetchrow("select id::text,status from public.agreements where offer_id=$1::uuid", offer_id)
    out = _offer_out(offer, await _latest_version(db, offer["id"]))
    out.update({"viewer_role": role, "clarifications": [dict(c) for c in clar], "agreement": dict(agreement) if agreement else None})
    if role == "recruiter":
        checks = await db.fetch("""select result,reasons,funds_status,required_minor,currency,created_at from public.recruitment_eligibility_checks
          where offer_id=$1::uuid order by created_at desc limit 5""", offer_id)
        out["eligibility_checks"] = [{**dict(c), "currency": (c["currency"] or "").strip() or None} for c in checks]
        out["reserved_minor"] = await _reserved_total(db, offer["id"])
    return out


@router.get("/recruitment/offers/{offer_id}/versions")
async def offer_versions(offer_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    offer = await _offer(db, offer_id)
    await _party(db, actor, offer)
    rows = await db.fetch("select * from public.offer_versions where offer_id=$1::uuid order by version_number", offer_id)
    items = []
    for r in rows:
        item = dict(r)
        item["terms"] = _loads(item["terms"], {})
        item["currency"] = item["currency"].strip()
        for key in ("id", "offer_id", "author_user_id"):
            item[key] = str(item[key])
        items.append(item)
    return {"items": items}


@router.post("/recruitment/offers/{offer_id}/revise")
async def revise_offer(offer_id: UUID, payload: ReviseOfferInput, _rate=Depends(rate_limit("vendor.offer_write", 60, 3600)),
                       actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    async with db.transaction():
        offer = await _offer(db, offer_id, lock=True)
        if await _party(db, actor, offer) != "recruiter":
            raise HTTPException(403, "Only the recruiter can revise offer terms")
        if offer["status"] not in {"draft", "countered"}:
            raise HTTPException(409, "Offers can be revised only while in draft or after a counteroffer")
        if payload.terms.currency != offer["currency"]:
            raise HTTPException(422, "Offer currency cannot change")
        latest = await _latest_version(db, offer["id"])
        terms = payload.terms.model_dump(mode="json")
        terms["expires_in_days"] = latest["terms"].get("expires_in_days", 7)
        policy = await _policy(db, offer["currency"])
        number = int(offer["current_version"]) + 1
        fees = await _insert_version(db, offer["id"], number, actor, "recruiter", "revised", terms, changed_fields(latest["terms"], terms), payload.reason, policy)
        await db.execute("update public.offers set current_version=$2,status='draft',commission_policy_version=$3,updated_at=now() where id=$1::uuid",
                         offer["id"], number, policy.version)
        await _event(db, offer["id"], number, actor, "revised", payload.reason)
        await _audit(db, "recruitment.offer_revised", "offer", offer["id"], {"version": number})
    return {"id": offer["id"], "status": "draft", "version": number, "fees": fees}


@router.post("/recruitment/offers/{offer_id}/send")
async def send_offer(offer_id: UUID, request: Request, idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
                     _rate=Depends(rate_limit("vendor.offer_send", 30, 3600)), actor: Actor = Depends(require_actor),
                     db=Depends(db_connection), gateway: FundingGateway = Depends(get_funding_gateway)):
    key = _require_key(idempotency_key)
    offer = await _offer(db, offer_id, lock=True)
    if await _party(db, actor, offer) != "recruiter":
        raise HTTPException(403, "Only the recruiter can send offers")
    replay = await _replay(db, actor, "offer.send", offer["id"], key, {})
    if replay:
        return replay
    await require_permission(db, actor, "vendor.offer.send", offer["organization_id"])
    if offer["status"] != "draft":
        raise HTTPException(409, "Only draft offers can be sent")
    version = await _latest_version(db, offer["id"])
    reasons = await _funding_gate(db, actor, offer, version, gateway, key)
    if reasons:
        provider_missing = any("provider_not_configured" in r or "adapter_not_implemented" in r for r in reasons)
        return _fail(409, FAIL_CLOSED_NOTICE if provider_missing else "Binding offer requirements are not met; nothing was sent.",
                     {"reasons": reasons, "offer_status": "draft"}, request)
    expires = datetime.now(timezone.utc) + timedelta(days=int(version["terms"].get("expires_in_days", 7)))
    await db.execute("update public.offers set status='sent',sent_at=now(),expires_at=$2,updated_at=now() where id=$1::uuid", offer["id"], expires)
    await _event(db, offer["id"], version["version_number"], actor, "sent")
    await db.execute("""update public.project_applications a set status='offer_pending',updated_at=now() from public.project_shortlist_entries e
      join public.recruitment_request_candidates c on c.shortlist_entry_id=e.id where c.request_id=$1::uuid and c.freelancer_user_id=$2::uuid
      and a.id=e.application_id and a.status in ('shortlisted','screening_invited','qualified')""", offer["request_id"], offer["freelancer_user_id"])
    await _notify(db, offer["freelancer_user_id"], "recruitment.offer_received", "Private recruitment offer",
                  f"You received a private offer for {offer['project_title']}.", "offer", offer["id"], actor.user_id)
    await _audit(db, "recruitment.offer_sent", "offer", offer["id"], {"version": version["version_number"]})
    response = {"id": offer["id"], "status": "sent", "version": version["version_number"], "expires_at": expires.isoformat()}
    await _remember(db, actor, "offer.send", offer["id"], key, {}, response)
    return response


@router.post("/recruitment/offers/{offer_id}/counteroffers")
async def counteroffer(offer_id: UUID, payload: CounterofferInput, _rate=Depends(rate_limit("freelancer.offer_respond", 60, 3600)),
                       actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    async with db.transaction():
        offer = await _offer(db, offer_id, lock=True)
        if await _party(db, actor, offer) != "freelancer":
            raise HTTPException(403, "Only the invited freelancer can submit a counteroffer")
        if offer["effective_status"] not in OFFER_OPEN:
            raise HTTPException(409, "This offer is not open for counteroffers")
        latest = await _latest_version(db, offer["id"])
        try:
            terms, changed = apply_counter(latest["terms"], payload)
        except ValueError as exc:
            raise HTTPException(422, str(exc)) from exc
        terms["expires_in_days"] = latest["terms"].get("expires_in_days", 7)
        policy = await _policy(db, offer["currency"])
        number = int(offer["current_version"]) + 1
        fees = await _insert_version(db, offer["id"], number, actor, "freelancer", "countered", terms, changed, payload.reason, policy)
        await db.execute("update public.offers set status='countered',current_version=$2,updated_at=now() where id=$1::uuid", offer["id"], number)
        await _event(db, offer["id"], number, actor, "countered", payload.reason)
        await _notify(db, offer["created_by"], "recruitment.offer_countered", "Counteroffer received",
                      f"The candidate proposed changes to your offer for {offer['project_title']}.", "offer", offer["id"], actor.user_id)
        await _audit(db, "recruitment.offer_countered", "offer", offer["id"], {"version": number, "changed": changed})
    return {"id": offer["id"], "status": "countered", "version": number, "changed_fields": changed, "fees": fees}


async def _create_agreement(db, offer: dict, version: dict) -> str:
    fees = {k: version[k] for k in ("currency", "freelancer_gross_minor", "platform_fee_minor", "platform_fee_payer", "processing_fee_minor",
                                    "withholding_minor", "recruiter_total_minor", "freelancer_net_minor", "admin_fee_minor", "transaction_fee_minor")}
    return await db.fetchval("""insert into public.agreements(offer_id,offer_version,organization_id,freelancer_user_id,terms_sha256)
      values($1::uuid,$2,$3::uuid,$4::uuid,$5) returning id::text""", offer["id"], version["version_number"], offer["organization_id"],
      offer["freelancer_user_id"], terms_sha256(version["terms"], fees))


@router.post("/recruitment/offers/{offer_id}/accept")
async def accept_offer(offer_id: UUID, request: Request, idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
                       _rate=Depends(rate_limit("recruitment.offer_accept", 30, 3600)), actor: Actor = Depends(require_actor),
                       db=Depends(db_connection), gateway: FundingGateway = Depends(get_funding_gateway)):
    key = _require_key(idempotency_key)
    offer = await _offer(db, offer_id, lock=True)
    role = await _party(db, actor, offer)
    replay = await _replay(db, actor, "offer.accept", offer["id"], key, {})
    if replay:
        return replay
    version = await _latest_version(db, offer["id"])
    if role == "freelancer":
        if offer["effective_status"] not in OFFER_OPEN or version["author_role"] != "recruiter":
            raise HTTPException(409, "Only an open recruiter offer can be accepted by the freelancer")
        if await _reserved_total(db, offer["id"]) < int(version["recruiter_total_minor"]):
            return _fail(409, "The recruiter's funds reservation does not cover this offer; it cannot be accepted.",
                         {"reasons": ["reservation_insufficient"]}, request)
    else:
        await require_permission(db, actor, "vendor.offer.send", offer["organization_id"])
        if offer["status"] != "countered" or version["author_role"] != "freelancer":
            raise HTTPException(409, "The recruiter can accept only a pending counteroffer")
        reasons = await _funding_gate(db, actor, offer, version, gateway, key)
        if reasons:
            return _fail(409, FAIL_CLOSED_NOTICE if any("provider" in r for r in reasons) else "Counteroffer cannot be accepted; funding requirements are not met.",
                         {"reasons": reasons, "offer_status": "countered"}, request)
    await db.execute("update public.offers set status='accepted',decided_at=now(),updated_at=now() where id=$1::uuid", offer["id"])
    await _event(db, offer["id"], version["version_number"], actor, "accepted")
    agreement_id = await _create_agreement(db, offer, version)
    await db.execute("update public.recruitment_requests set status='partially_filled',updated_at=now() where id=$1::uuid and status in ('open','offer_preparation')", offer["request_id"])
    other = offer["created_by"] if role == "freelancer" else offer["freelancer_user_id"]
    await _notify(db, other, "recruitment.offer_accepted", "Offer accepted", "The offer was accepted. Confirm the agreement to create the Work Order.",
                  "agreement", agreement_id, actor.user_id)
    await _audit(db, "recruitment.offer_accepted", "offer", offer["id"], {"version": version["version_number"], "agreement_id": agreement_id})
    response = {"id": offer["id"], "status": "accepted", "agreement_id": agreement_id}
    await _remember(db, actor, "offer.accept", offer["id"], key, {}, response)
    return response


async def _terminal(db, actor: Actor, offer_id: UUID, target: str, allowed_role: str, payload: DecisionInput) -> dict:
    async with db.transaction():
        offer = await _offer(db, offer_id, lock=True)
        role = await _party(db, actor, offer)
        if role != allowed_role:
            raise HTTPException(403, f"Only the {allowed_role} can {target.rstrip('ed')} this offer")
        allowed = {"rejected": {"sent", "viewed", "countered"}, "withdrawn": {"draft", "sent", "viewed", "countered"}}[target]
        if offer["effective_status"] not in allowed:
            raise HTTPException(409, "Offer cannot change state now")
        await db.execute("update public.offers set status=$2,decided_at=now(),updated_at=now() where id=$1::uuid", offer["id"], target)
        await db.fetchval("select public.transition_offer_reservations($1::uuid,'release')", offer["id"])
        await _event(db, offer["id"], offer["current_version"], actor, target, payload.reason)
        other = offer["created_by"] if role == "freelancer" else offer["freelancer_user_id"]
        if offer["status"] != "draft":
            await _notify(db, other, f"recruitment.offer_{target}", f"Offer {target}", payload.reason or f"The offer was {target}.", "offer", offer["id"], actor.user_id)
        await _audit(db, f"recruitment.offer_{target}", "offer", offer["id"], {"reason": payload.reason})
    return {"id": offer["id"], "status": target}


@router.post("/recruitment/offers/{offer_id}/reject")
async def reject_offer(offer_id: UUID, payload: DecisionInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    offer = await _offer(db, offer_id)
    role = await _party(db, actor, offer)
    if role == "recruiter":  # recruiter rejects a counteroffer by withdrawing; freelancer rejects offers
        raise HTTPException(409, "Recruiters respond to counteroffers by revising, accepting or withdrawing the offer")
    return await _terminal(db, actor, offer_id, "rejected", "freelancer", payload)


@router.post("/recruitment/offers/{offer_id}/withdraw")
async def withdraw_offer(offer_id: UUID, payload: DecisionInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    return await _terminal(db, actor, offer_id, "withdrawn", "recruiter", payload)


@router.post("/recruitment/offers/{offer_id}/clarifications", status_code=201)
async def ask_clarification(offer_id: UUID, payload: ClarificationInput, _rate=Depends(rate_limit("recruitment.clarification", 30, 3600)),
                            actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    offer = await _offer(db, offer_id)
    role = await _party(db, actor, offer)
    if offer["effective_status"] not in {"sent", "viewed", "countered"}:
        raise HTTPException(409, "Clarifications are available only while an offer is under negotiation")
    open_count = await db.fetchval("select count(*) from public.structured_clarifications where offer_id=$1::uuid and status='open'", offer_id)
    if open_count >= 5:
        raise HTTPException(409, "Answer existing clarifications before asking more (limit 5 open)")
    row = await db.fetchrow("""insert into public.structured_clarifications(offer_id,offer_version,asked_by,asked_role,topic,question)
      values($1::uuid,$2,$3::uuid,$4,$5,$6) returning id::text,status,created_at""", offer_id, offer["current_version"], actor.user_id, role, payload.topic, payload.question)
    await _event(db, offer["id"], offer["current_version"], actor, "clarification_requested", payload.topic)
    other = offer["created_by"] if role == "freelancer" else offer["freelancer_user_id"]
    await _notify(db, other, "recruitment.clarification", "Structured clarification requested", f"Topic: {payload.topic}.", "offer", offer["id"], actor.user_id)
    await _audit(db, "recruitment.offer_clarification_requested", "offer", offer["id"], {"topic": payload.topic})
    return dict(row)


@router.post("/recruitment/clarifications/{clarification_id}/answer")
async def answer_clarification(clarification_id: UUID, payload: ClarificationAnswer, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    async with db.transaction():
        row = await db.fetchrow("select id::text,offer_id,asked_role,status from public.structured_clarifications where id=$1::uuid for update", clarification_id)
        if not row:
            raise HTTPException(404, "Clarification not found")
        offer = await _offer(db, row["offer_id"])
        role = await _party(db, actor, offer)
        if role == row["asked_role"]:
            raise HTTPException(403, "The other party must answer this clarification")
        if row["status"] != "open":
            raise HTTPException(409, "Clarification is already answered")
        await db.execute("update public.structured_clarifications set answer=$2,answered_by=$3::uuid,status='answered',answered_at=now() where id=$1::uuid",
                         clarification_id, payload.answer, actor.user_id)
        await _event(db, offer["id"], offer["current_version"], actor, "clarification_answered")
        await _audit(db, "recruitment.offer_clarification_answered", "offer", offer["id"], {"clarification_id": row["id"]})
    return {"id": row["id"], "status": "answered"}


# ---------------------------------------------------------------------------------------------- agreements & work orders
@router.get("/agreements/{agreement_id}")
async def get_agreement(agreement_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    row = await db.fetchrow("""select a.id::text,a.offer_id::text,a.offer_version,a.organization_id::text,a.freelancer_user_id::text,a.terms_sha256,
      a.signature_method,a.status,a.recruiter_confirmed_at,a.freelancer_confirmed_at,a.created_at,
      (select w.id::text from public.work_orders w where w.agreement_id=a.id) work_order_id from public.agreements a where a.id=$1::uuid""", agreement_id)
    if not row:
        raise HTTPException(404, "Agreement not found")
    out = dict(row)
    version = await db.fetchrow("select * from public.offer_versions where offer_id=$1::uuid and version_number=$2", row["offer_id"], row["offer_version"])
    out["terms"] = _loads(version["terms"], {})
    out["fees"] = {k: version[k] for k in ("freelancer_gross_minor", "platform_fee_minor", "platform_fee_payer", "processing_fee_minor",
                                            "withholding_minor", "recruiter_total_minor", "freelancer_net_minor", "admin_fee_minor", "transaction_fee_minor")}
    out["fees"]["currency"] = version["currency"].strip()
    out["viewer_role"] = "freelancer" if row["freelancer_user_id"] == actor.user_id else "recruiter"
    return out


@router.post("/agreements/{agreement_id}/confirm")
async def confirm_agreement(agreement_id: UUID, idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
                            _rate=Depends(rate_limit("contract.agreement_confirm", 30, 3600)), actor: Actor = Depends(require_actor),
                            db=Depends(db_connection)):
    key = _require_key(idempotency_key)
    replay = await _replay(db, actor, "agreement.confirm", str(agreement_id), key, {})
    if replay:
        return replay
    row = await db.fetchrow("select * from public.agreements where id=$1::uuid for update", agreement_id)
    if not row:
        raise HTTPException(404, "Agreement not found")
    if row["status"] != "signature_pending":
        raise HTTPException(409, "Agreement is not awaiting confirmation")
    if str(row["freelancer_user_id"]) == actor.user_id:
        await require_permission(db, actor, "freelancer.work_order.read")
        if row["freelancer_confirmed_at"]:
            raise HTTPException(409, "You already confirmed this agreement")
        await db.execute("update public.agreements set freelancer_confirmed_at=now(),updated_at=now() where id=$1::uuid", agreement_id)
    else:
        await require_permission(db, actor, "vendor.work_order.manage", str(row["organization_id"]))
        if row["recruiter_confirmed_at"]:
            raise HTTPException(409, "Your organization already confirmed this agreement")
        await db.execute("update public.agreements set recruiter_confirmed_by=$2::uuid,recruiter_confirmed_at=now(),updated_at=now() where id=$1::uuid",
                         agreement_id, actor.user_id)
    await _audit(db, "contract.agreement_confirmed", "agreement", str(agreement_id), {})
    current = await db.fetchrow("select * from public.agreements where id=$1::uuid", agreement_id)
    work_order_id = None
    if current["recruiter_confirmed_at"] and current["freelancer_confirmed_at"]:
        await db.execute("update public.agreements set status='agreement_signed',updated_at=now() where id=$1::uuid", agreement_id)
        offer = await db.fetchrow("select * from public.offers where id=$1::uuid", current["offer_id"])
        version = await db.fetchrow("select * from public.offer_versions where offer_id=$1::uuid and version_number=$2", current["offer_id"], current["offer_version"])
        terms = _loads(version["terms"], {})
        fees = {k: version[k] for k in ("freelancer_gross_minor", "platform_fee_minor", "platform_fee_payer", "processing_fee_minor",
                                         "withholding_minor", "recruiter_total_minor", "freelancer_net_minor", "admin_fee_minor", "transaction_fee_minor")}
        fees["currency"] = version["currency"].strip()
        fees["commission_policy_version"] = version["commission_policy_version"]
        code = "WO-" + datetime.now(timezone.utc).strftime("%Y%m%d") + "-" + secrets.token_hex(4).upper()
        # Phase 08: commit the ledger-backed reservation (reserved -> committed). The Work Order is funding_confirmed only when
        # provider-settled funds covering the full recruiter total are committed; otherwise it stays funding_pending.
        await db.fetchval("select public.transition_offer_reservations($1::uuid,'commit')", offer["id"])
        committed = int(await db.fetchval("""select coalesce(sum(amount_minor),0) from public.fund_reservations where offer_id=$1::uuid
          and status='committed' and provider='egvox_ledger'""", offer["id"]))
        wo_status = "funding_confirmed" if committed >= int(version["recruiter_total_minor"]) else "funding_pending"
        work_order_id = await db.fetchval("""insert into public.work_orders(code,agreement_id,offer_id,organization_id,project_id,freelancer_user_id,status,currency)
          values($1,$2::uuid,$3::uuid,$4::uuid,$5::uuid,$6::uuid,$7,$8) returning id::text""", code, agreement_id, offer["id"],
          offer["organization_id"], offer["project_id"], offer["freelancer_user_id"], wo_status, fees["currency"])
        await db.execute("""insert into public.work_order_term_versions(work_order_id,version_number,terms,fee_snapshot,source,created_by)
          values($1::uuid,1,$2::jsonb,$3::jsonb,'accepted_offer',$4::uuid)""", work_order_id, json.dumps(terms), json.dumps(fees), actor.user_id)
        for index, milestone in enumerate(terms.get("milestones", []), start=1):
            await db.execute("""insert into public.work_order_milestones(work_order_id,terms_version,sequence,title,due_at,amount_minor,currency)
              values($1::uuid,1,$2,$3,$4::timestamptz,$5,$6)""", work_order_id, index, milestone["title"],
              datetime.fromisoformat(milestone["due_at"]) if milestone.get("due_at") else None, int(milestone["amount_minor"]), fees["currency"])
        await db.execute("""update public.project_applications a set status='accepted',updated_at=now() from public.project_shortlist_entries e
          join public.recruitment_request_candidates c on c.shortlist_entry_id=e.id where c.request_id=$1::uuid and c.freelancer_user_id=$2::uuid
          and a.id=e.application_id and a.status='offer_pending'""", offer["request_id"], offer["freelancer_user_id"])
        await _audit(db, "contract.agreement_signed", "agreement", str(agreement_id), {"work_order_id": work_order_id})
        await _audit(db, "contract.work_order_created", "work_order", work_order_id, {"code": code})
        for recipient in {str(offer["created_by"]), str(offer["freelancer_user_id"])} - {actor.user_id}:
            await _notify(db, recipient, "contract.work_order_created", "Work Order created", f"Work Order {code} was created ({wo_status.replace('_', ' ')}).",
                          "work_order", work_order_id, actor.user_id)
    response = {"id": str(agreement_id), "status": "agreement_signed" if work_order_id else "signature_pending", "work_order_id": work_order_id}
    await _remember(db, actor, "agreement.confirm", str(agreement_id), key, {}, response)
    return response


async def _work_order(db, actor: Actor, work_order_id: UUID, manage: bool = False) -> tuple[dict, str]:
    row = await db.fetchrow("""select w.*,p.title project_title,o.legal_name vendor_name,fp.public_handle freelancer_handle from public.work_orders w
      join public.project_listings p on p.id=w.project_id join public.organizations o on o.id=w.organization_id
      left join public.freelancer_profiles fp on fp.user_id=w.freelancer_user_id where w.id=$1::uuid""", work_order_id)
    if not row:
        raise HTTPException(404, "Work Order not found")
    out = dict(row)
    for key in ("id", "agreement_id", "offer_id", "organization_id", "project_id", "freelancer_user_id"):
        out[key] = str(out[key])
    out["currency"] = out["currency"].strip()
    if out["freelancer_user_id"] == actor.user_id:
        await require_permission(db, actor, "freelancer.work_order.read")
        return out, "freelancer"
    await require_permission(db, actor, "vendor.work_order.manage" if manage else "vendor.work_order.read", out["organization_id"])
    return out, "recruiter"


@router.get("/work-orders")
async def list_work_orders(organization_id: UUID | None = None, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    if organization_id:
        await require_permission(db, actor, "vendor.work_order.read", str(organization_id))
        where, arg = "w.organization_id=$1::uuid", str(organization_id)
    else:
        await require_permission(db, actor, "freelancer.work_order.read")
        where, arg = "w.freelancer_user_id=$1::uuid", actor.user_id
    rows = await db.fetch(f"""select w.id::text,w.code,w.status,w.current_terms_version,w.currency,w.created_at,p.title project_title,o.legal_name vendor_name,
      fp.public_handle freelancer_handle from public.work_orders w join public.project_listings p on p.id=w.project_id
      join public.organizations o on o.id=w.organization_id left join public.freelancer_profiles fp on fp.user_id=w.freelancer_user_id
      where {where} order by w.created_at desc limit 200""", arg)
    return {"items": [{**dict(r), "currency": r["currency"].strip()} for r in rows]}


@router.get("/work-orders/{work_order_id}")
async def get_work_order(work_order_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    wo, role = await _work_order(db, actor, work_order_id)
    terms = await db.fetch("select version_number,terms,fee_snapshot,source,created_at from public.work_order_term_versions where work_order_id=$1::uuid order by version_number", work_order_id)
    milestones = await db.fetch("""select id::text,terms_version,sequence,title,due_at,amount_minor,currency,status from public.work_order_milestones
      where work_order_id=$1::uuid and terms_version=$2 order by sequence""", work_order_id, wo["current_terms_version"])
    changes = await db.fetch("""select id::text,base_terms_version,requested_role,change_type,proposed_terms,reason,increases_commitment,status,decision_reason,created_at,decided_at
      from public.change_requests where work_order_id=$1::uuid order by created_at desc""", work_order_id)
    wo.update({"viewer_role": role,
               "terms_versions": [{**dict(t), "terms": _loads(t["terms"], {}), "fee_snapshot": _loads(t["fee_snapshot"], {})} for t in terms],
               "milestones": [{**dict(m), "currency": m["currency"].strip()} for m in milestones],
               "change_requests": [{**dict(c), "proposed_terms": _loads(c["proposed_terms"], {})} for c in changes],
               "funding_notice": ("Funded from provider-settled Recruitment Balance committed to this Work Order." if wo["status"] == "funding_confirmed"
                                  else "Funding is not confirmed. Work must not start on unfunded milestones.")})
    return wo


@router.post("/work-orders/{work_order_id}/change-requests", status_code=201)
async def propose_change(work_order_id: UUID, payload: ChangeRequestInput, _rate=Depends(rate_limit("contract.change_request", 20, 3600)),
                         actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    wo, role = await _work_order(db, actor, work_order_id, manage=True)
    if wo["status"] == "canceled":
        raise HTTPException(409, "Canceled Work Orders cannot change")
    current = await db.fetchrow("select terms from public.work_order_term_versions where work_order_id=$1::uuid and version_number=$2", work_order_id, wo["current_terms_version"])
    base = _loads(current["terms"], {})
    proposed = {k: v for k, v in payload.model_dump(mode="json", exclude_unset=True).items() if k not in {"change_type", "reason"}}
    merged = {**base, **proposed}
    increases = False
    if "milestones" in proposed:
        new_total = sum(int(m["amount_minor"]) for m in proposed["milestones"])
        increases = new_total > int(base.get("freelancer_gross_minor", 0))
        merged["freelancer_gross_minor"] = new_total
    try:
        OfferTerms.model_validate({k: v for k, v in merged.items() if k != "expires_in_days"})
    except ValueError as exc:
        raise HTTPException(422, f"Proposed terms are invalid: {exc}") from exc
    try:
        row = await db.fetchrow("""insert into public.change_requests(work_order_id,base_terms_version,requested_by,requested_role,change_type,proposed_terms,reason,increases_commitment)
          values($1::uuid,$2,$3::uuid,$4,$5,$6::jsonb,$7,$8) returning id::text,status""", work_order_id, wo["current_terms_version"], actor.user_id, role,
          payload.change_type, json.dumps(proposed), payload.reason, increases)
    except asyncpg.UniqueViolationError as exc:
        raise HTTPException(409, "Resolve the open Change Request first") from exc
    other = (await db.fetchval("select created_by::text from public.offers where id=$1::uuid", wo["offer_id"])) if role == "freelancer" else wo["freelancer_user_id"]
    await _notify(db, other, "contract.change_request", "Change Request proposed", f"A {payload.change_type} change was proposed for {wo['code']}.", "work_order", wo["id"], actor.user_id)
    await _audit(db, "contract.change_request_proposed", "change_request", row["id"], {"change_type": payload.change_type, "increases_commitment": increases})
    return {**dict(row), "increases_commitment": increases}


@router.post("/change-requests/{change_id}/decide")
async def decide_change(change_id: UUID, payload: ChangeDecisionInput, request: Request,
                        idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"), actor: Actor = Depends(require_actor),
                        db=Depends(db_connection), gateway: FundingGateway = Depends(get_funding_gateway)):
    key = _require_key(idempotency_key)
    replay = await _replay(db, actor, "change_request.decide", str(change_id), key, payload.model_dump())
    if replay:
        return replay
    change = await db.fetchrow("select * from public.change_requests where id=$1::uuid for update", change_id)
    if not change:
        raise HTTPException(404, "Change Request not found")
    wo, role = await _work_order(db, actor, change["work_order_id"], manage=True)
    if change["status"] != "proposed":
        raise HTTPException(409, "Change Request is already decided")
    if payload.decision == "withdraw":
        if role != change["requested_role"]:
            raise HTTPException(403, "Only the requester can withdraw")
        target = "withdrawn"
    else:
        if role == change["requested_role"]:
            raise HTTPException(403, "The other party must decide this Change Request")
        target = "accepted" if payload.decision == "accept" else "rejected"
    if target == "accepted":
        if change["base_terms_version"] != wo["current_terms_version"]:
            raise HTTPException(409, "Work Order terms changed since this request; propose a new Change Request")
        base = await db.fetchrow("select terms,fee_snapshot from public.work_order_term_versions where work_order_id=$1::uuid and version_number=$2",
                                 change["work_order_id"], wo["current_terms_version"])
        terms = {**_loads(base["terms"], {}), **_loads(change["proposed_terms"], {})}
        if "milestones" in _loads(change["proposed_terms"], {}):
            terms["freelancer_gross_minor"] = sum(int(m["amount_minor"]) for m in terms["milestones"])
        if change["increases_commitment"]:
            delta = int(terms["freelancer_gross_minor"]) - int(_loads(base["terms"], {}).get("freelancer_gross_minor", 0))
            result = await gateway.reserve(wo["organization_id"], wo["currency"], delta, key, reference_id=wo["offer_id"]) if delta > 0 else None
            if result is None or result.status not in ("reserved", "authorized") or not result.provider_reference:
                return _fail(409, "This change increases the recruiter commitment and needs settled Recruitment Balance for the increase; "
                             "the Work Order is unchanged.", {"reasons": ["funds_" + (result.failure_reason if result else "invalid_delta")]}, request)
            await db.execute("""insert into public.fund_reservations(organization_id,offer_id,offer_version,currency,amount_minor,status,provider,provider_reference,
                idempotency_key_hash,created_by) values($1::uuid,$2::uuid,(select current_version from public.offers where id=$2::uuid),$3,$4,'reserved',$5,$6,$7,$8::uuid)""",
              wo["organization_id"], wo["offer_id"], wo["currency"], delta, result.provider, result.provider_reference, _hash(f"cr:{change_id}:{key}"), actor.user_id)
            await db.fetchval("select public.transition_offer_reservations($1::uuid,'commit')", wo["offer_id"])
        number = int(wo["current_terms_version"]) + 1
        await db.execute("""insert into public.work_order_term_versions(work_order_id,version_number,terms,fee_snapshot,source,change_request_id,created_by)
          values($1::uuid,$2,$3::jsonb,$4::jsonb,'change_request',$5::uuid,$6::uuid)""", change["work_order_id"], number, json.dumps(terms),
          json.dumps(_loads(base["fee_snapshot"], {})), str(change_id), actor.user_id)
        await db.execute("update public.work_order_milestones set status='superseded' where work_order_id=$1::uuid and terms_version=$2", change["work_order_id"], wo["current_terms_version"])
        for index, milestone in enumerate(terms.get("milestones", []), start=1):
            await db.execute("""insert into public.work_order_milestones(work_order_id,terms_version,sequence,title,due_at,amount_minor,currency)
              values($1::uuid,$2,$3,$4,$5::timestamptz,$6,$7)""", change["work_order_id"], number, index, milestone["title"],
              datetime.fromisoformat(milestone["due_at"]) if milestone.get("due_at") else None, int(milestone["amount_minor"]), wo["currency"])
        await db.execute("update public.work_orders set current_terms_version=$2,updated_at=now() where id=$1::uuid", change["work_order_id"], number)
    await db.execute("update public.change_requests set status=$2,decided_by=$3::uuid,decision_reason=$4,decided_at=now() where id=$1::uuid",
                     change_id, target, actor.user_id, payload.reason or None)
    await _audit(db, "contract.change_request_decided", "change_request", str(change_id), {"status": target})
    response = {"id": str(change_id), "status": target}
    await _remember(db, actor, "change_request.decide", str(change_id), key, payload.model_dump(), response)
    return response


def offer_terms_example() -> dict[str, Any]:
    """Documented example used by tests and API docs (synthetic)."""
    return {"scope": "Record 40 egocentric retail clips following the published capture specification v1.", "deliverables": ["40 clips", "consent evidence"],
            "volume": 40, "units": "clips", "assumptions": "", "price_basis": "clip", "currency": "IDR", "freelancer_gross_minor": 400000000,
            "milestones": [{"title": "Pilot batch", "due_at": "2027-01-10T00:00:00Z", "amount_minor": 100000000},
                           {"title": "Final batch", "due_at": "2027-01-25T00:00:00Z", "amount_minor": 300000000}],
            "deadline": "2027-01-31T00:00:00Z", "sla_response_hours": 24, "revision_limit": 2, "acceptance_criteria": ["Meets capture spec v1"],
            "rights": {"license": "Exclusive dataset license to the Vendor", "territory": "Worldwide", "duration": "Perpetual",
                       "permitted_use": "Model training and evaluation by the Vendor"},
            "consent_duties": "Contributor collects written participant consent.", "cancellation_terms": "Either party may cancel before the pilot batch.",
            "dispute_terms": "Disputes follow the EgvoX dispute workflow."}
