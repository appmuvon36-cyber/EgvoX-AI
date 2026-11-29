from __future__ import annotations

import hashlib
import json
from datetime import datetime, timezone
from pathlib import PurePosixPath
from typing import Literal
from uuid import UUID, uuid4

import httpx
from fastapi import APIRouter, Depends, File, HTTPException, UploadFile
from pydantic import BaseModel, ConfigDict, Field, model_validator

from shared.config import settings
from shared.security import Actor, db_connection, rate_limit, require_actor, require_permission
from .common import _freelancer_roles

router = APIRouter(tags=["freelancer portfolio media"])
MAX_VIDEO_BYTES = 100 * 1024 * 1024
VIDEO_TYPES = {
    "video/mp4": ".mp4",
    "video/quicktime": ".mov",
    "video/webm": ".webm",
}
PORTFOLIO_BUCKET = "egvox-freelancer-portfolio"


class VideoRightsInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    listing_id: UUID
    evidence_document_id: UUID
    ownership_basis: Literal["created_by_uploader", "licensed", "authorized_agent"]
    ownership_confirmed: Literal[True]
    consent_confirmed: Literal[True]
    permission_to_publish_preview: Literal[True]
    permission_to_redistribute: bool = False
    permission_for_commercial_use: bool = False
    license_identifier: str = Field(min_length=2, max_length=160)
    restriction_notes: str = Field(default="", max_length=2000)
    anonymized: bool = False
    consent_expires_at: datetime | None = None
    preview_expires_at: datetime | None = None

    @model_validator(mode="after")
    def validate_expiry(self):
        now = datetime.now(timezone.utc)
        for value in (self.consent_expires_at, self.preview_expires_at):
            if value and (value.tzinfo is None or value <= now):
                raise ValueError("Rights expiry must be a future timezone-aware timestamp")
        return self


def _video_signature(data: bytes, mime: str) -> bool:
    if mime in {"video/mp4", "video/quicktime"}:
        return len(data) >= 12 and data[4:8] == b"ftyp"
    return mime == "video/webm" and data.startswith(bytes.fromhex("1A45DFA3"))


async def _upload_private(path: str, data: bytes, mime: str) -> None:
    if not settings.supabase_url or not settings.supabase_service_role_key:
        raise HTTPException(503, "Private portfolio storage is not configured")
    base = str(settings.supabase_url).rstrip("/")
    headers = {
        "apikey": settings.supabase_service_role_key,
        "Authorization": f"Bearer {settings.supabase_service_role_key}",
        "Content-Type": mime,
        "x-upsert": "false",
    }
    async with httpx.AsyncClient(timeout=90) as client:
        response = await client.post(
            f"{base}/storage/v1/object/{PORTFOLIO_BUCKET}/{path}", headers=headers, content=data
        )
    if response.status_code not in (200, 201):
        raise HTTPException(502, "Private video quarantine upload failed")


@router.post("/freelancer/portfolio/video", status_code=202)
async def upload_video_portfolio(
    file: UploadFile = File(...),
    rights: str = "",
    _rate=Depends(rate_limit("freelancer.video_portfolio_upload", 5, 3600)),
    actor: Actor = Depends(require_actor),
    db=Depends(db_connection),
):
    await require_permission(db, actor, "freelancer.portfolio.manage")
    await _freelancer_roles(db, actor.user_id)
    try:
        payload = VideoRightsInput.model_validate_json(rights)
    except Exception as exc:
        raise HTTPException(422, "A complete rights declaration and approved evidence document are required") from exc
    if not await db.fetchval("""
      select exists(select 1 from public.service_listings
        where id=$1::uuid and freelancer_user_id=$2::uuid and status<>'archived')
    """, payload.listing_id, actor.user_id):
        raise HTTPException(404, "Capability listing not found")
    evidence = await db.fetchrow("""
      select id,document_status,expires_at,legal_hold,portfolio_asset_id
      from public.rights_evidence_documents
      where id=$1::uuid and freelancer_user_id=$2::uuid
    """, payload.evidence_document_id, actor.user_id)
    if not evidence or evidence["document_status"] != "approved":
        raise HTTPException(409, "Rights evidence must be approved before media submission")
    if evidence["expires_at"] and evidence["expires_at"] <= datetime.now(timezone.utc):
        raise HTTPException(409, "Rights evidence has expired")
    if evidence["portfolio_asset_id"] is not None:
        raise HTTPException(409, "This evidence document is already associated with another portfolio asset")
    mime = file.content_type or ""
    suffix = VIDEO_TYPES.get(mime)
    if not suffix:
        raise HTTPException(415, "Only MP4, QuickTime MOV and WebM video are accepted")
    data = await file.read(MAX_VIDEO_BYTES + 1)
    if not data or len(data) > MAX_VIDEO_BYTES:
        raise HTTPException(413, "Portfolio video exceeds 100 MiB")
    if not _video_signature(data, mime):
        raise HTTPException(415, "Video container signature does not match its MIME type")
    asset_id = uuid4()
    source_path = f"quarantine/{actor.user_id}/{asset_id}/v1/source{suffix}"
    derived = f"derived/{actor.user_id}/{asset_id}/v1"
    preview_path, thumbnail_path = f"{derived}/preview.mp4", f"{derived}/thumbnail.webp"
    checksum = hashlib.sha256(data).hexdigest()
    manifest = {
        "version": "1.1",
        "owner": actor.user_id,
        "ownership": {"basis": payload.ownership_basis, "confirmed": True},
        "consent": {"confirmed": True, "expires_at": payload.consent_expires_at.isoformat() if payload.consent_expires_at else None},
        "license": {"identifier": payload.license_identifier},
        "permissions": {
            "publish_preview": True,
            "redistribute": payload.permission_to_redistribute,
            "commercial_use": payload.permission_for_commercial_use,
            "ai_training": False,
        },
        "permitted_purpose": ["public_portfolio_preview"],
        "restrictions": payload.restriction_notes,
        "evidence_document_id": str(payload.evidence_document_id),
        "preview_expires_at": payload.preview_expires_at.isoformat() if payload.preview_expires_at else None,
    }
    await _upload_private(source_path, data, mime)
    try:
        row = await db.fetchrow("""
          insert into public.portfolio_assets
            (id,freelancer_user_id,listing_id,storage_path,preview_storage_path,thumbnail_storage_path,
             original_filename,mime_type,size_bytes,checksum_sha256,ownership_basis,consent_confirmed,
             license_identifier,permitted_purpose,redistribution_rights,ai_training_allowed,
             restriction_notes,rights_evidence_reference,data_rights_manifest,anonymized,watermark_applied,
             preview_duration_seconds,consent_expires_at,media_kind,media_processing_status,media_version,
             preview_mime_type,ownership_confirmed,permission_to_publish_preview,permission_to_redistribute,
             permission_for_commercial_use,rights_evidence_document_id,preview_expires_at,quarantined_at)
          values($1::uuid,$2::uuid,$3::uuid,$4,$5,$6,$7,$8,$9,$10,$11,true,$12,
             array['public_portfolio_preview']::text[],false,false,$13,$14,$15::jsonb,$16,true,30,$17,
             'video','queued',1,'video/mp4',true,true,$18,$19,$20::uuid,$21,now())
          returning id::text,media_processing_status,media_kind,media_version
        """, asset_id, actor.user_id, payload.listing_id, source_path, preview_path, thumbnail_path,
            (file.filename or "portfolio-video")[:240], mime, len(data), checksum,
            payload.ownership_basis, payload.license_identifier, payload.restriction_notes,
            f"evidence-document:{payload.evidence_document_id}", json.dumps(manifest),
            payload.anonymized, payload.consent_expires_at, payload.permission_to_redistribute,
            payload.permission_for_commercial_use, payload.evidence_document_id,
            payload.preview_expires_at)
        await db.execute("""
          insert into public.portfolio_lifecycle_jobs
            (job_type,resource_type,resource_id,idempotency_key,payload)
          values('video_transcode','portfolio_asset',$1::uuid,$2,$3::jsonb)
          on conflict(idempotency_key) do nothing
        """, asset_id, f"video-transcode:{asset_id}:1",
            json.dumps({"media_version": 1, "source_sha256": checksum}))
        await db.execute("""
          update public.rights_evidence_documents set portfolio_asset_id=$2::uuid,updated_at=now()
          where id=$1::uuid and freelancer_user_id=$3::uuid and portfolio_asset_id is null
        """, payload.evidence_document_id, asset_id, actor.user_id)
        await db.execute("""
          insert into public.portfolio_lifecycle_events(resource_type,resource_id,event_type,details)
          values('portfolio_asset',$1::uuid,'video.quarantined',$2::jsonb)
        """, asset_id, json.dumps({"owner_id": actor.user_id, "mime_type": mime,
            "size_bytes": len(data), "sha256": checksum, "processing_status": "queued"}))
        return {**dict(row), "message": "Video quarantined. Preview publication is blocked until processing and moderation complete."}
    except Exception:
        base = str(settings.supabase_url).rstrip("/")
        headers = {"apikey": settings.supabase_service_role_key or "",
            "Authorization": f"Bearer {settings.supabase_service_role_key or ''}"}
        async with httpx.AsyncClient(timeout=20) as client:
            await client.delete(
                f"{base}/storage/v1/object/{PORTFOLIO_BUCKET}/{source_path}", headers=headers
            )
        raise


@router.get("/freelancer/portfolio/{asset_id}/processing")
async def own_video_processing_status(
    asset_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)
):
    await require_permission(db, actor, "freelancer.portfolio.manage")
    row = await db.fetchrow("""
      select id::text,media_kind,media_processing_status,media_version,media_error,
        media_duration_seconds,media_width,media_height,media_video_codec,media_audio_codec,
        media_processed_at,storage_purge_pending
      from public.portfolio_assets
      where id=$1::uuid and freelancer_user_id=$2::uuid
    """, asset_id, actor.user_id)
    if not row:
        raise HTTPException(404, "Portfolio media not found")
    return dict(row)


@router.post("/admin/freelancer/portfolio/{asset_id}/retry-transcode")
async def retry_video_transcode(
    asset_id: UUID,
    actor: Actor = Depends(require_actor),
    db=Depends(db_connection),
):
    await require_permission(db, actor, "freelancer.moderation.decide")
    row = await db.fetchrow("""
      select media_kind,media_processing_status,media_version,rights_status
      from public.portfolio_assets where id=$1::uuid for update
    """, asset_id)
    if not row:
        raise HTTPException(404, "Portfolio media not found")
    if row["media_kind"] != "video" or row["rights_status"] != "active":
        raise HTTPException(409, "Only active video portfolio assets can be retried")
    if row["media_processing_status"] not in {"failed", "queued"}:
        raise HTTPException(409, "Video processing is not in a retryable state")
    job_key = f"video-transcode:{asset_id}:{row['media_version']}:manual:{uuid4()}"
    await db.execute("""
      update public.portfolio_assets set media_processing_status='queued',media_error=null,updated_at=now()
      where id=$1::uuid
    """, asset_id)
    await db.execute("""
      insert into public.portfolio_lifecycle_jobs
        (job_type,resource_type,resource_id,idempotency_key,payload)
      values('video_transcode','portfolio_asset',$1::uuid,$2,$3::jsonb)
    """, asset_id, job_key, json.dumps({"media_version": row["media_version"], "manual_retry_by": actor.user_id}))
    await db.execute("""
      insert into public.portfolio_lifecycle_events(resource_type,resource_id,event_type,details)
      values('portfolio_asset',$1::uuid,'video.manual_retry',$2::jsonb)
    """, asset_id, json.dumps({"moderator_id": actor.user_id}))
    return {"id": str(asset_id), "processing_status": "queued"}
