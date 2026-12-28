"""Capture C3 for Data Operations: signed Capture Profiles and task release (FR-C-90, FR-C-91, FR-C-98).

Every write needs AAL2 with a recent TOTP, here and again in the database functions, which also write the audit event.
"""
from __future__ import annotations

import json
from datetime import datetime
from typing import Annotated, Any, Literal
from uuid import UUID

import asyncpg
from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import AfterValidator, Field, StringConstraints, model_validator

from domains.capture.api.devices import UTC_MS, RevokeInput, Strict, _utc, page_cursor, parse_cursor
from domains.capture.api.prompts import profile_catalog_issues
from domains.capture.contracts import ContractError, canonical_bytes, specification_conflicts
from domains.capture.errors import CaptureError
from domains.capture.schemas import document_issues
from domains.capture.signing import sign_document
from shared.security import Actor, db_connection, rate_limit, require_actor, require_permission

router = APIRouter(tags=["capture operations"])
PROFILES, TASKS = "capture.profile.manage", "capture.task.manage"
GATE = ("purpose_recorded", "contributor_consent_ready", "bystander_rules_ready", "prohibited_scenes_ready", "audio_policy_decided",
        "retention_ready", "training_permission_recorded", "export_scope_recorded")
PROFILE_COLUMNS = "id,status,sha256,key_id,profile,published_at,created_at"
SOURCE_ERRORS = {
    "not_found": "The Work Order or work package was not found",
    "not_active": "The Work Order or work package is not active",
    "binding_not_current": "A newer specification version is bound to this Work Order",
    "not_contribution": "The work package is not for data contributors",
    "specification_missing": "No capture specification is bound yet",
    "specification_ambiguous": "The Work Orders of this work package use different specification versions",
}


def _timestamp(value: str) -> str:
    datetime.fromisoformat(value)  # refuses dates such as 30 February
    return value


Text = Annotated[str, StringConstraints(min_length=1, max_length=1000, pattern=r"^[^\x00]*[^\x00\s][^\x00]*$")]
Timestamp = Annotated[str, StringConstraints(pattern=UTC_MS), AfterValidator(_timestamp)]
Country = Annotated[str, StringConstraints(pattern=r"^[A-Z]{2}$")]


class ProfileInput(Strict):
    profile: dict[str, Any]


class LocalizedText(Strict):
    en: Text
    id: Text


class RequiredObject(Strict):
    key: str = Field(pattern=r"^[a-z][a-z0-9_]{0,63}$")
    label: LocalizedText


class TaskContent(Strict):
    purpose: LocalizedText
    steps: list[LocalizedText] = Field(min_length=1, max_length=50)
    required_objects: list[RequiredObject] = Field(max_length=50)
    acceptance_criteria: list[LocalizedText] = Field(min_length=1, max_length=50)


class WorkOrderSource(Strict):
    kind: Literal["work_order_binding"]
    work_order_id: UUID
    binding_version: int = Field(ge=1, le=100, strict=True)


class WorkPackageSource(Strict):
    kind: Literal["official_work_package"]
    work_package_id: UUID


class AdminTaskInput(Strict):
    source: Annotated[WorkOrderSource | WorkPackageSource, Field(discriminator="kind")]
    title: str = Field(min_length=3, max_length=180, pattern=r"^[^\x00-\x1f\x7f]+$")
    content: TaskContent
    profile_version_id: UUID
    qa_policy_version_id: UUID | None = None
    slots_total: int = Field(ge=1, le=100_000, strict=True)
    slots_per_contributor: int = Field(ge=1, le=100_000, strict=True)
    window_start: Timestamp
    window_end: Timestamp
    allowed_countries: list[Country] = Field(min_length=1, max_length=250)
    reservation_ttl_seconds: int = Field(ge=1, le=2**31 - 1, strict=True)

    @model_validator(mode="after")
    def consistent(self):
        if len(self.title.strip()) < 3:
            raise ValueError("title must have at least 3 characters")
        if self.window_end <= self.window_start:  # fixed-width UTC strings sort chronologically
            raise ValueError("window_end must be after window_start")
        if len(set(self.allowed_countries)) != len(self.allowed_countries) or "ZZ" in self.allowed_countries:
            raise ValueError("allowed_countries must be unique country codes")
        if self.slots_per_contributor > self.slots_total or (
                self.source.kind == "work_order_binding" and self.slots_per_contributor != self.slots_total):
            raise ValueError("slots_per_contributor must fit slots_total, and equal it for a Work Order")
        return self


class RightsGate(Strict):
    purpose_recorded: bool = Field(strict=True)
    contributor_consent_ready: bool = Field(strict=True)
    bystander_rules_ready: bool = Field(strict=True)
    prohibited_scenes_ready: bool = Field(strict=True)
    audio_policy_decided: bool = Field(strict=True)
    retention_ready: bool = Field(strict=True)
    training_permission_recorded: bool = Field(strict=True)
    export_scope_recorded: bool = Field(strict=True)


def _json(value: Any) -> Any:
    return json.loads(value) if isinstance(value, str) else value


def _invalid(message: str, details: dict[str, Any] | None = None) -> CaptureError:
    return CaptureError(422, "VALIDATION_ERROR", message, details)


# ----------------------------------------------------------------------------------------------------------- profiles
def _profile(row) -> dict[str, Any]:
    return {"id": str(row["id"]), "status": row["status"], "sha256": row["sha256"], "key_id": row["key_id"], "profile": _json(row["profile"]),
            "published_at": _utc(row["published_at"])}


async def _get_profile(db, profile_id: UUID):
    row = await db.fetchrow(f"select {PROFILE_COLUMNS} from public.capture_profile_versions where id=$1::uuid", profile_id)
    if not row:
        raise HTTPException(404, "Capture Profile not found")
    return row


async def _save_profile(db, profile: dict[str, Any], profile_id: UUID | None) -> dict[str, Any]:
    issues = document_issues("capture-profile", profile)
    if issues:
        raise _invalid("The Capture Profile is not valid", {"issues": issues})
    try:
        canonical_bytes(profile)  # also refuses 1.0 where the schema accepts an integer
    except ContractError as exc:
        raise _invalid("The Capture Profile is not valid", {"issues": [{"path": "/", "rule": exc.code}]}) from exc
    own_id = UUID(profile["profile_version_id"])
    if profile_id not in (None, own_id):
        raise _invalid("The profile document carries another profile_version_id")
    outcome = await db.fetchval("select public.save_capture_profile($1::uuid,$2::jsonb,$3)", own_id, json.dumps(profile), profile_id is None)
    if outcome == "not_found":
        raise HTTPException(404, "Capture Profile not found")
    if outcome == "immutable":
        raise CaptureError(409, "profile_immutable", "A published Capture Profile cannot be changed; create a new version")
    if outcome != "ok":
        raise _invalid("This profile id or version already exists")
    return _profile(await _get_profile(db, own_id))


@router.get("/admin/capture/profiles")
async def list_profiles(cursor: str | None = Query(None, min_length=1, max_length=400), limit: int = Query(20, ge=1, le=100),
                        _rate=Depends(rate_limit("capture.admin.read", 120, 60)), actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, PROFILES)
    at, last_id = parse_cursor(cursor)
    rows = await db.fetch(f"""select {PROFILE_COLUMNS} from public.capture_profile_versions
      where $1::timestamptz is null or (created_at,id)<($1::timestamptz,$2::uuid) order by created_at desc,id desc limit $3""", at, last_id, limit + 1)
    return {"items": [_profile(r) for r in rows[:limit]],
            "next_cursor": page_cursor(rows[limit - 1]["created_at"], rows[limit - 1]["id"]) if len(rows) > limit else None}


@router.post("/admin/capture/profiles", status_code=201)
async def create_profile(payload: ProfileInput, _rate=Depends(rate_limit("capture.admin.write", 120, 3600)), actor: Actor = Depends(require_actor),
                         db=Depends(db_connection)):
    await require_permission(db, actor, PROFILES)
    return await _save_profile(db, payload.profile, None)


@router.put("/admin/capture/profiles/{id}")
async def update_profile(id: UUID, payload: ProfileInput, _rate=Depends(rate_limit("capture.admin.write", 120, 3600)),
                         actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, PROFILES)
    return await _save_profile(db, payload.profile, id)


def _at(document: Any, path: str) -> Any:
    for part in path.strip("/").split("/"):
        document = document[int(part)] if isinstance(document, list) else document.get(part) if isinstance(document, dict) else None
    return document


def _check_publishable(profile: dict[str, Any]) -> None:
    waiting = [name for name, on in (("detection", profile["detection"]["enabled"]), ("guidance", profile["guidance"]["voice_enabled"]),
                                 ("quality", (profile.get("quality") or {}).get("enabled"))) if on]  # quality waits for OD-C1 measurements
    if waiting:
        raise CaptureError(422, "feature_not_available", "Detection, image quality checks and voice guidance cannot be enabled yet", {"fields": waiting})
    issues = document_issues("capture-profile.published", profile)
    unset = [i for i in issues if isinstance(_at(profile, i["path"]), dict) and "owner_decision" in _at(profile, i["path"])]
    if unset:
        raise CaptureError(422, "owner_decision_unset", "An owner decision is still open", {"issues": unset})
    if issues:
        raise CaptureError(422, "profile_invalid", "The Capture Profile cannot be published", {"issues": issues})


@router.post("/admin/capture/profiles/{id}/publish")
async def publish_profile(id: UUID, _rate=Depends(rate_limit("capture.admin.write", 120, 3600)), actor: Actor = Depends(require_actor),
                          db=Depends(db_connection)):
    await require_permission(db, actor, PROFILES)
    row = await _get_profile(db, id)
    if row["status"] == "published":
        raise CaptureError(409, "profile_immutable", "This Capture Profile is already published")
    profile = _json(row["profile"])
    _check_publishable(profile)
    issues = await profile_catalog_issues(db, profile)
    if issues:
        raise CaptureError(422, "profile_invalid", "The Capture Profile cannot be published", {"issues": issues})
    try:
        outcome = await db.fetchval("select public.publish_capture_profile($1::uuid,$2::jsonb)", id, json.dumps(sign_document(profile)))
    except asyncpg.InvalidParameterValueError as exc:
        raise HTTPException(409, "The Capture Profile changed meanwhile; review it and publish again") from exc
    if outcome != "ok":
        raise CaptureError(409, "profile_immutable", "This Capture Profile is already published")
    return _profile(await _get_profile(db, id))


# -------------------------------------------------------------------------------------------------------------- tasks
TASK_COLUMNS = "t.*,(select s.held from public.capture_task_slots(t.id) s) held"


async def _admin_task(db, row) -> dict[str, Any]:
    if row["rights_gate_passed_at"]:
        gate = dict.fromkeys(GATE, True)
    else:  # what the server can already prove; the remaining items need a staff confirmation
        gate = {**dict.fromkeys(GATE, False), **_json(await db.fetchval("select public.capture_task_rights_evidence($1::uuid)", row["id"]))}
    source = ({"kind": "work_order_binding", "work_order_id": str(row["work_order_id"]), "binding_version": row["binding_version"]}
              if row["work_order_id"] else {"kind": "official_work_package", "work_package_id": str(row["work_package_id"])})
    return {"id": str(row["id"]), "state": row["state"], "rights_gate": gate, "rights_gate_passed_at": _utc(row["rights_gate_passed_at"]),
            "input": {"source": source, "title": row["title"], "content": _json(row["content"]), "profile_version_id": str(row["profile_version_id"]),
                      "qa_policy_version_id": str(row["qa_policy_version_id"]) if row["qa_policy_version_id"] else None,
                      "slots_total": row["slots_total"], "slots_per_contributor": row["slots_per_contributor"],
                      "window_start": _utc(row["window_start"]), "window_end": _utc(row["window_end"]),
                      "allowed_countries": row["allowed_countries"], "reservation_ttl_seconds": row["reservation_ttl_seconds"]},
            "source_summary": _json(await db.fetchval("select public.capture_task_source_summary($1::uuid)", row["id"])),
            "slots_held": row["held"], "created_at": _utc(row["created_at"])}


async def _get_task(db, task_id: UUID):
    row = await db.fetchrow(f"select {TASK_COLUMNS} from public.capture_tasks t where t.id=$1::uuid", task_id)
    if not row:
        raise HTTPException(404, "Capture task not found")
    return row


async def _check_specification(db, profile: dict[str, Any], spec_version_id) -> None:
    fields = _json(await db.fetchval("select fields from public.capture_specification_versions where id=$1::uuid", spec_version_id))
    conflicts = specification_conflicts(profile, fields)
    if conflicts:
        raise CaptureError(409, "profile_specification_mismatch", "The Capture Profile does not match the bound specification", {"fields": conflicts})


@router.get("/admin/capture/tasks")
async def list_tasks(cursor: str | None = Query(None, min_length=1, max_length=400), limit: int = Query(20, ge=1, le=100),
                     _rate=Depends(rate_limit("capture.admin.read", 120, 60)), actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, TASKS)
    at, last_id = parse_cursor(cursor)
    rows = await db.fetch(f"""select {TASK_COLUMNS} from public.capture_tasks t
      where $1::timestamptz is null or (t.created_at,t.id)<($1::timestamptz,$2::uuid) order by t.created_at desc,t.id desc limit $3""",
      at, last_id, limit + 1)
    return {"items": [await _admin_task(db, r) for r in rows[:limit]],
            "next_cursor": page_cursor(rows[limit - 1]["created_at"], rows[limit - 1]["id"]) if len(rows) > limit else None}


@router.get("/admin/capture/task-sources")
async def list_task_sources(kind: Literal["work_order_binding", "official_work_package"],
                            q: str | None = Query(None, min_length=1, max_length=120, pattern=r"^[^\x00]+$"), limit: int = Query(50, ge=1, le=100),
                            _rate=Depends(rate_limit("capture.admin.read", 120, 60)), actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    """Work Orders or work packages that a task can use, newest first. `source` can be sent as the source of a new task."""
    await require_permission(db, actor, TASKS)
    def source(r):
        if r["outcome"] != "ok":
            return None
        if kind == "work_order_binding":
            return {"kind": kind, "work_order_id": str(r["id"]), "binding_version": r["binding_version"]}
        return {"kind": kind, "work_package_id": str(r["id"])}
    rows = await db.fetch("select * from public.capture_task_source_options($1,$2,$3)", kind, q, limit)
    return {"items": [{"source": source(r), "kind": kind, "code": r["code"], "title": r["title"], "organization_name": r["organization_name"],
                       "status": r["status"], "outcome": r["outcome"], "has_sop": r["has_sop"],
                       "specification": {"title": r["spec_title"], "version": r["spec_version"], "fields": _json(r["spec_fields"])}
                       if r["spec_fields"] else None} for r in rows]}


@router.post("/admin/capture/tasks", status_code=201)
async def create_task(payload: AdminTaskInput, _rate=Depends(rate_limit("capture.admin.write", 120, 3600)), actor: Actor = Depends(require_actor),
                      db=Depends(db_connection)):
    await require_permission(db, actor, TASKS)
    source = payload.source
    ids = ((source.work_order_id, source.binding_version, None) if isinstance(source, WorkOrderSource) else (None, None, source.work_package_id))
    found = await db.fetchrow("select outcome,spec_version_id from public.capture_task_source($1::uuid,$2,$3::uuid)", *ids)
    if found["outcome"] != "ok":
        raise _invalid(SOURCE_ERRORS[found["outcome"]])
    row = await db.fetchrow("select status,profile from public.capture_profile_versions where id=$1::uuid", payload.profile_version_id)
    if not row or row["status"] != "published":
        raise _invalid("Choose a published Capture Profile")
    profile = _json(row["profile"])
    keys = [o.key for o in payload.content.required_objects]
    if len(set(keys)) != len(keys) or set(keys) != {o["key"] for o in profile["detection"]["required_objects"]}:
        raise _invalid("The required objects must be those of the Capture Profile")
    await _check_specification(db, profile, found["spec_version_id"])
    if payload.qa_policy_version_id and not await db.fetchval("select public.capture_qa_policy_published($1::uuid)", payload.qa_policy_version_id):
        raise _invalid("Choose a published QA policy")
    task_id = await db.fetchval("""select public.create_capture_task($1::uuid,$2,$3::uuid,$4::uuid,$5::uuid,$6,$7::jsonb,$8,$9,$10,$11,$12::text[],$13,$14::uuid)""",
        *ids, found["spec_version_id"], payload.profile_version_id, payload.title, payload.content.model_dump_json(), payload.slots_total,
        payload.slots_per_contributor, datetime.fromisoformat(payload.window_start), datetime.fromisoformat(payload.window_end),
        payload.allowed_countries, payload.reservation_ttl_seconds, payload.qa_policy_version_id)
    return await _admin_task(db, await _get_task(db, task_id))


@router.post("/admin/capture/tasks/{id}/release")
async def release_task(id: UUID, payload: RightsGate, _rate=Depends(rate_limit("capture.admin.write", 120, 3600)),
                       actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, TASKS)
    row = await _get_task(db, id)
    if row["state"] == "draft":
        profile = _json(await db.fetchval("select profile from public.capture_profile_versions where id=$1::uuid", row["profile_version_id"]))
        await _check_specification(db, profile, row["spec_version_id"])
    result = await db.fetchrow("select outcome,missing from public.release_capture_task($1::uuid,$2::jsonb)", id, payload.model_dump_json())
    if result["outcome"] == "rights_gate_incomplete":
        raise CaptureError(409, "rights_gate_incomplete", "The rights checklist is not complete", {"missing": result["missing"]})
    if result["outcome"] == "source_changed":
        raise CaptureError(409, "profile_specification_mismatch", "The bound specification changed; create a new task", {"fields": []})
    if result["outcome"] != "ok":
        raise HTTPException(409, "Only a draft task whose window is still open can be released")
    return await _admin_task(db, await _get_task(db, id))


@router.post("/admin/capture/tasks/{id}/revoke")
async def revoke_task(id: UUID, payload: RevokeInput, _rate=Depends(rate_limit("capture.admin.write", 120, 3600)),
                      actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, TASKS)
    outcome = await db.fetchval("select public.revoke_capture_task($1::uuid,$2)", id, payload.reason)
    if outcome == "not_found":
        raise HTTPException(404, "Capture task not found")
    if outcome != "ok":
        raise HTTPException(409, "A closed task cannot be revoked")
    return await _admin_task(db, await _get_task(db, id))
