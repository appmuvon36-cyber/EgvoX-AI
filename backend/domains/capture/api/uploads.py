"""Capture C5: upload sessions for the two files of a recording and the processing monitor (FR-C-30, 31, 33, 35, 96, 98).

The files go straight to private storage with a short-lived token for one object. The API compares the size when the app reports an
upload as finished; the worker then reads the whole file, and only its result marks the recording as SERVER_REGISTERED.
"""
from __future__ import annotations

import logging
from typing import Annotated, Any, Literal
from uuid import UUID

import httpx
from fastapi import APIRouter, Depends, Header, HTTPException, Query
from pydantic import Field, StringConstraints, model_validator

from domains.capture.api.devices import RevokeInput, Strict, _utc, page_cursor, parse_cursor, require_capture_device
from domains.capture.api.recordings import WORK, _invalid, _recording, _sha256
from domains.capture.api.tasks import _json
from domains.capture.contracts import canonical_bytes
from domains.capture.errors import CaptureError
from domains.contracts.api.router import _require_key
from domains.media.storage import BUCKET as MEDIA_BUCKET
from domains.media.storage import SCAN_MAX_BYTES, MediaStorage, StorageError, StorageUnavailable, max_upload_bytes, public_upload_contract
from shared.config import settings
from shared.security import Actor, db_connection, rate_limit, require_actor, require_permission

router = APIRouter(tags=["capture uploads"])
logger = logging.getLogger("egvox.capture")
MONITOR = "capture.processing.manage"
SIDECAR_MIME = "application/x-ndjson"
Hash = Annotated[str, StringConstraints(pattern=r"^[0-9a-f]{64}$")]


class UploadSessionInput(Strict):
    kind: Literal["video", "sidecar"]
    mime_type: Literal["video/mp4", "video/quicktime", "application/x-ndjson"]
    size_bytes: int = Field(ge=1, le=SCAN_MAX_BYTES, strict=True)
    sha256: Hash

    @model_validator(mode="after")
    def matching_kind(self):
        if (self.kind == "sidecar") != (self.mime_type == SIDECAR_MIME):
            raise ValueError("mime_type does not match kind")
        if self.kind == "sidecar" and self.size_bytes > 268_435_456:
            raise ValueError("the sidecar is too large")
        return self


class CompleteInput(Strict):
    upload_session_id: UUID
    sha256: Hash
    size_bytes: int = Field(ge=1, le=SCAN_MAX_BYTES, strict=True)


def _storage(bucket: str = MEDIA_BUCKET) -> MediaStorage:
    try:
        return MediaStorage(bucket)
    except StorageUnavailable as exc:
        raise HTTPException(503, "File storage is not available now") from exc


def _storage_failed(exc: Exception) -> HTTPException:
    logger.warning("capture_storage_failed", extra={"error": type(exc).__name__})
    return HTTPException(503, "File storage is not available now")


def _refuse_upload(outcome: str) -> None:
    if outcome == "not_found":
        raise HTTPException(404, "Capture recording or upload session not found")
    if outcome == "key_conflict":
        raise CaptureError(409, "idempotency_key_conflict", "Idempotency-Key was already used for a different request")
    if outcome == "session_ended":
        raise CaptureError(409, "idempotency_key_conflict", "This upload session has ended; use a new Idempotency-Key")
    if outcome == "already_registered":
        raise CaptureError(409, "recording_already_registered", "The server already has this file or the recording has ended")
    if outcome == "not_allowed":
        raise HTTPException(403, "The reservation or Work Order no longer accepts uploads")
    if outcome == "sidecar_mismatch":
        raise _invalid("The sidecar differs from the registered recording")
    if outcome == "session_expired":
        raise CaptureError(410, "upload_session_expired", "This upload session has ended; open a new one")
    if outcome == "upload_incomplete":
        raise CaptureError(409, "upload_incomplete", "Storage has not received the whole file yet")
    if outcome == "checksum_mismatch":
        raise CaptureError(422, "checksum_mismatch", "The uploaded file differs from the declared file; upload it again")
    if outcome != "ok":
        raise RuntimeError(f"unknown capture outcome {outcome}")


@router.post("/capture/recordings/{id}/upload-session", status_code=201)
async def open_upload(id: UUID, payload: UploadSessionInput, idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
                      _rate=Depends(rate_limit("capture.upload.open", 240, 3600)), actor: Actor = Depends(require_actor),
                      device: UUID = Depends(require_capture_device), db=Depends(db_connection)):
    """The same key returns the same session with a fresh token while the session is open. Device, reservation and Work Order are checked each time."""
    key = _require_key(idempotency_key)
    await require_permission(db, actor, WORK)
    if payload.size_bytes > max_upload_bytes():
        raise _invalid("The file is larger than the server accepts")
    storage = _storage()
    s = await db.fetchrow("select * from public.open_capture_upload($1::uuid,$2::uuid,$3,$4,$5,$6,$7)", id, device,
                          _sha256(f"capture:{actor.user_id}:{key}".encode()), payload.kind, payload.mime_type, payload.size_bytes, payload.sha256)
    _refuse_upload(s["outcome"])
    try:
        token = await storage.create_signed_upload(s["object_key"])
    except (StorageError, httpx.HTTPError) as exc:
        raise _storage_failed(exc) from exc
    upload = public_upload_contract(token, s["object_key"], payload.mime_type)
    upload["metadata"]["cacheControl"] = "private, max-age=0"
    return {"id": str(s["session_id"]), "status": s["status"], "expires_at": _utc(s["expires_at"]), "upload": upload}


@router.post("/capture/recordings/{id}/complete")
async def complete_upload(id: UUID, payload: CompleteInput, idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
                          _rate=Depends(rate_limit("capture.upload.complete", 240, 3600)), actor: Actor = Depends(require_actor),
                          device: UUID = Depends(require_capture_device), db=Depends(db_connection)):
    key = _require_key(idempotency_key)
    await require_permission(db, actor, WORK)
    session = await db.fetchrow("""select object_key,status from public.media_upload_sessions where id=$1::uuid and capture_recording_id=$2::uuid
      and uploader_user_id=$3::uuid""", payload.upload_session_id, id, actor.user_id)
    if not session:
        _refuse_upload("not_found")
    stored = None
    if session["status"] in ("created", "uploading", "uploaded"):
        try:
            info = await _storage().info(session["object_key"])
        except (StorageError, httpx.HTTPError) as exc:
            raise _storage_failed(exc) from exc
        stored = info.size if info else None
    _refuse_upload(await db.fetchval("select public.complete_capture_upload($1::uuid,$2::uuid,$3,$4,$5::uuid,$6,$7,$8)", id, device,
                                     _sha256(key.encode()), _sha256(canonical_bytes(payload.model_dump(mode="json"))), payload.upload_session_id,
                                     payload.sha256, payload.size_bytes, stored))
    return await _recording(db, id)


class DiscardInput(Strict):
    reason: Literal["local_file_damaged", "not_wanted"]


@router.post("/capture/recordings/{id}/discard")
async def discard_recording(id: UUID, payload: DiscardInput, _rate=Depends(rate_limit("capture.recording.discard", 120, 3600)),
                            actor: Actor = Depends(require_actor), device: UUID = Depends(require_capture_device), db=Depends(db_connection)):
    await require_permission(db, actor, WORK)
    outcome = await db.fetchval("select public.discard_capture_recording($1::uuid,$2::uuid,$3,$4)", id, device, payload.reason,
                                settings.media_rejected_retention_days)
    if outcome == "not_found":
        raise HTTPException(404, "Capture recording or upload session not found")
    if outcome != "ok":
        raise CaptureError(409, "recording_not_discardable", "The server already has this recording, so it can no longer be discarded")
    return await _recording(db, id)


# ------------------------------------------------------------------------------------------------------- processing monitor
def _job(row) -> dict[str, Any]:
    return {"id": str(row["id"]), **{k: row[k] for k in ("job_type", "status", "attempt_count", "max_attempts", "last_error")},
            "available_at": _utc(row["available_at"]), "recording_id": str(row["recording_id"]) if row["recording_id"] else None}


@router.get("/admin/capture/processing")
async def list_jobs(status: Literal["queued", "running", "retry", "dead_letter"] | None = Query(None),
                    cursor: str | None = Query(None, min_length=1, max_length=400), limit: int = Query(20, ge=1, le=100),
                    _rate=Depends(rate_limit("capture.admin.read", 120, 60)), actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    """The whole media queue: one worker serves Capture and the Marketplace. recording_id is null for Marketplace files."""
    await require_permission(db, actor, MONITOR)
    at, last_id = parse_cursor(cursor)
    rows = await db.fetch("select * from public.list_capture_jobs($1,$2::timestamptz,$3::uuid,$4)", status, at, last_id, limit + 1)
    return {"items": [_job(r) for r in rows[:limit]], "counts": _json(await db.fetchval("select public.count_capture_jobs()")),
            "next_cursor": page_cursor(rows[limit - 1]["created_at"], rows[limit - 1]["id"]) if len(rows) > limit else None}


@router.post("/admin/capture/processing/jobs/{id}/requeue", status_code=202)
async def requeue_job(id: UUID, payload: RevokeInput, _rate=Depends(rate_limit("capture.admin.write", 120, 3600)),
                      actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, MONITOR)
    outcome = await db.fetchval("select public.requeue_capture_job($1::uuid,$2)", id, payload.reason)
    if outcome == "not_found":
        raise HTTPException(404, "Processing job not found")
    if outcome != "ok":
        raise CaptureError(409, "job_not_requeueable", "Only a job that used all its attempts can be queued again")
    return _job(await db.fetchrow("select * from public.list_capture_jobs(null,null,null,1,$1::uuid)", id))
