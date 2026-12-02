"""Phase 17 closure — platform administration without direct database editing (Master PRD v1.3 Phase 17 exit criterion).

Access management (find accounts, grant/revoke platform roles, suspend/reactivate) for Super Admins with recent MFA, the unified
verification & moderation queue, and a system configuration page that reports whether server-side integrations are configured.
Secrets are never returned: only booleans and non-secret settings. Every change is audited by the database functions.
"""
from __future__ import annotations

import asyncio
from typing import Literal
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel, ConfigDict, Field

from domains.discovery.api.router import _loads
from domains.payments.providers import provider_configured
from domains.production.api.router import DB_ERRORS, _db_error, _has
from shared.config import settings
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
            "email_delivery_smtp": bool(settings.smtp_host and settings.smtp_from),
            "malware_scanner_configured": bool(settings.clamav_host),
            "malware_scanner_reachable": await _clamd_reachable(),
            "media_worker_enabled": bool(settings.media_worker_enabled),
            "lifecycle_worker_enabled": bool(settings.lifecycle_worker_enabled),
        },
        "public_web_url": settings.public_web_url,
        "governance": governance,
        "warnings": warnings,
        "release_checks": [{"id": k, "label": v, "status": "unverified"} for k, v in RELEASE_CHECKS],
        "notice": "Secrets and environment variables are managed in the hosting provider, never in this console.",
    }
