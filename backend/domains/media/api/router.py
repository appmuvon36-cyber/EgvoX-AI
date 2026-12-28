"""Phase 09 — Private media submission and storage (Master PRD §7.2–7.6, §20.3).

Upload: the freelancer of a funded Work Order opens an upload session; the API issues a short-lived signed TUS token
for one private object key; on completion the API verifies the stored object, registers an immutable file version in
quarantine and enqueues technical validation (checksum, signature, probe, malware scan). Download: short-lived signed
URLs are issued only after authorization and every decision is recorded in the append-only access log.
"""
from __future__ import annotations

import hashlib
import json
import re
import unicodedata
from datetime import datetime, timedelta, timezone
from typing import Literal
from uuid import UUID, uuid4

from fastapi import APIRouter, Depends, Header, HTTPException, Query
from fastapi.responses import JSONResponse
from pydantic import BaseModel, ConfigDict, Field

from domains.media.storage import (
    BUCKET, EXTENSIONS, MediaStorage, StorageError, StorageUnavailable, public_upload_contract, scanner_configured,
    storage_configured,
)
from shared.config import settings
from shared.security import Actor, db_connection, rate_limit, require_actor, require_permission, require_recent_mfa

router = APIRouter(tags=["private media"])

Mime = Literal["video/mp4", "video/quicktime", "video/x-matroska", "video/webm"]
FUNDED = ("funding_confirmed", "active")
VENDOR_VISIBLE = ("accepted", "delivered", "retained")


class UploadSessionInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    filename: str = Field(min_length=1, max_length=200)
    mime_type: Mime
    size_bytes: int = Field(gt=0)
    sha256: str = Field(pattern=r"^[0-9a-f]{64}$")
    title: str | None = Field(default=None, min_length=1, max_length=200)
    media_file_id: UUID | None = None  # replacement creates a new version that re-enters QA
    capture_session_id: UUID | None = None  # submission tracking: link the new file to a capture session


class DownloadInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    purpose: Literal["owner_review", "qa_review", "vendor_review", "delivery", "break_glass"]
    reason: str | None = Field(default=None, max_length=500)


class GrantInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    grantee_user_id: UUID
    purpose: Literal["qa_review", "vendor_review", "delivery", "break_glass"]
    reason: str = Field(min_length=5, max_length=500)
    expires_in_hours: int = Field(default=24, ge=1, le=720)


class RetentionInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    retention_until: datetime
    reason: str = Field(min_length=5, max_length=500)


def safe_filename(name: str) -> str:
    cleaned = unicodedata.normalize("NFKC", name).replace("\\", "_").replace("/", "_")
    cleaned = re.sub(r"[\x00-\x1f\x7f]", "", cleaned).strip(" .") or "video"
    return cleaned[:200]


def _hash(value: str) -> str:
    return hashlib.sha256(value.encode()).hexdigest()


def _key(header: str | None) -> str:
    if not header or not re.fullmatch(r"[A-Za-z0-9._:-]{8,128}", header):
        raise HTTPException(428, "A valid Idempotency-Key header is required")
    return header


def _storage() -> MediaStorage:
    try:
        return MediaStorage()
    except StorageUnavailable as exc:
        raise HTTPException(503, "Private media storage is not configured; uploads and downloads are unavailable.") from exc


async def _event(db, actor_id: str | None, action: str, version_id: str | None = None, session_id: str | None = None,
                 purpose: str | None = None, details: str = "{}") -> None:
    await db.execute("""insert into public.media_access_events(version_id,upload_session_id,actor_user_id,action,purpose,details)
      values($1::uuid,$2::uuid,$3::uuid,$4,$5,$6::jsonb)""", version_id, session_id, actor_id, action, purpose, details)


def _version_out(v) -> dict:
    d = dict(v)
    for k in ("id", "media_file_id", "upload_session_id", "uploaded_by"):
        if d.get(k) is not None:
            d[k] = str(d[k])
    d.pop("object_key", None)  # never expose object keys (PRD §7.5)
    d.pop("bucket", None)
    return d


VERSION_COLS = """v.id,v.media_file_id,v.version,v.original_filename,v.size_bytes,v.declared_sha256,v.sha256,v.mime_type,v.container,
  v.video_codec,v.audio_codec,v.duration_ms,v.width,v.height,v.frame_rate,v.status,v.status_reason,v.scan_result,v.uploaded_by,
  v.uploaded_at,v.validated_at,v.retention_until,v.deleted_at"""


@router.get("/media/config")
async def media_config(actor: Actor = Depends(require_actor)):
    return {"storage_configured": storage_configured(), "scanner_configured": scanner_configured(),
            "max_upload_bytes": settings.media_max_upload_bytes, "allowed_mime_types": list(EXTENSIONS),
            "session_ttl_seconds": settings.media_upload_session_ttl_seconds,
            "notice": "Raw video is stored privately. Uploads enter quarantine and are validated before review."}


# ------------------------------------------------------------------------------------------------------------ upload
@router.post("/work-orders/{work_order_id}/media/upload-sessions", status_code=201)
async def create_upload_session(work_order_id: UUID, payload: UploadSessionInput,
                                idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
                                _rate=Depends(rate_limit("media.upload_session", 60, 3600)),
                                actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    key_hash = _hash(f"{actor.user_id}:{_key(idempotency_key)}")
    await require_permission(db, actor, "media.upload")
    existing = await db.fetchrow("select id::text,status,object_key,declared_mime,expires_at from public.media_upload_sessions where idempotency_key_hash=$1", key_hash)
    wo = await db.fetchrow("select id::text,organization_id::text,freelancer_user_id::text,status from public.work_orders where id=$1::uuid", work_order_id)
    if not wo or wo["freelancer_user_id"] != actor.user_id:
        raise HTTPException(404, "Work Order not found")
    if wo["status"] not in FUNDED:
        raise HTTPException(409, "Uploads open only after the Work Order funding is confirmed")
    # Master PRD Scenario C step 9-10: the contributor acknowledges the exact bound capture specification before upload.
    from domains.capture.api.router import acknowledged_binding
    if not await acknowledged_binding(db, work_order_id, actor.user_id):
        raise HTTPException(409, "Acknowledge the Work Order's current capture specification before uploading")
    if payload.size_bytes > settings.media_max_upload_bytes:
        raise HTTPException(413, f"File exceeds the {settings.media_max_upload_bytes} byte upload limit")
    ext = EXTENSIONS[payload.mime_type]
    if not safe_filename(payload.filename).lower().endswith("." + ext) and not (ext == "mov" and payload.filename.lower().endswith(".qt")):
        raise HTTPException(422, f"File extension must match {payload.mime_type} (.{ext})")
    storage = _storage()
    if existing:
        if existing["status"] not in ("created", "uploading") or existing["expires_at"] <= datetime.now(timezone.utc):
            raise HTTPException(409, "This upload session is no longer open")
        token = await storage.create_signed_upload(existing["object_key"])
        return {"id": existing["id"], "status": existing["status"], "expires_at": existing["expires_at"],
                "upload": public_upload_contract(token, existing["object_key"], existing["declared_mime"]), "replayed": True}
    if payload.media_file_id:
        f = await db.fetchrow("select id from public.media_files where id=$1::uuid and work_order_id=$2::uuid and freelancer_user_id=$3::uuid",
                              payload.media_file_id, work_order_id, actor.user_id)
        if not f:
            raise HTTPException(404, "Media file not found on this Work Order")
        if await db.fetchval("select exists(select 1 from public.capture_recordings where media_file_id=$1::uuid)", payload.media_file_id):
            raise HTTPException(409, "The EgvoX Capture app manages this file")
    if payload.capture_session_id and not await db.fetchval("""select exists(select 1 from public.capture_sessions where id=$1::uuid
        and work_order_id=$2::uuid and contributor_user_id=$3::uuid and status in ('planned','in_progress','completed') and reservation_id is null)""",
        payload.capture_session_id, work_order_id, actor.user_id):
        raise HTTPException(422, "Capture session not found on this Work Order")
    open_sessions = await db.fetchval("""select count(*) from public.media_upload_sessions where uploader_user_id=$1::uuid
      and status in ('created','uploading') and expires_at>now()""", actor.user_id)
    if open_sessions >= 10:
        raise HTTPException(429, "Too many open upload sessions; complete or cancel existing uploads first")
    session_id = uuid4()
    object_key = f"wo/{work_order_id}/{actor.user_id}/{session_id}.{ext}"
    expires = datetime.now(timezone.utc) + timedelta(seconds=max(600, min(settings.media_upload_session_ttl_seconds, 7200)))
    await db.execute("""insert into public.media_upload_sessions(id,work_order_id,uploader_user_id,media_file_id,original_filename,declared_mime,
        declared_size_bytes,declared_sha256,object_key,idempotency_key_hash,expires_at,capture_session_id)
      values($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5,$6,$7,$8,$9,$10,$11,$12::uuid)""", session_id, work_order_id, actor.user_id, payload.media_file_id,
                     safe_filename(payload.filename), payload.mime_type, payload.size_bytes, payload.sha256, object_key, key_hash, expires,
                     payload.capture_session_id)
    try:
        token = await storage.create_signed_upload(object_key)
    except StorageError as exc:
        raise HTTPException(502, "Storage could not authorize the upload") from exc
    await _event(db, actor.user_id, "upload_authorized", session_id=str(session_id),
                 details=f'{{"size_bytes":{payload.size_bytes},"mime":"{payload.mime_type}"}}')
    return {"id": str(session_id), "status": "created", "expires_at": expires,
            "upload": public_upload_contract(token, object_key, payload.mime_type),
            "notice": "The upload token is valid for one object and expires. Finish the upload, then call complete."}


@router.post("/media/upload-sessions/{session_id}/complete")
async def complete_upload(session_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    s = await db.fetchrow("""select s.*,w.organization_id::text org_id,w.status wo_status from public.media_upload_sessions s
      join public.work_orders w on w.id=s.work_order_id where s.id=$1::uuid and s.uploader_user_id=$2::uuid for update of s""", session_id, actor.user_id)
    if not s:
        raise HTTPException(404, "Upload session not found")
    if s["status"] == "registered":
        v = await db.fetchrow("select id::text,media_file_id::text,version,status from public.media_file_versions where upload_session_id=$1::uuid", session_id)
        return {"session_id": str(session_id), "status": "registered", "version": dict(v) if v else None, "replayed": True}
    if s["status"] not in ("created", "uploading", "uploaded"):
        raise HTTPException(409, f"Upload session is {s['status']}")
    if s["wo_status"] not in FUNDED:
        raise HTTPException(409, "The Work Order is no longer open for uploads")
    info = await _storage().info(s["object_key"])
    if not info:
        if s["expires_at"] <= datetime.now(timezone.utc):
            await db.execute("update public.media_upload_sessions set status='expired',updated_at=now() where id=$1::uuid", session_id)
            raise HTTPException(410, "Upload session expired before the file was received")
        raise HTTPException(409, "The file has not been received by storage yet")
    if info.size != s["declared_size_bytes"]:
        await db.execute("update public.media_upload_sessions set status='failed',failure_reason=$2,updated_at=now() where id=$1::uuid",
                         session_id, f"size mismatch: declared {s['declared_size_bytes']}, stored {info.size}")
        await db.execute("""insert into public.media_processing_jobs(job_type,upload_session_id,idempotency_key) values('purge',$1::uuid,$2)
          on conflict(idempotency_key) do nothing""", session_id, f"purge-session:{session_id}")
        raise HTTPException(422, "Stored file size does not match the declared size; upload again")
    media_file_id = s["media_file_id"]
    if media_file_id is None:
        media_file_id = await db.fetchval("""insert into public.media_files(work_order_id,organization_id,freelancer_user_id,title)
          values($1::uuid,$2::uuid,$3::uuid,$4) returning id""", s["work_order_id"], s["org_id"], actor.user_id, s["original_filename"][:200])
    version = int(await db.fetchval("select coalesce(max(version),0)+1 from public.media_file_versions where media_file_id=$1::uuid", media_file_id))
    # The stored object is registered directly in quarantine (the 'uploaded' state is the session's state).
    version_id = await db.fetchval("""insert into public.media_file_versions(media_file_id,version,upload_session_id,bucket,object_key,original_filename,
        size_bytes,declared_sha256,uploaded_by,status,status_reason) values($1::uuid,$2,$3::uuid,$4,$5,$6,$7,$8,$9::uuid,'quarantined',
        'awaiting technical validation') returning id::text""",
        media_file_id, version, session_id, BUCKET, s["object_key"], s["original_filename"], info.size, s["declared_sha256"], actor.user_id)
    await db.execute("update public.media_files set current_version=$2,updated_at=now() where id=$1::uuid", media_file_id, version)
    await db.execute("update public.media_upload_sessions set status='registered',media_file_id=$2::uuid,completed_at=now(),updated_at=now() where id=$1::uuid",
                     session_id, media_file_id)
    await db.execute("""insert into public.media_processing_jobs(job_type,version_id,idempotency_key) values('validate',$1::uuid,$2)
      on conflict(idempotency_key) do nothing""", version_id, f"validate:{version_id}:1")
    if s["capture_session_id"] and not await db.fetchval("select exists(select 1 from public.capture_session_media where media_file_id=$1::uuid)", media_file_id):
        await db.execute("insert into public.capture_session_media(session_id,media_file_id,linked_by) values($1::uuid,$2::uuid,$3::uuid)",
                         s["capture_session_id"], media_file_id, actor.user_id)
    await _event(db, actor.user_id, "upload_completed", version_id=version_id, session_id=str(session_id))
    return {"session_id": str(session_id), "status": "registered",
            "version": {"id": version_id, "media_file_id": str(media_file_id), "version": version, "status": "quarantined"},
            "notice": "The file is in quarantine. Technical validation (checksum, format, malware scan) runs before review."}


@router.post("/media/upload-sessions/{session_id}/cancel")
async def cancel_upload(session_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    s = await db.fetchrow("select status from public.media_upload_sessions where id=$1::uuid and uploader_user_id=$2::uuid for update", session_id, actor.user_id)
    if not s:
        raise HTTPException(404, "Upload session not found")
    if s["status"] not in ("created", "uploading", "uploaded"):
        raise HTTPException(409, f"Upload session is {s['status']}")
    await db.execute("update public.media_upload_sessions set status='canceled',updated_at=now() where id=$1::uuid", session_id)
    await db.execute("""insert into public.media_processing_jobs(job_type,upload_session_id,idempotency_key) values('purge',$1::uuid,$2)
      on conflict(idempotency_key) do nothing""", session_id, f"purge-session:{session_id}")
    await _event(db, actor.user_id, "upload_canceled", session_id=str(session_id))
    return {"session_id": str(session_id), "status": "canceled"}


# ---------------------------------------------------------------------------------------------------------- registry
@router.get("/work-orders/{work_order_id}/media")
async def list_work_order_media(work_order_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    wo = await db.fetchrow("select id,organization_id::text,freelancer_user_id::text from public.work_orders where id=$1::uuid", work_order_id)
    if not wo:
        raise HTTPException(404, "Work Order not found")
    files = await db.fetch("""select id::text,title,current_version,created_at,updated_at from public.media_files
      where work_order_id=$1::uuid order by created_at desc limit 200""", work_order_id)
    versions = await db.fetch(f"""select {VERSION_COLS} from public.media_file_versions v join public.media_files f on f.id=v.media_file_id
      where f.work_order_id=$1::uuid order by v.version desc""", work_order_id)
    sessions = []
    if wo["freelancer_user_id"] == actor.user_id:
        sessions = [dict(x) for x in await db.fetch("""select id::text,status,original_filename,declared_size_bytes,expires_at,created_at,failure_reason
          from public.media_upload_sessions where work_order_id=$1::uuid and uploader_user_id=$2::uuid and status in ('created','uploading','uploaded','failed')
          order by created_at desc limit 50""", work_order_id, actor.user_id)]
    by_file: dict[str, list] = {}
    for v in versions:
        by_file.setdefault(str(v["media_file_id"]), []).append(_version_out(v))
    return {"viewer_role": "freelancer" if wo["freelancer_user_id"] == actor.user_id else "organization",
            "items": [{**dict(f), "versions": by_file.get(f["id"], [])} for f in files], "open_sessions": sessions,
            "storage_configured": storage_configured(), "scanner_configured": scanner_configured()}


@router.get("/media/files/{media_file_id}")
async def get_media_file(media_file_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    f = await db.fetchrow("select id::text,work_order_id::text,title,current_version,created_at from public.media_files where id=$1::uuid", media_file_id)
    if not f:
        raise HTTPException(404, "Media file not found")
    versions = await db.fetch(f"select {VERSION_COLS} from public.media_file_versions v where v.media_file_id=$1::uuid order by v.version desc", media_file_id)
    checks = await db.fetch("""select r.version_id::text,r.check_name,r.outcome,r.details,r.created_at from public.media_validation_results r
      join public.media_file_versions v on v.id=r.version_id where v.media_file_id=$1::uuid order by r.created_at""", media_file_id)
    return {**dict(f), "versions": [_version_out(v) for v in versions], "validation": [dict(c) for c in checks]}


# ---------------------------------------------------------------------------------------------------------- download
@router.post("/media/versions/{version_id}/download-url")
async def download_url(version_id: UUID, payload: DownloadInput, _rate=Depends(rate_limit("media.download", 120, 3600)),
                       actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    v = await db.fetchrow("""select v.id::text,v.object_key,v.original_filename,v.status,v.scan_result,v.uploaded_by::text,f.organization_id::text org_id
      from public.media_file_versions v join public.media_files f on f.id=v.media_file_id where v.id=$1::uuid""", version_id)
    if not v:
        raise HTTPException(404, "Media version not found")
    reason = (payload.reason or "").strip()
    allowed, why = False, "not authorized"
    if v["status"] in ("deleted", "expired"):
        why = "media is no longer retained"
    elif v["scan_result"] == "infected":
        why = "the file failed the malware scan"  # for everyone, the uploader and break-glass access included
    elif v["scan_result"] != "clean" and payload.purpose != "owner_review":
        why = "the malware scan has not passed yet"  # QA, acceptance and delivery already require a clean scan
    elif payload.purpose == "owner_review":
        allowed = v["uploaded_by"] == actor.user_id
    elif payload.purpose == "qa_review":
        if len(reason) < 5:
            raise HTTPException(422, "A review reason is required")
        # Platform media reviewers, the reviewer actively assigned to a QA batch containing this version (Phase 11), or the
        # dispute reviewer assigned to an open dispute about it.
        allowed = bool(await db.fetchval("""select public.has_permission('media.review')
          or exists(select 1 from public.qa_review_items i join public.qa_assignments a on a.review_id=i.review_id
            where i.version_id=$1::uuid and a.reviewer_user_id=$2::uuid and a.status in ('assigned','reviewing'))
          or exists(select 1 from public.dispute_items x join public.qa_review_items i on i.id=x.item_id join public.disputes d on d.id=x.dispute_id
            where i.version_id=$1::uuid and d.assigned_to=$2::uuid and d.status not in ('resolved','withdrawn') and public.has_permission('dispute.manage'))""",
          version_id, actor.user_id))
    else:
        grant = await db.fetchval("""select exists(select 1 from public.media_access_grants where version_id=$1::uuid and grantee_user_id=$2::uuid
          and purpose=$3 and revoked_at is null and expires_at>now())""", version_id, actor.user_id, payload.purpose)
        if payload.purpose == "vendor_review" and v["status"] in VENDOR_VISIBLE:
            grant = grant or bool(await db.fetchval("select public.has_permission('media.vendor.read',$1::uuid)", v["org_id"]))
        if payload.purpose == "break_glass":
            require_recent_mfa(actor)
            if len(reason) < 5:
                raise HTTPException(422, "Break-glass access requires a reason")
        allowed = bool(grant)
        if not allowed and payload.purpose == "vendor_review":
            why = "vendor access opens after acceptance or with an explicit grant"
    if not allowed:
        # Return (not raise) so the request transaction commits and the denial is kept in the access log.
        await _event(db, actor.user_id, "download_denied", version_id=str(version_id), purpose=payload.purpose)
        return JSONResponse(status_code=403, content={"error": {"code": "MEDIA_ACCESS_DENIED", "message": f"Download not permitted: {why}", "details": {}}})
    ttl = max(30, min(settings.media_download_url_ttl_seconds, 900))
    try:
        url = await _storage().signed_download_url(v["object_key"], ttl, v["original_filename"])
    except StorageError as exc:
        raise HTTPException(502, "Storage could not authorize the download") from exc
    await _event(db, actor.user_id, "download_authorized", version_id=v["id"], purpose=payload.purpose,
                 details=json.dumps({"reason": reason[:500], "ttl_seconds": ttl}))
    return {"url": url, "expires_in": ttl, "notice": "This link is personal and expires shortly. Do not share it."}


# ------------------------------------------------------------------------------------------------- review and admin
@router.get("/admin/media/queue")
async def media_queue(status: Literal["quarantined", "technical_validation", "human_review", "rejected", "all"] = "human_review",
                      limit: int = Query(default=50, ge=1, le=200), actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "media.review")
    where = "" if status == "all" else "where v.status=$2"
    args = [limit] if status == "all" else [limit, status]
    rows = await db.fetch(f"""select {VERSION_COLS},f.work_order_id::text,w.code work_order_code from public.media_file_versions v
      join public.media_files f on f.id=v.media_file_id left join public.work_orders w on w.id=f.work_order_id {where}
      order by v.updated_at desc limit $1""", *args)
    counts = await db.fetch("select status,count(*)::int n from public.media_file_versions group by status")
    return {"items": [{**_version_out(r), "work_order_id": r["work_order_id"], "work_order_code": r["work_order_code"]} for r in rows],
            "counts": {c["status"]: c["n"] for c in counts}, "scanner_configured": scanner_configured(), "storage_configured": storage_configured()}


@router.post("/admin/media/versions/{version_id}/grants", status_code=201)
async def create_grant(version_id: UUID, payload: GrantInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "media.admin")
    require_recent_mfa(actor)
    if not await db.fetchval("select exists(select 1 from public.media_file_versions where id=$1::uuid and status not in ('deleted','expired'))", version_id):
        raise HTTPException(404, "Media version not found")
    grant_id = await db.fetchval("""insert into public.media_access_grants(version_id,grantee_user_id,purpose,reason,granted_by,expires_at)
      values($1::uuid,$2::uuid,$3,$4,$5::uuid,now()+($6::int*interval '1 hour')) returning id::text""",
      version_id, payload.grantee_user_id, payload.purpose, payload.reason, actor.user_id, payload.expires_in_hours)
    await _event(db, actor.user_id, "grant_created", version_id=str(version_id), purpose=payload.purpose)
    return {"id": grant_id, "status": "active"}


@router.post("/admin/media/grants/{grant_id}/revoke")
async def revoke_grant(grant_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "media.admin")
    row = await db.fetchrow("""update public.media_access_grants set revoked_at=now(),revoked_by=$2::uuid where id=$1::uuid and revoked_at is null
      returning version_id::text,purpose""", grant_id, actor.user_id)
    if not row:
        raise HTTPException(404, "Active grant not found")
    await _event(db, actor.user_id, "grant_revoked", version_id=row["version_id"], purpose=row["purpose"])
    return {"id": str(grant_id), "status": "revoked"}


@router.get("/admin/media/versions/{version_id}/access-log")
async def access_log(version_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "media.admin")
    rows = await db.fetch("""select action,purpose,actor_user_id::text,details,created_at from public.media_access_events
      where version_id=$1::uuid order by created_at desc limit 200""", version_id)
    grants = await db.fetch("""select id::text,grantee_user_id::text,purpose,reason,expires_at,revoked_at,created_at from public.media_access_grants
      where version_id=$1::uuid order by created_at desc""", version_id)
    return {"events": [dict(r) for r in rows], "grants": [dict(g) for g in grants]}


@router.post("/admin/media/versions/{version_id}/retention")
async def set_retention(version_id: UUID, payload: RetentionInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "media.admin")
    require_recent_mfa(actor)
    if payload.retention_until <= datetime.now(timezone.utc):
        raise HTTPException(422, "Retention must be in the future")
    status = await db.fetchval("update public.media_file_versions set retention_until=$2 where id=$1::uuid and deleted_at is null returning status",
                               version_id, payload.retention_until)
    if not status:
        raise HTTPException(404, "Media version not found")
    await _event(db, actor.user_id, "retention_set", version_id=str(version_id),
                 details=json.dumps({"retention_until": payload.retention_until.isoformat(), "reason": payload.reason}))
    return {"id": str(version_id), "retention_until": payload.retention_until}


@router.post("/admin/media/versions/{version_id}/revalidate", status_code=202)
async def revalidate(version_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "media.admin")
    status = await db.fetchval("select status from public.media_file_versions where id=$1::uuid", version_id)
    if status != "quarantined":
        raise HTTPException(409, "Only quarantined media can be revalidated")
    n = int(await db.fetchval("select count(*) from public.media_processing_jobs where version_id=$1::uuid and job_type='validate'", version_id))
    await db.execute("""insert into public.media_processing_jobs(job_type,version_id,idempotency_key) values('validate',$1::uuid,$2)
      on conflict(idempotency_key) do nothing""", version_id, f"validate:{version_id}:{n + 1}")
    return {"id": str(version_id), "status": "queued"}
