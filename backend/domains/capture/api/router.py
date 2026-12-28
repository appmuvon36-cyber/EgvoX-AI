"""Phase 10 — Capture specification and collection operations (Master PRD §5, Phase 10).

Taxonomy and templates are platform configuration; capture specifications and SOPs are vendor-owned and versioned;
a Work Order binds one immutable specification version (re-binding needs an accepted Change Request); the contributor
acknowledges that exact version before capture sessions and uploads; sessions link private media for submission
tracking; dashboards aggregate real registry data only.
"""
from __future__ import annotations

import hashlib
import json
from datetime import datetime
from typing import Any, Literal
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel, ConfigDict, Field

from domains.capture.catalog import (
    SpecError, acknowledgement_statement, canonical_sha256, catalog_payload, import_project_specification, normalize_fields,
)
from shared.security import Actor, db_connection, rate_limit, require_actor, require_permission

router = APIRouter(tags=["capture specification and collection"])
FUNDED = ("funding_confirmed", "active")
MEDIA_STATES = ("quarantined", "technical_validation", "human_review", "accepted", "rework_required", "rejected", "delivered", "retained")


def _spec_error(exc: SpecError) -> HTTPException:
    return HTTPException(422, str(exc))


def _row(r) -> dict[str, Any]:
    d = dict(r)
    for k, v in list(d.items()):
        if isinstance(v, UUID):
            d[k] = str(v)
        elif isinstance(v, str) and k in ("fields", "draft_fields") and v.startswith("{"):
            d[k] = json.loads(v)
    return d


# ------------------------------------------------------------------------------------------------- catalog/taxonomy
class TaxonomyInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    slug: str = Field(pattern=r"^[a-z0-9]+(?:-[a-z0-9]+)*$", min_length=2, max_length=120)
    parent_id: UUID | None = None
    label_en: str = Field(min_length=2, max_length=120)
    label_id: str = Field(min_length=2, max_length=120)
    sensitive: bool = False
    sort_order: int = Field(default=0, ge=-10000, le=10000)


class TaxonomyUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")
    label_en: str | None = Field(default=None, min_length=2, max_length=120)
    label_id: str | None = Field(default=None, min_length=2, max_length=120)
    status: Literal["active", "inactive"] | None = None
    policy_reviewed: bool | None = None
    sort_order: int | None = Field(default=None, ge=-10000, le=10000)


@router.get("/capture/fields")
async def capture_fields(actor: Actor = Depends(require_actor)):
    return {"items": catalog_payload(), "requirements": ["required", "optional", "not_applicable"]}


@router.get("/capture/taxonomy")
async def capture_taxonomy(actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    rows = await db.fetch("""select id,parent_id,slug,level,label_en,label_id,sensitive,status,sort_order,policy_reviewed_at
      from public.capture_taxonomy_nodes order by level,sort_order,label_en""")
    return {"items": [_row(r) for r in rows]}


@router.post("/admin/capture/taxonomy", status_code=201)
async def create_taxonomy_node(payload: TaxonomyInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "capture.taxonomy.manage")
    level = 1
    if payload.parent_id:
        parent = await db.fetchrow("select level from public.capture_taxonomy_nodes where id=$1::uuid", payload.parent_id)
        if not parent:
            raise HTTPException(404, "Parent category not found")
        if parent["level"] >= 3:
            raise HTTPException(422, "Taxonomy depth is category > subcategory > task")
        level = parent["level"] + 1
    if await db.fetchval("select exists(select 1 from public.capture_taxonomy_nodes where slug=$1)", payload.slug):
        raise HTTPException(409, "Slug already exists")
    # Sensitive nodes start inactive until policy/legal review is recorded.
    node_id = await db.fetchval("""insert into public.capture_taxonomy_nodes(parent_id,slug,level,label_en,label_id,sensitive,status,sort_order,created_by)
      values($1::uuid,$2,$3,$4,$5,$6,$7,$8,$9::uuid) returning id::text""", payload.parent_id, payload.slug, level, payload.label_en.strip(),
      payload.label_id.strip(), payload.sensitive, "inactive" if payload.sensitive else "active", payload.sort_order, actor.user_id)
    return {"id": node_id, "level": level, "status": "inactive" if payload.sensitive else "active"}


@router.patch("/admin/capture/taxonomy/{node_id}")
async def update_taxonomy_node(node_id: UUID, payload: TaxonomyUpdate, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "capture.taxonomy.manage")
    node = await db.fetchrow("select sensitive,policy_reviewed_at from public.capture_taxonomy_nodes where id=$1::uuid for update", node_id)
    if not node:
        raise HTTPException(404, "Taxonomy node not found")
    reviewed = node["policy_reviewed_at"] is not None or bool(payload.policy_reviewed)
    if payload.status == "active" and node["sensitive"] and not reviewed:
        raise HTTPException(409, "Sensitive categories need a recorded policy/legal review before activation")
    await db.execute("""update public.capture_taxonomy_nodes set label_en=coalesce($2,label_en),label_id=coalesce($3,label_id),
      status=coalesce($4,status),sort_order=coalesce($5,sort_order),
      policy_reviewed_by=case when $6 then $7::uuid else policy_reviewed_by end,
      policy_reviewed_at=case when $6 then now() else policy_reviewed_at end,updated_at=now() where id=$1::uuid""",
      node_id, payload.label_en, payload.label_id, payload.status, payload.sort_order, bool(payload.policy_reviewed), actor.user_id)
    return {"id": str(node_id), "status": "updated"}


# ------------------------------------------------------------------------------------------------------- templates
class TemplateInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    slug: str = Field(pattern=r"^[a-z0-9]+(?:-[a-z0-9]+)*$", min_length=3, max_length=120)
    name: str = Field(min_length=3, max_length=160)
    description: str = Field(default="", max_length=2000)
    fields: dict[str, Any]


class TemplateVersionInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    fields: dict[str, Any]
    change_note: str = Field(min_length=3, max_length=1000)


@router.get("/capture/templates")
async def list_templates(actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    rows = await db.fetch("""select t.id,t.slug,t.name,t.description,t.status,t.current_version,v.id version_id,v.fields
      from public.capture_spec_templates t left join public.capture_spec_template_versions v on v.template_id=t.id and v.version=t.current_version
      order by t.name""")
    return {"items": [_row(r) for r in rows]}


@router.post("/admin/capture/templates", status_code=201)
async def create_template(payload: TemplateInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "capture.template.manage")
    try:
        fields = normalize_fields(payload.fields, template=True)
    except SpecError as exc:
        raise _spec_error(exc) from exc
    if not fields:
        raise HTTPException(422, "A template needs at least one field")
    if await db.fetchval("select exists(select 1 from public.capture_spec_templates where slug=$1)", payload.slug):
        raise HTTPException(409, "Template slug already exists")
    tid = await db.fetchval("""insert into public.capture_spec_templates(slug,name,description,current_version,created_by)
      values($1,$2,$3,1,$4::uuid) returning id::text""", payload.slug, payload.name.strip(), payload.description.strip(), actor.user_id)
    vid = await db.fetchval("""insert into public.capture_spec_template_versions(template_id,version,fields,change_note,created_by)
      values($1::uuid,1,$2::jsonb,'initial version',$3::uuid) returning id::text""", tid, json.dumps(fields), actor.user_id)
    return {"id": tid, "version": 1, "version_id": vid}


@router.post("/admin/capture/templates/{template_id}/versions", status_code=201)
async def add_template_version(template_id: UUID, payload: TemplateVersionInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "capture.template.manage")
    try:
        fields = normalize_fields(payload.fields, template=True)
    except SpecError as exc:
        raise _spec_error(exc) from exc
    current = await db.fetchval("select current_version from public.capture_spec_templates where id=$1::uuid for update", template_id)
    if current is None:
        raise HTTPException(404, "Template not found")
    version = current + 1
    vid = await db.fetchval("""insert into public.capture_spec_template_versions(template_id,version,fields,change_note,created_by)
      values($1::uuid,$2,$3::jsonb,$4,$5::uuid) returning id::text""", template_id, version, json.dumps(fields), payload.change_note, actor.user_id)
    await db.execute("update public.capture_spec_templates set current_version=$2,updated_at=now() where id=$1::uuid", template_id, version)
    return {"id": str(template_id), "version": version, "version_id": vid}


# -------------------------------------------------------------------------------------- vendor specifications/SOPs
class SpecCreate(BaseModel):
    model_config = ConfigDict(extra="forbid")
    title: str = Field(min_length=3, max_length=180)
    taxonomy_node_id: UUID | None = None
    template_version_id: UUID | None = None
    import_project_specification: bool = True


class SpecDraft(BaseModel):
    model_config = ConfigDict(extra="forbid")
    title: str | None = Field(default=None, min_length=3, max_length=180)
    taxonomy_node_id: UUID | None = None
    fields: dict[str, Any] | None = None


class SpecPublish(BaseModel):
    model_config = ConfigDict(extra="forbid")
    change_note: str = Field(default="", max_length=1000)


class SopInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    title: str = Field(min_length=3, max_length=180)
    body: str = Field(min_length=20, max_length=50000)


async def _project(db, actor: Actor, project_id: UUID, permission: str = "vendor.capture.manage") -> dict:
    p = await db.fetchrow("select id::text,organization_id::text,capture_specification from public.project_listings where id=$1::uuid", project_id)
    if not p:
        raise HTTPException(404, "Project not found")
    await require_permission(db, actor, permission, p["organization_id"])
    return dict(p)


async def _spec(db, actor: Actor, spec_id: UUID, manage: bool = True) -> dict:
    s = await db.fetchrow("select * from public.capture_specifications where id=$1::uuid", spec_id)
    if not s:
        raise HTTPException(404, "Capture specification not found")
    if manage:
        await require_permission(db, actor, "vendor.capture.manage", str(s["organization_id"]))
    return dict(s)


@router.get("/vendor/projects/{project_id}/capture-specs")
async def list_project_specs(project_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _project(db, actor, project_id, "vendor.project.read")
    specs = await db.fetch("""select id,title,taxonomy_node_id,template_version_id,draft_fields,current_version,status,updated_at
      from public.capture_specifications where project_id=$1::uuid order by created_at desc""", project_id)
    versions = await db.fetch("""select v.id,v.specification_id,v.version,v.fields_sha256,v.change_note,v.created_at from public.capture_specification_versions v
      join public.capture_specifications s on s.id=v.specification_id where s.project_id=$1::uuid order by v.version desc""", project_id)
    sops = await db.fetch("""select o.id,o.specification_id,o.version,o.title,o.body_sha256,o.created_at from public.capture_sop_versions o
      join public.capture_specifications s on s.id=o.specification_id where s.project_id=$1::uuid order by o.version desc""", project_id)
    vby, sby = {}, {}
    for v in versions:
        vby.setdefault(str(v["specification_id"]), []).append(_row(v))
    for o in sops:
        sby.setdefault(str(o["specification_id"]), []).append(_row(o))
    return {"items": [{**_row(s), "versions": vby.get(str(s["id"]), []), "sop_versions": sby.get(str(s["id"]), [])} for s in specs]}


@router.post("/vendor/projects/{project_id}/capture-specs", status_code=201)
async def create_spec(project_id: UUID, payload: SpecCreate, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    p = await _project(db, actor, project_id)
    fields: dict[str, Any] = {}
    if payload.template_version_id:
        t = await db.fetchval("select fields from public.capture_spec_template_versions where id=$1::uuid", payload.template_version_id)
        if t is None:
            raise HTTPException(404, "Template version not found")
        fields.update(json.loads(t) if isinstance(t, str) else t)
    if payload.import_project_specification:
        spec = p["capture_specification"]
        imported = import_project_specification(json.loads(spec) if isinstance(spec, str) else (spec or {}))
        for k, v in imported.items():
            fields[k] = {"requirement": v["requirement"] if k not in fields else fields[k]["requirement"], "value": v["value"]}
    if payload.taxonomy_node_id and not await db.fetchval("select exists(select 1 from public.capture_taxonomy_nodes where id=$1::uuid and status='active')", payload.taxonomy_node_id):
        raise HTTPException(422, "Taxonomy category is not active")
    sid = await db.fetchval("""insert into public.capture_specifications(organization_id,project_id,title,taxonomy_node_id,template_version_id,draft_fields,created_by)
      values($1::uuid,$2::uuid,$3,$4::uuid,$5::uuid,$6::jsonb,$7::uuid) returning id::text""", p["organization_id"], project_id, payload.title.strip(),
      payload.taxonomy_node_id, payload.template_version_id, json.dumps(fields), actor.user_id)
    return {"id": sid, "status": "draft", "draft_fields": fields}


@router.put("/vendor/capture-specs/{spec_id}/draft")
async def update_spec_draft(spec_id: UUID, payload: SpecDraft, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    s = await _spec(db, actor, spec_id)
    if s["status"] == "archived":
        raise HTTPException(409, "Archived specifications cannot be edited")
    fields = None
    if payload.fields is not None:
        try:
            fields = normalize_fields(payload.fields)
        except SpecError as exc:
            raise _spec_error(exc) from exc
    if payload.taxonomy_node_id and not await db.fetchval("select exists(select 1 from public.capture_taxonomy_nodes where id=$1::uuid and status='active')", payload.taxonomy_node_id):
        raise HTTPException(422, "Taxonomy category is not active")
    await db.execute("""update public.capture_specifications set title=coalesce($2,title),taxonomy_node_id=coalesce($3::uuid,taxonomy_node_id),
      draft_fields=coalesce($4::jsonb,draft_fields),updated_at=now() where id=$1::uuid""", spec_id, payload.title,
      payload.taxonomy_node_id, json.dumps(fields) if fields is not None else None)
    return {"id": str(spec_id), "status": s["status"], "note": "Published versions are immutable; publish to create a new version."}


@router.post("/vendor/capture-specs/{spec_id}/publish", status_code=201)
async def publish_spec(spec_id: UUID, payload: SpecPublish, _rate=Depends(rate_limit("capture.publish", 60, 3600)),
                       actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    s = await _spec(db, actor, spec_id)
    if s["status"] == "archived":
        raise HTTPException(409, "Archived specifications cannot be published")
    draft = json.loads(s["draft_fields"]) if isinstance(s["draft_fields"], str) else s["draft_fields"]
    try:
        fields = normalize_fields(draft, require_values=True)
    except SpecError as exc:
        raise _spec_error(exc) from exc
    sha = canonical_sha256(fields)
    last = await db.fetchrow("select fields_sha256 from public.capture_specification_versions where specification_id=$1::uuid order by version desc limit 1", spec_id)
    if last and last["fields_sha256"] == sha:
        raise HTTPException(409, "No changes since the last published version")
    version = int(s["current_version"]) + 1
    vid = await db.fetchval("""insert into public.capture_specification_versions(specification_id,version,fields,fields_sha256,taxonomy_node_id,template_version_id,change_note,created_by)
      values($1::uuid,$2,$3::jsonb,$4,$5::uuid,$6::uuid,$7,$8::uuid) returning id::text""", spec_id, version, json.dumps(fields), sha,
      s["taxonomy_node_id"], s["template_version_id"], payload.change_note, actor.user_id)
    await db.execute("update public.capture_specifications set current_version=$2,status='published',updated_at=now() where id=$1::uuid", spec_id, version)
    return {"id": str(spec_id), "version": version, "version_id": vid, "fields_sha256": sha}


@router.post("/vendor/capture-specs/{spec_id}/sop-versions", status_code=201)
async def add_sop_version(spec_id: UUID, payload: SopInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _spec(db, actor, spec_id)
    version = int(await db.fetchval("select coalesce(max(version),0)+1 from public.capture_sop_versions where specification_id=$1::uuid", spec_id))
    body = payload.body.strip()
    sid = await db.fetchval("""insert into public.capture_sop_versions(specification_id,version,title,body,body_sha256,created_by)
      values($1::uuid,$2,$3,$4,$5,$6::uuid) returning id::text""", spec_id, version, payload.title.strip(), body,
      hashlib.sha256(body.encode()).hexdigest(), actor.user_id)
    return {"id": sid, "version": version}


@router.get("/capture/spec-versions/{version_id}")
async def get_spec_version(version_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    v = await db.fetchrow("""select v.id,v.specification_id,v.version,v.fields,v.fields_sha256,v.change_note,v.created_at,s.title,
      t.label_en taxonomy_en,t.label_id taxonomy_id from public.capture_specification_versions v join public.capture_specifications s on s.id=v.specification_id
      left join public.capture_taxonomy_nodes t on t.id=v.taxonomy_node_id where v.id=$1::uuid""", version_id)
    if not v:
        raise HTTPException(404, "Specification version not found")
    return _row(v)


# --------------------------------------------------------------------------------------- Work Order binding and ack
class BindingInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    spec_version_id: UUID
    sop_version_id: UUID | None = None
    change_request_id: UUID | None = None


class AckInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    binding_version: int = Field(ge=1, le=100)
    accept_statement: Literal[True]


async def _wo(db, work_order_id: UUID) -> dict:
    w = await db.fetchrow("""select id::text,code,organization_id::text,project_id::text,freelancer_user_id::text,status,
      public.capture_work_order_party(id) party from public.work_orders where id=$1::uuid""", work_order_id)
    if not w or not w["party"]:
        raise HTTPException(404, "Work Order not found")
    return dict(w)


async def current_binding(db, work_order_id) -> dict | None:
    b = await db.fetchrow("""select b.binding_version,b.spec_version_id::text,b.sop_version_id::text,b.created_at,v.version spec_version,v.fields,
      v.fields_sha256,s.title spec_title,o.version sop_version,o.title sop_title,o.body sop_body,o.body_sha256 sop_sha256
      from public.work_order_capture_bindings b join public.capture_specification_versions v on v.id=b.spec_version_id
      join public.capture_specifications s on s.id=v.specification_id left join public.capture_sop_versions o on o.id=b.sop_version_id
      where b.work_order_id=$1::uuid order by b.binding_version desc limit 1""", work_order_id)
    return _row(b) if b else None


@router.get("/work-orders/{work_order_id}/capture")
async def work_order_capture(work_order_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    w = await _wo(db, work_order_id)
    b = await current_binding(db, work_order_id)
    ack = None
    statement = None
    if b:
        ack = await db.fetchrow("""select acknowledged_at,statement_sha256 from public.capture_acknowledgements where work_order_id=$1::uuid
          and binding_version=$2 and contributor_user_id=$3::uuid""", work_order_id, b["binding_version"], w["freelancer_user_id"])
        statement = acknowledgement_statement(w["code"], b["spec_version_id"], b["fields_sha256"], b["sop_version_id"], b["sop_sha256"])
    sessions = await db.fetch("""select s.id,s.title,s.status,s.planned_start,s.planned_end,s.location_country,s.location_city,s.device_model,
      s.camera_mounting,s.notes,s.started_at,s.completed_at,s.binding_version,
      (select count(*) from public.capture_session_media m where m.session_id=s.id)::int media_count
      from public.capture_sessions s where s.work_order_id=$1::uuid order by s.created_at desc""", work_order_id)
    specs: list[dict] = []
    if w["party"] == "organization":
        specs = [_row(r) for r in await db.fetch("""select v.id version_id,v.version,s.id specification_id,s.title from public.capture_specification_versions v
          join public.capture_specifications s on s.id=v.specification_id where s.project_id=$1::uuid order by s.title,v.version desc""", w["project_id"])]
        sops = await db.fetch("""select o.id,o.specification_id,o.version,o.title from public.capture_sop_versions o
          join public.capture_specifications s on s.id=o.specification_id where s.project_id=$1::uuid order by o.version desc""", w["project_id"])
        for sp in specs:
            sp["sop_versions"] = [_row(o) for o in sops if str(o["specification_id"]) == sp["specification_id"]]
    return {"work_order": {"id": w["id"], "code": w["code"], "status": w["status"]}, "viewer_role": w["party"], "binding": b,
            "acknowledged": bool(ack), "acknowledged_at": ack["acknowledged_at"] if ack else None, "statement": statement,
            "sessions": [_row(s) for s in sessions], "available_spec_versions": specs}


@router.post("/work-orders/{work_order_id}/capture-binding", status_code=201)
async def bind_capture_spec(work_order_id: UUID, payload: BindingInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    w = await _wo(db, work_order_id)
    if w["party"] != "organization":
        raise HTTPException(403, "Only the recruiting organization can bind the capture specification")
    await require_permission(db, actor, "vendor.work_order.manage", w["organization_id"])
    if w["status"] == "canceled":
        raise HTTPException(409, "Canceled Work Orders cannot be bound")
    v = await db.fetchrow("""select v.id,s.project_id::text from public.capture_specification_versions v join public.capture_specifications s on s.id=v.specification_id
      where v.id=$1::uuid""", payload.spec_version_id)
    if not v or v["project_id"] != w["project_id"]:
        raise HTTPException(422, "The specification version must belong to this Work Order's project")
    if payload.sop_version_id and not await db.fetchval("""select exists(select 1 from public.capture_sop_versions o join public.capture_specification_versions v
        on v.specification_id=o.specification_id where o.id=$1::uuid and v.id=$2::uuid)""", payload.sop_version_id, payload.spec_version_id):
        raise HTTPException(422, "The SOP version must belong to the same specification")
    current = int(await db.fetchval("select coalesce(max(binding_version),0) from public.work_order_capture_bindings where work_order_id=$1::uuid", work_order_id))
    if current >= 1:
        # PRD §5.3: after agreement, a different version needs an accepted Change Request on this Work Order.
        if not payload.change_request_id or not await db.fetchval("""select exists(select 1 from public.change_requests where id=$1::uuid
            and work_order_id=$2::uuid and status='accepted' and not exists(select 1 from public.work_order_capture_bindings b where b.change_request_id=$1::uuid))""",
            payload.change_request_id, work_order_id):
            raise HTTPException(409, "Changing the bound specification requires an accepted, unused Change Request on this Work Order")
    await db.execute("""insert into public.work_order_capture_bindings(work_order_id,binding_version,spec_version_id,sop_version_id,change_request_id,bound_by)
      values($1::uuid,$2,$3::uuid,$4::uuid,$5::uuid,$6::uuid)""", work_order_id, current + 1, payload.spec_version_id, payload.sop_version_id,
      payload.change_request_id if current >= 1 else None, actor.user_id)
    await db.execute("""insert into public.notifications(recipient_user_id,event_type,title,body,resource_type,resource_id,actor_user_id)
      values($1::uuid,'capture.spec_bound','Capture specification ready','Review and acknowledge the capture specification before capturing.',
      'work_order',$2::uuid,$3::uuid)""", w["freelancer_user_id"], work_order_id, actor.user_id)
    return {"work_order_id": str(work_order_id), "binding_version": current + 1}


async def record_acknowledgement(db, actor: Actor, w: dict, b: dict) -> dict:
    """Store the contributor's acknowledgement of binding `b` of Work Order `w` ({id, code}); repeating it changes nothing."""
    existing = await db.fetchval("""select acknowledged_at from public.capture_acknowledgements where work_order_id=$1::uuid and binding_version=$2
      and contributor_user_id=$3::uuid""", w["id"], b["binding_version"], actor.user_id)
    if existing:
        return {"acknowledged": True, "acknowledged_at": existing, "replayed": True}
    statement = acknowledgement_statement(w["code"], b["spec_version_id"], b["fields_sha256"], b["sop_version_id"], b["sop_sha256"])
    at = await db.fetchval("""insert into public.capture_acknowledgements(work_order_id,binding_version,spec_version_id,sop_version_id,contributor_user_id,statement_sha256)
      values($1::uuid,$2,$3::uuid,$4::uuid,$5::uuid,$6) returning acknowledged_at""", w["id"], b["binding_version"], b["spec_version_id"],
      b["sop_version_id"], actor.user_id, hashlib.sha256(statement.encode()).hexdigest())
    return {"acknowledged": True, "acknowledged_at": at}


@router.post("/work-orders/{work_order_id}/capture-acknowledgement", status_code=201)
async def acknowledge_capture_spec(work_order_id: UUID, payload: AckInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    w = await _wo(db, work_order_id)
    if w["freelancer_user_id"] != actor.user_id:
        raise HTTPException(403, "Only the Work Order contributor can acknowledge the specification")
    await require_permission(db, actor, "freelancer.capture.manage")
    b = await current_binding(db, work_order_id)
    if not b:
        raise HTTPException(409, "No capture specification is bound to this Work Order yet")
    if payload.binding_version != b["binding_version"]:
        raise HTTPException(409, "A newer specification version is bound; review it before acknowledging")
    return await record_acknowledgement(db, actor, w, b)


# ----------------------------------------------------------------------------------------------- capture sessions
class SessionInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    title: str = Field(min_length=3, max_length=180)
    planned_start: datetime | None = None
    planned_end: datetime | None = None
    location_country: str | None = Field(default=None, pattern=r"^[A-Z]{2}$")
    location_city: str | None = Field(default=None, min_length=2, max_length=120)
    device_model: str | None = Field(default=None, min_length=2, max_length=120)
    camera_mounting: Literal["head", "chest", "glasses", "handheld", "other"] | None = None
    notes: str = Field(default="", max_length=2000)


class SessionStatus(BaseModel):
    model_config = ConfigDict(extra="forbid")
    status: Literal["in_progress", "completed", "canceled"]


class SessionMedia(BaseModel):
    model_config = ConfigDict(extra="forbid")
    media_file_id: UUID


async def acknowledged_binding(db, work_order_id, user_id: str) -> int | None:
    return await db.fetchval("""select b.binding_version from public.work_order_capture_bindings b join public.capture_acknowledgements a
      on a.work_order_id=b.work_order_id and a.binding_version=b.binding_version and a.contributor_user_id=$2::uuid
      where b.work_order_id=$1::uuid and b.binding_version=(select max(binding_version) from public.work_order_capture_bindings where work_order_id=$1::uuid)""",
      work_order_id, user_id)


@router.post("/work-orders/{work_order_id}/capture-sessions", status_code=201)
async def create_session(work_order_id: UUID, payload: SessionInput, _rate=Depends(rate_limit("capture.session", 120, 3600)),
                         actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    w = await _wo(db, work_order_id)
    if w["freelancer_user_id"] != actor.user_id:
        raise HTTPException(403, "Only the Work Order contributor can plan capture sessions")
    if w["status"] not in FUNDED:
        raise HTTPException(409, "Capture sessions open after the Work Order funding is confirmed")
    binding = await acknowledged_binding(db, work_order_id, actor.user_id)
    if not binding:
        raise HTTPException(409, "Acknowledge the current capture specification before planning sessions")
    if payload.planned_start and payload.planned_end and payload.planned_end <= payload.planned_start:
        raise HTTPException(422, "Planned end must be after planned start")
    sid = await db.fetchval("""insert into public.capture_sessions(work_order_id,binding_version,contributor_user_id,title,planned_start,planned_end,
        location_country,location_city,device_model,camera_mounting,notes) values($1::uuid,$2,$3::uuid,$4,$5,$6,$7,$8,$9,$10,$11) returning id::text""",
        work_order_id, binding, actor.user_id, payload.title.strip(), payload.planned_start, payload.planned_end, payload.location_country,
        payload.location_city, payload.device_model, payload.camera_mounting, payload.notes.strip())
    return {"id": sid, "status": "planned", "binding_version": binding}


@router.post("/capture-sessions/{session_id}/status")
async def update_session_status(session_id: UUID, payload: SessionStatus, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    s = await db.fetchrow("select status,contributor_user_id::text,reservation_id from public.capture_sessions where id=$1::uuid for update", session_id)
    if not s or s["contributor_user_id"] != actor.user_id:
        raise HTTPException(404, "Capture session not found")
    if s["reservation_id"]:
        raise HTTPException(409, "The EgvoX Capture app manages this session")
    allowed = {"planned": {"in_progress", "canceled"}, "in_progress": {"completed", "canceled"}}
    if payload.status not in allowed.get(s["status"], set()):
        raise HTTPException(409, f"Cannot move a {s['status']} session to {payload.status}")
    await db.execute("""update public.capture_sessions set status=$2,started_at=case when $2='in_progress' then now() else started_at end,
      completed_at=case when $2='completed' then now() else completed_at end where id=$1::uuid""", session_id, payload.status)
    return {"id": str(session_id), "status": payload.status}


@router.post("/capture-sessions/{session_id}/media", status_code=201)
async def link_session_media(session_id: UUID, payload: SessionMedia, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    s = await db.fetchrow("select work_order_id,status,contributor_user_id::text from public.capture_sessions where id=$1::uuid", session_id)
    if not s or s["contributor_user_id"] != actor.user_id:
        raise HTTPException(404, "Capture session not found")
    if s["status"] == "canceled":
        raise HTTPException(409, "Canceled sessions cannot receive submissions")
    f = await db.fetchval("select work_order_id from public.media_files where id=$1::uuid and freelancer_user_id=$2::uuid", payload.media_file_id, actor.user_id)
    if not f or f != s["work_order_id"]:
        raise HTTPException(422, "The media file must be your upload on the same Work Order")
    if await db.fetchval("select exists(select 1 from public.capture_session_media where media_file_id=$1::uuid)", payload.media_file_id):
        raise HTTPException(409, "This media file is already linked to a capture session")
    await db.execute("insert into public.capture_session_media(session_id,media_file_id,linked_by) values($1::uuid,$2::uuid,$3::uuid)",
                     session_id, payload.media_file_id, actor.user_id)
    return {"session_id": str(session_id), "media_file_id": str(payload.media_file_id)}


# ------------------------------------------------------------------------------------- submission tracking / dashboard
async def _submissions(db, where: str, *args) -> list[dict]:
    rows = await db.fetch(f"""select f.id media_file_id,f.title,f.work_order_id,f.current_version,v.status,v.status_reason,v.scan_result,v.size_bytes,
      v.duration_ms,v.uploaded_at,m.session_id from public.media_files f
      join public.media_file_versions v on v.media_file_id=f.id and v.version=f.current_version
      left join public.capture_session_media m on m.media_file_id=f.id where {where} order by v.uploaded_at desc limit 500""", *args)
    return [_row(r) for r in rows]


def _summarize(subs: list[dict]) -> dict[str, Any]:
    counts = {s: 0 for s in MEDIA_STATES}
    duration = 0
    for s in subs:
        counts[s["status"]] = counts.get(s["status"], 0) + 1
        duration += int(s["duration_ms"] or 0)
    return {"submitted_files": len(subs), "by_status": counts, "validated_duration_ms": duration}


@router.get("/work-orders/{work_order_id}/submissions")
async def work_order_submissions(work_order_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _wo(db, work_order_id)
    subs = await _submissions(db, "f.work_order_id=$1::uuid", work_order_id)
    return {"items": subs, "summary": _summarize(subs)}


@router.get("/vendor/organizations/{organization_id}/collection-dashboard")
async def vendor_collection_dashboard(organization_id: UUID, project_id: UUID | None = Query(default=None),
                                      actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "vendor.work_order.read", str(organization_id))
    wos = await db.fetch("""select w.id,w.code,w.status,w.project_id,p.title project_title,p.target_quantity,p.quantity_unit,
      (select max(binding_version) from public.work_order_capture_bindings b where b.work_order_id=w.id) binding_version,
      exists(select 1 from public.capture_acknowledgements a where a.work_order_id=w.id and a.binding_version=
        (select max(binding_version) from public.work_order_capture_bindings b where b.work_order_id=w.id)) acknowledged,
      (select count(*) from public.capture_sessions s where s.work_order_id=w.id and s.status<>'canceled')::int sessions
      from public.work_orders w join public.project_listings p on p.id=w.project_id
      where w.organization_id=$1::uuid and ($2::uuid is null or w.project_id=$2::uuid) order by w.created_at desc limit 200""", organization_id, project_id)
    items = []
    for w in wos:
        subs = await _submissions(db, "f.work_order_id=$1::uuid", w["id"])
        items.append({**_row(w), "summary": _summarize(subs)})
    total = {"submitted_files": sum(i["summary"]["submitted_files"] for i in items),
             "by_status": {st: sum(i["summary"]["by_status"].get(st, 0) for i in items) for st in MEDIA_STATES},
             "validated_duration_ms": sum(i["summary"]["validated_duration_ms"] for i in items)}
    return {"work_orders": items, "totals": total,
            "note": "Counts come from the private media registry. Acceptance decisions are made in Data QA."}


@router.get("/freelancer/collection-dashboard")
async def freelancer_collection_dashboard(actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "freelancer.capture.manage")
    wos = await db.fetch("""select w.id,w.code,w.status,p.title project_title,
      (select max(binding_version) from public.work_order_capture_bindings b where b.work_order_id=w.id) binding_version,
      exists(select 1 from public.capture_acknowledgements a where a.work_order_id=w.id and a.contributor_user_id=$1::uuid and a.binding_version=
        (select max(binding_version) from public.work_order_capture_bindings b where b.work_order_id=w.id)) acknowledged,
      (select count(*) from public.capture_sessions s where s.work_order_id=w.id and s.status in ('planned','in_progress'))::int open_sessions
      from public.work_orders w join public.project_listings p on p.id=w.project_id where w.freelancer_user_id=$1::uuid
      and w.status in ('funding_confirmed','active') order by w.created_at desc""", actor.user_id)
    items = []
    for w in wos:
        subs = await _submissions(db, "f.work_order_id=$1::uuid", w["id"])
        items.append({**_row(w), "summary": _summarize(subs)})
    return {"work_orders": items}


@router.get("/admin/capture/overview")
async def capture_operations_overview(actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "capture.operations.read")
    counts = await db.fetchrow("""select (select count(*) from public.capture_specifications where status='published')::int published_specs,
      (select count(*) from public.work_order_capture_bindings)::int bindings,
      (select count(*) from public.capture_acknowledgements)::int acknowledgements,
      (select count(*) from public.capture_sessions where status in ('planned','in_progress'))::int open_sessions,
      (select count(*) from public.capture_sessions where status='completed')::int completed_sessions,
      (select count(*) from public.work_orders w where w.status in ('funding_confirmed','active') and not exists(
         select 1 from public.work_order_capture_bindings b where b.work_order_id=w.id))::int funded_without_spec""")
    return dict(counts)
