"""Super Admin Master Data: user and organization directory, audited edits and structured reminders.

Email addresses are returned only to holders of platform.identity.manage with a recent TOTP session (enforced in the database by
has_permission). Reminders are fixed, localized system notifications (no free-form messaging) plus a best-effort email through the
configured SMTP provider; the delivery outcome is recorded, never assumed. Accounts are not created or hard-deleted here: users
self-register, and removal goes through suspension or the privacy erasure workflow.
"""
from __future__ import annotations

import json
from html import escape
from typing import Literal
from uuid import UUID

import asyncpg
from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel, ConfigDict, EmailStr, Field, field_validator

from domains.discovery.api.router import _loads
from domains.production.api.router import DB_ERRORS, _db_error
from shared.config import settings
from shared.email_delivery import OutboundEmail, default_email_provider, deliver_with_retry
from shared.security import Actor, db_connection, rate_limit, require_actor, require_permission

router = APIRouter(tags=["platform administration"])

ReminderKind = Literal["complete_onboarding", "complete_freelancer_profile", "create_service_listing",
                       "complete_organization_verification", "create_project_listing"]
MissingFilter = Literal["complete_onboarding", "complete_freelancer_profile", "create_service_listing",
                        "complete_organization_verification", "create_project_listing", "confirm_email"]
ORG_REMINDER_ROLES = {"vendor_owner", "vendor_admin", "enterprise_owner"}
ERRORS = (*DB_ERRORS, asyncpg.InvalidParameterValueError, asyncpg.NoDataFoundError)


def _error(exc: Exception, not_found: str = "Not found") -> HTTPException:
    if isinstance(exc, asyncpg.NoDataFoundError):
        return HTTPException(404, not_found)
    if isinstance(exc, asyncpg.InvalidParameterValueError):
        return HTTPException(422, str(getattr(exc, "message", "") or exc).split("\n")[0])
    return _db_error(exc)


class UserPatch(BaseModel):
    model_config = ConfigDict(extra="forbid")
    display_name: str | None = Field(default=None, max_length=120)
    phone: str | None = Field(default=None, max_length=40)
    country_code: str | None = Field(default=None, pattern=r"^[A-Za-z]{2}$")
    city: str | None = Field(default=None, max_length=120)


class UserEdit(BaseModel):
    model_config = ConfigDict(extra="forbid")
    patch: UserPatch
    reason: str = Field(min_length=10, max_length=500)


class OrgPatch(BaseModel):
    model_config = ConfigDict(extra="forbid")
    trading_name: str | None = Field(default=None, max_length=200)
    website: str | None = Field(default=None, max_length=300)
    business_email: EmailStr | None = None
    industry: str | None = Field(default=None, max_length=120)
    contact_person: str | None = Field(default=None, max_length=200)
    authorized_representative: str | None = Field(default=None, max_length=200)

    @field_validator("website")
    @classmethod
    def _website(cls, value: str | None) -> str | None:
        if value and not value.lower().startswith(("https://", "http://")):
            raise ValueError("website must start with http:// or https://")
        return value


class OrgEdit(BaseModel):
    model_config = ConfigDict(extra="forbid")
    patch: OrgPatch
    reason: str = Field(min_length=10, max_length=500)


class Reminder(BaseModel):
    model_config = ConfigDict(extra="forbid")
    kind: ReminderKind


class BulkReminder(BaseModel):
    model_config = ConfigDict(extra="forbid")
    kind: ReminderKind
    user_ids: list[UUID] = Field(min_length=1, max_length=50)


def _patch(model: BaseModel) -> dict:
    data = model.model_dump(exclude_unset=True)
    if not data:
        raise HTTPException(422, "Nothing to update")
    return {k: (str(v) if v is not None else "") for k, v in data.items()}


def _reminder_email(result: dict) -> OutboundEmail:
    locale = result.get("locale") or "en"
    url = f"{settings.public_web_url.rstrip('/')}{'/id' if locale == 'id' else ''}/workspace"
    cta = "Buka Workspace EgvoX" if locale == "id" else "Open your EgvoX Workspace"
    title, body = str(result["title"]), str(result["body"])
    return OutboundEmail(
        recipient=str(result["email"]), subject=f"EgvoX — {title}", text=f"{title}\n\n{body}\n\n{cta}: {url}",
        html=f"<p><strong>{escape(title)}</strong></p><p>{escape(body)}</p><p><a href=\"{escape(url, quote=True)}\">{escape(cta)}</a></p>")


async def _send_reminder(db, user_id: UUID, kind: str, organization_id: UUID | None = None) -> dict:
    try:
        async with db.transaction():
            result = _loads(await db.fetchval("select public.admin_send_reminder($1::uuid,$2,$3::uuid)", user_id, kind, organization_id), {})
    except ERRORS as exc:
        raise _error(exc, "User not found") from exc
    status, _attempts, error_code = await deliver_with_retry(default_email_provider(), _reminder_email(result), max_attempts=2)
    await db.execute("select public.admin_record_reminder_email($1::uuid,$2,$3)", result["reminder_id"], status, error_code)
    return {"reminder_id": result["reminder_id"], "user_id": str(user_id), "kind": kind, "notification": "sent",
            "email": status, "email_error_code": error_code}


# ---------------------------------------------------------------------------------------------------------- users
@router.get("/admin/directory/users")
async def user_directory(q: str | None = Query(default=None, max_length=120),
                         persona: Literal["freelancer", "vendor", "enterprise", "platform", "none"] | None = None,
                         missing: MissingFilter | None = None, status: Literal["active", "suspended", "deleted"] | None = None,
                         limit: int = Query(default=25, ge=1, le=100), offset: int = Query(default=0, ge=0, le=100000),
                         actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "platform.identity.manage")
    try:
        return _loads(await db.fetchval("select public.admin_user_directory($1,$2,$3,$4,$5,$6)", q, persona, missing, status, limit, offset), {})
    except ERRORS as exc:
        raise _error(exc) from exc


@router.get("/admin/directory/users/{user_id}")
async def user_detail(user_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "platform.identity.manage")
    data = _loads(await db.fetchval("select public.admin_user_detail($1::uuid)", user_id), None)
    if not data:
        raise HTTPException(404, "User not found")
    return data


@router.patch("/admin/directory/users/{user_id}")
async def user_edit(user_id: UUID, payload: UserEdit, _rate=Depends(rate_limit("admin.directory.edit", 120, 3600)),
                    actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "platform.identity.manage")
    try:
        async with db.transaction():
            return _loads(await db.fetchval("select public.admin_update_user_profile($1::uuid,$2::jsonb,$3)", user_id,
                                            json.dumps(_patch(payload.patch)), payload.reason.strip()), {})
    except ERRORS as exc:
        raise _error(exc, "User not found") from exc


@router.post("/admin/directory/users/{user_id}/reminders")
async def user_reminder(user_id: UUID, payload: Reminder, _rate=Depends(rate_limit("admin.directory.remind", 300, 3600)),
                        actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "platform.identity.manage")
    return await _send_reminder(db, user_id, payload.kind)


@router.post("/admin/directory/reminders/bulk")
async def bulk_reminder(payload: BulkReminder, _rate=Depends(rate_limit("admin.directory.remind_bulk", 20, 3600)),
                        actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    """Sends one reminder kind to up to 50 selected users; each user succeeds or fails independently (e.g. 24-hour limit)."""
    await require_permission(db, actor, "platform.identity.manage")
    results = []
    for user_id in dict.fromkeys(payload.user_ids):
        try:
            results.append(await _send_reminder(db, user_id, payload.kind))
        except HTTPException as exc:
            results.append({"user_id": str(user_id), "kind": payload.kind, "notification": "not_sent", "error": exc.detail})
    return {"items": results, "sent": sum(1 for r in results if r.get("notification") == "sent")}


# -------------------------------------------------------------------------------------------------- organizations
@router.get("/admin/directory/organizations")
async def org_directory(q: str | None = Query(default=None, max_length=120), kind: Literal["vendor", "enterprise"] | None = None,
                        verification: Literal["draft", "submitted", "under_review", "changes_requested", "approved", "rejected",
                                              "suspended", "expired"] | None = None,
                        limit: int = Query(default=25, ge=1, le=100), offset: int = Query(default=0, ge=0, le=100000),
                        actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "platform.identity.manage")
    try:
        return _loads(await db.fetchval("select public.admin_org_directory($1,$2,$3,$4,$5)", q, kind, verification, limit, offset), {})
    except ERRORS as exc:
        raise _error(exc) from exc


@router.get("/admin/directory/organizations/{organization_id}")
async def org_detail(organization_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "platform.identity.manage")
    data = _loads(await db.fetchval("select public.admin_org_detail($1::uuid)", organization_id), None)
    if not data:
        raise HTTPException(404, "Organization not found")
    return data


@router.patch("/admin/directory/organizations/{organization_id}")
async def org_edit(organization_id: UUID, payload: OrgEdit, _rate=Depends(rate_limit("admin.directory.edit", 120, 3600)),
                   actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "platform.identity.manage")
    try:
        async with db.transaction():
            return _loads(await db.fetchval("select public.admin_update_organization($1::uuid,$2::jsonb,$3)", organization_id,
                                            json.dumps(_patch(payload.patch)), payload.reason.strip()), {})
    except ERRORS as exc:
        raise _error(exc, "Organization not found") from exc


@router.post("/admin/directory/organizations/{organization_id}/reminders")
async def org_reminder(organization_id: UUID, payload: Reminder, _rate=Depends(rate_limit("admin.directory.remind", 300, 3600)),
                       actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    """Reminds the organization's active owners/admins (one templated notification each)."""
    await require_permission(db, actor, "platform.identity.manage")
    if payload.kind not in ("complete_organization_verification", "create_project_listing"):
        raise HTTPException(422, "Organization reminders cover verification and project listings")
    data = _loads(await db.fetchval("select public.admin_org_detail($1::uuid)", organization_id), None)
    if not data:
        raise HTTPException(404, "Organization not found")
    recipients = [m["user_id"] for m in data.get("members", []) if m.get("status") == "active" and m.get("account_status") == "active"
                  and m.get("role_id") in ORG_REMINDER_ROLES]
    if not recipients:
        raise HTTPException(409, "This organization has no active owner or admin to remind")
    results = []
    for user_id in recipients:
        try:
            results.append(await _send_reminder(db, UUID(user_id), payload.kind, organization_id))
        except HTTPException as exc:
            results.append({"user_id": user_id, "kind": payload.kind, "notification": "not_sent", "error": exc.detail})
    return {"items": results, "sent": sum(1 for r in results if r.get("notification") == "sent")}
