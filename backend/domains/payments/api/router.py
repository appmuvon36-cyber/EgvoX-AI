"""Phase 08 — regional payment services (ADR-0003).

/api/v1/payments/international/*  Stripe, USD      /api/v1/payments/indonesia/*  Midtrans, IDR
/api/v1/webhooks/stripe           /api/v1/webhooks/midtrans
Money only becomes available after a signature-verified provider event with matching amount and currency.
"""
from __future__ import annotations

import hashlib
import json
import re
import secrets
from datetime import datetime, timezone
from typing import Any, Literal
from uuid import UUID

import asyncpg
from fastapi import APIRouter, Depends, Header, HTTPException, Query, Request
from fastapi.responses import JSONResponse
from pydantic import BaseModel, ConfigDict, Field

from domains.payments import ledger
from domains.payments.providers import (
    ProviderError, ProviderUnavailable, midtrans_adapter, provider_configured, rupiah_string_to_minor, stripe_adapter,
    verify_midtrans_notification, verify_stripe_signature,
)
from domains.global_ops.rules import capability_problem, payment_region_for, provider_capability
from domains.payments.regions import REGIONS, validate_amount
from shared.config import settings
from shared.security import Actor, db_connection, public_db_connection, rate_limit, require_actor, require_permission, require_recent_mfa

router = APIRouter(tags=["regional payments and ledger"])
RegionName = Literal["international", "indonesia"]
NOT_EMONEY = ("Recruitment Balance is a ledger view of funds settled by the regional payment provider. It is not e-money, "
              "not a deposit account and not escrow.")


class TopupInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    amount_minor: int = Field(gt=0, le=10**13)


class RefundInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    payment_order_id: UUID
    amount_minor: int = Field(gt=0, le=10**13)
    reason: str = Field(min_length=3, max_length=500)


class BeneficiaryInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    account_name: str = Field(min_length=3, max_length=100)
    bank_code: str = Field(pattern=r"^[a-z0-9_]{2,30}$")
    account_number: str = Field(pattern=r"^[0-9]{6,20}$")


class PayoutInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    amount_minor: int = Field(gt=0, le=10**13)


def _hash(value: str) -> str:
    return hashlib.sha256(value.encode()).hexdigest()


def _key(header: str | None) -> str:
    if not header or not re.fullmatch(r"[A-Za-z0-9._:-]{8,128}", header):
        raise HTTPException(428, "A valid Idempotency-Key header is required")
    return header


def _web_base(region: str) -> str:
    base = settings.public_web_url.rstrip("/")
    return base + ("/id" if region == "indonesia" else "")


async def _org_profile(db, actor: Actor, organization_id: UUID, permission: str, create: bool = False) -> dict:
    await require_permission(db, actor, permission, str(organization_id))
    row = await db.fetchrow("select organization_id::text,region,country_code,created_at from public.billing_profiles where organization_id=$1::uuid", organization_id)
    if row:
        return dict(row)
    org = await db.fetchrow("select kind,country_code from public.organizations where id=$1::uuid", organization_id)
    if not org or org["kind"] != "vendor":
        raise HTTPException(404, "Vendor organization not found")
    region = await payment_region_for(db, org["country_code"])
    if region is None:
        raise HTTPException(409, "Billing is not available for this organization country")
    if not create:
        return {"organization_id": str(organization_id), "region": region, "country_code": org["country_code"].strip(), "created_at": None, "provisional": True}
    await db.execute("""insert into public.billing_profiles(organization_id,region,country_code,created_by) values($1::uuid,$2,$3,$4::uuid)
      on conflict do nothing""", organization_id, region, org["country_code"].strip(), actor.user_id)
    return dict(await db.fetchrow("select organization_id::text,region,country_code,created_at from public.billing_profiles where organization_id=$1::uuid", organization_id))


def _require_region(profile: dict, region: str) -> None:
    if profile["region"] != region:
        target = profile["region"]
        raise HTTPException(409, f"This organization's billing region is {target} ({REGIONS[target].provider}, {REGIONS[target].currency}). "
                                 f"Use /payments/{target}.")


PAYOUT_DB_ERRORS = (asyncpg.CheckViolationError, asyncpg.RaiseError, asyncpg.InsufficientPrivilegeError, asyncpg.NoDataFoundError,
                    asyncpg.InvalidParameterValueError, asyncpg.UniqueViolationError)


def _payout_error(exc: Exception) -> HTTPException:
    msg = str(getattr(exc, "message", "") or exc).split("\n")[0] or "The payout request was rejected"
    if isinstance(exc, asyncpg.InsufficientPrivilegeError):
        return HTTPException(403, msg)
    if isinstance(exc, asyncpg.NoDataFoundError):
        return HTTPException(404, msg)
    if isinstance(exc, asyncpg.InvalidParameterValueError):
        return HTTPException(422, msg)
    return HTTPException(409, msg)


def _loads(value: Any) -> dict:
    return json.loads(value) if isinstance(value, str) else dict(value or {})


async def _payout_policy(db, region: str) -> dict | None:
    row = await db.fetchrow("""select region,min_amount_minor,dual_control_threshold_minor,destination_cooling_off_hours,updated_at
      from public.payout_policies where region=$1""", region)
    return dict(row) if row else None


async def _require_payout_capability(db, actor: Actor, cfg) -> None:
    country = await db.fetchval("select country_code from public.profiles where id=$1::uuid", actor.user_id)
    cap = await provider_capability(db, cfg.provider, country, cfg.currency, "payout")
    if not cap or cap["status"] != "enabled":
        raise HTTPException(409, "Payouts with this provider are not available for your country")


# --------------------------------------------------------------------------------------------- shared
@router.get("/payments/regions")
async def payment_regions(db=Depends(public_db_connection)):
    rows = await db.fetch("""select provider,country_code,currency,status,min_minor,max_minor from public.provider_country_capabilities
      where capability='collect' order by provider,(country_code='ZZ'),country_code""")
    caps = [{**dict(x), "country_code": x["country_code"].strip(), "currency": x["currency"].strip()} for x in rows]
    return {"items": [{"region": r.region, "provider": r.provider, "currency": r.currency, "locale": r.locale,
                       "collect_capabilities": [c for c in caps if c["provider"] == r.provider and c["currency"] == r.currency],
                       "provider_configured": provider_configured(r.region)} for r in REGIONS.values()], "notice": NOT_EMONEY}


@router.get("/payments/billing-profile")
async def billing_profile(organization_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    profile = await _org_profile(db, actor, organization_id, "vendor.billing.read")
    cfg = REGIONS[profile["region"]]
    cap = await provider_capability(db, cfg.provider, profile["country_code"], cfg.currency, "collect")
    return {**profile, "provider": cfg.provider, "currency": cfg.currency, "provider_configured": provider_configured(cfg.region),
            "topup_available": bool(cap and cap["status"] == "enabled"), "min_topup_minor": cap["min_minor"] if cap else None,
            "max_topup_minor": cap["max_minor"] if cap else None, "notice": NOT_EMONEY}


# --------------------------------------------------------------------------------------------- regional routes
def _region_routes(region: RegionName) -> APIRouter:
    r = APIRouter(prefix=f"/payments/{region}")
    cfg = REGIONS[region]

    @r.get("/balance")
    async def balance(organization_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
        profile = await _org_profile(db, actor, organization_id, "vendor.billing.read")
        _require_region(profile, region)
        b = await ledger.balances(db, region, "organization", str(organization_id))
        pending = await db.fetchval("""select coalesce(sum(amount_minor),0) from public.payment_orders where organization_id=$1::uuid
          and status in ('created','pending_provider')""", organization_id)
        return {"region": region, "currency": cfg.currency, "available_minor": b.get("recruiter_available", 0),
                "reserved_minor": b.get("recruiter_reserved", 0), "committed_minor": b.get("recruiter_committed", 0),
                "refund_pending_minor": b.get("refund_pending", 0), "pending_topups_minor": int(pending),
                "pending_note": "Pending top-ups are not settled funds and cannot fund offers.", "notice": NOT_EMONEY}

    @r.post("/topups", status_code=201)
    async def create_topup(organization_id: UUID, payload: TopupInput, idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
                           _rate=Depends(rate_limit(f"payments.{region}.topup", 20, 3600)), actor: Actor = Depends(require_actor), db=Depends(db_connection)):
        key = _key(idempotency_key)
        profile = await _org_profile(db, actor, organization_id, "vendor.billing.manage", create=True)
        _require_region(profile, region)
        if await db.fetchval("select public.is_official_operating_org($1::uuid)", organization_id):
            raise HTTPException(403, "The operating organization is funded only from settled enterprise invoice payments")
        problem = validate_amount(region, payload.amount_minor) or capability_problem(
            await provider_capability(db, cfg.provider, profile["country_code"], cfg.currency, "collect"), payload.amount_minor)
        if problem:
            raise HTTPException(422, problem)
        existing = await db.fetchrow("""select id::text,status,amount_minor,provider_order_id from public.payment_orders
          where organization_id=$1::uuid and idempotency_key_hash=$2""", organization_id, _hash(key))
        if existing:
            if existing["amount_minor"] != payload.amount_minor:
                raise HTTPException(409, "Idempotency-Key was already used for a different amount")
            return {"id": existing["id"], "status": existing["status"], "provider_order_id": existing["provider_order_id"], "checkout_url": None,
                    "replayed": True}
        if not provider_configured(region):
            raise HTTPException(503, f"{cfg.provider.title()} is not configured for the {region} region; no payment was created.")
        order_id = ("EGX-INT-" if region == "international" else "EGX-ID-") + secrets.token_hex(10).upper()
        row = await db.fetchrow("""insert into public.payment_orders(organization_id,region,provider,currency,amount_minor,provider_order_id,idempotency_key_hash,created_by)
          values($1::uuid,$2,$3,$4,$5,$6,$7,$8::uuid) returning id::text""", organization_id, region, cfg.provider, cfg.currency, payload.amount_minor,
          order_id, _hash(key), actor.user_id)
        return_url = f"{_web_base(region)}/billing?topup={row['id']}"
        try:
            if region == "international":
                adapter = stripe_adapter()
                result = await adapter.create_checkout(order_id, payload.amount_minor, cfg.currency, return_url + "&result=returned",
                                                       return_url + "&result=canceled", "topup-" + row["id"])
            else:
                adapter = midtrans_adapter()
                result = await adapter.create_checkout(order_id, payload.amount_minor, return_url + "&result=returned", actor.email)
        except (ProviderError, ProviderUnavailable) as exc:
            await db.execute("update public.payment_orders set status='failed',failure_reason=$2,updated_at=now() where id=$1::uuid", row["id"], str(exc)[:500])
            return JSONResponse(status_code=502, content={"error": {"code": "PROVIDER_ERROR", "message": "The payment provider rejected the request; nothing was charged.",
                                                                     "details": {"order_id": row["id"]}}})
        await db.execute("update public.payment_orders set status='pending_provider',provider_session_id=$2,updated_at=now() where id=$1::uuid", row["id"], result.session_ref)
        return {"id": row["id"], "status": "pending_provider", "provider": cfg.provider, "provider_order_id": order_id, "checkout_url": result.redirect_url,
                "notice": "Funds become available only after the provider confirms settlement. Returning from the payment page does not settle the top-up."}

    @r.get("/topups")
    async def list_topups(organization_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
        profile = await _org_profile(db, actor, organization_id, "vendor.billing.read")
        _require_region(profile, region)
        rows = await db.fetch("""select id::text,provider_order_id,currency,amount_minor,status,failure_reason,created_at,settled_at
          from public.payment_orders where organization_id=$1::uuid order by created_at desc limit 100""", organization_id)
        return {"items": [{**dict(x), "currency": x["currency"].strip()} for x in rows]}

    @r.get("/topups/{order_id}")
    async def get_topup(order_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
        row = await db.fetchrow("""select id::text,organization_id::text,provider_order_id,currency,amount_minor,status,failure_reason,created_at,settled_at
          from public.payment_orders where id=$1::uuid and region=$2""", order_id, region)
        if not row:
            raise HTTPException(404, "Top-up not found")
        await require_permission(db, actor, "vendor.billing.read", row["organization_id"])
        return {**dict(row), "currency": row["currency"].strip()}

    @r.get("/invoices")
    async def list_invoices(organization_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
        profile = await _org_profile(db, actor, organization_id, "vendor.billing.read")
        _require_region(profile, region)
        rows = await db.fetch("""select id::text,number,kind,currency,subtotal_minor,tax_minor,total_minor,lines,issued_at,payment_order_id::text
          from public.invoices where organization_id=$1::uuid order by issued_at desc limit 100""", organization_id)
        return {"items": [{**dict(x), "currency": x["currency"].strip(), "lines": json.loads(x["lines"]) if isinstance(x["lines"], str) else x["lines"]} for x in rows]}

    @r.post("/refunds", status_code=201)
    async def request_refund(organization_id: UUID, payload: RefundInput, idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
                             _rate=Depends(rate_limit(f"payments.{region}.refund", 10, 3600)), actor: Actor = Depends(require_actor), db=Depends(db_connection)):
        key = _key(idempotency_key)
        profile = await _org_profile(db, actor, organization_id, "vendor.billing.manage")
        _require_region(profile, region)
        if await db.fetchval("select public.is_official_operating_org($1::uuid)", organization_id):
            raise HTTPException(403, "Operating organization funds belong to Official Projects; release unused funding instead of refunding")
        if region == "indonesia" and payload.amount_minor % 100:
            raise HTTPException(422, "IDR amounts must be whole rupiah")
        existing = await db.fetchrow("select id::text,status from public.refunds where idempotency_key_hash=$1", _hash(f"{organization_id}:{key}"))
        if existing:
            return {**dict(existing), "replayed": True}
        order = await db.fetchrow("""select id::text,provider_order_id,provider_payment_ref,amount_minor,status from public.payment_orders
          where id=$1::uuid and organization_id=$2::uuid and region=$3 for update""", payload.payment_order_id, organization_id, region)
        if not order or order["status"] not in {"settled", "partially_refunded"}:
            raise HTTPException(409, "Only settled top-ups can be refunded")
        refunded = await db.fetchval("select coalesce(sum(amount_minor),0) from public.refunds where payment_order_id=$1::uuid and status<>'failed'", payload.payment_order_id)
        if int(refunded) + payload.amount_minor > int(order["amount_minor"]):
            raise HTTPException(409, "Refund exceeds the refundable amount of this top-up")
        refund_id = await db.fetchval("""insert into public.refunds(organization_id,payment_order_id,region,provider,currency,amount_minor,reason,idempotency_key_hash,requested_by)
          values($1::uuid,$2::uuid,$3,$4,$5,$6,$7,$8,$9::uuid) returning id::text""", organization_id, payload.payment_order_id, region, cfg.provider, cfg.currency,
          payload.amount_minor, payload.reason, _hash(f"{organization_id}:{key}"), actor.user_id)
        try:
            await ledger.post(db, region, cfg.currency, "refund_requested", "refund", refund_id, f"refund:{refund_id}:requested", "Refund requested",
                              ledger.refund_requested(str(organization_id), payload.amount_minor))
        except asyncpg.PostgresError as exc:
            raise HTTPException(409, "Refund exceeds available (unreserved) settled funds") from exc
        try:
            if region == "international":
                ref = await stripe_adapter().refund(order["provider_payment_ref"], payload.amount_minor, refund_id)
            else:
                ref = await midtrans_adapter().refund(order["provider_order_id"], payload.amount_minor, refund_id, payload.reason)
            await db.execute("update public.refunds set status='pending_provider',provider_refund_ref=$2,updated_at=now() where id=$1::uuid", refund_id, ref)
            status = "pending_provider"
        except (ProviderError, ProviderUnavailable, AttributeError) as exc:
            await db.execute("update public.refunds set status='failed',failure_reason=$2,updated_at=now() where id=$1::uuid", refund_id, str(exc)[:300])
            await ledger.post(db, region, cfg.currency, "refund_failed_reversal", "refund", refund_id, f"refund:{refund_id}:reversal", "Refund failed at provider",
                              ledger.refund_failed_reversal(str(organization_id), payload.amount_minor))
            status = "failed"
        return {"id": refund_id, "status": status, "notice": "Refund completion is confirmed only by the provider webhook."}

    @r.get("/refunds")
    async def list_refunds(organization_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
        await _org_profile(db, actor, organization_id, "vendor.billing.read")
        rows = await db.fetch("""select id::text,payment_order_id::text,currency,amount_minor,status,reason,failure_reason,created_at,updated_at
          from public.refunds where organization_id=$1::uuid and region=$2 order by created_at desc limit 100""", organization_id, region)
        return {"items": [{**dict(x), "currency": x["currency"].strip()} for x in rows]}

    # ---- freelancer payouts
    @r.get("/payout-accounts")
    async def payout_accounts(actor: Actor = Depends(require_actor), db=Depends(db_connection)):
        await require_permission(db, actor, "freelancer.payout.manage")
        rows = await db.fetch("""select id::text,region,provider,status,display_hint,created_at,updated_at from public.payout_accounts
          where freelancer_user_id=$1::uuid and region=$2""", actor.user_id, region)
        return {"items": [dict(x) for x in rows], "provider": cfg.provider, "provider_configured": provider_configured(region)}

    if region == "international":
        @r.post("/payout-accounts/onboarding")
        async def stripe_onboarding(actor: Actor = Depends(require_actor), db=Depends(db_connection)):
            await require_permission(db, actor, "freelancer.payout.manage")
            await _require_payout_capability(db, actor, cfg)
            adapter = stripe_adapter()
            if not adapter:
                raise HTTPException(503, "Stripe is not configured; payout onboarding is unavailable.")
            row = await db.fetchrow("select provider_account_ref from public.payout_accounts where freelancer_user_id=$1::uuid and region='international'", actor.user_id)
            try:
                account = row["provider_account_ref"] if row else await adapter.create_connected_account(actor.email, actor.user_id)
                if not row:
                    await db.execute("""insert into public.payout_accounts(freelancer_user_id,region,provider,provider_account_ref,display_hint)
                      values($1::uuid,'international','stripe',$2,'Stripe Express')""", actor.user_id, account)
                url = await adapter.account_link(account, f"{_web_base(region)}/earnings?onboarding=refresh", f"{_web_base(region)}/earnings?onboarding=returned")
            except ProviderError as exc:
                raise HTTPException(502, "Stripe rejected the onboarding request") from exc
            return {"onboarding_url": url, "notice": "The account becomes active after Stripe confirms payouts are enabled (webhook)."}
    else:
        @r.post("/payout-accounts/beneficiary", status_code=201)
        async def midtrans_beneficiary(payload: BeneficiaryInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
            await require_permission(db, actor, "freelancer.payout.manage")
            await _require_payout_capability(db, actor, cfg)
            adapter = midtrans_adapter()
            if not adapter or not adapter.iris_creator_key:
                raise HTTPException(503, "Midtrans Iris is not configured; payout accounts are unavailable.")
            alias = "egx" + actor.user_id.replace("-", "")[:20]
            try:
                await adapter.create_beneficiary(alias, payload.account_name, payload.bank_code, payload.account_number, actor.email)
            except (ProviderError, ProviderUnavailable) as exc:
                raise HTTPException(502, "Midtrans Iris rejected the beneficiary") from exc
            hint = f"{payload.bank_code.upper()} ••••{payload.account_number[-4:]}"
            await db.execute("""insert into public.payout_accounts(freelancer_user_id,region,provider,provider_account_ref,status,display_hint)
              values($1::uuid,'indonesia','midtrans',$2,'active',$3) on conflict(freelancer_user_id,region)
              do update set provider_account_ref=excluded.provider_account_ref,status='active',display_hint=excluded.display_hint,updated_at=now()""",
              actor.user_id, alias, hint)
            return {"status": "active", "display_hint": hint}

    @r.get("/payouts/eligibility")
    async def payout_eligibility(actor: Actor = Depends(require_actor), db=Depends(db_connection)):
        await require_permission(db, actor, "freelancer.payout.manage")
        b = await ledger.balances(db, region, "freelancer", actor.user_id)
        payable = b.get("freelancer_payable", 0)
        policy = await _payout_policy(db, region)
        account = await db.fetchrow("""select status,display_hint,payout_hold_until,destination_changed_at from public.payout_accounts
          where freelancer_user_id=$1::uuid and region=$2""", actor.user_id, region)
        open_payout = await db.fetchval("""select id::text from public.payouts where freelancer_user_id=$1::uuid and region=$2
          and status in ('requested','queued','approved','pending_provider') limit 1""", actor.user_id, region)
        hold = account["payout_hold_until"] if account else None
        reason = code = None
        if not payable:
            code, reason = "nothing_payable", "Payout eligibility comes from QA-accepted units released to your payable balance. No accepted work is payable yet."
        elif not account or account["status"] != "active":
            code, reason = "payout_account_missing", "Add and verify a payout account for this region first."
        elif hold and hold > datetime.now(timezone.utc):
            code, reason = "destination_cooling_off", "Your payout destination changed recently. Payouts resume after the cooling-off period."
        elif open_payout:
            code, reason = "payout_open", "Another payout request is still open."
        elif policy and payable < policy["min_amount_minor"]:
            code, reason = "below_minimum", "Your payable balance is below the minimum payout amount for this region."
        return {"region": region, "currency": cfg.currency, "payable_minor": payable, "payout_pending_minor": b.get("payout_pending", 0),
                "min_amount_minor": policy["min_amount_minor"] if policy else None, "payout_hold_until": hold, "open_payout_id": open_payout,
                "eligible": reason is None, "reason": reason, "reason_code": code, "eligibility_note": reason,
                "workflow": ["queued", "approved", "pending_provider", "paid"],
                "notice": "Every payout is reviewed by EgvoX finance before it is sent to the payment provider."}

    @r.post("/payouts", status_code=201)
    async def request_payout(payload: PayoutInput, idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
                             _rate=Depends(rate_limit(f"payments.{region}.payout", 10, 3600)), actor: Actor = Depends(require_actor), db=Depends(db_connection)):
        key = _key(idempotency_key)
        await require_permission(db, actor, "freelancer.payout.manage")
        try:
            async with db.transaction():
                out = await db.fetchval("select public.payout_request($1,$2,$3)", region, payload.amount_minor, _hash(f"{actor.user_id}:{key}"))
        except PAYOUT_DB_ERRORS as exc:
            raise _payout_error(exc) from exc
        return {**_loads(out), "notice": "Your payout is queued for finance review. The amount is reserved from your payable balance until it is paid, "
                                         "rejected or cancelled."}

    @r.post("/payouts/{payout_id}/cancel")
    async def cancel_payout(payout_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
        await require_permission(db, actor, "freelancer.payout.manage")
        try:
            async with db.transaction():
                out = await db.fetchval("select public.payout_cancel($1::uuid)", payout_id)
        except PAYOUT_DB_ERRORS as exc:
            raise _payout_error(exc) from exc
        return _loads(out)

    @r.get("/payouts")
    async def list_payouts(actor: Actor = Depends(require_actor), db=Depends(db_connection)):
        await require_permission(db, actor, "freelancer.payout.manage")
        rows = await db.fetch("""select id::text,currency,amount_minor,status,failure_reason,decided_reason,requires_second_approval,
            first_approved_at,approved_at,dispatched_at,paid_at,closed_at,created_at,updated_at from public.payouts
          where freelancer_user_id=$1::uuid and region=$2 order by created_at desc limit 100""", actor.user_id, region)
        return {"items": [{**dict(x), "currency": x["currency"].strip()} for x in rows]}

    return r


router.include_router(_region_routes("international"))
router.include_router(_region_routes("indonesia"))


# --------------------------------------------------------------------------------------------- webhook processing
async def _payments_conn(request: Request):
    pool = request.app.state.pool
    async with pool.acquire() as conn:
        async with conn.transaction():
            await conn.execute("SET LOCAL ROLE egvox_payments")
            await conn.execute("SELECT set_config('egvox.request_id',$1,true)", getattr(request.state, "request_id", ""))
            yield conn


async def _seen(db, provider: str, event_id: str) -> bool:
    return bool(await db.fetchval("select exists(select 1 from public.provider_events where provider=$1 and event_id=$2)", provider, event_id))


async def _record_event(db, provider: str, event_id: str, event_type: str, raw: bytes, summary: dict, result: str, detail: str | None) -> bool:
    inserted = await db.fetchval("""insert into public.provider_events(provider,event_id,event_type,payload_sha256,summary,processing_result,detail)
      values($1,$2,$3,$4,$5::jsonb,$6,$7) on conflict(provider,event_id) do nothing returning id""", provider, event_id, event_type,
      hashlib.sha256(raw).hexdigest(), json.dumps(summary), result, detail)
    return inserted is not None


async def settle_order(db, provider_order_id: str, provider: str, amount_minor: int, currency: str, payment_ref: str | None) -> str:
    order = await db.fetchrow("""select id::text,organization_id::text,region,currency,amount_minor,status,provider,purpose from public.payment_orders
      where provider_order_id=$1 for update""", provider_order_id)
    if not order or order["provider"] != provider:
        return "unknown_order"
    if order["status"] in {"settled", "partially_refunded", "refunded"}:
        return "already_settled"
    if int(order["amount_minor"]) != amount_minor or order["currency"].strip() != currency.upper():
        await db.execute("update public.payment_orders set status='failed',failure_reason='amount_or_currency_mismatch',updated_at=now() where id=$1::uuid", order["id"])
        return "amount_mismatch"
    await db.execute("update public.payment_orders set status='settled',settled_at=now(),provider_payment_ref=$2,updated_at=now() where id=$1::uuid", order["id"], payment_ref)
    if order["purpose"] == "enterprise_invoice":
        # Phase 16: the enterprise invoice is the billing document; settlement credits enterprise prepaid funds and marks it paid.
        result = await db.fetchval("select public.settle_enterprise_invoice($1::uuid)", order["id"])
        return "invoice_" + result
    await ledger.post(db, order["region"], currency.upper(), "topup_settled", "payment_order", order["id"], f"topup:{order['id']}:settled",
                      f"{provider} settlement {provider_order_id}", ledger.topup_settled(order["organization_id"], amount_minor))
    number = await db.fetchval("select public.next_invoice_number($1)", order["region"])
    await db.execute("""insert into public.invoices(number,region,organization_id,payment_order_id,currency,subtotal_minor,tax_minor,total_minor,lines)
      values($1,$2,$3::uuid,$4::uuid,$5,$6,0,$6,$7::jsonb) on conflict(payment_order_id) do nothing""", number, order["region"], order["organization_id"],
      order["id"], currency.upper(), amount_minor, json.dumps([{"description": "EgvoX recruitment funding (provider-settled)", "amount_minor": amount_minor}]))
    return "settled"


async def _close_order(db, provider_order_id: str, status: str, reason: str) -> str:
    result = await db.execute("""update public.payment_orders set status=$2,failure_reason=$3,updated_at=now()
      where provider_order_id=$1 and status in ('created','pending_provider')""", provider_order_id, status, reason[:500])
    return status if not result.endswith(" 0") else "ignored"


async def _refund_result(db, refund_id: str, succeeded: bool, provider_ref: str | None, reason: str = "") -> str:
    refund = await db.fetchrow("""select id::text,organization_id::text,payment_order_id::text,region,currency,amount_minor,status,credit_note_id::text
      from public.refunds where id=$1::uuid for update""", refund_id)
    if not refund or refund["status"] in {"succeeded", "failed"}:
        return "ignored"
    if refund["credit_note_id"]:
        # Phase 17: refunds of paid enterprise invoices settle the credit note (enterprise refund-pending -> provider clearing,
        # or a compensating reversal back to enterprise prepaid funds on failure).
        return str(await db.fetchval("select public.enterprise_credit_note_refund_result($1::uuid,$2,$3,$4)", refund_id, succeeded, provider_ref, reason or None))
    currency = refund["currency"].strip()
    if succeeded:
        await db.execute("update public.refunds set status='succeeded',provider_refund_ref=coalesce($2,provider_refund_ref),updated_at=now() where id=$1::uuid", refund_id, provider_ref)
        await ledger.post(db, refund["region"], currency, "refund_succeeded", "refund", refund_id, f"refund:{refund_id}:succeeded", "Provider confirmed refund",
                          ledger.refund_succeeded(refund["organization_id"], int(refund["amount_minor"])))
        totals = await db.fetchrow("""select o.amount_minor,(select coalesce(sum(amount_minor),0) from public.refunds r where r.payment_order_id=o.id and r.status='succeeded') refunded
          from public.payment_orders o where o.id=$1::uuid""", refund["payment_order_id"])
        await db.execute("update public.payment_orders set status=$2,updated_at=now() where id=$1::uuid", refund["payment_order_id"],
                         "refunded" if int(totals["refunded"]) >= int(totals["amount_minor"]) else "partially_refunded")
        return "refund_succeeded"
    await db.execute("update public.refunds set status='failed',failure_reason=$2,updated_at=now() where id=$1::uuid", refund_id, reason[:300] or "provider_failed")
    await ledger.post(db, refund["region"], currency, "refund_failed_reversal", "refund", refund_id, f"refund:{refund_id}:reversal", "Provider refund failed",
                      ledger.refund_failed_reversal(refund["organization_id"], int(refund["amount_minor"])))
    return "refund_failed"


async def _payout_reversed(db, payout_id: str, transfer_id: str) -> str:
    if not re.fullmatch(r"[0-9a-f-]{36}", payout_id):
        return "ignored"
    return str(await db.fetchval("select public.payout_provider_reversed($1::uuid,$2)", payout_id, transfer_id))


@router.post("/webhooks/stripe")
async def stripe_webhook(request: Request, stripe_signature: str | None = Header(default=None, alias="Stripe-Signature"), db=Depends(_payments_conn)):
    raw = await request.body()
    if len(raw) > settings.webhook_max_body_bytes:
        raise HTTPException(413, "Payload too large")
    if not settings.stripe_webhook_secret or not verify_stripe_signature(raw, stripe_signature, settings.stripe_webhook_secret):
        raise HTTPException(400, "Invalid Stripe signature")
    event = json.loads(raw)
    event_id, event_type = str(event.get("id", "")), str(event.get("type", ""))
    obj = (event.get("data") or {}).get("object") or {}
    if await _seen(db, "stripe", event_id):
        return {"received": True, "outcome": "duplicate"}
    outcome, detail = "ignored", None
    if event_type in {"checkout.session.completed", "checkout.session.async_payment_succeeded"}:
        order_id = str((obj.get("metadata") or {}).get("order_id") or obj.get("client_reference_id") or "")
        if obj.get("payment_status") == "paid":
            outcome = await settle_order(db, order_id, "stripe", int(obj.get("amount_total") or 0), str(obj.get("currency", "")), obj.get("payment_intent"))
        else:
            outcome = "awaiting_async_payment"
    elif event_type == "checkout.session.async_payment_failed":
        outcome = await _close_order(db, str((obj.get("metadata") or {}).get("order_id") or obj.get("client_reference_id") or ""), "failed", "async_payment_failed")
    elif event_type == "checkout.session.expired":
        outcome = await _close_order(db, str((obj.get("metadata") or {}).get("order_id") or obj.get("client_reference_id") or ""), "expired", "checkout_expired")
    elif event_type.startswith("refund.") and (obj.get("metadata") or {}).get("refund_id"):
        status = obj.get("status")
        if status in {"succeeded", "failed", "canceled"}:
            outcome = await _refund_result(db, obj["metadata"]["refund_id"], status == "succeeded", obj.get("id"), str(obj.get("failure_reason") or status))
    elif event_type == "transfer.reversed" and (obj.get("metadata") or {}).get("payout_id"):
        outcome = await _payout_reversed(db, str(obj["metadata"]["payout_id"]), str(obj.get("id") or ""))
    elif event_type == "account.updated" and obj.get("id"):
        result = await db.execute("update public.payout_accounts set status=$2,updated_at=now() where provider='stripe' and provider_account_ref=$1",
                                  obj["id"], "active" if obj.get("payouts_enabled") else "pending")
        outcome = "account_updated" if not result.endswith(" 0") else "ignored"
    fresh = await _record_event(db, "stripe", event_id, event_type, raw, {"outcome": outcome}, "processed" if outcome not in {"ignored", "unknown_order"} else "ignored", detail)
    return {"received": True, "outcome": outcome if fresh else "duplicate"}


@router.post("/webhooks/midtrans")
async def midtrans_webhook(request: Request, db=Depends(_payments_conn)):
    raw = await request.body()
    if len(raw) > settings.webhook_max_body_bytes:
        raise HTTPException(413, "Payload too large")
    try:
        payload = json.loads(raw)
    except ValueError as exc:
        raise HTTPException(400, "Invalid JSON") from exc
    if not settings.midtrans_server_key or not verify_midtrans_notification(payload, settings.midtrans_server_key):
        raise HTTPException(400, "Invalid Midtrans signature")
    order_id = str(payload.get("order_id", ""))
    status = str(payload.get("transaction_status", ""))
    event_id = f"{payload.get('transaction_id', order_id)}:{status}:{payload.get('status_code', '')}"
    if status in {"refund", "partial_refund"}:
        refunds = payload.get("refunds") or []
        event_id += ":" + ",".join(str(x.get("refund_key", "")) for x in refunds)
    if await _seen(db, "midtrans", event_id):
        return {"received": True, "outcome": "duplicate"}
    outcome = "ignored"
    # Phase 20: a card capture settles only when Midtrans explicitly accepted it after fraud screening.
    if status == "settlement" or (status == "capture" and payload.get("fraud_status") == "accept"):
        if str(payload.get("currency", "IDR")).upper() != "IDR":
            outcome = "amount_mismatch"
        else:
            outcome = await settle_order(db, order_id, "midtrans", rupiah_string_to_minor(str(payload["gross_amount"])), "IDR", payload.get("transaction_id"))
    elif status == "pending":
        outcome = "pending"
    elif status in {"deny", "cancel", "expire", "failure"}:
        outcome = await _close_order(db, order_id, "expired" if status == "expire" else "failed", f"midtrans_{status}")
    elif status in {"refund", "partial_refund"}:
        results = [await _refund_result(db, str(x.get("refund_key")), True, str(x.get("refund_chargeback_id", "")) or None)
                   for x in (payload.get("refunds") or []) if re.fullmatch(r"[0-9a-f-]{36}", str(x.get("refund_key", "")))]
        outcome = ",".join(results) or "ignored"
    fresh = await _record_event(db, "midtrans", event_id, status or "unknown", raw, {"outcome": outcome, "order_id": order_id},
                                "processed" if outcome not in {"ignored", "unknown_order"} else "ignored", None)
    return {"received": True, "outcome": outcome if fresh else "duplicate"}


# --------------------------------------------------------------------------------------------- finance admin
@router.get("/admin/payments/overview")
async def payments_overview(region: RegionName, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "finance.payments.read")
    orders = await db.fetch("select status,count(*)::int n,coalesce(sum(amount_minor),0)::bigint total from public.payment_orders where region=$1 group by status", region)
    accounts = await db.fetch("""select account_type,coalesce(sum(balance_minor),0)::bigint total from public.ledger_account_balances where region=$1
      group by account_type order by account_type""", region)
    events = await db.fetch("""select provider,event_type,processing_result,detail,received_at from public.provider_events
      where provider=$1 order by received_at desc limit 50""", REGIONS[region].provider)
    return {"region": region, "currency": REGIONS[region].currency, "provider_configured": provider_configured(region),
            "orders": [dict(x) for x in orders], "ledger": [dict(x) for x in accounts], "events": [dict(x) for x in events]}


async def reconcile(db, region: str) -> dict[str, Any]:
    issues: list[dict[str, Any]] = []
    unposted = await db.fetch("""select o.id::text,o.provider_order_id from public.payment_orders o where o.region=$1 and o.status in ('settled','partially_refunded','refunded')
      and not exists(select 1 from public.ledger_transactions t where t.reference_type='payment_order' and t.reference_id=o.id
        and t.kind in ('topup_settled','enterprise_invoice_settled'))""", region)
    issues += [{"type": "settled_order_without_ledger", "order": r["provider_order_id"]} for r in unposted]
    uninvoiced = await db.fetch("""select o.provider_order_id from public.payment_orders o where o.region=$1 and o.status in ('settled','partially_refunded','refunded')
      and not exists(select 1 from public.invoices i where i.payment_order_id=o.id)
      and not exists(select 1 from public.enterprise_invoices e where e.payment_order_id=o.id and e.status='paid')""", region)
    issues += [{"type": "settled_order_without_invoice", "order": r["provider_order_id"]} for r in uninvoiced]
    stale = await db.fetch("""select id::text from public.refunds where region=$1 and status in ('requested','pending_provider') and created_at<now()-interval '3 days'""", region)
    issues += [{"type": "refund_pending_over_3_days", "refund": r["id"]} for r in stale]
    stale_orders = await db.fetch("""select provider_order_id from public.payment_orders where region=$1 and status='pending_provider' and created_at<now()-interval '2 days'""", region)
    issues += [{"type": "topup_pending_over_2_days", "order": r["provider_order_id"]} for r in stale_orders]
    settled = int(await db.fetchval("""select coalesce(sum(amount_minor),0) from public.payment_orders where region=$1 and status in ('settled','partially_refunded','refunded')""", region))
    refunded = int(await db.fetchval("select coalesce(sum(amount_minor),0) from public.refunds where region=$1 and status='succeeded'", region))
    paid = int(await db.fetchval("select coalesce(sum(amount_minor),0) from public.payouts where region=$1 and status='paid'", region))
    clearing = int(await db.fetchval("""select coalesce(sum(balance_minor),0) from public.ledger_account_balances where region=$1 and account_type='provider_clearing'""", region))
    expected = settled - refunded - paid
    if clearing != expected:
        issues.append({"type": "provider_clearing_mismatch", "ledger_minor": clearing, "expected_minor": expected})
    dupes = await db.fetch("""select o.provider_order_id from public.payment_orders o join public.enterprise_invoices i on i.id=o.enterprise_invoice_id
      where o.region=$1 and o.status in ('settled','partially_refunded','refunded') and i.status='paid' and i.payment_order_id is distinct from o.id""", region)
    issues += [{"type": "duplicate_invoice_payment", "order": r["provider_order_id"]} for r in dupes]
    # Phase 17: offline bank transfers (approved settlements in, confirmed bank refunds out) against the bank clearing account.
    bank_in = int(await db.fetchval("select coalesce(sum(amount_minor),0) from public.enterprise_bank_settlements where region=$1 and status='approved'", region))
    bank_out = int(await db.fetchval("""select coalesce(sum(amount_minor),0) from public.enterprise_credit_notes where region=$1 and refund_method='bank_transfer'
      and status='refunded'""", region))
    bank = int(await db.fetchval("select coalesce(sum(balance_minor),0) from public.ledger_account_balances where region=$1 and account_type='bank_clearing'", region))
    if bank != bank_in - bank_out:
        issues.append({"type": "bank_clearing_mismatch", "ledger_minor": bank, "expected_minor": bank_in - bank_out})
    pending_bank = await db.fetch("""select id::text from public.enterprise_bank_settlements where region=$1 and status='recorded' and recorded_at<now()-interval '3 days'""", region)
    issues += [{"type": "bank_settlement_awaiting_approval_over_3_days", "settlement": r["id"]} for r in pending_bank]
    return {"settled_minor": settled, "refunded_minor": refunded, "paid_out_minor": paid, "provider_clearing_minor": clearing,
            "bank_settled_minor": bank_in, "bank_refunded_minor": bank_out, "bank_clearing_minor": bank, "issues": issues}


@router.post("/admin/payments/reconciliation", status_code=201)
async def run_reconciliation(region: RegionName, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "finance.payments.manage")
    require_recent_mfa(actor)
    result = await reconcile(db, region)
    run_id = await db.fetchval("insert into public.reconciliation_runs(region,started_by,result,mismatches) values($1,$2::uuid,$3::jsonb,$4) returning id::text",
                               region, actor.user_id, json.dumps(result), len(result["issues"]))
    return {"id": run_id, "region": region, **result, "checked_at": datetime.now(timezone.utc).isoformat()}


@router.get("/admin/payments/reconciliation")
async def list_reconciliation(region: RegionName, limit: int = Query(default=20, ge=1, le=100), actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "finance.payments.read")
    rows = await db.fetch("select id::text,mismatches,result,created_at from public.reconciliation_runs where region=$1 order by created_at desc limit $2", region, limit)
    return {"items": [{**dict(x), "result": json.loads(x["result"]) if isinstance(x["result"], str) else x["result"]} for x in rows]}


# --------------------------------------------------------------------------------------------- finance payout queue (§12.5)
class PayoutReview(BaseModel):
    model_config = ConfigDict(extra="forbid")
    decision: Literal["approved", "rejected"]
    reason: str | None = Field(default=None, max_length=500)


class PayoutPolicyInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    min_amount_minor: int = Field(gt=0, le=10**13)
    dual_control_threshold_minor: int = Field(gt=0, le=10**13)
    destination_cooling_off_hours: int = Field(ge=0, le=720)


PAYOUT_STATUSES = Literal["queued", "approved", "pending_provider", "paid", "failed", "cancelled", "rejected", "reversed", "requested", "open", "all"]


@router.get("/admin/payouts")
async def admin_payouts(region: RegionName, status: PAYOUT_STATUSES = "open", limit: int = Query(default=50, ge=1, le=200),
                        actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "finance.payments.read")
    statuses = {"open": ["requested", "queued", "approved", "pending_provider"], "all": None}.get(status, [status])
    rows = await db.fetch("""select p.id::text,p.freelancer_user_id::text,coalesce(nullif(pr.display_name,''),fp.public_handle) payee,p.currency,p.amount_minor,
        p.status,p.requires_second_approval,p.first_approved_by::text,p.first_approved_at,p.approved_by::text,p.approved_at,p.decided_reason,p.failure_reason,
        p.dispatched_at,p.paid_at,p.created_at,a.display_hint,a.destination_changed_at,
        (a.destination_changed_at is not null and a.destination_changed_at>now()-interval '30 days') destination_recently_changed
      from public.payouts p join public.payout_accounts a on a.id=p.payout_account_id
      left join public.profiles pr on pr.id=p.freelancer_user_id left join public.freelancer_profiles fp on fp.user_id=p.freelancer_user_id
      where p.region=$1 and ($2::text[] is null or p.status=any($2::text[])) order by p.created_at desc limit $3""", region, statuses, limit)
    totals = await db.fetch("select status,count(*)::int n,coalesce(sum(amount_minor),0)::bigint total from public.payouts where region=$1 group by status", region)
    return {"region": region, "currency": REGIONS[region].currency, "policy": await _payout_policy(db, region), "provider_configured": provider_configured(region),
            "items": [{**dict(x), "currency": x["currency"].strip(), "own": x["freelancer_user_id"] == actor.user_id} for x in rows],
            "totals": [dict(x) for x in totals]}


@router.post("/admin/payouts/{payout_id}/review")
async def admin_review_payout(payout_id: UUID, payload: PayoutReview, _rate=Depends(rate_limit("admin.payouts.review", 60, 3600)),
                              actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "finance.payments.manage")
    require_recent_mfa(actor)
    try:
        async with db.transaction():
            out = await db.fetchval("select public.payout_review($1::uuid,$2,$3)", payout_id, payload.decision, payload.reason)
    except PAYOUT_DB_ERRORS as exc:
        raise _payout_error(exc) from exc
    return _loads(out)


async def _locked_payout(db, payout_id: UUID) -> dict:
    row = await db.fetchrow("""select p.id::text,p.freelancer_user_id::text,p.region,p.currency,p.amount_minor,p.status,p.provider_payout_ref,
        a.provider_account_ref,a.status account_status from public.payouts p join public.payout_accounts a on a.id=p.payout_account_id
      where p.id=$1::uuid for update of p""", payout_id)
    if not row:
        raise HTTPException(404, "Payout not found")
    return {**dict(row), "currency": row["currency"].strip()}


async def _payout_failed(db, p: dict, reason: str) -> None:
    await db.execute("update public.payouts set status='failed',failure_reason=$2,closed_at=now(),updated_at=now() where id=$1::uuid", p["id"], reason[:300])
    await ledger.post(db, p["region"], p["currency"], "payout_failed_reversal", "payout", p["id"], f"payout:{p['id']}:reversal", "Payout failed at provider",
                      ledger.payout_failed_reversal(p["freelancer_user_id"], int(p["amount_minor"])))
    await db.execute("select public.payout_notify($1::uuid,'payout.failed')", p["id"])


async def _payout_paid(db, p: dict, ref: str | None) -> None:
    await db.execute("""update public.payouts set status='paid',provider_payout_ref=coalesce($2,provider_payout_ref),paid_at=now(),closed_at=now(),
      updated_at=now() where id=$1::uuid""", p["id"], ref)
    await ledger.post(db, p["region"], p["currency"], "payout_paid", "payout", p["id"], f"payout:{p['id']}:paid", "Provider confirmed payout",
                      ledger.payout_paid(p["freelancer_user_id"], int(p["amount_minor"])))
    await db.execute("select public.payout_notify($1::uuid,'payout.paid')", p["id"])


@router.post("/admin/payouts/{payout_id}/dispatch")
async def admin_dispatch_payout(payout_id: UUID, _rate=Depends(rate_limit("admin.payouts.dispatch", 30, 3600)),
                                actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    """Send an approved payout to the provider. Stripe transfers carry the payout id as idempotency key, so a retry cannot pay twice."""
    await require_permission(db, actor, "finance.payments.manage")
    require_recent_mfa(actor)
    try:
        p = await _locked_payout(db, payout_id)
        if p["status"] != "approved":
            raise HTTPException(409, "Only an approved payout can be sent to the provider")
        if p["freelancer_user_id"] == actor.user_id:
            raise HTTPException(403, "The payee cannot dispatch their own payout")
        if p["account_status"] != "active":
            raise HTTPException(409, "The payout account is no longer active")
        try:
            if p["region"] == "international":
                adapter = stripe_adapter()
                if not adapter:
                    raise ProviderUnavailable("Stripe is not configured")
                ref = await adapter.transfer(p["provider_account_ref"], int(p["amount_minor"]), p["currency"], p["id"])
                await db.execute("update public.payouts set status='pending_provider',provider_payout_ref=$2,dispatched_by=$3::uuid,dispatched_at=now(),updated_at=now() where id=$1::uuid",
                                 p["id"], ref, actor.user_id)
                await _payout_paid(db, p, ref)
                return {"id": p["id"], "status": "paid", "notice": "Stripe transfer created to the payee's connected account."}
            adapter = midtrans_adapter()
            if not adapter:
                raise ProviderUnavailable("Midtrans is not configured")
            ref = await adapter.create_payout(p["provider_account_ref"], int(p["amount_minor"]), p["id"])
        except ProviderUnavailable as exc:
            raise HTTPException(503, "The payment provider is not configured. The payout stays approved; nothing was sent.") from exc
        except (ProviderError, AttributeError) as exc:
            await _payout_failed(db, p, str(exc))
            return {"id": p["id"], "status": "failed", "notice": "The provider rejected the payout; the amount was returned to the payee's payable balance."}
        await db.execute("update public.payouts set status='pending_provider',provider_payout_ref=$2,dispatched_by=$3::uuid,dispatched_at=now(),updated_at=now() where id=$1::uuid",
                         p["id"], ref, actor.user_id)
        await db.execute("select public.payout_notify($1::uuid,'payout.processing')", p["id"])
        return {"id": p["id"], "status": "pending_provider", "notice": "Submitted to Midtrans Iris. Use status sync to confirm completion."}
    except PAYOUT_DB_ERRORS as exc:
        raise _payout_error(exc) from exc


@router.post("/admin/payouts/{payout_id}/sync")
async def admin_sync_payout(payout_id: UUID, _rate=Depends(rate_limit("admin.payouts.sync", 120, 3600)),
                            actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    """Read the provider's payout status (Midtrans Iris) and record paid/failed. Never marks a payout paid without provider confirmation."""
    await require_permission(db, actor, "finance.payments.manage")
    p = await _locked_payout(db, payout_id)
    if p["status"] != "pending_provider" or p["region"] != "indonesia" or not p["provider_payout_ref"]:
        raise HTTPException(409, "Only a Midtrans payout awaiting provider confirmation can be synced")
    adapter = midtrans_adapter()
    if not adapter:
        raise HTTPException(503, "Midtrans is not configured")
    try:
        status = (await adapter.payout_status(p["provider_payout_ref"])).lower()
    except (ProviderError, ProviderUnavailable) as exc:
        raise HTTPException(502, "Midtrans Iris status is unavailable; nothing was changed") from exc
    try:
        if status == "completed":
            await _payout_paid(db, p, None)
            return {"id": p["id"], "status": "paid", "provider_status": status}
        if status in {"failed", "rejected"}:
            await _payout_failed(db, p, f"midtrans_iris_{status}")
            return {"id": p["id"], "status": "failed", "provider_status": status}
    except PAYOUT_DB_ERRORS as exc:
        raise _payout_error(exc) from exc
    return {"id": p["id"], "status": "pending_provider", "provider_status": status}


@router.get("/admin/payout-policies")
async def payout_policies(actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "finance.payments.read")
    return {"items": [{"region": r, "currency": REGIONS[r].currency, "policy": await _payout_policy(db, r)} for r in REGIONS],
            "notice": "Without a configured policy every payout needs two finance approvers and no minimum or cooling-off applies."}


@router.put("/admin/payout-policies/{region}")
async def put_payout_policy(region: RegionName, payload: PayoutPolicyInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "platform.global.manage")
    require_recent_mfa(actor)
    try:
        async with db.transaction():
            out = await db.fetchval("select public.payout_policy_upsert($1,$2,$3,$4)", region, payload.min_amount_minor,
                                    payload.dual_control_threshold_minor, payload.destination_cooling_off_hours)
    except PAYOUT_DB_ERRORS as exc:
        raise _payout_error(exc) from exc
    return _loads(out)
