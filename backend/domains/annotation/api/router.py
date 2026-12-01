"""Phase 12 — Annotation Workspace & Freelancer Annotation (Master PRD §8, Phase 12).

A Vendor orders optional annotation on its own project: it versions an annotation schema for an active service type,
creates an annotation project, segments QA-accepted private media into tasks and assigns them to freelancers holding a
funded annotator Work Order. Annotators work in a desktop-first workspace (autosaved drafts, schema validation) and
submit immutable versions. An independent reviewer (vendor member, platform reviewer or QA Specialist; never the
annotator) accepts, requests a revision (bounded by the revision limit) or rejects with reason codes. Accepting a task
records immutable evidence and releases the annotator payable from the committed Work Order funds through the ledger.
Accepted output is exported as JSON, JSONL or CSV.
"""
from __future__ import annotations

import hashlib
import json
from datetime import datetime, timezone
from typing import Any, Literal
from uuid import UUID, uuid4

import asyncpg
from fastapi import APIRouter, Depends, Header, HTTPException, Query, Request
from fastapi.responses import JSONResponse, Response
from pydantic import BaseModel, ConfigDict, Field, model_validator

from domains.annotation.rules import SchemaError, definition_sha256, normalize_definition, render_export, segment_ranges, validate_data
from domains.contracts.api.router import _remember, _replay, _require_key
from domains.discovery.api.router import _loads
from domains.media.storage import MediaStorage, StorageError
from domains.payments import ledger
from domains.qa.rules import batch_release, evidence_manifest, unit_basis
from shared.config import settings
from shared.security import Actor, db_connection, rate_limit, require_actor, require_permission

router = APIRouter(tags=["annotation workspace"])
FUNDED = ("funding_confirmed", "active")
OPEN_WORK = ("assigned", "in_progress", "revision_requested")
IN_REVIEW = ("reviewer_assigned", "review")


# --------------------------------------------------------------------------------------------------- contracts
class ServiceTypeUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")
    active: bool


class SchemaCreate(BaseModel):
    model_config = ConfigDict(extra="forbid")
    name: str = Field(min_length=3, max_length=160)
    service_type: str = Field(pattern=r"^[a-z_]{3,60}$")
    definition: dict[str, Any]
    change_note: str = Field(default="", max_length=1000)


class SchemaVersionInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    definition: dict[str, Any]
    change_note: str = Field(default="", max_length=1000)


class ProjectCreate(BaseModel):
    model_config = ConfigDict(extra="forbid")
    title: str = Field(min_length=3, max_length=180)
    schema_id: UUID
    instructions: str = Field(default="", max_length=20000)
    revision_limit: int = Field(ge=0, le=10)
    review_sla_hours: int = Field(ge=1, le=720)


class TaskCreate(BaseModel):
    model_config = ConfigDict(extra="forbid")
    media_version_ids: list[UUID] = Field(min_length=1, max_length=200)
    segment_seconds: int | None = Field(default=None, ge=5, le=3600)
    instructions: str = Field(default="", max_length=20000)
    due_at: datetime | None = None

    @model_validator(mode="after")
    def tz(self):
        if self.due_at and self.due_at.tzinfo is None:
            raise ValueError("due_at must include a timezone")
        return self


class AssignInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    task_ids: list[UUID] = Field(min_length=1, max_length=500)
    annotator_work_order_id: UUID
    milestone_sequence: int = Field(ge=1, le=100)


class ReviewerInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    task_ids: list[UUID] = Field(min_length=1, max_length=500)
    reviewer_type: Literal["vendor_reviewer", "platform_reviewer", "qa_specialist"]
    qa_work_order_id: UUID | None = None

    @model_validator(mode="after")
    def specialist(self):
        if (self.reviewer_type == "qa_specialist") != (self.qa_work_order_id is not None):
            raise ValueError("qa_work_order_id is required for (and only for) QA Specialist reviewers")
        return self


class DraftInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    data: dict[str, Any]


class ReviewInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    submission_id: UUID
    decision: Literal["accepted", "revision_requested", "rejected"]
    reason_codes: list[str] = Field(default_factory=list, max_length=10)
    notes: str = Field(default="", max_length=4000)

    @model_validator(mode="after")
    def reasons(self):
        if self.decision == "accepted" and self.reason_codes:
            raise ValueError("Accepted reviews carry no reason codes")
        if self.decision != "accepted" and (not self.reason_codes or len(self.notes.strip()) < 10):
            raise ValueError("Revisions and rejections need a reason code and notes (at least 10 characters)")
        return self


class ExportInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    format: Literal["json", "jsonl", "csv"]


# ----------------------------------------------------------------------------------------------------- helpers
def _row(r) -> dict[str, Any]:
    out: dict[str, Any] = {}
    for k, v in dict(r).items():
        if isinstance(v, UUID):
            v = str(v)
        elif k in ("definition", "data", "evidence", "terms") and isinstance(v, str):
            v = _loads(v, {})
        elif k == "currency" and isinstance(v, str):
            v = v.strip()
        out[k] = v
    return out


async def _has(db, permission: str, org_id: str | None = None) -> bool:
    return bool(await db.fetchval("select public.has_permission($1,$2::uuid)", permission, org_id))


async def _event(db, actor: Actor, action: str, target_type: str, target_id: str, metadata: dict | None = None) -> None:
    await db.execute("insert into public.annotation_events(actor_user_id,action,target_type,target_id,metadata) values($1::uuid,$2,$3,$4,$5::jsonb)",
                     actor.user_id, action, target_type, target_id, json.dumps(metadata or {}, default=str))


async def _notify(db, actor: Actor, recipient: str | None, event: str, title: str, body: str, resource_type: str, resource_id: str) -> None:
    if recipient and recipient != actor.user_id:
        await db.execute("""insert into public.notifications(recipient_user_id,event_type,title,body,resource_type,resource_id,actor_user_id)
          values($1::uuid,$2,$3,$4,$5,$6::uuid,$7::uuid)""", recipient, event, title, body[:1000], resource_type, resource_id, actor.user_id)


async def _project_listing(db, actor: Actor, project_id: UUID) -> dict:
    p = await db.fetchrow("select id::text,organization_id::text,title from public.project_listings where id=$1::uuid", project_id)
    if not p:
        raise HTTPException(404, "Project not found")
    await require_permission(db, actor, "vendor.annotation.manage", p["organization_id"])
    return dict(p)


async def _annotation_project(db, actor: Actor, project_id: UUID, manage: bool = False) -> dict:
    p = await db.fetchrow("""select a.*,s.name schema_name,s.current_version schema_version,t.geometry,t.label_en service_label_en,t.label_id service_label_id
      from public.annotation_projects a join public.annotation_schemas s on s.id=a.schema_id join public.annotation_service_types t on t.code=a.service_type
      where a.id=$1::uuid""", project_id)
    if not p:
        raise HTTPException(404, "Annotation project not found")
    out = _row(p)
    if manage:
        await require_permission(db, actor, "vendor.annotation.manage", out["organization_id"])
    return out


async def _task(db, task_id, lock: bool = False) -> dict:
    t = await db.fetchrow(f"""select t.*,p.title project_title,p.service_type,p.status project_status,sv.definition,sv.version schema_version
      from public.annotation_tasks t join public.annotation_projects p on p.id=t.annotation_project_id
      join public.annotation_schema_versions sv on sv.id=t.schema_version_id where t.id=$1::uuid {'for update of t' if lock else ''}""", task_id)
    if not t:
        raise HTTPException(404, "Annotation task not found")
    return _row(t)


async def _latest_schema_version(db, schema_id: str) -> dict:
    v = await db.fetchrow("""select v.id::text,v.version,v.definition from public.annotation_schema_versions v where v.schema_id=$1::uuid
      order by v.version desc limit 1""", schema_id)
    if not v:
        raise HTTPException(409, "Publish a schema version first")
    return _row(v)


async def _service_geometry(db, code: str, require_active: bool = True) -> str:
    t = await db.fetchrow("select geometry,active from public.annotation_service_types where code=$1", code)
    if not t:
        raise HTTPException(422, "Unknown annotation service type")
    if require_active and not t["active"]:
        raise HTTPException(409, "This annotation service type is not active (no schema, tool or reviewer competence yet)")
    return t["geometry"]


def _data_sha(data: dict) -> str:
    return hashlib.sha256(json.dumps(data, sort_keys=True, separators=(",", ":"), ensure_ascii=False).encode()).hexdigest()


async def _wo_context(db, task_id: str) -> dict:
    ctx = _loads(await db.fetchval("select public.annotation_work_order_context($1::uuid)", task_id), None)
    if not ctx:
        raise HTTPException(409, "Annotator Work Order context is unavailable")
    ctx = {k: (str(v) if v is not None and k.endswith("_id") else v) for k, v in ctx.items()}
    ctx["currency"] = ctx["currency"].strip()
    ctx["terms"] = _loads(ctx["terms"], {})
    ctx["fee_snapshot"] = _loads(ctx["fee_snapshot"], {})
    ctx["milestones"] = _loads(ctx.get("milestones"), [])
    return ctx


async def _release(db, task: dict, submission_id: str, actor: Actor, reviewer_type: str) -> dict:
    """Immutable acceptance evidence + annotator payable release (count/duration per accepted task; milestone bases when
    every task of that Work Order milestone is accepted)."""
    wo = await _wo_context(db, task["id"])
    terms = wo["terms"]
    basis = unit_basis(terms.get("price_basis", "fixed"))
    units = 1000 if basis == "count" else ((int(task["end_ms"]) - int(task["start_ms"])) // 3600 if basis == "duration" else 0)
    totals = await db.fetchrow("""select coalesce(sum(case when payment_status in ('released','release_blocked') then gross_minor else 0 end),0)::bigint gross,
      coalesce(sum(units_milli),0)::bigint units from public.annotation_acceptances where annotator_work_order_id=$1::uuid""", task["annotator_work_order_id"])
    m_released = int(await db.fetchval("""select coalesce(sum(case when payment_status in ('released','release_blocked') then gross_minor else 0 end),0)::bigint
      from public.annotation_acceptances where annotator_work_order_id=$1::uuid and milestone_sequence=$2""", task["annotator_work_order_id"], task["milestone_sequence"]))
    counts = await db.fetchrow("""select count(*) filter(where status in ('accepted','finalized') or id=$3::uuid)::int done,
      count(*) filter(where status not in ('accepted','finalized','canceled','rejected') and id<>$3::uuid)::int open
      from public.annotation_tasks where annotator_work_order_id=$1::uuid and milestone_sequence=$2""", task["annotator_work_order_id"], task["milestone_sequence"], task["id"])
    milestone = next((m for m in wo["milestones"] if int(m["sequence"]) == int(task["milestone_sequence"])), None)
    rel = batch_release(price_basis=terms.get("price_basis", "fixed"), volume=terms.get("volume", 1), gross_total=int(terms["freelancer_gross_minor"]),
                        snapshot=wo["fee_snapshot"], milestone_amount=int(milestone["amount_minor"]) if milestone else 0, milestone_released=m_released,
                        wo_released=int(totals["gross"]), wo_units_before=int(totals["units"]), batch_units=units,
                        accepted=int(counts["done"]), rework=int(counts["open"]), rejected=0)
    record_id = str(uuid4())
    status, tx, reason = "not_payable", None, rel.reason
    if rel.gross_minor:
        if wo["status"] not in FUNDED or not wo.get("region"):
            status, reason = "release_blocked", "Annotator Work Order funding or billing region is not confirmed"
        else:
            try:
                async with db.transaction():
                    tx = await ledger.post(db, wo["region"], wo["currency"], "milestone_acceptance", "annotation_acceptance", record_id,
                                           f"annotation:{record_id}", f"Annotation task accepted on {wo['code']}",
                                           ledger.acceptance_release(wo["organization_id"], wo["freelancer_user_id"], rel.as_dict()))
                status = "released"
            except (asyncpg.CheckViolationError, asyncpg.RaiseError, asyncpg.InvalidParameterValueError) as exc:
                status, reason = "release_blocked", f"Committed recruiter funds do not cover this release ({type(exc).__name__})"
    manifest, digest = evidence_manifest(task_id=task["id"], submission_id=submission_id, schema_version_id=task["schema_version_id"],
                                         media_version_id=task["media_version_id"], range=[task["start_ms"], task["end_ms"]],
                                         annotator_work_order=wo["code"], reviewer_type=reviewer_type, reviewer=actor.user_id,
                                         revision_count=task["revision_count"], release=rel.as_dict(), accepted_at=datetime.now(timezone.utc).isoformat())
    await db.execute("""insert into public.annotation_acceptances(id,task_id,submission_id,annotator_work_order_id,organization_id,annotator_user_id,milestone_sequence,
        price_basis,units_milli,direction,currency,gross_minor,platform_fee_minor,platform_fee_payer,processing_fee_minor,admin_fee_minor,transaction_fee_minor,
        withholding_minor,recruiter_minor,net_minor,capped_minor,payment_status,payment_status_reason,ledger_transaction_id,evidence,evidence_sha256,created_by)
      values($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid,$6::uuid,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18,$19,$20,$21,$22,$23,$24::uuid,$25::jsonb,$26,$27::uuid)""",
      record_id, task["id"], submission_id, task["annotator_work_order_id"], wo["organization_id"], task["annotator_user_id"], task["milestone_sequence"],
      terms.get("price_basis", "fixed"), units, "none" if rel.direction == "none" else "release", wo["currency"], rel.gross_minor, rel.platform_fee_minor,
      rel.platform_fee_payer, rel.processing_fee_minor, rel.admin_fee_minor, rel.transaction_fee_minor, rel.withholding_minor, rel.recruiter_minor, rel.net_minor,
      rel.capped_minor, status, reason[:500] if reason else None, tx, json.dumps(manifest), digest, actor.user_id)
    return {"id": record_id, "payment_status": status, "payment_status_reason": reason, "gross_minor": rel.gross_minor, "net_minor": rel.net_minor,
            "currency": wo["currency"], "evidence_sha256": digest}


# ------------------------------------------------------------------------------------------- service types / codes
@router.get("/annotation/service-types")
async def service_types(actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    rows = await db.fetch("select code,label_en,label_id,geometry,active from public.annotation_service_types order by sort_order")
    codes = await db.fetch("select code,label_en,label_id,decisions from public.annotation_reason_codes where status='active' order by sort_order")
    return {"items": [dict(r) for r in rows], "reason_codes": [dict(c) for c in codes]}


@router.patch("/admin/annotation/service-types/{code}")
async def update_service_type(code: str, payload: ServiceTypeUpdate, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "annotation.operations.manage")
    try:
        row = await db.fetchrow("update public.annotation_service_types set active=$2,updated_at=now() where code=$1 returning code,active", code, payload.active)
    except asyncpg.CheckViolationError as exc:
        raise HTTPException(409, "This type has no annotation tool in the workspace and cannot be activated") from exc
    if not row:
        raise HTTPException(404, "Service type not found")
    await _event(db, actor, "annotation.service_type_updated", "annotation_service_type", code, {"active": payload.active})
    return dict(row)


# ------------------------------------------------------------------------------------------------------ schemas
@router.get("/vendor/projects/{project_id}/annotation-schemas")
async def list_schemas(project_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _project_listing(db, actor, project_id)
    rows = await db.fetch("""select s.id,s.name,s.service_type,s.current_version,s.created_at,
      (select jsonb_agg(jsonb_build_object('id',v.id,'version',v.version,'definition',v.definition,'definition_sha256',v.definition_sha256,
         'change_note',v.change_note,'created_at',v.created_at) order by v.version desc) from public.annotation_schema_versions v where v.schema_id=s.id) versions
      from public.annotation_schemas s where s.project_id=$1::uuid order by s.created_at desc""", project_id)
    return {"items": [{**_row(r), "versions": _loads(r["versions"], [])} for r in rows]}


async def _publish_version(db, actor: Actor, schema_id: str, geometry: str, definition: dict, note: str) -> dict:
    try:
        normalized = normalize_definition(definition, geometry)
    except SchemaError as exc:
        raise HTTPException(422, str(exc)) from exc
    digest = definition_sha256(normalized)
    last = await db.fetchrow("select version,definition_sha256 from public.annotation_schema_versions where schema_id=$1::uuid order by version desc limit 1", schema_id)
    if last and last["definition_sha256"] == digest:
        raise HTTPException(409, "This definition is identical to the current version")
    version = (last["version"] if last else 0) + 1
    vid = await db.fetchval("""insert into public.annotation_schema_versions(schema_id,version,definition,definition_sha256,change_note,created_by)
      values($1::uuid,$2,$3::jsonb,$4,$5,$6::uuid) returning id::text""", schema_id, version, json.dumps(normalized), digest, note, actor.user_id)
    await db.execute("update public.annotation_schemas set current_version=$2,updated_at=now() where id=$1::uuid", schema_id, version)
    await _event(db, actor, "annotation.schema_version_published", "annotation_schema", schema_id, {"version": version, "sha256": digest})
    return {"schema_id": schema_id, "version_id": vid, "version": version, "definition_sha256": digest}


@router.post("/vendor/projects/{project_id}/annotation-schemas", status_code=201)
async def create_schema(project_id: UUID, payload: SchemaCreate, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    p = await _project_listing(db, actor, project_id)
    geometry = await _service_geometry(db, payload.service_type)
    sid = await db.fetchval("""insert into public.annotation_schemas(organization_id,project_id,name,service_type,created_by)
      values($1::uuid,$2::uuid,$3,$4,$5::uuid) returning id::text""", p["organization_id"], p["id"], payload.name.strip(), payload.service_type, actor.user_id)
    return await _publish_version(db, actor, sid, geometry, payload.definition, payload.change_note or "initial")


@router.post("/vendor/annotation-schemas/{schema_id}/versions", status_code=201)
async def add_schema_version(schema_id: UUID, payload: SchemaVersionInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    s = await db.fetchrow("select id::text,organization_id::text,service_type from public.annotation_schemas where id=$1::uuid for update", schema_id)
    if not s:
        raise HTTPException(404, "Schema not found")
    await require_permission(db, actor, "vendor.annotation.manage", s["organization_id"])
    return await _publish_version(db, actor, s["id"], await _service_geometry(db, s["service_type"], require_active=False), payload.definition, payload.change_note)


# ----------------------------------------------------------------------------------------------------- projects
@router.post("/vendor/projects/{project_id}/annotation-projects", status_code=201)
async def create_annotation_project(project_id: UUID, payload: ProjectCreate, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    p = await _project_listing(db, actor, project_id)
    s = await db.fetchrow("select id::text,service_type,current_version from public.annotation_schemas where id=$1::uuid and project_id=$2::uuid",
                          payload.schema_id, project_id)
    if not s:
        raise HTTPException(422, "The schema must belong to this project")
    if s["current_version"] < 1:
        raise HTTPException(409, "Publish a schema version first")
    await _service_geometry(db, s["service_type"])
    aid = await db.fetchval("""insert into public.annotation_projects(organization_id,project_id,title,service_type,schema_id,instructions,revision_limit,
        review_sla_hours,created_by) values($1::uuid,$2::uuid,$3,$4,$5::uuid,$6,$7,$8,$9::uuid) returning id::text""",
      p["organization_id"], p["id"], payload.title.strip(), s["service_type"], s["id"], payload.instructions, payload.revision_limit,
      payload.review_sla_hours, actor.user_id)
    await _event(db, actor, "annotation.project_created", "annotation_project", aid, {"service_type": s["service_type"]})
    return {"id": aid, "status": "draft"}


@router.get("/vendor/organizations/{organization_id}/annotation-projects")
async def list_annotation_projects(organization_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "vendor.annotation.manage", str(organization_id))
    rows = await db.fetch("""select a.id,a.project_id,pl.title project_title,a.title,a.service_type,a.status,a.revision_limit,a.review_sla_hours,a.created_at,
      (select count(*) from public.annotation_tasks t where t.annotation_project_id=a.id and t.status<>'canceled')::int tasks,
      (select count(*) from public.annotation_tasks t where t.annotation_project_id=a.id and t.status='finalized')::int finalized,
      (select count(*) from public.annotation_tasks t where t.annotation_project_id=a.id and t.status in ('submitted','reviewer_assigned','review'))::int in_review
      from public.annotation_projects a join public.project_listings pl on pl.id=a.project_id where a.organization_id=$1::uuid order by a.created_at desc""",
      organization_id)
    projects = await db.fetch("select id::text,title,status from public.project_listings where organization_id=$1::uuid order by created_at desc", organization_id)
    return {"items": [_row(r) for r in rows], "projects": [dict(p) for p in projects]}


@router.get("/annotation/projects/{project_id}")
async def get_annotation_project(project_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    a = await _annotation_project(db, actor, project_id)
    if not await db.fetchval("select public.annotation_project_visible($1::uuid)", project_id):
        raise HTTPException(404, "Annotation project not found")
    manage = await _has(db, "vendor.annotation.manage", a["organization_id"])
    tasks = [_row(t) for t in await db.fetch("""select t.id,t.media_version_id,t.media_file_id,t.start_ms,t.end_ms,t.status,t.annotator_user_id,
      t.annotator_work_order_id,t.milestone_sequence,t.reviewer_type,t.reviewer_user_id,t.due_at,t.revision_count,t.revision_limit,t.updated_at,
      sv.version schema_version,f.title media_title,
      (select payment_status from public.annotation_acceptances x where x.task_id=t.id) payment_status
      from public.annotation_tasks t join public.annotation_schema_versions sv on sv.id=t.schema_version_id left join public.media_files f on f.id=t.media_file_id
      where t.annotation_project_id=$1::uuid order by f.title,t.start_ms""", project_id)]
    eligible_media, annotator_wos, qa_wos = [], [], []
    if manage:
        eligible_media = [_row(m) for m in await db.fetch("""select v.id version_id,f.id media_file_id,f.title,v.version,v.duration_ms,w.code work_order_code
          from public.media_file_versions v join public.media_files f on f.id=v.media_file_id and v.version=f.current_version
          join public.work_orders w on w.id=f.work_order_id where w.project_id=$1::uuid and w.organization_id=$2::uuid
          and v.status in ('accepted','delivered','retained') order by f.title""", a["project_id"], a["organization_id"])]
        wos = await db.fetch("""select w.id,w.code,w.status,l.role_id,fp.public_handle,
          (select jsonb_agg(jsonb_build_object('sequence',m.sequence,'title',m.title) order by m.sequence) from public.work_order_milestones m
            where m.work_order_id=w.id and m.terms_version=w.current_terms_version) milestones
          from public.work_orders w join public.offers o on o.id=w.offer_id join public.service_listings l on l.id=o.listing_id
          left join public.freelancer_profiles fp on fp.user_id=w.freelancer_user_id
          where w.project_id=$1::uuid and w.organization_id=$2::uuid and w.status in ('funding_confirmed','active')
          and l.role_id in ('freelancer_annotator','freelancer_qa_specialist')""", a["project_id"], a["organization_id"])
        for w in wos:
            item = {**_row(w), "milestones": _loads(w["milestones"], [])}
            (annotator_wos if w["role_id"] == "freelancer_annotator" else qa_wos).append(item)
    exports = [_row(e) for e in await db.fetch("""select id,format,task_count,item_count,content_sha256,created_at from public.annotation_exports
      where annotation_project_id=$1::uuid order by created_at desc limit 20""", project_id)]
    schema = await _latest_schema_version(db, a["schema_id"])
    return {**a, "can_manage": manage, "tasks": tasks, "eligible_media": eligible_media, "annotator_work_orders": annotator_wos,
            "qa_work_orders": qa_wos, "exports": exports, "schema": schema,
            "summary": {s: sum(1 for t in tasks if t["status"] == s) for s in ("ready", "assigned", "in_progress", "submitted", "review", "revision_requested", "finalized", "rejected")}}


@router.post("/annotation/projects/{project_id}/status")
async def set_project_status(project_id: UUID, status: Literal["active", "closed"] = Query(...), actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    a = await _annotation_project(db, actor, project_id, manage=True)
    allowed = {"draft": ("active", "closed"), "active": ("closed",), "closed": ()}[a["status"]]
    if status not in allowed:
        raise HTTPException(409, f"Annotation project is {a['status']}")
    await db.execute("update public.annotation_projects set status=$2,updated_at=now() where id=$1::uuid", project_id, status)
    await _event(db, actor, "annotation.project_status", "annotation_project", str(project_id), {"status": status})
    return {"id": str(project_id), "status": status}


# ------------------------------------------------------------------------------------------- segmentation / assignment
@router.post("/annotation/projects/{project_id}/tasks", status_code=201)
async def create_tasks(project_id: UUID, payload: TaskCreate, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    a = await _annotation_project(db, actor, project_id, manage=True)
    if a["status"] == "closed":
        raise HTTPException(409, "Closed annotation projects take no new tasks")
    sv = await _latest_schema_version(db, a["schema_id"])
    media = await db.fetch("""select v.id::text version_id,f.id::text media_file_id,v.duration_ms,v.status from public.media_file_versions v
      join public.media_files f on f.id=v.media_file_id join public.work_orders w on w.id=f.work_order_id
      where v.id=any($1::uuid[]) and w.project_id=$2::uuid and w.organization_id=$3::uuid""",
      [str(x) for x in payload.media_version_ids], a["project_id"], a["organization_id"])
    if len(media) != len(set(payload.media_version_ids)):
        raise HTTPException(422, "Every media version must belong to this project")
    if any(m["status"] not in ("accepted", "delivered", "retained") for m in media):
        raise HTTPException(409, "Only QA-accepted media can be annotated")
    created = 0
    for m in media:
        if not m["duration_ms"]:
            raise HTTPException(409, "Media duration is unknown; it must pass technical validation first")
        for start, end in segment_ranges(int(m["duration_ms"]), payload.segment_seconds):
            exists = await db.fetchval("""select exists(select 1 from public.annotation_tasks where annotation_project_id=$1::uuid and media_version_id=$2::uuid
              and start_ms=$3 and end_ms=$4 and status<>'canceled')""", project_id, m["version_id"], start, end)
            if exists:
                continue
            await db.execute("""insert into public.annotation_tasks(annotation_project_id,organization_id,project_id,schema_version_id,media_file_id,media_version_id,
                start_ms,end_ms,instructions,status,due_at,revision_limit,created_by) values($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid,$6::uuid,$7,$8,$9,'ready',$10,$11,$12::uuid)""",
              project_id, a["organization_id"], a["project_id"], sv["id"], m["media_file_id"], m["version_id"], start, end, payload.instructions or a["instructions"],
              payload.due_at, a["revision_limit"], actor.user_id)
            created += 1
    if a["status"] == "draft" and created:
        await db.execute("update public.annotation_projects set status='active',updated_at=now() where id=$1::uuid", project_id)
    await _event(db, actor, "annotation.tasks_created", "annotation_project", str(project_id), {"created": created, "segment_seconds": payload.segment_seconds})
    return {"created": created, "schema_version": sv["version"]}


@router.post("/annotation/projects/{project_id}/assign")
async def assign_tasks(project_id: UUID, payload: AssignInput, request: Request, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    a = await _annotation_project(db, actor, project_id, manage=True)
    annotator = await db.fetchval("select freelancer_user_id::text from public.work_orders where id=$1::uuid and organization_id=$2::uuid",
                                  payload.annotator_work_order_id, a["organization_id"])
    if not annotator:
        raise HTTPException(422, "Annotator Work Order not found in this organization")
    done = 0
    try:
        async with db.transaction():
            for tid in payload.task_ids:
                n = await db.execute("""update public.annotation_tasks set status='assigned',annotator_user_id=$3::uuid,annotator_work_order_id=$4::uuid,milestone_sequence=$5
                  where id=$1::uuid and annotation_project_id=$2::uuid and status='ready'""", tid, project_id, annotator, payload.annotator_work_order_id,
                  payload.milestone_sequence)
                done += int(n.split()[-1])
    except (asyncpg.InsufficientPrivilegeError, asyncpg.CheckViolationError, asyncpg.RaiseError) as exc:
        return JSONResponse(status_code=409, content={"error": {"code": "ANNOTATION_ASSIGNMENT_REJECTED", "message": str(exc).split("\n")[0][:300], "details": {}},
                                                      "request_id": getattr(request.state, "request_id", None)})
    await _event(db, actor, "annotation.tasks_assigned", "annotation_project", str(project_id), {"assigned": done, "work_order": str(payload.annotator_work_order_id)})
    await _notify(db, actor, annotator, "annotation.assigned", "Annotation tasks assigned", f"{done} task(s) in {a['title']} were assigned to you.",
                  "annotation_project", str(project_id))
    return {"assigned": done}


@router.post("/annotation/tasks/{task_id}/unassign")
async def unassign_task(task_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    t = await _task(db, task_id, lock=True)
    await require_permission(db, actor, "vendor.annotation.manage", t["organization_id"])
    if t["status"] not in ("assigned", "in_progress"):
        raise HTTPException(409, "Only tasks not yet submitted can be unassigned")
    await db.execute("""update public.annotation_tasks set status='ready',annotator_user_id=null,annotator_work_order_id=null,milestone_sequence=null
      where id=$1::uuid""", task_id)
    await _event(db, actor, "annotation.task_unassigned", "annotation_task", str(task_id))
    return {"id": str(task_id), "status": "ready"}


@router.post("/annotation/projects/{project_id}/reviewer")
async def set_reviewer(project_id: UUID, payload: ReviewerInput, request: Request, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    a = await _annotation_project(db, actor, project_id)
    qa_wo = str(payload.qa_work_order_id) if payload.qa_work_order_id else None
    if payload.reviewer_type == "vendor_reviewer":
        await require_permission(db, actor, "vendor.annotation.manage", a["organization_id"])
        reviewer = actor.user_id
    elif payload.reviewer_type == "platform_reviewer":
        await require_permission(db, actor, "annotation.review")
        reviewer = actor.user_id
    else:
        await require_permission(db, actor, "vendor.annotation.manage", a["organization_id"])
        reviewer = await db.fetchval("select freelancer_user_id::text from public.work_orders where id=$1::uuid", qa_wo)
        if not reviewer:
            raise HTTPException(422, "QA Specialist Work Order not found")
    done = 0
    try:
        async with db.transaction():
            for tid in payload.task_ids:
                row = await db.fetchrow("select status,reviewer_user_id from public.annotation_tasks where id=$1::uuid and annotation_project_id=$2::uuid for update",
                                        tid, project_id)
                if not row or row["status"] in ("finalized", "rejected", "canceled", "accepted") or row["status"] in IN_REVIEW and row["reviewer_user_id"]:
                    continue
                await db.execute("""update public.annotation_tasks set reviewer_user_id=$2::uuid,reviewer_type=$3,reviewer_work_order_id=$4::uuid where id=$1::uuid""",
                                 tid, reviewer, payload.reviewer_type, qa_wo)
                if row["status"] == "submitted":
                    await db.execute("update public.annotation_tasks set status='reviewer_assigned' where id=$1::uuid", tid)
                done += 1
    except (asyncpg.InsufficientPrivilegeError, asyncpg.CheckViolationError, asyncpg.RaiseError) as exc:
        return JSONResponse(status_code=409, content={"error": {"code": "ANNOTATION_CONFLICT_OF_INTEREST", "message": str(exc).split("\n")[0][:300], "details": {}},
                                                      "request_id": getattr(request.state, "request_id", None)})
    await _event(db, actor, "annotation.reviewer_assigned", "annotation_project", str(project_id), {"tasks": done, "reviewer_type": payload.reviewer_type})
    return {"assigned": done, "reviewer_type": payload.reviewer_type}


# ---------------------------------------------------------------------------------------------------- workspace
async def _workspace_role(db, actor: Actor, t: dict) -> str:
    if t["annotator_user_id"] == actor.user_id:
        return "annotator"
    if t["reviewer_user_id"] == actor.user_id:
        return "reviewer"
    if await db.fetchval("select public.annotation_task_visible($1::uuid)", t["id"]):
        return "viewer"
    raise HTTPException(404, "Annotation task not found")


@router.get("/annotation/tasks/{task_id}")
async def get_task(task_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    t = await _task(db, task_id)
    role = await _workspace_role(db, actor, t)
    media = await db.fetchrow("""select v.duration_ms,v.frame_rate::float frame_rate,v.width,v.height,v.mime_type,f.title from public.media_file_versions v
      join public.media_files f on f.id=v.media_file_id where v.id=$1::uuid""", t["media_version_id"])
    draft = await db.fetchrow("select data,saved_at from public.annotation_drafts where task_id=$1::uuid", task_id) if role in ("annotator", "viewer") else None
    subs = [_row(s) for s in await db.fetch("""select id,version,data,data_sha256,item_count,created_at from public.annotation_submissions where task_id=$1::uuid
      order by version desc""", task_id)]
    reviews = [_row(r) for r in await db.fetch("""select id,submission_id,reviewer_type,decision,reason_codes,notes,created_at from public.annotation_reviews
      where task_id=$1::uuid order by created_at desc""", task_id)]
    acceptance = await db.fetchrow("""select id::text,payment_status,payment_status_reason,gross_minor,net_minor,currency,evidence_sha256
      from public.annotation_acceptances where task_id=$1::uuid""", task_id)
    return {**{k: v for k, v in t.items() if k != "definition"}, "schema": t["definition"], "viewer_role": role,
            "media": {**dict(media)} if media else None, "draft": {"data": _loads(draft["data"], {}), "saved_at": draft["saved_at"]} if draft else None,
            "submissions": subs, "reviews": reviews, "acceptance": ({**dict(acceptance), "currency": acceptance["currency"].strip()} if acceptance else None),
            "can_edit": role == "annotator" and t["status"] in OPEN_WORK, "can_review": role == "reviewer" and t["status"] in IN_REVIEW and bool(subs)}


@router.post("/annotation/tasks/{task_id}/media-url")
async def task_media_url(task_id: UUID, _rate=Depends(rate_limit("annotation.media", 240, 3600)), actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    t = await _task(db, task_id)
    if actor.user_id not in (t["annotator_user_id"], t["reviewer_user_id"]) or t["status"] in ("finalized", "rejected", "canceled"):
        await db.execute("""insert into public.media_access_events(version_id,actor_user_id,action,purpose,details) values($1::uuid,$2::uuid,'download_denied',
          'annotation','{}')""", t["media_version_id"], actor.user_id)
        return JSONResponse(status_code=403, content={"error": {"code": "MEDIA_ACCESS_DENIED", "message": "Media is available only to the assigned annotator and reviewer of an open task", "details": {}}})
    v = await db.fetchrow("select object_key,original_filename,status from public.media_file_versions where id=$1::uuid", t["media_version_id"])
    if not v or v["status"] in ("deleted", "expired"):
        raise HTTPException(410, "Media is no longer retained")
    ttl = max(60, min(settings.media_download_url_ttl_seconds, 900))
    try:
        url = await MediaStorage().signed_download_url(v["object_key"], ttl, v["original_filename"])
    except StorageError as exc:
        raise HTTPException(502, "Storage could not authorize the media") from exc
    purpose = "annotation" if actor.user_id == t["annotator_user_id"] else "annotation_review"
    await db.execute("""insert into public.media_access_events(version_id,actor_user_id,action,purpose,details) values($1::uuid,$2::uuid,'download_authorized',$3,$4::jsonb)""",
                     t["media_version_id"], actor.user_id, purpose, json.dumps({"task_id": str(task_id), "ttl_seconds": ttl}))
    return {"url": url, "expires_in": ttl}


@router.put("/annotation/tasks/{task_id}/draft")
async def save_draft(task_id: UUID, payload: DraftInput, _rate=Depends(rate_limit("annotation.draft", 900, 3600)),
                     actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    t = await _task(db, task_id, lock=True)
    if t["annotator_user_id"] != actor.user_id:
        raise HTTPException(404, "Annotation task not found")
    await require_permission(db, actor, "freelancer.annotation.work")
    if t["status"] not in OPEN_WORK:
        raise HTTPException(409, "This task is not open for editing")
    if len(json.dumps(payload.data)) > 2_000_000:
        raise HTTPException(413, "Annotation draft is too large")
    if t["status"] in ("assigned", "revision_requested"):
        await db.execute("update public.annotation_tasks set status='in_progress' where id=$1::uuid", task_id)
    saved = await db.fetchval("""insert into public.annotation_drafts(task_id,data,saved_by) values($1::uuid,$2::jsonb,$3::uuid)
      on conflict(task_id) do update set data=excluded.data,saved_by=excluded.saved_by,saved_at=now() returning saved_at""", task_id, json.dumps(payload.data), actor.user_id)
    errors, count = validate_data(t["definition"], payload.data, int(t["start_ms"]), int(t["end_ms"]), strict=False)
    return {"saved_at": saved, "items": count, "validation": errors}


@router.post("/annotation/tasks/{task_id}/submit")
async def submit_task(task_id: UUID, idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
                      actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    key = _require_key(idempotency_key)
    replay = await _replay(db, actor, "annotation.task.submit", str(task_id), key, {})
    if replay:
        return replay
    t = await _task(db, task_id, lock=True)
    if t["annotator_user_id"] != actor.user_id:
        raise HTTPException(404, "Annotation task not found")
    await require_permission(db, actor, "freelancer.annotation.work")
    if t["status"] not in ("in_progress", "assigned", "revision_requested"):
        raise HTTPException(409, "This task is not open for submission")
    draft = await db.fetchrow("select data from public.annotation_drafts where task_id=$1::uuid", task_id)
    if not draft:
        raise HTTPException(409, "Save your annotations before submitting")
    data = _loads(draft["data"], {})
    errors, count = validate_data(t["definition"], data, int(t["start_ms"]), int(t["end_ms"]), strict=True)
    if errors:
        return JSONResponse(status_code=422, content={"error": {"code": "ANNOTATION_SCHEMA_VALIDATION", "message": "Annotations do not satisfy the schema",
                                                                "details": {"errors": errors[:50]}}})
    if t["status"] != "in_progress":
        await db.execute("update public.annotation_tasks set status='in_progress' where id=$1::uuid", task_id)
    version = int(await db.fetchval("select coalesce(max(version),0)+1 from public.annotation_submissions where task_id=$1::uuid", task_id))
    sid = await db.fetchval("""insert into public.annotation_submissions(task_id,version,schema_version_id,data,data_sha256,item_count,submitted_by)
      values($1::uuid,$2,$3::uuid,$4::jsonb,$5,$6,$7::uuid) returning id::text""", task_id, version, t["schema_version_id"], json.dumps(data), _data_sha(data),
      count, actor.user_id)
    await db.execute("update public.annotation_tasks set status='submitted' where id=$1::uuid", task_id)
    if t["reviewer_user_id"]:
        await db.execute("update public.annotation_tasks set status='reviewer_assigned' where id=$1::uuid", task_id)
    await _event(db, actor, "annotation.submitted", "annotation_submission", sid, {"task_id": str(task_id), "version": version, "items": count})
    await _notify(db, actor, t["reviewer_user_id"], "annotation.submitted", "Annotation ready for review", f"Version {version} of a task in {t['project_title']} was submitted.",
                  "annotation_task", str(task_id))
    response = {"submission_id": sid, "version": version, "items": count, "status": "reviewer_assigned" if t["reviewer_user_id"] else "submitted"}
    await _remember(db, actor, "annotation.task.submit", str(task_id), key, {}, response)
    return response


@router.get("/freelancer/annotation-tasks")
async def my_tasks(actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    rows = await db.fetch("""select t.id,t.status,t.start_ms,t.end_ms,t.due_at,t.revision_count,t.revision_limit,p.title project_title,p.service_type,f.title media_title,
      case when t.annotator_user_id=$1::uuid then 'annotator' else 'reviewer' end role,
      (select payment_status from public.annotation_acceptances x where x.task_id=t.id) payment_status,
      (select net_minor from public.annotation_acceptances x where x.task_id=t.id) net_minor,
      (select currency from public.annotation_acceptances x where x.task_id=t.id) currency
      from public.annotation_tasks t join public.annotation_projects p on p.id=t.annotation_project_id left join public.media_files f on f.id=t.media_file_id
      where t.annotator_user_id=$1::uuid or t.reviewer_user_id=$1::uuid order by t.due_at nulls last,t.created_at limit 500""", actor.user_id)
    return {"items": [_row(r) for r in rows]}


# --------------------------------------------------------------------------------------------------- review
@router.get("/annotation/review-queue")
async def review_queue(scope: Literal["vendor", "platform", "mine"] = "mine", organization_id: UUID | None = None,
                       actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    if scope == "vendor":
        if not organization_id:
            raise HTTPException(422, "organization_id is required")
        await require_permission(db, actor, "vendor.annotation.manage", str(organization_id))
        where, args = "t.organization_id=$1::uuid", [organization_id]
    elif scope == "platform":
        await require_permission(db, actor, "annotation.review")
        where, args = "true", []
    else:
        where, args = "t.reviewer_user_id=$1::uuid", [actor.user_id]
    rows = await db.fetch(f"""select t.id,t.status,t.annotation_project_id,p.title project_title,f.title media_title,t.start_ms,t.end_ms,t.reviewer_type,
      t.revision_count,t.revision_limit,t.updated_at,(t.updated_at + p.review_sla_hours*interval '1 hour' < now()) overdue
      from public.annotation_tasks t join public.annotation_projects p on p.id=t.annotation_project_id left join public.media_files f on f.id=t.media_file_id
      where {where} and t.status in ('submitted','reviewer_assigned','review') order by t.updated_at limit 500""", *args)
    return {"items": [_row(r) for r in rows]}


@router.post("/annotation/tasks/{task_id}/reviews", status_code=201)
async def review_task(task_id: UUID, payload: ReviewInput, idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
                      actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    key = _require_key(idempotency_key)
    replay = await _replay(db, actor, "annotation.task.review", str(task_id), key, payload.model_dump(mode="json"))
    if replay:
        return replay
    t = await _task(db, task_id, lock=True)
    if t["reviewer_user_id"] != actor.user_id:
        raise HTTPException(403, "Only the assigned reviewer can review this task")
    perm = {"vendor_reviewer": ("vendor.annotation.manage", t["organization_id"]), "platform_reviewer": ("annotation.review", None),
            "qa_specialist": ("freelancer.qa.review", None)}[t["reviewer_type"]]
    await require_permission(db, actor, *perm)
    if t["status"] not in IN_REVIEW:
        raise HTTPException(409, "This task is not awaiting review")
    if t["status"] == "reviewer_assigned":
        await db.execute("update public.annotation_tasks set status='review' where id=$1::uuid", task_id)
    try:
        async with db.transaction():
            rid = await db.fetchval("""insert into public.annotation_reviews(task_id,submission_id,reviewer_user_id,reviewer_type,decision,reason_codes,notes)
              values($1::uuid,$2::uuid,$3::uuid,$4,$5,$6::text[],$7) returning id::text""", task_id, payload.submission_id, actor.user_id, t["reviewer_type"],
              payload.decision, sorted(set(payload.reason_codes)), payload.notes.strip())
            await db.execute("update public.annotation_tasks set status=$2 where id=$1::uuid", task_id, payload.decision)
    except (asyncpg.CheckViolationError, asyncpg.RaiseError, asyncpg.InsufficientPrivilegeError, asyncpg.ForeignKeyViolationError) as exc:
        raise HTTPException(422, str(exc).split("\n")[0][:300]) from exc
    acceptance = None
    if payload.decision == "accepted":
        task = await _task(db, task_id)
        acceptance = await _release(db, task, str(payload.submission_id), actor, t["reviewer_type"])
        await db.execute("update public.annotation_tasks set status='finalized' where id=$1::uuid", task_id)
    await _event(db, actor, "annotation.reviewed", "annotation_review", rid, {"task_id": str(task_id), "decision": payload.decision,
                                                                              "reason_codes": payload.reason_codes})
    await _notify(db, actor, t["annotator_user_id"], "annotation.reviewed", "Annotation reviewed",
                  f"Your task in {t['project_title']} was {payload.decision.replace('_', ' ')}.", "annotation_task", str(task_id))
    response = {"id": rid, "decision": payload.decision, "status": "finalized" if payload.decision == "accepted" else payload.decision, "acceptance": acceptance}
    await _remember(db, actor, "annotation.task.review", str(task_id), key, payload.model_dump(mode="json"), response)
    return response


@router.post("/annotation/acceptances/{acceptance_id}/retry-release")
async def retry_annotation_release(acceptance_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    rec = await db.fetchrow("select * from public.annotation_acceptances where id=$1::uuid for update", acceptance_id)
    if not rec:
        raise HTTPException(404, "Acceptance not found")
    if not (str(rec["annotator_user_id"]) == actor.user_id or await _has(db, "vendor.annotation.manage", str(rec["organization_id"]))
            or await _has(db, "finance.payments.manage")):
        raise HTTPException(403, "Insufficient permission")
    if rec["payment_status"] != "release_blocked":
        raise HTTPException(409, "Only blocked releases can be retried")
    wo = await _wo_context(db, str(rec["task_id"]))
    if wo["status"] not in FUNDED or not wo.get("region"):
        return {"id": str(acceptance_id), "payment_status": "release_blocked", "payment_status_reason": "Annotator Work Order funding is not confirmed"}
    rel = {k: int(rec[k]) for k in ("gross_minor", "net_minor", "recruiter_minor", "platform_fee_minor", "admin_fee_minor", "transaction_fee_minor",
                                    "processing_fee_minor", "withholding_minor")}
    try:
        async with db.transaction():
            tx = await ledger.post(db, wo["region"], wo["currency"], "milestone_acceptance", "annotation_acceptance", str(acceptance_id),
                                   f"annotation:{acceptance_id}", f"Annotation task accepted on {wo['code']}",
                                   ledger.acceptance_release(wo["organization_id"], wo["freelancer_user_id"], rel))
    except (asyncpg.CheckViolationError, asyncpg.RaiseError) as exc:
        return {"id": str(acceptance_id), "payment_status": "release_blocked", "payment_status_reason": f"Committed funds do not cover this release ({type(exc).__name__})"}
    await db.execute("update public.annotation_acceptances set payment_status='released',payment_status_reason=null,ledger_transaction_id=$2::uuid where id=$1::uuid",
                     acceptance_id, tx)
    return {"id": str(acceptance_id), "payment_status": "released", "ledger_transaction_id": tx}


# ------------------------------------------------------------------------------------------------------- export
@router.post("/annotation/projects/{project_id}/exports")
async def export_project(project_id: UUID, payload: ExportInput, _rate=Depends(rate_limit("annotation.export", 60, 3600)),
                         actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    a = await _annotation_project(db, actor, project_id, manage=True)
    rows = await db.fetch("""select t.id::text task_id,t.media_version_id::text media_version_id,t.start_ms,t.end_ms,sv.version schema_version,s.data,s.version submission_version,
      s.data_sha256 from public.annotation_tasks t join public.annotation_acceptances x on x.task_id=t.id join public.annotation_submissions s on s.id=x.submission_id
      join public.annotation_schema_versions sv on sv.id=t.schema_version_id where t.annotation_project_id=$1::uuid and t.status='finalized' order by t.media_version_id,t.start_ms""",
      project_id)
    if not rows:
        raise HTTPException(409, "No accepted annotation output to export yet")
    tasks = [{**dict(r), "data": _loads(r["data"], {})} for r in rows]
    schema = await _latest_schema_version(db, a["schema_id"])
    content, media_type, items = render_export(payload.format, {"service_type": a["service_type"], "version": schema["version"], "definition": schema["definition"]}, tasks)
    digest = hashlib.sha256(content.encode()).hexdigest()
    eid = await db.fetchval("""insert into public.annotation_exports(annotation_project_id,format,task_count,item_count,content_sha256,created_by)
      values($1::uuid,$2,$3,$4,$5,$6::uuid) returning id::text""", project_id, payload.format, len(tasks), items, digest, actor.user_id)
    await _event(db, actor, "annotation.exported", "annotation_export", eid, {"format": payload.format, "tasks": len(tasks), "sha256": digest})
    filename = f"annotation-{str(project_id)[:8]}.{ 'json' if payload.format == 'json' else payload.format}"
    return Response(content=content, media_type=media_type, headers={"Content-Disposition": f'attachment; filename="{filename}"', "X-Content-SHA256": digest,
                                                                      "Cache-Control": "no-store"})


@router.get("/admin/annotation/overview")
async def annotation_overview(actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "annotation.operations.manage")
    row = await db.fetchrow("""select (select count(*) from public.annotation_projects where status='active')::int active_projects,
      (select count(*) from public.annotation_tasks where status in ('ready'))::int ready_tasks,
      (select count(*) from public.annotation_tasks where status in ('assigned','in_progress','revision_requested'))::int open_tasks,
      (select count(*) from public.annotation_tasks where status in ('submitted','reviewer_assigned','review'))::int in_review,
      (select count(*) from public.annotation_tasks where status='finalized')::int finalized,
      (select count(*) from public.annotation_tasks where status='rejected')::int rejected,
      (select count(*) from public.annotation_acceptances where payment_status='release_blocked')::int blocked_releases,
      (select count(*) from public.annotation_exports)::int exports""")
    return dict(row)
