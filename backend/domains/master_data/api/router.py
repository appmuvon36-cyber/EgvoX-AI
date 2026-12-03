"""Super Admin master data hub: audited create, update, deactivate and delete for reference tables.

Rules enforced in the database (migration 20261216000300): every change is audited, a referenced entry cannot be deleted
(deactivate it instead) and sensitive taxonomy entries are never deleted. Activation of sensitive taxonomy still needs a
recorded policy/legal review (capture router). Nothing here seeds or fabricates business records.
"""
from __future__ import annotations

from typing import Literal
from uuid import UUID

import asyncpg
from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel, ConfigDict, Field

from shared.security import Actor, db_connection, require_actor, require_permission

router = APIRouter(tags=["master-data"])
Kind = Literal["activity_taxonomy", "qa_reason_code", "annotation_reason_code"]


async def _db_call(coro):
    try:
        return await coro
    except asyncpg.CheckViolationError as exc:
        if "in use" in str(exc):
            raise HTTPException(409, "This entry is in use; deactivate it instead of deleting") from exc
        if "sensitive taxonomy" in str(exc):
            raise HTTPException(409, "Sensitive taxonomy entries are kept for policy history; deactivate them instead") from exc
        raise HTTPException(409, "The change violates a master data rule") from exc
    except asyncpg.ForeignKeyViolationError as exc:
        raise HTTPException(409, "This entry is in use; deactivate it instead of deleting") from exc
    except asyncpg.InsufficientPrivilegeError as exc:
        raise HTTPException(403, "You do not have authority to manage this master data") from exc
    except asyncpg.NoDataFoundError as exc:
        raise HTTPException(404, "Master data entry not found") from exc


@router.get("/admin/master-data/summary")
async def master_data_summary(actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "capture.taxonomy.manage")
    row = await db.fetchrow("""select
      (select count(*) from public.capture_taxonomy_nodes)::int taxonomy_total,
      (select count(*) from public.capture_taxonomy_nodes where status='active')::int taxonomy_active,
      (select count(*) from public.capture_taxonomy_nodes where sensitive and status<>'active')::int taxonomy_sensitive_inactive,
      (select count(*) from public.qa_reason_codes)::int qa_reason_codes,
      (select count(*) from public.annotation_reason_codes)::int annotation_reason_codes,
      (select count(*) from public.annotation_service_types)::int annotation_service_types,
      (select count(*) from public.country_configurations)::int countries,
      (select count(*) from public.supported_locales)::int locales,
      (select count(*) from public.provider_country_capabilities)::int provider_capabilities,
      (select count(*) from public.country_legal_documents)::int legal_documents,
      (select count(*) from public.payout_policies)::int payout_policies""")
    return dict(row)


@router.get("/admin/master-data/usage")
async def master_data_usage(kind: Kind, key: str = Query(min_length=1, max_length=120), actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    if kind == "activity_taxonomy":
        try:
            UUID(key)
        except ValueError as exc:
            raise HTTPException(422, "Taxonomy keys are node ids") from exc
    async with db.transaction():
        n = await _db_call(db.fetchval("select public.master_data_usage($1,$2)", kind, key))
    return {"kind": kind, "key": key, "references": n, "deletable": n == 0}


@router.delete("/admin/capture/taxonomy/{node_id}")
async def delete_taxonomy_node(node_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "capture.taxonomy.manage")
    async with db.transaction():
        done = await _db_call(db.fetchval("delete from public.capture_taxonomy_nodes where id=$1::uuid returning id::text", node_id))
    if not done:
        raise HTTPException(404, "Taxonomy node not found")
    return {"id": done, "status": "deleted"}


@router.delete("/admin/qa/reason-codes/{code}")
async def delete_qa_reason_code(code: str, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "qa.operations.manage")
    async with db.transaction():
        done = await _db_call(db.fetchval("delete from public.qa_reason_codes where code=$1 returning code", code))
    if not done:
        raise HTTPException(404, "Reason code not found")
    return {"code": done, "status": "deleted"}


class AnnotationReasonInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    code: str = Field(pattern=r"^[a-z0-9_]{3,60}$")
    label_en: str = Field(min_length=3, max_length=160)
    label_id: str = Field(min_length=3, max_length=160)
    decisions: list[Literal["revision_requested", "rejected"]] = Field(min_length=1, max_length=2)
    sort_order: int = Field(default=0, ge=-10000, le=10000)


class AnnotationReasonUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")
    label_en: str | None = Field(default=None, min_length=3, max_length=160)
    label_id: str | None = Field(default=None, min_length=3, max_length=160)
    decisions: list[Literal["revision_requested", "rejected"]] | None = Field(default=None, min_length=1, max_length=2)
    status: Literal["active", "inactive"] | None = None
    sort_order: int | None = Field(default=None, ge=-10000, le=10000)


@router.get("/admin/annotation/reason-codes")
async def list_annotation_reason_codes(actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "annotation.operations.manage")
    rows = await db.fetch("select code,label_en,label_id,decisions,status,sort_order from public.annotation_reason_codes order by sort_order,code")
    return {"items": [dict(r) for r in rows]}


@router.post("/admin/annotation/reason-codes", status_code=201)
async def create_annotation_reason_code(payload: AnnotationReasonInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "annotation.operations.manage")
    try:
        await db.execute("""insert into public.annotation_reason_codes(code,label_en,label_id,decisions,status,sort_order,created_by)
          values($1,$2,$3,$4::text[],'active',$5,$6::uuid)""", payload.code, payload.label_en.strip(), payload.label_id.strip(),
          sorted(set(payload.decisions)), payload.sort_order, actor.user_id)
    except asyncpg.UniqueViolationError as exc:
        raise HTTPException(409, "Reason code already exists") from exc
    return {"code": payload.code, "status": "active"}


@router.patch("/admin/annotation/reason-codes/{code}")
async def update_annotation_reason_code(code: str, payload: AnnotationReasonUpdate, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "annotation.operations.manage")
    c = payload.model_dump(exclude_none=True)
    if not c:
        raise HTTPException(422, "Nothing to change")
    row = await db.fetchrow("""update public.annotation_reason_codes set label_en=coalesce($2,label_en),label_id=coalesce($3,label_id),
      decisions=coalesce($4::text[],decisions),status=coalesce($5,status),sort_order=coalesce($6,sort_order),updated_at=now()
      where code=$1 returning code,status""", code, c.get("label_en"), c.get("label_id"),
      sorted(set(c["decisions"])) if "decisions" in c else None, c.get("status"), c.get("sort_order"))
    if not row:
        raise HTTPException(404, "Reason code not found")
    return dict(row)


@router.delete("/admin/annotation/reason-codes/{code}")
async def delete_annotation_reason_code(code: str, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "annotation.operations.manage")
    async with db.transaction():
        done = await _db_call(db.fetchval("delete from public.annotation_reason_codes where code=$1 returning code", code))
    if not done:
        raise HTTPException(404, "Reason code not found")
    return {"code": done, "status": "deleted"}
