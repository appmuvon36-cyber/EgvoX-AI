"""Capture C3 for contributors: eligible tasks, reservations, consent and the signed bundle (FR-C-10 to 13, 16, 17).

Contract: packages/api-contracts/capture/openapi-c2-c5.draft.yaml. The database functions decide eligibility and count slots
under a row lock; this module shapes the answers. Rewards are copied from the Work Order terms and never computed here.
"""
from __future__ import annotations

import hashlib
import json
from datetime import datetime, timezone
from typing import Any, Literal
from uuid import UUID

from fastapi import APIRouter, Depends, Header, HTTPException, Query
from pydantic import Field

from domains.capture.api.devices import Strict, _utc, page_cursor, parse_cursor, require_capture_device
from domains.capture.api.router import current_binding, record_acknowledgement
from domains.capture.contracts import _b64
from domains.capture.errors import CaptureError
from domains.capture.signing import key_revoked, sign_document
from domains.contracts.api.router import _require_key
from domains.global_ops.rules import legal_document
from domains.media.storage import max_upload_bytes
from shared.security import Actor, db_connection, rate_limit, require_actor, require_permission

router = APIRouter(tags=["capture tasks"])
WORK = "freelancer.capture.manage"
OPEN = ("HELD", "ACTIVE")
# $1 is the actor. A task that left the actor's assignments stays readable through the actor's own reservation.
TASKS = """from public.capture_tasks t
  left join public.my_capture_task_work_orders() m on m.task_id=t.id
  left join lateral (select x.* from public.capture_task_reservations x where x.task_id=t.id and x.contributor_user_id=$1::uuid
    order by (x.state='ACTIVE' or (x.state='HELD' and x.expires_at>now())) desc,
      case when public.capture_revision_requested(x.id) then x.created_at end asc nulls last,x.created_at desc limit 1) r on true
  join public.work_orders w on w.id=coalesce(m.work_order_id,r.work_order_id)
  join public.work_order_term_versions v on v.work_order_id=w.id and v.version_number=w.current_terms_version
  join public.capture_profile_versions p on p.id=t.profile_version_id
  join public.capture_specification_versions sv on sv.id=t.spec_version_id
  left join public.capture_taxonomy_nodes n on n.id=sv.taxonomy_node_id
  cross join lateral public.capture_task_slots(t.id) s"""
REMAINING = "greatest(least(t.slots_total-s.held,t.slots_per_contributor-s.mine),0)"
# A slot whose recording needs a revision takes another recording until the task ends, so the app sees it as an active one.
RECORD_UNTIL = """public.capture_recording_end(case when public.capture_revision_requested(r.id) then 'ACTIVE' else r.state end,r.expires_at,
  t.state,t.window_end)"""
REVISING = f"(coalesce(public.capture_revision_requested(r.id),false) and {RECORD_UNTIL} is not null)"
SLOT = f"case when {REVISING} then 'ACTIVE' else r.state end reservation_state,case when {REVISING} then {RECORD_UNTIL} else r.expires_at end expires_at"
ACCEPT_UNTIL = f"{RECORD_UNTIL}+public.capture_recording_grace() accept_until"
COLUMNS = f"""t.id,t.title,t.content,t.allowed_countries,t.window_start,t.window_end,t.state,t.spec_version_id,t.sop_version_id,
  t.profile_version_id,w.id work_order_id,w.code work_order_code,v.version_number,v.terms,p.profile,p.envelope,p.key_id,sv.fields,sv.fields_sha256,
  n.slug,n.label_en,n.label_id,{REMAINING} slots_remaining,r.id reservation_id,r.work_order_id reservation_work_order_id,r.device_id,
  {SLOT},{ACCEPT_UNTIL}"""


class ConsentInput(Strict):
    binding_version: int = Field(ge=1, le=100, strict=True)
    consent_document_id: UUID
    prohibited_scenes_document_id: UUID
    minimum_age_confirmed: Literal[True]


def _json(value: Any) -> Any:
    return json.loads(value) if isinstance(value, str) else value


def _state(state: str, expires_at: datetime) -> str:
    """A held slot is over at its deadline, also before a later command stores EXPIRED."""
    return "EXPIRED" if state == "HELD" and expires_at <= datetime.now(timezone.utc) else state


def _reservation(row) -> dict[str, Any] | None:
    if row["reservation_id"] is None:
        return None
    return {"id": str(row["reservation_id"]), "task_id": str(row["id"]), "work_order_id": str(row["reservation_work_order_id"]),
            "device_id": str(row["device_id"]), "state": _state(row["reservation_state"], row["expires_at"]), "expires_at": _utc(row["expires_at"]),
            "recording_accept_until": _utc(row["accept_until"])}


def _summary(row) -> dict[str, Any]:
    terms, profile, reservation = _json(row["terms"]), _json(row["profile"]), _reservation(row)
    return {"id": str(row["id"]), "title": row["title"],
            "category": {"slug": row["slug"], "label_en": row["label_en"], "label_id": row["label_id"]} if row["slug"] else None,
            "work_order_id": str(row["work_order_id"]), "mounting": profile["mounting"],
            "min_duration_ms": profile["video"]["min_duration_ms"], "max_duration_ms": profile["video"]["max_duration_ms"],
            "allowed_countries": row["allowed_countries"], "window_start": _utc(row["window_start"]), "window_end": _utc(row["window_end"]),
            "slots_remaining": row["slots_remaining"],
            "reward": {"price_basis": terms["price_basis"], "currency": terms["currency"], "gross_minor": terms["freelancer_gross_minor"],
                       "volume_milli": max(1, round(terms["volume"] * 1000)), "terms_version": row["version_number"]},
            "reservation": reservation if reservation and reservation["state"] in OPEN else None}


async def _task(db, actor: Actor, task_id: UUID):
    row = await db.fetchrow(f"select {COLUMNS} {TASKS} where t.id=$2::uuid", actor.user_id, task_id)
    if not row:
        raise HTTPException(404, "Capture task not found")
    return row


async def _document(db, kind: str, country: str | None, locale: str) -> dict[str, Any] | None:
    doc = await legal_document(db, kind, country, locale) if country else None
    return {"id": doc["id"], "kind": kind, "country_code": doc["country_code"], "locale": doc["locale"], "version": doc["version"],
            "title": doc["title"]} if doc and doc["locale"] in ("en", "id") else None


async def _detail(db, actor: Actor, task_id: UUID, locale: str = "en") -> dict[str, Any]:
    row = await _task(db, actor, task_id)
    content, profile, binding = _json(row["content"]), _json(row["profile"]), await current_binding(db, row["work_order_id"])
    person = await db.fetchrow("""select p.country_code::text country,c.capture_minimum_age age from public.profiles p
      left join public.country_configurations c on c.country_code=p.country_code where p.id=$1::uuid""", actor.user_id)
    latest = _reservation(row)
    return {**_summary(row), "purpose": content["purpose"], "steps": content["steps"], "required_objects": content["required_objects"],
            "acceptance_criteria": content["acceptance_criteria"],
            "sop": {"version_id": binding["sop_version_id"], "version": binding["sop_version"], "title": binding["sop_title"],
                    "body": binding["sop_body"], "sha256": binding["sop_sha256"]} if binding["sop_version_id"] else None,
            "consent": {"accepted": await db.fetchval("select public.capture_consent_accepted($1::uuid)", task_id),
                        "consent_document": await _document(db, "capture_consent", person["country"], locale),
                        "prohibited_scenes_document": await _document(db, "capture_prohibited_scenes", person["country"], locale),
                        "minimum_age": person["age"]},
            "audio": profile["video"]["audio"], "binding_version": binding["binding_version"], "profile_version_id": str(row["profile_version_id"]),
            # The detail keeps an ended reservation, so the app can explain what happened to it.
            "reservation": latest if latest and latest["state"] != "RELEASED_BY_USER" else None,
            "ineligible_reasons": await db.fetchval("select public.capture_task_ineligible_reasons($1::uuid)", task_id)}


def _refuse(outcome: str, reasons: list[str] | None = None) -> None:
    if outcome == "not_found":
        raise HTTPException(404, "Capture task not found")
    if outcome == "expired":
        raise CaptureError(410, "task_expired", "This task is no longer open")
    if outcome == "not_eligible":
        raise CaptureError(403, "task_not_eligible", "You cannot take this task now", {"reasons": reasons or []})
    if outcome == "slots_exhausted":
        raise CaptureError(409, "slots_exhausted", "No recording slots are left for this task")
    if outcome == "key_conflict":
        raise CaptureError(409, "idempotency_key_conflict", "Idempotency-Key was already used for a different request")
    if outcome == "reservation_expired":
        raise CaptureError(409, "reservation_expired", "Reserve this task on this device first")
    if outcome == "outdated":
        raise CaptureError(409, "consent_outdated", "The rules changed; review the current version and accept it")
    if outcome != "ok":
        raise RuntimeError(f"unknown capture outcome {outcome}")


async def _reservation_by_id(db, reservation_id) -> dict[str, Any]:
    row = await db.fetchrow(f"""select r.task_id id,r.id reservation_id,r.work_order_id reservation_work_order_id,r.device_id,
      {SLOT},{ACCEPT_UNTIL} from public.capture_task_reservations r join public.capture_tasks t on t.id=r.task_id where r.id=$1::uuid""", reservation_id)
    return _reservation(row)


# ---------------------------------------------------------------------------------------------------------- endpoints
@router.get("/capture/tasks")
async def my_tasks(cursor: str | None = Query(None, min_length=1, max_length=400), limit: int = Query(20, ge=1, le=100),
                   _rate=Depends(rate_limit("capture.task.list", 120, 60)), actor: Actor = Depends(require_actor),
                   _device: UUID = Depends(require_capture_device), db=Depends(db_connection)):
    at, last_id = parse_cursor(cursor)
    rows = await db.fetch(f"""select {COLUMNS} {TASKS} where m.task_id is not null and t.state='released' and t.window_end>now()
      and w.status<>'canceled' and ({REMAINING}>0 or r.state='ACTIVE' or (r.state='HELD' and r.expires_at>now()) or {REVISING})
      and ($2::timestamptz is null or (t.window_end,t.id)>($2::timestamptz,$3::uuid)) order by t.window_end,t.id limit $4""",
      actor.user_id, at, last_id, limit + 1)
    return {"items": [_summary(r) for r in rows[:limit]],
            "next_cursor": page_cursor(rows[limit - 1]["window_end"], rows[limit - 1]["id"]) if len(rows) > limit else None}


@router.get("/capture/tasks/{id}")
async def task_detail(id: UUID, locale: Literal["en", "id"] = "en", _rate=Depends(rate_limit("capture.task.read", 240, 60)),
                      actor: Actor = Depends(require_actor), _device: UUID = Depends(require_capture_device), db=Depends(db_connection)):
    return await _detail(db, actor, id, locale)


@router.post("/capture/tasks/{id}/reservations", status_code=201)
async def reserve(id: UUID, idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
                  _rate=Depends(rate_limit("capture.task.reserve", 60, 3600)), actor: Actor = Depends(require_actor),
                  device: UUID = Depends(require_capture_device), db=Depends(db_connection)):
    key = _require_key(idempotency_key)
    await require_permission(db, actor, WORK)
    result = await db.fetchrow("select reservation_id,outcome,reasons from public.reserve_capture_task($1::uuid,$2::uuid,$3)", id, device,
                               hashlib.sha256(key.encode()).hexdigest())
    _refuse(result["outcome"], result["reasons"])
    return await _reservation_by_id(db, result["reservation_id"])


@router.post("/capture/reservations/{id}/release")
async def release(id: UUID, _rate=Depends(rate_limit("capture.task.reserve", 60, 3600)), actor: Actor = Depends(require_actor),
                  _device: UUID = Depends(require_capture_device), db=Depends(db_connection)):
    outcome = await db.fetchval("select public.release_capture_reservation($1::uuid)", id)
    if outcome == "not_found":
        raise HTTPException(404, "Capture reservation not found")
    if outcome != "ok":
        raise CaptureError(409, "reservation_expired", "This reservation is no longer held")
    return await _reservation_by_id(db, id)


@router.post("/capture/tasks/{id}/consent")
async def consent(id: UUID, payload: ConsentInput, locale: Literal["en", "id"] = "en",
                  _rate=Depends(rate_limit("capture.task.consent", 60, 3600)), actor: Actor = Depends(require_actor),
                  device: UUID = Depends(require_capture_device), db=Depends(db_connection)):
    await require_permission(db, actor, WORK)
    row = await _task(db, actor, id)
    binding = await current_binding(db, row["work_order_id"])
    if payload.binding_version == binding["binding_version"]:
        # Rolled back with the transaction when the consent below is refused.
        await record_acknowledgement(db, actor, {"id": str(row["work_order_id"]), "code": row["work_order_code"]}, binding)
    result = await db.fetchrow("select outcome,reasons from public.record_capture_consent($1::uuid,$2::uuid,$3,$4::uuid,$5::uuid)", id, device,
        payload.binding_version, payload.consent_document_id, payload.prohibited_scenes_document_id)
    _refuse(result["outcome"], result["reasons"])
    return await _detail(db, actor, id, locale)


@router.get("/capture/tasks/{id}/bundle")
async def bundle(id: UUID, _rate=Depends(rate_limit("capture.task.bundle", 60, 3600)), actor: Actor = Depends(require_actor),
                 device: UUID = Depends(require_capture_device), db=Depends(db_connection)):
    """Everything a device needs to record offline until the reservation ends. The manifest pins the exact versions."""
    row = await _task(db, actor, id)
    if row["state"] != "released" or row["window_end"] <= datetime.now(timezone.utc):
        _refuse("expired")
    reservation = _reservation(row)
    if not reservation or reservation["state"] not in OPEN or row["device_id"] != device:
        _refuse("reservation_expired")
    reasons = await db.fetchval("select public.capture_task_ineligible_reasons($1::uuid)", id)
    if reasons:
        _refuse("not_eligible", reasons)
    if not await db.fetchval("select public.capture_consent_accepted($1::uuid)", id):
        raise CaptureError(409, "capture_acknowledgement_required", "Accept the current rules for this task first")
    binding, envelope = await current_binding(db, row["work_order_id"]), _json(row["envelope"])
    if key_revoked(row["key_id"]):
        raise CaptureError(503, "signing_unavailable", "This task needs a newly signed Capture Profile")
    # The same serialization as catalog.canonical_sha256, so the hash covers these exact bytes.
    fields = json.dumps(_json(row["fields"]), sort_keys=True, separators=(",", ":"), ensure_ascii=False).encode()
    specification = _hashed(row["spec_version_id"], row["fields_sha256"], fields)
    sop = _hashed(binding["sop_version_id"], binding["sop_sha256"], binding["sop_body"].encode()) if binding["sop_version_id"] else None
    catalog = await db.fetchrow("select catalog_id,envelope,key_id from public.capture_task_prompt_catalog($1::uuid)", id)
    if catalog and key_revoked(catalog["key_id"]):
        raise CaptureError(503, "signing_unavailable", "This task needs a newly signed Capture Profile")
    prompts = _json(catalog["envelope"]) if catalog else None
    # Left out when revoked or signed with a revoked key; the app then records without detection.
    models = [r for r in await db.fetch("select bundle_id,envelope,key_id from public.capture_task_model_bundle($1::uuid,$2::uuid)", id, device)
              if not key_revoked(r["key_id"])]
    envelopes = [_json(r["envelope"]) for r in models]
    manifest = sign_document({
        "schema_version": "1.0", "artifact_type": "task_bundle_manifest", "task_id": str(id), "reservation_id": reservation["id"],
        "work_order_id": str(row["work_order_id"]), "binding_version": binding["binding_version"], "device_id": str(device),
        "issued_at": _utc(datetime.now(timezone.utc)), "expires_at": reservation["expires_at"],
        "specification": _ref(specification), "sop": _ref(sop) if sop else None,
        "capture_profile": {"version_id": str(row["profile_version_id"]), "sha256": envelope["sha256"]},
        "prompt_catalog": {"version_id": str(catalog["catalog_id"]), "sha256": prompts["sha256"]} if catalog else None,
        "models": [{"version_id": str(r["bundle_id"]), "sha256": e["sha256"]} for r, e in zip(models, envelopes)]})
    return {"manifest": manifest, "capture_profile": envelope, "prompt_catalog": prompts, "specification": specification, "sop": sop, "models": envelopes,
            "max_video_bytes": max_upload_bytes()}


def _hashed(version_id, sha256: str, content: bytes) -> dict[str, str]:
    if hashlib.sha256(content).hexdigest() != sha256:
        raise RuntimeError("stored capture document does not match its hash")
    return {"version_id": str(version_id), "sha256": sha256, "content": _b64(content)}


def _ref(document: dict[str, str]) -> dict[str, str]:
    return {"version_id": document["version_id"], "sha256": document["sha256"]}
