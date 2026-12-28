"""Capture C10: versioned QA policies for automated evidence (FR-C-92, 98). They stay on the server, so they are hashed and not signed."""
from __future__ import annotations

import json
from typing import Any
from uuid import UUID

import asyncpg
from fastapi import APIRouter, Depends, HTTPException, Query

from domains.capture.api.devices import Strict, _utc, page_cursor, parse_cursor
from domains.capture.api.tasks import _json
from domains.capture.contracts import ContractError, canonical_bytes
from domains.capture.errors import CaptureError
from domains.capture.evaluation import enabled_gates, metric_known, needs_analysis
from domains.capture.schemas import document_issues
from shared.security import Actor, db_connection, rate_limit, require_actor, require_permission

router = APIRouter(tags=["capture QA policies"])
MANAGE = "qa.operations.manage"
COLUMNS = "id,status,sha256,policy,published_at,created_at"


class QaPolicyInput(Strict):
    policy: dict[str, Any]


def _policy(row) -> dict[str, Any]:
    return {"id": str(row["id"]), "status": row["status"], "sha256": row["sha256"], "policy": _json(row["policy"]), "published_at": _utc(row["published_at"])}


async def _get(db, policy_id: UUID):
    row = await db.fetchrow(f"select {COLUMNS} from public.capture_qa_policies where id=$1::uuid", policy_id)
    if not row:
        raise HTTPException(404, "QA policy not found")
    return row


def _issues(policy: dict[str, Any]) -> list[dict[str, str]]:
    issues = document_issues("qa-policy", policy)
    if not issues:
        try:
            canonical_bytes(policy)  # also refuses 1.0 where the schema accepts an integer
        except ContractError as exc:
            issues = [{"path": "/", "rule": exc.code}]
    return issues


def _immutable() -> CaptureError:
    return CaptureError(409, "qa_policy_immutable", "A published QA policy cannot be changed; create a new version")


def _refused(issues: list[dict[str, str]]) -> CaptureError:
    return CaptureError(422, "qa_policy_invalid", "The QA policy cannot be published", {"issues": issues})


async def _check_publishable(db, policy: dict[str, Any]) -> None:
    issues = _issues(policy)
    if issues:
        raise _refused(issues)
    if not isinstance(policy["routing"].get("evidence_deadline_minutes"), int):
        raise CaptureError(422, "owner_decision_unset", "An owner decision is still open",
                           {"issues": [{"path": "/routing/evidence_deadline_minutes", "rule": "owner_decision_unset"}]})
    gates = enabled_gates(policy)
    active = {r["code"] for r in await db.fetch("select code from public.qa_reason_codes where status='active'")}
    issues = [{"path": f"/gates/{i}/condition", "rule": "metric_unknown"} for i, g in gates if not metric_known(g["condition"])]
    issues += [{"path": f"/gates/{i}/reason_codes/{n}", "rule": "reason_code_unknown"} for i, g in gates for n, c in enumerate(g["reason_codes"]) if c not in active]
    if issues:
        raise _refused(issues)


async def _save(db, policy: dict[str, Any], policy_id: UUID | None) -> dict[str, Any]:
    def invalid(message: str, details: dict[str, Any] | None = None):
        return CaptureError(422, "VALIDATION_ERROR", message, details)
    issues = _issues(policy)
    if issues:
        raise invalid("The QA policy is not valid", {"issues": issues})
    own_id = UUID(policy["policy_version_id"])
    if policy_id not in (None, own_id):
        raise invalid("The policy carries another policy_version_id")
    outcome = await db.fetchval("select public.save_capture_qa_policy($1::uuid,$2::jsonb,$3)", own_id, json.dumps(policy), policy_id is None)
    if outcome == "not_found":
        raise HTTPException(404, "QA policy not found")
    if outcome == "immutable":
        raise _immutable()
    if outcome != "ok":
        raise invalid("This QA policy id or version already exists")
    return _policy(await _get(db, own_id))


@router.get("/admin/capture/qa-policies")
async def list_policies(cursor: str | None = Query(None, min_length=1, max_length=400), limit: int = Query(20, ge=1, le=100),
                        _rate=Depends(rate_limit("capture.admin.read", 120, 60)), actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, MANAGE)
    at, last_id = parse_cursor(cursor)
    rows = await db.fetch(f"""select {COLUMNS} from public.capture_qa_policies
      where $1::timestamptz is null or (created_at,id)<($1::timestamptz,$2::uuid) order by created_at desc,id desc limit $3""", at, last_id, limit + 1)
    return {"items": [_policy(r) for r in rows[:limit]],
            "next_cursor": page_cursor(rows[limit - 1]["created_at"], rows[limit - 1]["id"]) if len(rows) > limit else None}


@router.post("/admin/capture/qa-policies", status_code=201)
async def create_policy(payload: QaPolicyInput, _rate=Depends(rate_limit("capture.admin.write", 120, 3600)),
                        actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, MANAGE)
    return await _save(db, payload.policy, None)


@router.put("/admin/capture/qa-policies/{id}")
async def update_policy(id: UUID, payload: QaPolicyInput, _rate=Depends(rate_limit("capture.admin.write", 120, 3600)),
                        actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, MANAGE)
    return await _save(db, payload.policy, id)


@router.post("/admin/capture/qa-policies/{id}/publish")
async def publish_policy(id: UUID, _rate=Depends(rate_limit("capture.admin.write", 120, 3600)), actor: Actor = Depends(require_actor),
                         db=Depends(db_connection)):
    await require_permission(db, actor, MANAGE)
    row = await _get(db, id)
    if row["status"] == "published":
        raise _immutable()
    policy = _json(row["policy"])
    await _check_publishable(db, policy)
    try:
        outcome = await db.fetchval("select public.publish_capture_qa_policy($1::uuid,$2,$3)", id, canonical_bytes(policy).decode(), needs_analysis(policy))
    except asyncpg.InvalidParameterValueError as exc:
        # The draft was edited between the read above and the lock.
        raise _refused([{"path": "/", "rule": "draft_changed"}]) from exc
    if outcome != "ok":
        raise _immutable()
    return _policy(await _get(db, id))
