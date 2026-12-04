"""Freelancer referral program (ADR-0004, Atlas Capture milestone model).

Freelancers share a personal code. When the referred freelancer's QA-approved video hours reach a milestone of the
program bound to the referral, both sides receive that milestone's bonus in their earnings (ledger), withdrawn through the
normal payout workflow. All rules, evaluation and postings live in the database (migration 20261219000100); this router
validates input, maps errors and builds the share link. Programs are configured by the platform owner; nothing is seeded.
"""
from __future__ import annotations

import json
from typing import Literal
from uuid import UUID

import asyncpg
from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel, ConfigDict, Field, model_validator

from domains.discovery.api.router import _loads
from shared.config import settings
from shared.security import Actor, db_connection, rate_limit, require_actor

router = APIRouter(tags=["referral"])

# Database error text -> stable API message (each has an Indonesian translation in shared/messages_id.py).
MESSAGES: dict[str, tuple[int, str]] = {
    "a referral code was already applied to this account": (409, "A referral code was already applied to this account"),
    "referral code not found": (404, "Referral code not found"),
    "you cannot use your own referral code": (422, "You cannot use your own referral code"),
    "mutual referrals are not allowed": (422, "Mutual referrals are not allowed"),
    "complete your freelancer profile before applying a referral code": (409, "Complete your freelancer profile before applying a referral code"),
    "complete your freelancer profile to get a referral code": (409, "Complete your freelancer profile to get a referral code"),
    "referral codes apply only within the same payment region": (422, "Referral codes apply only within the same payment region"),
    "no referral program is active in your region": (409, "No referral program is active in your region"),
    "the period to apply a referral code has ended for this account": (422, "The period to apply a referral code has ended for this account"),
    "a referral code must be applied before your first approved work": (422, "A referral code must be applied before your first approved work"),
    "account is not active": (403, "Account is not active"),
    "IDR amounts must be whole rupiah": (422, "IDR amounts must be whole rupiah"),
    "referral bonuses are paid in USD under the global program": (422, "Referral bonuses are paid in USD under the global program"),
    "milestone thresholds must increase": (422, "Milestone thresholds must increase"),
    "add at least one milestone": (422, "Add at least one milestone"),
    "only draft referral programs can be edited": (409, "Only draft referral programs can be edited"),
    "only draft referral programs can be deleted": (409, "Only draft referral programs can be deleted"),
    "only a draft referral program can be activated": (409, "Only a draft referral program can be activated"),
    "only an active referral program can be retired": (409, "Only an active referral program can be retired"),
    "only an active referral can be voided": (409, "Only an active referral can be voided"),
    "this referral bonus was already voided": (409, "This referral bonus was already voided"),
    "you cannot void your own referral bonus": (403, "You cannot void your own referral bonus"),
    "insufficient settled funds for this posting": (409, "The freelancer's earnings balance no longer covers this bonus; it cannot be voided"),
    "referral program not found": (404, "Referral program not found"),
    "referral bonus not found": (404, "Referral bonus not found"),
    "referral not found": (404, "Referral not found"),
}


def _db_error(exc: Exception) -> HTTPException:
    text = str(exc)
    for needle, (status, message) in MESSAGES.items():
        if needle in text:
            return HTTPException(status, message)
    if isinstance(exc, asyncpg.InsufficientPrivilegeError):
        return HTTPException(403, "You do not have authority for this referral action")
    if isinstance(exc, asyncpg.NoDataFoundError):
        return HTTPException(404, "Referral record not found")
    return HTTPException(409, "The referral action violates a program rule")


async def _call(db, sql: str, *args):
    try:
        async with db.transaction():
            return await db.fetchval(sql, *args)
    except (asyncpg.RaiseError, asyncpg.InsufficientPrivilegeError, asyncpg.CheckViolationError, asyncpg.UniqueViolationError,
            asyncpg.NoDataFoundError, asyncpg.ObjectNotInPrerequisiteStateError, asyncpg.InvalidParameterValueError) as exc:
        raise _db_error(exc) from exc


def share_link(code: str | None, locale: str) -> str | None:
    if not code:
        return None
    return settings.public_web_url.rstrip("/") + ("/id" if locale == "id" else "") + "/register?ref=" + code


# ------------------------------------------------------------------------------------------------- freelancer
@router.get("/freelancer/referral")
async def my_referral(locale: Literal["en", "id"] = "en", actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    data = _loads(await _call(db, "select public.referral_overview()"), {}) or {}
    data["link"] = share_link(data.get("code"), locale)
    return data


@router.post("/freelancer/referral/code")
async def create_code(locale: Literal["en", "id"] = "en", actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    code = await _call(db, "select public.referral_my_code()")
    return {"code": code, "link": share_link(code, locale)}


class ClaimInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    code: str = Field(min_length=8, max_length=8, pattern=r"^[A-Za-z0-9]{8}$")


@router.post("/freelancer/referral/claim")
async def claim(payload: ClaimInput, _rate=Depends(rate_limit("referral.claim", 10, 3600)), actor: Actor = Depends(require_actor),
                db=Depends(db_connection)):
    return _loads(await _call(db, "select public.referral_claim($1)", payload.code), {})


@router.post("/freelancer/referral/refresh")
async def refresh(_rate=Depends(rate_limit("referral.refresh", 30, 3600)), actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    return {"rewards_created": await _call(db, "select public.referral_refresh_mine()")}


# ------------------------------------------------------------------------------------------------- administration
class MilestoneInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    approved_minutes: int = Field(ge=1, le=600000)
    referrer_reward_minor: int = Field(ge=0, le=10**12)
    referee_reward_minor: int = Field(ge=0, le=10**12)

    @model_validator(mode="after")
    def _some_reward(self):
        if self.referrer_reward_minor + self.referee_reward_minor <= 0:
            raise ValueError("each milestone needs a bonus for at least one side")
        return self


class ProgramInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    id: UUID | None = None
    # One global USD program (ADR-0004 revision 1): Indonesian freelancers earn the same USD bonuses.
    region: Literal["international"] = "international"
    attribution_window_days: int = Field(ge=1, le=365)
    terms_summary: str = Field(default="", max_length=2000)
    milestones: list[MilestoneInput] = Field(min_length=1, max_length=10)

    @model_validator(mode="after")
    def _increasing(self):
        minutes = [m.approved_minutes for m in self.milestones]
        if any(b <= a for a, b in zip(minutes, minutes[1:])):
            raise ValueError("milestone thresholds must increase")
        return self


class ReasonInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    reason: str = Field(min_length=3, max_length=500)


@router.get("/admin/referrals")
async def admin_overview(limit: int = Query(50, ge=1, le=200), offset: int = Query(0, ge=0), actor: Actor = Depends(require_actor),
                         db=Depends(db_connection)):
    return _loads(await _call(db, "select public.referral_admin_overview($1,$2)", limit, offset), {})


@router.post("/admin/referral-programs")
async def save_program(payload: ProgramInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    pid = await _call(db, "select public.referral_program_save($1::uuid,$2,$3,$4,$5::jsonb)", payload.id, payload.region,
                      payload.attribution_window_days, payload.terms_summary.strip(), json.dumps([m.model_dump() for m in payload.milestones]))
    return {"id": str(pid), "status": "draft"}


@router.post("/admin/referral-programs/{program_id}/activate")
async def activate_program(program_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    return _loads(await _call(db, "select public.referral_program_activate($1::uuid)", program_id), {})


@router.post("/admin/referral-programs/{program_id}/retire")
async def retire_program(program_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    return _loads(await _call(db, "select public.referral_program_retire($1::uuid)", program_id), {})


@router.delete("/admin/referral-programs/{program_id}")
async def delete_program(program_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _call(db, "select public.referral_program_delete_draft($1::uuid)", program_id)
    return {"id": str(program_id), "deleted": True}


@router.post("/admin/referrals/{referral_id}/void")
async def void_referral(referral_id: UUID, payload: ReasonInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    return _loads(await _call(db, "select public.referral_void($1::uuid,$2)", referral_id, payload.reason.strip()), {})


@router.post("/admin/referrals/{referral_id}/reevaluate")
async def reevaluate(referral_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    return {"rewards_created": await _call(db, "select public.referral_admin_reevaluate($1::uuid)", referral_id)}


@router.post("/admin/referral-rewards/{reward_id}/void")
async def void_reward(reward_id: UUID, payload: ReasonInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    return _loads(await _call(db, "select public.referral_reward_void($1::uuid,$2)", reward_id, payload.reason.strip()), {})
