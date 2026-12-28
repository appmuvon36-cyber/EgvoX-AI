"""Capture C7: versioned catalogs of approved EN/ID guidance texts (FR-C-50, 93, 98). Publishing approves and signs the texts."""
from __future__ import annotations

import json
from typing import Any
from uuid import UUID

import asyncpg
from fastapi import APIRouter, Depends, HTTPException, Query

from domains.capture.api.devices import Strict, _utc, page_cursor, parse_cursor
from domains.capture.api.tasks import _json
from domains.capture.contracts import ContractError, canonical_bytes, missing_cooldowns
from domains.capture.errors import CaptureError
from domains.capture.schemas import document_issues
from domains.capture.signing import sign_document
from shared.security import Actor, db_connection, rate_limit, require_actor, require_permission

router = APIRouter(tags=["capture prompts"])
PROFILES = "capture.profile.manage"
COLUMNS = "id,status,sha256,key_id,catalog,published_at,created_at"


class PromptCatalogInput(Strict):
    catalog: dict[str, Any]


def _catalog(row) -> dict[str, Any]:
    return {"id": str(row["id"]), "status": row["status"], "sha256": row["sha256"], "key_id": row["key_id"], "catalog": _json(row["catalog"]),
            "published_at": _utc(row["published_at"])}


async def _get(db, catalog_id: UUID):
    row = await db.fetchrow(f"select {COLUMNS} from public.capture_prompt_catalogs where id=$1::uuid", catalog_id)
    if not row:
        raise HTTPException(404, "Prompt catalog not found")
    return row


def _issues(catalog: dict[str, Any]) -> list[dict[str, str]]:
    issues = document_issues("prompt-catalog", catalog)
    if not issues:
        try:
            canonical_bytes(catalog)  # also refuses 1.0 where the schema accepts an integer
        except ContractError as exc:
            issues = [{"path": "/", "rule": exc.code}]
    return issues


def _immutable() -> CaptureError:
    return CaptureError(409, "prompt_catalog_immutable", "A published prompt catalog cannot be changed; create a new version")


def _refused(issues: list[dict[str, str]]) -> CaptureError:
    return CaptureError(422, "prompt_catalog_invalid", "The prompt catalog cannot be published", {"issues": issues})


async def profile_catalog_issues(db, profile: dict[str, Any]) -> list[dict[str, str]]:
    """What a profile still needs from the catalog it names. A published catalog never changes, so the answer stays true."""
    catalog_id = profile["guidance"]["prompt_catalog_version_id"]
    if catalog_id is None:
        return []
    row = await db.fetchrow("select status,catalog from public.capture_prompt_catalogs where id=$1::uuid", UUID(catalog_id))
    if not row or row["status"] != "published":
        return [{"path": "/guidance/prompt_catalog_version_id", "rule": "prompt_catalog_not_published"}]
    return [{"path": f"/guidance/cooldowns_ms/{key}", "rule": "cooldown_missing"} for key in missing_cooldowns(profile, _json(row["catalog"]))]


async def _save(db, catalog: dict[str, Any], catalog_id: UUID | None) -> dict[str, Any]:
    def invalid(message: str, details: dict[str, Any] | None = None):
        return CaptureError(422, "VALIDATION_ERROR", message, details)
    issues = _issues(catalog)
    if issues:
        raise invalid("The prompt catalog is not valid", {"issues": issues})
    own_id = UUID(catalog["catalog_version_id"])
    if catalog_id not in (None, own_id):
        raise invalid("The catalog carries another catalog_version_id")
    outcome = await db.fetchval("select public.save_capture_prompt_catalog($1::uuid,$2::jsonb,$3)", own_id, json.dumps(catalog), catalog_id is None)
    if outcome == "not_found":
        raise HTTPException(404, "Prompt catalog not found")
    if outcome == "immutable":
        raise _immutable()
    if outcome != "ok":
        raise invalid("This prompt catalog id or version already exists")
    return _catalog(await _get(db, own_id))


@router.get("/admin/capture/prompt-catalogs")
async def list_catalogs(cursor: str | None = Query(None, min_length=1, max_length=400), limit: int = Query(20, ge=1, le=100),
                        _rate=Depends(rate_limit("capture.admin.read", 120, 60)), actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, PROFILES)
    at, last_id = parse_cursor(cursor)
    rows = await db.fetch(f"""select {COLUMNS} from public.capture_prompt_catalogs
      where $1::timestamptz is null or (created_at,id)<($1::timestamptz,$2::uuid) order by created_at desc,id desc limit $3""", at, last_id, limit + 1)
    return {"items": [_catalog(r) for r in rows[:limit]],
            "next_cursor": page_cursor(rows[limit - 1]["created_at"], rows[limit - 1]["id"]) if len(rows) > limit else None}


@router.post("/admin/capture/prompt-catalogs", status_code=201)
async def create_catalog(payload: PromptCatalogInput, _rate=Depends(rate_limit("capture.admin.write", 120, 3600)),
                         actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, PROFILES)
    return await _save(db, payload.catalog, None)


@router.put("/admin/capture/prompt-catalogs/{id}")
async def update_catalog(id: UUID, payload: PromptCatalogInput, _rate=Depends(rate_limit("capture.admin.write", 120, 3600)),
                         actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, PROFILES)
    return await _save(db, payload.catalog, id)


@router.post("/admin/capture/prompt-catalogs/{id}/publish")
async def publish_catalog(id: UUID, _rate=Depends(rate_limit("capture.admin.write", 120, 3600)), actor: Actor = Depends(require_actor),
                          db=Depends(db_connection)):
    await require_permission(db, actor, PROFILES)
    row = await _get(db, id)
    if row["status"] == "published":
        raise _immutable()
    catalog = _json(row["catalog"])
    issues = _issues(catalog)
    if issues:
        raise _refused(issues)
    try:
        outcome = await db.fetchval("select public.publish_capture_prompt_catalog($1::uuid,$2::jsonb)", id, json.dumps(sign_document(catalog)))
    except asyncpg.InvalidParameterValueError as exc:
        # The draft was edited between the read above and the lock.
        raise _refused([{"path": "/", "rule": "draft_changed"}]) from exc
    if outcome != "ok":
        raise _immutable()
    return _catalog(await _get(db, id))
