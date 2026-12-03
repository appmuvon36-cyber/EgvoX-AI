"""Persona dashboards (KPIs, monthly series, status breakdowns, recent transactions) from real records only.

Every figure is computed by public.dashboard_analytics() from persisted rows with an explicit authority check per scope.
Nothing is estimated: when a persona has no records the response carries empty series and zero counts.
"""
from __future__ import annotations

import json
from typing import Literal
from uuid import UUID

import asyncpg
from fastapi import APIRouter, Depends, HTTPException, Query

from shared.security import Actor, db_connection, require_actor

router = APIRouter(tags=["dashboards"])
Scope = Literal["freelancer", "vendor", "enterprise", "platform", "dataops"]


@router.get("/dashboard/analytics")
async def dashboard_analytics(scope: Scope, organization_id: UUID | None = None, months: int = Query(default=6, ge=1, le=24),
                              actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    if scope in ("vendor", "enterprise") and organization_id is None:
        raise HTTPException(422, "organization_id is required for organization dashboards")
    try:
        async with db.transaction():
            raw = await db.fetchval("select public.dashboard_analytics($1,$2::uuid,$3)", scope, organization_id, months)
    except asyncpg.InsufficientPrivilegeError as exc:
        raise HTTPException(403, "You do not have access to this dashboard") from exc
    return json.loads(raw) if isinstance(raw, str) else raw
