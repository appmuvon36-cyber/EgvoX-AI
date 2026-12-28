"""Capture C4 and C5: the server mirror of a device recording and its event log (FR-C-24, 26, 33).

The device records offline and registers the finished recording here before it uploads the files (C5). Every value is what the
device reports; nothing in this module accepts a recording. Contract: packages/api-contracts/capture/openapi-c2-c5.draft.yaml.
"""
from __future__ import annotations

import hashlib
import json
from datetime import datetime, timezone
from typing import Annotated, Any, Literal
from uuid import UUID

from fastapi import APIRouter, Depends, Header, HTTPException, Query
from pydantic import Field, StringConstraints

from domains.capture.api.admin_tasks import Timestamp
from domains.capture.api.devices import Strict, _utc, page_cursor, parse_cursor, require_capture_device
from domains.capture.api.tasks import RECORD_UNTIL, _json
from domains.capture.contracts import canonical_bytes
from domains.capture.errors import CaptureError
from domains.capture.schemas import document_issues
from domains.contracts.api.router import _require_key
from shared.security import Actor, db_connection, rate_limit, require_actor, require_permission

router = APIRouter(tags=["capture recordings"])
WORK = "freelancer.capture.manage"
State = Literal["CREATED", "UPLOADING", "UPLOADED", "SERVER_REGISTERED", "SERVER_PROCESSING", "QA_PENDING", "ACCEPTED", "REVISION_REQUIRED",
                "REJECTED", "REVIEW_REQUIRED", "POLICY_BLOCKED", "CHECKSUM_MISMATCH", "PROCESSING_FAILED", "DISCARDED_BY_USER"]
ENDED = ("REJECTED", "POLICY_BLOCKED", "PROCESSING_FAILED", "DISCARDED_BY_USER")
Count = Annotated[int, Field(ge=1, le=2_147_483_647, strict=True)]


class SidecarInput(Strict):
    sha256: Annotated[str, StringConstraints(pattern=r"^[0-9a-f]{64}$")]
    size_bytes: int = Field(ge=1, le=268_435_456, strict=True)


class RecordingInput(Strict):
    client_recording_id: UUID
    reservation_id: UUID
    profile_version_id: UUID
    specification_version_id: UUID
    started_at: Timestamp
    duration_ms: Count
    width: Count
    height: Count
    fps_milli: Count
    video_codec: Literal["hevc", "h264"]
    has_audio: bool = Field(strict=True)
    orientation: Literal["landscape", "portrait"]
    timezone_offset_minutes: int = Field(ge=-840, le=840, strict=True)
    sidecar: SidecarInput


def _sha256(value: bytes) -> str:
    return hashlib.sha256(value).hexdigest()


def _invalid(message: str, issues: list[dict[str, str]] | None = None) -> CaptureError:
    return CaptureError(422, "VALIDATION_ERROR", message, {"issues": issues or []})


COLUMNS = """id,client_recording_id,task_id,reservation_id,capture_session_id,state,media_file_id,last_event_seq,reason_codes,
  video_verified_at,sidecar_verified_at,created_at,updated_at"""

_C_COLUMNS = ",".join("c." + x.strip() for x in COLUMNS.split(","))
CAN_SUBMIT = """(c.state='SERVER_REGISTERED' and public.capture_review_ready(c.media_file_id) and exists(select 1 from public.media_files m join public.media_file_versions n on n.media_file_id=m.id
  and n.version=m.current_version where m.id=c.media_file_id and n.status='human_review'))"""


def _shape(r) -> dict[str, Any]:
    pending = [kind for kind in ("video", "sidecar") if r[f"{kind}_verified_at"] is None]
    return {**{k: str(r[k]) for k in ("id", "client_recording_id", "task_id", "reservation_id", "capture_session_id")}, "state": r["state"],
            "sha256_verified": not pending, "pending_uploads": [] if r["state"] in ENDED else pending,
            "media_file_id": str(r["media_file_id"]) if r["media_file_id"] else None, "last_event_seq": r["last_event_seq"],
            "reason_codes": r["reason_codes"], "created_at": _utc(r["created_at"]), "updated_at": _utc(r["updated_at"])}


async def _recording(db, recording_id) -> dict[str, Any]:
    return _shape(await db.fetchrow(f"select {COLUMNS} from public.capture_recordings where id=$1::uuid", recording_id))


def _refuse_recording(outcome: str, reasons: list[str] | None) -> None:
    if outcome == "key_conflict":
        raise CaptureError(409, "idempotency_key_conflict", "This recording or Idempotency-Key was already used with different data")
    if outcome == "reservation_expired":
        raise CaptureError(409, "reservation_expired", "This reservation has ended; reserve the task again to send the recording")
    if outcome == "slot_recorded":
        raise CaptureError(409, "slot_already_recorded", "This slot already has a recording")
    if outcome == "other_slot_open":
        raise CaptureError(409, "other_slot_open", "Finish or release your other open slot of this task first")
    if outcome == "consent_required":
        raise CaptureError(409, "capture_acknowledgement_required", "Accept the current rules for this task first")
    if outcome == "expired":
        raise CaptureError(410, "task_expired", "This task is no longer open")
    if outcome == "not_eligible":
        raise CaptureError(403, "task_not_eligible", "You cannot send a recording for this task now", {"reasons": reasons or []})
    if outcome == "version_mismatch":
        raise _invalid("The recording was made with another profile or specification version")
    if outcome == "audio_not_allowed":
        raise _invalid("This task does not allow audio")
    if outcome != "ok":
        raise RuntimeError(f"unknown capture outcome {outcome}")


@router.post("/capture/recordings", status_code=201)
async def create_recording(payload: RecordingInput, idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
                           _rate=Depends(rate_limit("capture.recording.create", 120, 3600)), actor: Actor = Depends(require_actor),
                           device: UUID = Depends(require_capture_device), db=Depends(db_connection)):
    key = _require_key(idempotency_key)
    await require_permission(db, actor, WORK)
    body = payload.model_dump(mode="json")
    result = await db.fetchrow("select recording_id,outcome,reasons from public.create_capture_recording($1::uuid,$2,$3,$4::jsonb)", device,
                               _sha256(key.encode()), _sha256(canonical_bytes(body)), json.dumps(body))
    _refuse_recording(result["outcome"], result["reasons"])
    return await _recording(db, result["recording_id"])


@router.get("/capture/recordings")
async def list_recordings(state: State | None = Query(None), cursor: str | None = Query(None, min_length=1, max_length=400),
                          limit: int = Query(20, ge=1, le=100), _rate=Depends(rate_limit("capture.recording.list", 120, 60)),
                          actor: Actor = Depends(require_actor), device: UUID = Depends(require_capture_device), db=Depends(db_connection)):
    """Every recording of the account, also from another phone, newest first."""
    await require_permission(db, actor, WORK)
    at, last_id = parse_cursor(cursor)
    rows = await db.fetch(f"""select {_C_COLUMNS},t.title,r.work_order_id,{CAN_SUBMIT} can_submit from public.capture_recordings c
      join public.capture_tasks t on t.id=c.task_id join public.capture_task_reservations r on r.id=c.reservation_id
      where c.contributor_user_id=$1::uuid and ($2::text is null or c.state=$2)
      and ($3::timestamptz is null or (c.created_at,c.id)<($3::timestamptz,$4::uuid)) order by c.created_at desc,c.id desc limit $5""",
      actor.user_id, state, at, last_id, limit + 1)
    return {"items": [{**_shape(r), "task_title": r["title"], "work_order_id": str(r["work_order_id"]), "can_submit": r["can_submit"]} for r in rows[:limit]],
            "next_cursor": page_cursor(rows[limit - 1]["created_at"], rows[limit - 1]["id"]) if len(rows) > limit else None}


@router.get("/capture/recordings/{id}")
async def recording_detail(id: UUID, _rate=Depends(rate_limit("capture.recording.list", 120, 60)), actor: Actor = Depends(require_actor),
                           device: UUID = Depends(require_capture_device), db=Depends(db_connection)):
    """The recording with its place in human QA (FR-C-65). Who reviews it stays private. Submitting uses the QA routes of the Work Order."""
    await require_permission(db, actor, WORK)
    row = await db.fetchrow(f"""select {_C_COLUMNS},t.title,r.work_order_id,v.id version_id,{CAN_SUBMIT} can_submit,
      wt.terms,q.id review_id,q.status review_status,q.submitted_at,q.review_due_at,q.revision_limit,i.id item_id,i.status item_status,x.resolved_at,y.id dispute_id,y.status dispute_status,y.mine dispute_mine,d.decision,d.reason_codes decision_reasons,d.notes,d.evidence,
      d.created_at decided_at,public.qa_reworks_used(c.media_file_id) revisions_used,
      case when c.state='REVISION_REQUIRED' and public.capture_revision_requested(r.id) and not exists(select 1 from public.capture_recordings n
        where n.reservation_id=r.id and n.created_at>c.created_at) then {RECORD_UNTIL} end again_until
      from public.capture_recordings c join public.capture_tasks t on t.id=c.task_id join public.capture_task_reservations r on r.id=c.reservation_id
      join public.work_orders w on w.id=r.work_order_id
      join public.work_order_term_versions wt on wt.work_order_id=w.id and wt.version_number=w.current_terms_version
      left join public.media_files f on f.id=c.media_file_id left join public.media_file_versions v on v.media_file_id=f.id and v.version=f.current_version
      left join lateral (select x.* from public.qa_review_items x where x.media_file_id=c.media_file_id and x.active order by x.created_at desc limit 1) i on true
      left join public.qa_reviews q on q.id=i.review_id left join public.qa_decisions d on d.item_id=i.id
      left join lateral (select s.resolved_at from public.disputes s where s.review_id=q.id and s.status='resolved' and i.id=any(s.decision_item_ids)
        order by s.resolved_at desc limit 1) x on true
      left join lateral (select s.id,s.status,exists(select 1 from public.dispute_items m where m.dispute_id=s.id and m.item_id=i.id) mine from public.disputes s
        where s.review_id=q.id order by s.status in ('resolved','withdrawn'),s.created_at desc limit 1) y on true
      where c.id=$1::uuid and c.contributor_user_id=$2::uuid""", id, actor.user_id)
    if not row:
        raise HTTPException(404, "Capture recording not found")
    limit = row["revision_limit"] if row["review_id"] else _json(row["terms"]).get("revision_limit")
    if not row["decision"]:
        decision = None
    elif row["decision"] == row["item_status"]:
        decision = {"decision": row["decision"], "reason_codes": row["decision_reasons"], "notes": row["notes"] or None,
                    "evidence": [{"at_ms": e.get("at_ms"), "note": e["note"]} for e in _json(row["evidence"])], "decided_at": _utc(row["decided_at"])}
    else:  # a dispute changed it; the rationale is in the dispute itself
        decision = {"decision": row["item_status"], "reason_codes": row["reason_codes"], "notes": None, "evidence": [], "decided_at": _utc(row["resolved_at"])}
    again = row["again_until"] if row["again_until"] and row["again_until"] > datetime.now(timezone.utc) else None
    return {**_shape(row), "work_order_id": str(row["work_order_id"]), "task_title": row["title"],
            "media_version_id": str(row["version_id"]) if row["version_id"] else None,
            "qa": {"can_submit": row["can_submit"],
                   "review": {"id": str(row["review_id"]), "item_id": str(row["item_id"]), "status": row["review_status"], "submitted_at": _utc(row["submitted_at"]),
                              "due_at": _utc(row["review_due_at"])} if row["review_id"] else None,
                   "decision": decision,
                   "dispute": {"id": str(row["dispute_id"]), "status": row["dispute_status"], "includes_recording": row["dispute_mine"]} if row["dispute_id"] else None,
                   "revisions_used": row["revisions_used"], "revision_limit": limit, "record_again_until": _utc(again)}}


@router.post("/capture/recordings/{id}/events")
async def append_events(id: UUID, payload: dict[str, Any], idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
                        _rate=Depends(rate_limit("capture.recording.events", 240, 3600)), actor: Actor = Depends(require_actor),
                        device: UUID = Depends(require_capture_device), db=Depends(db_connection)):
    """Advisory device evidence. The closed schema refuses unknown keys, so no location or free text can be stored."""
    key = _require_key(idempotency_key)
    await require_permission(db, actor, WORK)
    issues = document_issues("recording-event-log", payload)
    if issues:
        raise _invalid("The event batch is not valid", issues)
    for event in payload["events"]:
        _checked_time(event["at"])
    result = await db.fetchrow("select * from public.append_capture_events($1::uuid,$2::uuid,$3,$4,$5::uuid,$6::jsonb)", id, device,
                               _sha256(key.encode()), _sha256(canonical_bytes(payload)), payload["client_recording_id"], json.dumps(payload["events"]))
    if result["outcome"] == "not_found":
        raise HTTPException(404, "Capture recording not found")
    if result["outcome"] == "wrong_recording":
        raise _invalid("The event batch belongs to another recording")
    if result["outcome"] == "key_conflict":
        raise CaptureError(409, "idempotency_key_conflict", "Idempotency-Key was already used for a different request")
    if result["outcome"] == "sequence_conflict":
        raise CaptureError(409, "event_sequence_conflict", "The event batch does not continue the stored log", {"last_seq": result["last_seq"]})
    return {k: result[k] for k in ("accepted", "duplicates", "last_seq")}


def _checked_time(value: str) -> None:
    try:
        datetime.fromisoformat(value)
    except ValueError:
        raise _invalid("The event batch is not valid", [{"path": "/events", "rule": "date"}]) from None
