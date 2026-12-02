"""Phase 17 — Operations oversight (Master PRD v1.3 Phase 17: order oversight, project oversight, audit, reports).

Read-only cross-organization views for platform operations, the searchable audit trail and operational reports. Every figure
is computed from stored records by restricted database functions; nothing is estimated or filled in, and empty results stay
empty. Platform roles need recent MFA (enforced by require_permission and has_permission).
"""
from __future__ import annotations

import csv
import io
import json
from datetime import datetime
from typing import Literal
from uuid import UUID

import asyncpg
from fastapi import APIRouter, Depends, HTTPException, Query
from fastapi.responses import Response

from domains.discovery.api.router import _loads
from shared.security import Actor, db_connection, rate_limit, require_actor, require_permission

router = APIRouter(tags=["operations oversight"])
WorkOrderStatus = Literal["funding_pending", "funding_confirmed", "active", "canceled"]


@router.get("/admin/oversight/work-orders")
async def work_orders(status: WorkOrderStatus | None = None, q: str | None = Query(default=None, max_length=80), before: datetime | None = None,
                      limit: int = Query(default=50, ge=1, le=100), actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "platform.oversight.read")
    items = _loads(await db.fetchval("select public.oversight_work_orders($1,$2,$3,$4)", status, (q or "").strip() or None, before, limit), []) or []
    return {"items": items, "next_before": items[-1]["created_at"] if len(items) == limit else None}


@router.get("/admin/oversight/work-orders/{work_order_id}")
async def work_order(work_order_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "platform.oversight.read")
    data = _loads(await db.fetchval("select public.oversight_work_order($1::uuid)", work_order_id), None)
    if not data:
        raise HTTPException(404, "Work Order not found")
    return data


@router.get("/admin/oversight/projects")
async def projects(kind: Literal["catalog", "official"] = "catalog", status: str | None = Query(default=None, pattern=r"^[a-z_]{3,30}$"),
                   q: str | None = Query(default=None, max_length=80), limit: int = Query(default=50, ge=1, le=100),
                   actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "platform.oversight.read")
    return {"kind": kind, "items": _loads(await db.fetchval("select public.oversight_projects($1,$2,$3,$4)", kind, status, (q or "").strip() or None, limit), []) or []}


@router.get("/admin/audit")
async def audit(actor_user_id: UUID | None = None, action: str | None = Query(default=None, pattern=r"^[a-z0-9_.]{2,80}$"),
                target_type: str | None = Query(default=None, pattern=r"^[a-z][a-z0-9_]{1,63}$"), target_id: UUID | None = None,
                request_id: str | None = Query(default=None, max_length=100), since: datetime | None = Query(default=None, alias="from"),
                until: datetime | None = Query(default=None, alias="to"), before_id: int | None = Query(default=None, ge=1),
                limit: int = Query(default=50, ge=1, le=200), _rate=Depends(rate_limit("admin.audit", 240, 3600)),
                actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "platform.audit.read")
    data = _loads(await db.fetchval("select public.audit_search($1::uuid,$2,$3,$4::uuid,$5,$6,$7,$8,$9)", actor_user_id, action, target_type, target_id,
                                    request_id, since, until, before_id, limit), None)
    facets = _loads(await db.fetchval("select public.audit_facets()"), {}) or {}
    return {**(data or {"items": [], "next_before_id": None}), "facets": facets}


async def _report(db, since: datetime | None, until: datetime | None) -> dict:
    try:
        return _loads(await db.fetchval("select public.ops_report($1,$2)", since, until), {}) or {}
    except asyncpg.DataError as exc:
        raise HTTPException(422, "The report window must be positive and at most one year") from exc
    except asyncpg.RaiseError as exc:
        raise HTTPException(422, "The report window must be positive and at most one year") from exc


@router.get("/admin/reports/operations")
async def operations_report(since: datetime | None = Query(default=None, alias="from"), until: datetime | None = Query(default=None, alias="to"),
                            actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "platform.reports.read")
    return await _report(db, since, until)


def _flatten(prefix: str, value, rows: list[tuple[str, str]]) -> None:
    if isinstance(value, dict):
        for k, v in value.items():
            _flatten(f"{prefix}.{k}" if prefix else k, v, rows)
    else:
        rows.append((prefix, "" if value is None else json.dumps(value) if isinstance(value, (list, dict)) else str(value)))


@router.get("/admin/reports/operations.csv")
async def operations_report_csv(since: datetime | None = Query(default=None, alias="from"), until: datetime | None = Query(default=None, alias="to"),
                                actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "platform.reports.read")
    data = await _report(db, since, until)
    rows: list[tuple[str, str]] = []
    _flatten("", data, rows)
    buf = io.StringIO()
    w = csv.writer(buf)
    w.writerow(["metric", "value"])
    w.writerows(rows)
    return Response(buf.getvalue(), media_type="text/csv", headers={"Content-Disposition": 'attachment; filename="egvox-operations-report.csv"'})
