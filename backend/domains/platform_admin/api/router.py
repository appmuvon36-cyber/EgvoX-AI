"""Phase 17 closure — platform administration without direct database editing (Master PRD v1.3 Phase 17 exit criterion).

Access management (find accounts, grant/revoke platform roles, suspend/reactivate) for Super Admins with recent MFA, the unified
verification & moderation queue, and a system configuration page that reports whether server-side integrations are configured.
Secrets are never returned: only booleans and non-secret settings. Every change is audited by the database functions.
"""
from __future__ import annotations

import asyncio
import json
from typing import Literal
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel, ConfigDict, Field

from domains.discovery.api.router import _loads
from domains.payments.providers import provider_configured, verify_credentials
from domains.production.api.router import DB_ERRORS, _db_error, _has
from shared.config import settings
from shared.email_delivery import email_transport
from shared.security import Actor, db_connection, rate_limit, require_actor, require_permission

router = APIRouter(tags=["platform administration"])
PLATFORM_ROLES = Literal["super_admin", "platform_sales_partnership", "platform_project_manager", "data_operations", "qa_reviewer",
                         "finance_operator", "trust_safety", "compliance_officer"]
# Production prerequisites deferred to the release gate (AGENTS.md §14): reported as items to verify, never as configured.
RELEASE_CHECKS = [
    ("auth_site_url", "Supabase Auth Site URL and redirect allowlist"),
    ("auth_password_policy", "Hosted password policy, including leaked-password protection"),
    ("auth_mfa", "Hosted TOTP enforcement settings"),
    ("auth_sessions", "JWT signing, JWT lifetime and session lifetime"),
    ("smtp_sender_domain", "SMTP credentials and verified sender domain"),
    ("backups", "Backup / point-in-time recovery availability and restore verification"),
]


class RoleChange(BaseModel):
    model_config = ConfigDict(extra="forbid")
    role_id: PLATFORM_ROLES
    grant: bool
    reason: str = Field(min_length=10, max_length=500)


class StatusChange(BaseModel):
    model_config = ConfigDict(extra="forbid")
    status: Literal["active", "suspended"]
    reason: str = Field(min_length=10, max_length=500)


# --------------------------------------------------------------------------------------------------------- access
@router.get("/admin/access/users")
async def find_users(q: str = Query(min_length=3, max_length=120), _rate=Depends(rate_limit("admin.access.search", 120, 3600)),
                     actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "platform.identity.manage")
    return {"items": _loads(await db.fetchval("select public.admin_find_users($1)", q), []) or []}


@router.get("/admin/access/users/{user_id}")
async def user_access(user_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "platform.identity.manage")
    data = _loads(await db.fetchval("select public.admin_user_access($1::uuid)", user_id), None)
    if not data:
        raise HTTPException(404, "User not found")
    return data


@router.post("/admin/access/users/{user_id}/roles")
async def change_role(user_id: UUID, payload: RoleChange, _rate=Depends(rate_limit("admin.access.change", 60, 3600)),
                      actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "platform.identity.manage")
    try:
        async with db.transaction():
            return _loads(await db.fetchval("select public.admin_set_platform_role($1::uuid,$2,$3,$4)", user_id, payload.role_id, payload.grant,
                                            payload.reason.strip()), {})
    except DB_ERRORS as exc:
        raise _db_error(exc) from exc


@router.post("/admin/access/users/{user_id}/status")
async def change_status(user_id: UUID, payload: StatusChange, _rate=Depends(rate_limit("admin.access.change", 60, 3600)),
                        actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "platform.identity.manage")
    try:
        async with db.transaction():
            return _loads(await db.fetchval("select public.admin_set_account_status($1::uuid,$2,$3)", user_id, payload.status, payload.reason.strip()), {})
    except DB_ERRORS as exc:
        if type(exc).__name__ == "RaiseError" and "not found" in str(exc):
            raise HTTPException(404, "User not found") from exc
        raise _db_error(exc) from exc


@router.get("/admin/access/roster")
async def roster(actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "platform.identity.manage")
    return {"items": _loads(await db.fetchval("select public.admin_platform_roster()"), []) or []}


# ------------------------------------------------------------------------------------------------- review queue
@router.get("/admin/review-queue")
async def review_queue(actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "platform.oversight.read")
    items = _loads(await db.fetchval("select public.admin_review_queue()"), []) or []
    counts: dict[str, int] = {}
    for i in items:
        counts[i["kind"]] = counts.get(i["kind"], 0) + 1
    return {"items": items, "counts": counts}


# ---------------------------------------------------------------------------------------------- configuration
async def _clamd_reachable() -> bool | None:
    if not settings.clamav_host:
        return None
    try:
        reader, writer = await asyncio.wait_for(asyncio.open_connection(settings.clamav_host, settings.clamav_port), timeout=2)
        writer.write(b"zPING\0")
        await writer.drain()
        reply = await asyncio.wait_for(reader.read(16), timeout=2)
        writer.close()
        return reply.strip(b"\0\n ") == b"PONG"
    except (OSError, asyncio.TimeoutError):
        return False


@router.get("/admin/system/configuration")
async def system_configuration(actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    if await _has(db, "platform.identity.manage"):
        await require_permission(db, actor, "platform.identity.manage")
    else:
        await require_permission(db, actor, "platform.oversight.read")
    governance = _loads(await db.fetchval("select public.admin_governance_summary()"), {}) or {}
    finance_operators = int((governance.get("platform_roles") or {}).get("finance_operator", 0))
    warnings = []
    if finance_operators < 2:
        warnings.append("dual_control_needs_two_finance_operators")
    if (governance.get("retention_policies") or {}).get("awaiting_owner_review"):
        warnings.append("retention_policies_awaiting_owner_review")
    if (governance.get("privacy_jurisdictions") or {}).get("awaiting_owner_review"):
        warnings.append("privacy_jurisdictions_awaiting_owner_review")
    return {
        "integrations": {
            "payments_international_stripe": provider_configured("international"),
            "payments_indonesia_midtrans": provider_configured("indonesia"),
            "midtrans_production_mode": bool(settings.midtrans_is_production),
            "payouts_indonesia_iris": bool(settings.midtrans_iris_creator_key),
            "email_delivery_smtp": email_transport() is not None,
            "malware_scanner_configured": bool(settings.clamav_host),
            "malware_scanner_reachable": await _clamd_reachable(),
            "media_worker_enabled": bool(settings.media_worker_enabled),
            "lifecycle_worker_enabled": bool(settings.lifecycle_worker_enabled),
        },
        "public_web_url": settings.public_web_url,
        "governance": governance,
        "warnings": warnings,
        "release_checks": [{"id": k, "label": v, "status": "unverified"} for k, v in RELEASE_CHECKS],
        "readiness": await _readiness(db),
        "notice": "Secrets and environment variables are managed in the hosting provider, never in this console.",
    }


# ---------------------------------------------------------------------------------------- Phase 21 release readiness
API_PUBLIC_URL = "https://api.egvox.com"


def _item(item_id: str, ok: bool | None, detail: str, owner_action: str | None = None) -> dict:
    return {"id": item_id, "status": "ready" if ok else ("unknown" if ok is None else "action_required"), "detail": detail,
            "owner_action": None if ok else owner_action}


async def _readiness(db) -> dict:
    """Configuration presence only (booleans and counts). Never returns secret values."""
    data = _loads(await db.fetchval("select public.admin_release_readiness()"), {}) or {}
    legal = data.get("legal_documents") or {}
    items = [
        _item("payments_stripe_keys", bool(settings.stripe_secret_key), "Stripe secret key (international top-ups, payouts)",
              "Set STRIPE_SECRET_KEY on Railway service egvox-api"),
        _item("payments_stripe_webhook", bool(settings.stripe_webhook_secret),
              f"Stripe webhook endpoint {API_PUBLIC_URL}/api/v1/webhooks/stripe with signing secret",
              "Create the webhook in Stripe (events: checkout.session.completed, checkout.session.async_payment_succeeded, checkout.session.async_payment_failed, checkout.session.expired, account.updated) and set STRIPE_WEBHOOK_SECRET"),
        _item("payments_midtrans_key", bool(settings.midtrans_server_key),
              f"Midtrans server key ({'production' if settings.midtrans_is_production else 'sandbox'}); notification URL {API_PUBLIC_URL}/api/v1/webhooks/midtrans",
              "Set MIDTRANS_SERVER_KEY (and MIDTRANS_IS_PRODUCTION=true only for live) and the notification URL in the Midtrans dashboard"),
        _item("payouts_midtrans_iris", bool(settings.midtrans_iris_creator_key), "Midtrans Iris creator key (Indonesian payouts)",
              "Set MIDTRANS_IRIS_CREATOR_KEY when Iris is approved for the account"),
        _item("payment_capabilities", (data.get("active_payment_capabilities") or 0) > 0, "Enabled provider/country capabilities",
              "Enable provider capabilities in Global operations"),
        _item("email_smtp", email_transport() is not None, "Transactional email (Resend HTTPS API or SMTP)", "Set RESEND_API_KEY or SMTP_* variables, plus SMTP_FROM"),
        _item("storage_service_role", bool(settings.supabase_service_role_key), "Private media storage access (server-side only)",
              "Set SUPABASE_SERVICE_ROLE_KEY on egvox-api"),
        _item("malware_scanner", bool(settings.clamav_host), "Malware scanner for uploads (ClamAV)", "Set CLAMAV_HOST/CLAMAV_PORT"),
        _item("push_expo", bool(settings.expo_push_access_token), "Expo push enhanced security token (optional)",
              "Optional: set EXPO_PUSH_ACCESS_TOKEN after creating the EAS project"),
        _item("super_admin_mfa", (data.get("super_admins_with_mfa") or 0) >= 1 and data.get("super_admins_with_mfa") == data.get("super_admins"),
              f"Super Admins with verified TOTP: {data.get('super_admins_with_mfa', 0)}/{data.get('super_admins', 0)}",
              "Each Super Admin enrolls TOTP in Account → Security"),
        _item("finance_dual_control", (data.get("finance_operators_with_mfa") or 0) >= 2,
              f"Finance Operators with MFA: {data.get('finance_operators_with_mfa', 0)} (two required for dual control)",
              "Grant finance_operator to two people; both enroll TOTP"),
    ]
    for kind in ("organization_terms", "freelancer_terms", "recruiter_terms", "privacy_notice"):
        k = legal.get(kind) or {}
        items.append(_item(f"legal_{kind}", (k.get("published") or 0) > 0,
                           f"Legal document {kind}: {k.get('published', 0)} published ({', '.join(k.get('locales') or []) or 'none'}), {k.get('drafts', 0)} draft",
                           "Legal team supplies the text; publish it in Global operations → Legal documents (EN and ID)"))
    ready = sum(1 for i in items if i["status"] == "ready")
    return {"items": items, "ready": ready, "total": len(items)}


class CredentialCheck(BaseModel):
    model_config = ConfigDict(extra="forbid")
    region: Literal["international", "indonesia"]


@router.post("/admin/system/payment-credentials/verify")
async def verify_payment_credentials(body: CredentialCheck, actor: Actor = Depends(require_actor), db=Depends(db_connection),
                                     _rate=Depends(rate_limit("admin.payment_credentials.verify", 10, 300))):
    """Read-only provider call (no charge, customer or payout is created); result is audited without any secret."""
    await require_permission(db, actor, "platform.identity.manage")
    result = await verify_credentials(body.region)
    await db.execute("select public.record_payment_credential_check($1,$2::jsonb)", body.region, json.dumps(result))
    return {"region": body.region, **result}
