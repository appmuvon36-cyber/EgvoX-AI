"""Capture C4 and C5: the server mirror of a device recording and its event log (FR-C-24, 26, 33).

The device records offline and registers the finished recording here before it uploads the files (C5). Every value is what the
device reports; nothing in this module accepts a recording. Contract: packages/api-contracts/capture/openapi-c2-c5.draft.yaml.
"""
from __future__ import annotations

import hashlib
import json
from datetime import datetime
from typing import Annotated, Any, Literal
from uuid import UUID

from fastapi import APIRouter, Depends, Header, HTTPException, Query
from pydantic import Field, StringConstraints

from domains.capture.api.admin_tasks import Timestamp
from domains.capture.api.devices import Strict, _utc, page_cursor, parse_cursor, require_capture_device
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
    rows = await db.fetch(f"""select {COLUMNS} from public.capture_recordings where contributor_user_id=$1::uuid and ($2::text is null or state=$2)
      and ($3::timestamptz is null or (created_at,id)<($3::timestamptz,$4::uuid)) order by created_at desc,id desc limit $5""",
      actor.user_id, state, at, last_id, limit + 1)
    return {"items": [_shape(r) for r in rows[:limit]],
            "next_cursor": page_cursor(rows[limit - 1]["created_at"], rows[limit - 1]["id"]) if len(rows) > limit else None}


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
