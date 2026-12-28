from __future__ import annotations

import asyncio
import hashlib
import json
import logging
import os
import re
import shutil
import tempfile
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

from PIL import Image, ImageDraw, ImageFont
from uuid import UUID, uuid4

import asyncpg
import httpx

from shared.config import settings
from shared.media_tools import INPUT_OPTIONS, limited, tool_env

logger = logging.getLogger("egvox.freelancer.lifecycle")
PORTFOLIO_BUCKET = "egvox-freelancer-portfolio"
EVIDENCE_BUCKET = "egvox-freelancer-rights-evidence"
MAX_VIDEO_BYTES = 100 * 1024 * 1024
MAX_SOURCE_DURATION = 120
MAX_PREVIEW_DURATION = 30
SUPPORTED_VIDEO_CODECS = {"h264", "hevc", "vp9", "vp8", "av1", "mpeg4"}
SUPPORTED_AUDIO_CODECS = {"aac", "mp3", "opus", "vorbis", "ac3", "eac3", "mp2", "pcm_s16le", "flac"}
LEASE_SECONDS = max(240, settings.lifecycle_worker_lease_seconds)
POLL_SECONDS = max(1, settings.lifecycle_worker_poll_seconds)


def retry_delay_seconds(attempt: int) -> int:
    return min(3600, 5 * (2 ** max(0, attempt - 1)))


def safe_storage_path(path: str, owner_id: str, resource_id: str) -> bool:
    if not path or path.startswith("/") or "\\" in path or "%" in path or any(ord(char) < 32 for char in path):
        return False
    parts = path.split("/")
    if len(parts) < 5 or parts[0] not in {"quarantine", "original", "derived", "evidence"}:
        return False
    if parts[1] != owner_id or parts[2] != resource_id:
        return False
    return all(re.fullmatch(r"[A-Za-z0-9._-]+", part) and part not in {".", ".."} for part in parts)


def video_signature_valid(data: bytes, mime_type: str) -> bool:
    if mime_type in {"video/mp4", "video/quicktime"}:
        return len(data) >= 12 and data[4:8] == b"ftyp"
    if mime_type == "video/webm":
        return data.startswith(bytes.fromhex("1A45DFA3"))
    return False


def ffmpeg_preview_args(source: str, preview: str, thumbnail: str, watermark: str) -> tuple[list[str], list[str]]:
    video = [
        "ffmpeg", "-nostdin", "-hide_banner", "-loglevel", "error", "-y",
        *INPUT_OPTIONS, "-i", source, "-i", watermark, "-t", str(MAX_PREVIEW_DURATION),
        "-filter_complex", "[0:v]scale='min(1280,iw)':-2[base];[base][1:v]overlay=W-w-16:H-h-16,fps=30[v]",
        "-map", "[v]", "-map", "0:a:0?", "-c:v", "libx264", "-preset", "veryfast",
        "-crf", "28", "-pix_fmt", "yuv420p", "-movflags", "+faststart",
        "-c:a", "aac", "-b:a", "96k", "-ac", "2", "-sn", "-dn", preview,
    ]
    thumb = [
        "ffmpeg", "-nostdin", "-hide_banner", "-loglevel", "error", "-y",
        "-ss", "0.1", "-i", preview, "-frames:v", "1",
        "-vf", "scale='min(640,iw)':-2", "-c:v", "libwebp", "-quality", "78", thumbnail,
    ]
    return video, thumb


async def _run(command: list[str], timeout: int = 240) -> None:
    process = await asyncio.create_subprocess_exec(
        *limited(command), env=tool_env(), stdout=asyncio.subprocess.DEVNULL, stderr=asyncio.subprocess.PIPE
    )
    try:
        _, stderr = await asyncio.wait_for(process.communicate(), timeout=timeout)
    except TimeoutError:
        if process.returncode is None:
            process.kill()
        await process.wait()
        raise RuntimeError("Media processing timed out")
    except asyncio.CancelledError:
        if process.returncode is None:
            process.kill()
        await process.wait()
        raise
    if process.returncode != 0:
        message = (stderr or b"").decode("utf-8", "replace")[-1200:]
        raise RuntimeError("Media processing failed: " + message)


async def _probe(path: str) -> dict[str, Any]:
    process = await asyncio.create_subprocess_exec(
        *limited(["ffprobe", "-v", "error", *INPUT_OPTIONS, "-show_streams", "-show_format", "-of", "json", path]), env=tool_env(),
        stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.PIPE,
    )
    try:
        stdout, stderr = await asyncio.wait_for(process.communicate(), timeout=30)
    except TimeoutError:
        if process.returncode is None:
            process.kill()
        await process.wait()
        raise RuntimeError("Video metadata probe timed out")
    except asyncio.CancelledError:
        if process.returncode is None:
            process.kill()
        await process.wait()
        raise
    if process.returncode != 0:
        raise RuntimeError("Video metadata validation failed: " + stderr.decode("utf-8", "replace")[-800:])
    data = json.loads(stdout)
    streams = data.get("streams", [])
    video = next((stream for stream in streams if stream.get("codec_type") == "video"), None)
    audio = next((stream for stream in streams if stream.get("codec_type") == "audio"), None)
    if not video:
        raise RuntimeError("Video stream is missing")
    codec = str(video.get("codec_name", "")).lower()
    if codec not in SUPPORTED_VIDEO_CODECS:
        raise RuntimeError("Unsupported source video codec")
    duration = float(video.get("duration") or data.get("format", {}).get("duration") or 0)
    width, height = int(video.get("width") or 0), int(video.get("height") or 0)
    if duration <= 0 or duration > MAX_SOURCE_DURATION:
        raise RuntimeError("Source video duration exceeds the 120-second policy")
    if not width or not height or width > 7680 or height > 4320 or width * height > 16_000_000:
        raise RuntimeError("Source video dimensions exceed the 16-megapixel policy")
    frame_rate = str(video.get("avg_frame_rate") or video.get("r_frame_rate") or "0/1")
    try:
        numerator, denominator = frame_rate.split("/", 1)
        fps = float(numerator) / max(float(denominator), 1.0)
    except (ValueError, ZeroDivisionError):
        raise RuntimeError("Source frame rate metadata is invalid") from None
    if fps <= 0 or fps > 120:
        raise RuntimeError("Source frame rate exceeds the 120-fps policy")
    audio_codec = str(audio.get("codec_name")).lower() if audio else None
    if audio_codec and audio_codec not in SUPPORTED_AUDIO_CODECS:
        raise RuntimeError("Unsupported source audio codec")
    if audio and int(audio.get("channels") or 0) > 8:
        raise RuntimeError("Source audio channel count exceeds the 8-channel policy")
    return {
        "duration": duration, "width": width, "height": height, "fps": fps,
        "video_codec": codec, "audio_codec": audio_codec,
    }


class StorageClient:
    def __init__(self) -> None:
        self.base = str(settings.supabase_url).rstrip("/") if settings.supabase_url else ""
        key = settings.supabase_service_role_key
        self.headers = ({"apikey": key, "Authorization": f"Bearer {key}"} if key else {})

    def _require_storage(self) -> None:
        if not self.base or not self.headers:
            raise RuntimeError("Private Supabase Storage is not configured; database-only expiry processing remains available")

    async def download(self, bucket: str, path: str) -> bytes:
        self._require_storage()
        async with httpx.AsyncClient(timeout=90) as client:
            response = await client.get(
                f"{self.base}/storage/v1/object/{bucket}/{path}", headers=self.headers
            )
        if response.status_code != 200:
            raise RuntimeError(f"Private object download failed ({response.status_code})")
        return response.content

    async def upload(self, bucket: str, path: str, data: bytes, mime_type: str) -> None:
        self._require_storage()
        headers = {**self.headers, "Content-Type": mime_type, "x-upsert": "true"}
        async with httpx.AsyncClient(timeout=90) as client:
            response = await client.post(
                f"{self.base}/storage/v1/object/{bucket}/{path}", headers=headers, content=data
            )
        if response.status_code not in (200, 201):
            raise RuntimeError(f"Derived object upload failed ({response.status_code})")

    async def exists(self, bucket: str, path: str) -> bool:
        self._require_storage()
        async with httpx.AsyncClient(timeout=30) as client:
            response = await client.head(
                f"{self.base}/storage/v1/object/{bucket}/{path}", headers=self.headers
            )
        if response.status_code == 404:
            return False
        if response.status_code != 200:
            raise RuntimeError(f"Private object reconciliation failed ({response.status_code})")
        return True

    async def list_objects(self, bucket: str) -> set[str]:
        self._require_storage()
        found: set[str] = set()
        visited: set[str] = set()

        async def walk(prefix: str, depth: int = 0) -> None:
            if depth > 8 or prefix in visited:
                return
            visited.add(prefix)
            offset = 0
            while True:
                async with httpx.AsyncClient(timeout=45) as client:
                    response = await client.post(
                        f"{self.base}/storage/v1/object/list/{bucket}",
                        headers=self.headers,
                        json={"prefix": prefix, "limit": 1000, "offset": offset,
                              "sortBy": {"column": "name", "order": "asc"}},
                    )
                if response.status_code != 200:
                    raise RuntimeError(f"Private object listing failed ({response.status_code})")
                items = response.json()
                for item in items:
                    name = str(item.get("name") or "")
                    if not name or "/" in name or name in {".", ".."}:
                        continue
                    path = prefix + name
                    if item.get("id") is None and item.get("metadata") is None:
                        await walk(path.rstrip("/") + "/", depth + 1)
                    else:
                        found.add(path)
                        if len(found) > 100_000:
                            raise RuntimeError("Storage reconciliation object limit exceeded")
                if len(items) < 1000:
                    break
                offset += 1000

        await walk("")
        return found

    async def delete(self, bucket: str, paths: list[str]) -> None:
        self._require_storage()
        safe = [path for path in paths if path and not path.startswith("/") and ".." not in path.split("/")]
        existing = []
        for path in safe:
            if await self.exists(bucket, path):
                existing.append(path)
        if not existing:
            return
        async with httpx.AsyncClient(timeout=45) as client:
            response = await client.delete(
                f"{self.base}/storage/v1/object/{bucket}", headers=self.headers,
                json={"prefixes": existing},
            )
        if response.status_code not in (200, 204):
            raise RuntimeError(f"Private object purge failed ({response.status_code})")

async def enqueue_due_jobs(conn: asyncpg.Connection) -> None:
    # Reap crashed jobs that exhausted their lease attempts; ordinary expired leases are reclaimed by claim_job.
    await conn.execute("""
      with exhausted as (
        update public.portfolio_lifecycle_jobs
        set status='dead_letter',lease_owner=null,lease_expires_at=null,
          last_error=coalesce(last_error,'Worker lease expired after maximum attempts'),updated_at=now()
        where status='running' and lease_expires_at<now() and attempt_count>=max_attempts
        returning id,resource_type,resource_id,attempt_count,max_attempts
      )
      insert into public.portfolio_lifecycle_events(job_id,resource_type,resource_id,event_type,details)
      select id,resource_type,resource_id,'job.dead_letter',
        jsonb_build_object('reason','lease_expired_max_attempts','attempt',attempt_count,'max_attempts',max_attempts)
      from exhausted
    """)
    await conn.execute("""
      insert into public.portfolio_lifecycle_jobs
        (job_type,resource_type,resource_id,idempotency_key,available_at)
      select 'consent_expiry','portfolio_asset',a.id,
        'consent-expiry:'||a.id::text||':'||extract(epoch from a.consent_expires_at)::bigint,
        greatest(a.consent_expires_at,now())
      from public.portfolio_assets a
      where a.rights_status='active' and a.consent_expires_at is not null
        and a.consent_expires_at<=now()+interval '7 days'
      on conflict(idempotency_key) do nothing
    """)
    await conn.execute("""
      insert into public.portfolio_lifecycle_jobs
        (job_type,resource_type,resource_id,idempotency_key,available_at)
      select 'portfolio_expiry','portfolio_asset',a.id,
        'preview-expiry:'||a.id::text||':'||extract(epoch from a.preview_expires_at)::bigint,
        greatest(a.preview_expires_at,now())
      from public.portfolio_assets a
      where a.rights_status='active' and a.preview_expires_at is not null
        and a.preview_expires_at<=now()+interval '7 days'
      on conflict(idempotency_key) do nothing
    """)
    await conn.execute("""
      insert into public.portfolio_lifecycle_jobs
        (job_type,resource_type,resource_id,idempotency_key,available_at)
      select 'portfolio_expiry','portfolio_asset',a.id,
        'scheduled-takedown:'||a.id::text||':'||extract(epoch from a.scheduled_takedown_at)::bigint,
        greatest(a.scheduled_takedown_at,now())
      from public.portfolio_assets a
      where a.rights_status='active' and a.scheduled_takedown_at is not null
        and a.scheduled_takedown_at<=now()+interval '7 days'
      on conflict(idempotency_key) do nothing
    """)
    await conn.execute("""
      insert into public.portfolio_lifecycle_jobs
        (job_type,resource_type,resource_id,idempotency_key,available_at)
      select 'evidence_expiry','rights_evidence_document',d.id,
        'evidence-expiry:'||d.id::text||':'||extract(epoch from d.expires_at)::bigint,
        greatest(d.expires_at,now())
      from public.rights_evidence_documents d
      where d.document_status='approved' and d.expires_at is not null
        and d.expires_at<=now()+interval '7 days'
      on conflict(idempotency_key) do nothing
    """)
    await conn.execute("""
      insert into public.portfolio_lifecycle_jobs
        (job_type,resource_type,resource_id,idempotency_key,available_at)
      select 'storage_purge','portfolio_asset',a.id,
        'purge-asset:'||a.id::text||':'||a.media_version,
        greatest(a.retention_until,now())
      from public.portfolio_assets a
      where a.storage_purge_pending and a.legal_hold=false
        and a.rights_status in ('revoked','expired','takedown')
        and not exists(select 1 from public.rights_evidence_documents d
          where d.id=a.rights_evidence_document_id and d.legal_hold)
      on conflict(idempotency_key) do nothing
    """)
    await conn.execute("""
      insert into public.portfolio_lifecycle_jobs
        (job_type,resource_type,resource_id,idempotency_key,available_at)
      select 'storage_purge','rights_evidence_document',d.id,
        'purge-evidence:'||d.id::text||':'||d.document_version,
        greatest(d.retention_until,now())
      from public.rights_evidence_documents d
      where d.document_status in ('revoked','expired') and d.legal_hold=false
        and d.purged_at is null and not public.rights_evidence_protected(d.id)
      on conflict(idempotency_key) do nothing
    """)


    await conn.execute("""
      insert into public.portfolio_lifecycle_jobs
        (job_type,resource_type,idempotency_key,available_at)
      values('storage_reconcile','system',
        'storage-reconcile:'||to_char(now() at time zone 'utc','YYYYMMDDHH24'),
        date_trunc('hour',now())+interval '1 hour')
      on conflict(idempotency_key) do nothing
    """)


async def claim_job(conn: asyncpg.Connection, worker_id: UUID) -> asyncpg.Record | None:
    return await conn.fetchrow("""
      with candidate as (
        select id from public.portfolio_lifecycle_jobs
        where attempt_count<max_attempts and ((status in ('queued','retry') and available_at<=now())
          or (status='running' and lease_expires_at<now()))
        order by available_at,created_at
        for update skip locked limit 1
      )
      update public.portfolio_lifecycle_jobs j
      set status='running',attempt_count=j.attempt_count+1,lease_owner=$1,
          lease_expires_at=now()+($2::int*interval '1 second'),updated_at=now()
      from candidate c where j.id=c.id
      returning j.*
    """, worker_id, LEASE_SECONDS)


async def record_event(conn: asyncpg.Connection, job: asyncpg.Record, event: str, details: dict[str, Any]) -> None:
    await conn.execute("""
      insert into public.portfolio_lifecycle_events(job_id,resource_type,resource_id,event_type,details)
      values($1,$2,$3,$4,$5::jsonb)
    """, job["id"], job["resource_type"], job["resource_id"], event, json.dumps(details))


def _write_watermark(path: str) -> None:
    canvas = Image.new("RGBA", (520, 64), (12, 30, 34, 175))
    draw = ImageDraw.Draw(canvas)
    draw.text((18, 18), "EgvoX Portfolio Preview", font=ImageFont.load_default(), fill=(255, 255, 255, 245))
    canvas.save(path, format="PNG")


async def transcode_video(conn: asyncpg.Connection, job: asyncpg.Record, storage: StorageClient) -> None:
    if not shutil.which("ffmpeg") or not shutil.which("ffprobe"):
        raise RuntimeError("FFmpeg and ffprobe are required for video_transcode jobs; database-only expiry and purge jobs remain available")
    asset = await conn.fetchrow("""
      select a.id::text,a.freelancer_user_id::text,a.storage_path,a.original_filename,a.mime_type,a.checksum_sha256,
        a.media_version,a.rights_status,a.retention_until,a.consent_expires_at,a.preview_expires_at,
        a.scheduled_takedown_at,a.rights_evidence_document_id,d.document_status evidence_status,
        d.expires_at evidence_expires_at
      from public.portfolio_assets a
      left join public.rights_evidence_documents d on d.id=a.rights_evidence_document_id
      where a.id=$1::uuid for update
    """, job["resource_id"])
    if not asset:
        raise RuntimeError("Portfolio asset no longer exists")
    await conn.execute("update public.portfolio_assets set media_processing_status='processing',media_error=null,updated_at=now() where id=$1::uuid", job["resource_id"])
    now = datetime.now(timezone.utc)
    rights_invalid = (
        asset["rights_status"] != "active"
        or (asset["consent_expires_at"] and asset["consent_expires_at"] <= now)
        or (asset["preview_expires_at"] and asset["preview_expires_at"] <= now)
        or (asset["scheduled_takedown_at"] and asset["scheduled_takedown_at"] <= now)
        or asset["evidence_status"] != "approved"
        or (asset["evidence_expires_at"] and asset["evidence_expires_at"] <= now)
    )
    if rights_invalid:
        target_rights = (
            "takedown" if asset["scheduled_takedown_at"] and asset["scheduled_takedown_at"] <= now
            else "revoked" if asset["rights_status"] == "revoked" or asset["evidence_status"] == "revoked"
            else asset["rights_status"] if asset["rights_status"] == "takedown"
            else "expired"
        )
        await conn.execute("""
          update public.portfolio_assets set rights_status=$2,moderation_status='archived',
            media_processing_status='expired',storage_purge_pending=true,
            retention_until=greatest(retention_until,now()+interval '30 days'),updated_at=now()
          where id=$1::uuid
        """, job["resource_id"], target_rights)
        return
    if not safe_storage_path(asset["storage_path"], asset["freelancer_user_id"], asset["id"]):
        raise RuntimeError("Stored quarantine path failed server-side ownership validation")
    source_bytes = await storage.download(PORTFOLIO_BUCKET, asset["storage_path"])
    if len(source_bytes) > MAX_VIDEO_BYTES or not video_signature_valid(source_bytes, asset["mime_type"]):
        raise RuntimeError("Quarantined video failed file signature or size validation")
    source_sha256 = hashlib.sha256(source_bytes).hexdigest()
    if source_sha256 != asset["checksum_sha256"]:
        raise RuntimeError("Quarantined video checksum does not match the upload manifest")
    with tempfile.TemporaryDirectory(prefix="egvox-video-") as tmp:
        source = str(Path(tmp) / "source.bin")
        preview = str(Path(tmp) / "preview.mp4")
        thumbnail = str(Path(tmp) / "thumbnail.webp")
        watermark = str(Path(tmp) / "watermark.png")
        Path(source).write_bytes(source_bytes)
        _write_watermark(watermark)
        metadata = await _probe(source)
        video_args, thumb_args = ffmpeg_preview_args(source, preview, thumbnail, watermark)
        await _run(video_args)
        await _run(thumb_args)
        preview_bytes = Path(preview).read_bytes()
        thumbnail_bytes = Path(thumbnail).read_bytes()
        if not preview_bytes or not thumbnail_bytes:
            raise RuntimeError("Transcoding did not produce a preview and thumbnail")
        base = f"derived/{asset['freelancer_user_id']}/{asset['id']}/v{asset['media_version']}"
        preview_path, thumbnail_path = f"{base}/preview.mp4", f"{base}/thumbnail.webp"
        await storage.upload(PORTFOLIO_BUCKET, preview_path, preview_bytes, "video/mp4")
        await storage.upload(PORTFOLIO_BUCKET, thumbnail_path, thumbnail_bytes, "image/webp")
    await conn.execute("""
      update public.portfolio_assets set preview_storage_path=$2,thumbnail_storage_path=$3,
        preview_mime_type='video/mp4',media_processing_status='ready',media_duration_seconds=$4,
        media_width=$5,media_height=$6,media_video_codec=$7,media_audio_codec=$8,
        media_error=null,media_processed_at=now(),updated_at=now()
      where id=$1::uuid
    """, job["resource_id"], preview_path, thumbnail_path, metadata["duration"],
        metadata["width"], metadata["height"], metadata["video_codec"], metadata["audio_codec"])
    await record_event(conn, job, "video.transcoded", {
        "media_version": asset["media_version"], "preview_bytes": len(preview_bytes),
        "thumbnail_bytes": len(thumbnail_bytes), "duration_seconds": metadata["duration"],
        "video_codec": metadata["video_codec"], "audio_codec": metadata["audio_codec"],
        "source_sha256": source_sha256,
    })


async def expire_resource(conn: asyncpg.Connection, job: asyncpg.Record) -> None:
    rid = job["resource_id"]
    if job["resource_type"] == "portfolio_asset":
        row = await conn.fetchrow("""
          select id,rights_status,consent_expires_at,preview_expires_at,scheduled_takedown_at,retention_until
          from public.portfolio_assets where id=$1::uuid for update
        """, rid)
        if not row:
            return
        now = datetime.now(timezone.utc)
        scheduled_takedown = row["rights_status"] == "active" and row["scheduled_takedown_at"] and row["scheduled_takedown_at"] <= now
        expired = row["rights_status"] == "active" and (
            (row["consent_expires_at"] and row["consent_expires_at"] <= now)
            or (row["preview_expires_at"] and row["preview_expires_at"] <= now)
        )
        if scheduled_takedown or expired:
            target_rights = "takedown" if scheduled_takedown else "expired"
            await conn.execute("""
              update public.portfolio_assets set rights_status=$2,moderation_status='archived',
                media_processing_status='expired',storage_purge_pending=true,
                retention_until=greatest(retention_until,now()+interval '30 days'),updated_at=now()
              where id=$1::uuid
            """, rid, target_rights)
            await record_event(conn, job, "portfolio.scheduled_takedown" if scheduled_takedown else "portfolio.expired",
                {"public_access": "blocked", "rights_status": target_rights})
    else:
        row = await conn.fetchrow("""
          select id,document_status,expires_at,retention_until
          from public.rights_evidence_documents where id=$1::uuid for update
        """, rid)
        if not row:
            return
        if row["document_status"] == "approved" and row["expires_at"] and row["expires_at"] <= datetime.now(timezone.utc):
            await conn.execute("""
              update public.rights_evidence_documents set document_status='expired',retention_until=greatest(retention_until,now()+interval '365 days'),updated_at=now()
              where id=$1::uuid
            """, rid)
            await conn.execute("""
              update public.portfolio_assets set rights_status='expired',moderation_status='archived',
                media_processing_status='expired',storage_purge_pending=true,
                retention_until=greatest(retention_until,now()+interval '30 days'),updated_at=now()
              where rights_evidence_document_id=$1::uuid and rights_status='active'
            """, rid)
            await record_event(conn, job, "rights_evidence.expired", {"public_access": "blocked"})


async def purge_resource(conn: asyncpg.Connection, job: asyncpg.Record, storage: StorageClient) -> None:
    rid = job["resource_id"]
    if job["resource_type"] == "portfolio_asset":
        row = await conn.fetchrow("""
          select a.id::text,a.freelancer_user_id::text,a.storage_path,a.preview_storage_path,a.thumbnail_storage_path,
            a.rights_status,a.retention_until,a.legal_hold,a.storage_purge_pending,a.media_version,
            d.legal_hold evidence_legal_hold
          from public.portfolio_assets a left join public.rights_evidence_documents d on d.id=a.rights_evidence_document_id
          where a.id=$1::uuid for update
        """, rid)
        if not row or not row["storage_purge_pending"]:
            return
        if row["legal_hold"] or row["evidence_legal_hold"] or row["retention_until"] > datetime.now(timezone.utc):
            raise RuntimeError("Portfolio or associated evidence retention/legal hold blocks object purge")
        if row["rights_status"] not in {"revoked","expired","takedown"}:
            raise RuntimeError("Portfolio rights state does not permit object purge")
        paths = [row["storage_path"], row["preview_storage_path"], row["thumbnail_storage_path"]]
        if any(path and not safe_storage_path(path, row["freelancer_user_id"], row["id"]) for path in paths):
            raise RuntimeError("Stored object path failed ownership validation")
        await storage.delete(PORTFOLIO_BUCKET, paths)
        await conn.execute("""
          update public.portfolio_assets set storage_purge_pending=false,media_processing_status='expired',
            updated_at=now() where id=$1::uuid
        """, rid)
        await record_event(conn, job, "portfolio.objects_purged", {"object_count": len([p for p in paths if p])})
    else:
        row = await conn.fetchrow("""
          select id::text,freelancer_user_id::text,storage_path,document_status,retention_until,legal_hold,purged_at
          from public.rights_evidence_documents where id=$1::uuid for update
        """, rid)
        if not row or row["purged_at"]:
            return
        if row["legal_hold"] or row["retention_until"] > datetime.now(timezone.utc):
            raise RuntimeError("Evidence retention or legal hold blocks document purge")
        if row["document_status"] not in {"revoked","expired"}:
            raise RuntimeError("Evidence document state does not permit purge")
        if await conn.fetchval("select public.rights_evidence_protected($1::uuid)", rid):
            raise RuntimeError("Evidence is under legal hold or supports an active rights declaration")
        active = await conn.fetchval("""
          select exists(select 1 from public.portfolio_assets
            where rights_evidence_document_id=$1::uuid and rights_status='active'
              and moderation_status in ('approved','under_review'))
        """, rid)
        if active:
            raise RuntimeError("Evidence document is still a dependency of an active portfolio asset")
        if not safe_storage_path(row["storage_path"], row["freelancer_user_id"], row["id"]):
            raise RuntimeError("Evidence object path failed ownership validation")
        await storage.delete(EVIDENCE_BUCKET, [row["storage_path"]])
        await conn.execute("""
          update public.rights_evidence_documents set purged_at=now(),updated_at=now()
          where id=$1::uuid
        """, rid)
        await record_event(conn, job, "rights_evidence.document_purged", {"document_id": str(rid)})


async def reconcile_storage(conn: asyncpg.Connection, job: asyncpg.Record, storage: StorageClient) -> None:
    rows = await conn.fetch("""
      select id::text,freelancer_user_id::text,storage_path,preview_storage_path,thumbnail_storage_path,
        media_kind,media_processing_status,media_version,updated_at
      from public.portfolio_assets
      where rights_status='active' and media_processing_status='ready'
      order by updated_at limit 100
    """)
    for row in rows:
        paths = [row["storage_path"], row["preview_storage_path"]]
        if row["media_kind"] == "video":
            paths.append(row["thumbnail_storage_path"])
        missing = []
        for path in paths:
            if path and not safe_storage_path(path, row["freelancer_user_id"], row["id"]):
                raise RuntimeError("Reconciliation encountered an invalid server-side object path")
            if path and not await storage.exists(PORTFOLIO_BUCKET, path):
                missing.append(path)
        if missing:
            await conn.execute("""
              update public.portfolio_assets set media_processing_status='failed',
                media_error='Approved derivative object missing during storage reconciliation',updated_at=now()
              where id=$1::uuid
            """, row["id"])
            await record_event(conn, job, "storage.preview_missing", {
                "asset_id": row["id"], "missing_derivative_count": len(missing),
            })
    stale = await conn.fetch("""
      select id::text,media_version from public.portfolio_assets
      where media_kind='video' and rights_status='active'
        and media_processing_status in ('queued','processing')
        and updated_at<now()-interval '15 minutes'
      order by updated_at limit 100
    """)
    for row in stale:
        active_job = await conn.fetchval("""
          select exists(select 1 from public.portfolio_lifecycle_jobs
            where job_type='video_transcode' and resource_id=$1::uuid
              and status in ('queued','running','retry'))
        """, row["id"])
        if not active_job:
            await conn.execute("""
              update public.portfolio_assets set media_processing_status='queued',media_error=null,updated_at=now()
              where id=$1::uuid
            """, row["id"])
            await conn.execute("""
              insert into public.portfolio_lifecycle_jobs
                (job_type,resource_type,resource_id,idempotency_key,payload)
              values('video_transcode','portfolio_asset',$1::uuid,$2,$3::jsonb)
              on conflict(idempotency_key) do nothing
            """, row["id"], f"video-transcode:{row['id']}:{row['media_version']}:reconcile",
                json.dumps({"media_version": row["media_version"], "reconciled": True}))
            await record_event(conn, job, "storage.video_job_requeued", {"asset_id": row["id"]})
    documents = await conn.fetch("""
      select id::text,freelancer_user_id::text,storage_path,document_status
      from public.rights_evidence_documents
      where document_status in ('pending','under_review','approved') and purged_at is null
      order by updated_at limit 100
    """)
    missing_documents = 0
    for document in documents:
        if not safe_storage_path(document["storage_path"], document["freelancer_user_id"], document["id"]):
            raise RuntimeError("Evidence reconciliation encountered an invalid server-side object path")
        if not await storage.exists(EVIDENCE_BUCKET, document["storage_path"]):
            missing_documents += 1
            await conn.execute("""
              update public.rights_evidence_documents set document_status='rejected',
                reviewer_reason='Private evidence object missing during storage reconciliation',updated_at=now()
              where id=$1::uuid
            """, document["id"])
            await conn.execute("""
              update public.portfolio_assets set rights_status='expired',moderation_status='archived',
                media_processing_status='expired',storage_purge_pending=true,
                retention_until=greatest(retention_until,now()+interval '30 days'),updated_at=now()
              where rights_evidence_document_id=$1::uuid and rights_status='active'
            """, document["id"])
            await record_event(conn, job, "storage.evidence_missing", {"document_id": document["id"]})
    known_assets = await conn.fetch("""
      select storage_path,preview_storage_path,thumbnail_storage_path
      from public.portfolio_assets
      where rights_status='active' or storage_purge_pending=true
    """)
    known_portfolio = {
        path for row in known_assets
        for path in (row["storage_path"], row["preview_storage_path"], row["thumbnail_storage_path"])
        if path
    }
    known_documents = await conn.fetch("""
      select storage_path from public.rights_evidence_documents where purged_at is null
    """)
    known_evidence = {row["storage_path"] for row in known_documents if row["storage_path"]}
    actual_portfolio = await storage.list_objects(PORTFOLIO_BUCKET)
    actual_evidence = await storage.list_objects(EVIDENCE_BUCKET)
    orphan_portfolio = sorted(actual_portfolio - known_portfolio)
    orphan_evidence = sorted(actual_evidence - known_evidence)
    await enqueue_due_jobs(conn)
    await record_event(conn, job, "storage.reconciliation_completed", {
        "checked_ready_assets": len(rows), "stale_processing_assets": len(stale),
        "checked_evidence_documents": len(documents), "missing_evidence_documents": missing_documents,
        "orphan_portfolio_object_count": len(orphan_portfolio), "orphan_portfolio_paths": orphan_portfolio[:100],
        "orphan_evidence_object_count": len(orphan_evidence), "orphan_evidence_paths": orphan_evidence[:100],
    })


async def process_job(conn: asyncpg.Connection, job: asyncpg.Record, storage: StorageClient) -> None:
    if job["job_type"] == "video_transcode":
        await transcode_video(conn, job, storage)
    elif job["job_type"] in {"consent_expiry", "portfolio_expiry", "evidence_expiry"}:
        await expire_resource(conn, job)
    elif job["job_type"] == "storage_purge":
        await purge_resource(conn, job, storage)
    elif job["job_type"] == "storage_reconcile":
        await reconcile_storage(conn, job, storage)
    else:
        raise RuntimeError("Unsupported lifecycle job type")


async def finish_job(conn: asyncpg.Connection, job: asyncpg.Record) -> None:
    await conn.execute("""
      update public.portfolio_lifecycle_jobs set status='succeeded',lease_owner=null,lease_expires_at=null,
        last_error=null,completed_at=now(),updated_at=now() where id=$1::uuid
    """, job["id"])
    await record_event(conn, job, "job.succeeded", {"attempt": job["attempt_count"]})


async def fail_job(conn: asyncpg.Connection, job: asyncpg.Record, error: Exception) -> None:
    message = str(error).replace("\x00", "")[:2000]
    if job["job_type"] == "video_transcode" and job["resource_id"]:
        await conn.execute("""
          update public.portfolio_assets set media_processing_status='failed',media_error=$2,updated_at=now()
          where id=$1::uuid and media_processing_status<>'ready'
        """, job["resource_id"], message)
    terminal = job["attempt_count"] >= job["max_attempts"]
    delay = retry_delay_seconds(job["attempt_count"])
    await conn.execute("""
      update public.portfolio_lifecycle_jobs set status=$2,lease_owner=null,lease_expires_at=null,
        available_at=case when $2='retry' then now()+($3::int*interval '1 second') else available_at end,
        last_error=$4,updated_at=now() where id=$1::uuid
    """, job["id"], "dead_letter" if terminal else "retry", delay, message)
    await record_event(conn, job, "job.dead_letter" if terminal else "job.retry_scheduled", {
        "attempt": job["attempt_count"], "max_attempts": job["max_attempts"],
        "retry_delay_seconds": None if terminal else delay, "error": message,
    })


class LeaseLost(RuntimeError):
    pass


async def renew_job_lease(pool, job_id: UUID, worker_id: UUID) -> None:
    interval = max(10, LEASE_SECONDS // 3)
    while True:
        await asyncio.sleep(interval)
        try:
            async with pool.acquire() as conn:
                status = await conn.execute("""
                  update public.portfolio_lifecycle_jobs
                  set lease_expires_at=now()+($3::int*interval '1 second'),updated_at=now()
                  where id=$1::uuid and lease_owner=$2::uuid
                    and status='running' and lease_expires_at>now()
                """, job_id, worker_id, LEASE_SECONDS)
        except asyncio.CancelledError:
            raise
        except Exception as exc:
            raise LeaseLost("Lifecycle job lease could not be renewed") from exc
        if status != "UPDATE 1":
            raise LeaseLost("Lifecycle job lease ownership was lost")


async def _execute_claimed_job(pool, job: asyncpg.Record, storage: StorageClient) -> None:
    async with pool.acquire() as conn:
        async with conn.transaction():
            await process_job(conn, job, storage)
            await finish_job(conn, job)


async def run_claimed_job(pool, job: asyncpg.Record, worker_id: UUID, storage: StorageClient) -> None:
    work = asyncio.create_task(_execute_claimed_job(pool, job, storage))
    heartbeat = asyncio.create_task(renew_job_lease(pool, job["id"], worker_id))
    try:
        done, _ = await asyncio.wait({work, heartbeat}, return_when=asyncio.FIRST_COMPLETED)
        if work in done:
            await work
            return
        await heartbeat
        raise LeaseLost("Lifecycle job lease heartbeat stopped unexpectedly")
    finally:
        for task in (work, heartbeat):
            if not task.done():
                task.cancel()
        await asyncio.gather(work, heartbeat, return_exceptions=True)


async def run_worker() -> None:
    if not settings.database_url:
        raise RuntimeError("DATABASE_URL is required for lifecycle worker")
    worker_id = uuid4()
    pool = await asyncpg.create_pool(
        settings.database_url, min_size=1, max_size=3, command_timeout=60,
        server_settings={"application_name": "egvox-freelancer-lifecycle-worker"},
        init=lambda conn: conn.execute("SET ROLE egvox_worker"),
    )
    storage = StorageClient()
    logger.info("freelancer_lifecycle_worker_started", extra={"worker_id": str(worker_id)})
    try:
        while True:
            try:
                async with pool.acquire() as conn:
                    async with conn.transaction():
                        await enqueue_due_jobs(conn)
                        job = await claim_job(conn, worker_id)
                if not job:
                    await asyncio.sleep(POLL_SECONDS)
                    continue
                try:
                    await run_claimed_job(pool, job, worker_id, storage)
                except LeaseLost as exc:
                    logger.warning("freelancer_lifecycle_lease_lost", extra={
                        "job_id": str(job["id"]), "job_type": job["job_type"],
                        "reason": str(exc),
                    })
                except Exception as exc:
                    logger.exception("freelancer_lifecycle_job_failed", extra={
                        "job_id": str(job["id"]), "job_type": job["job_type"],
                        "resource_id": str(job["resource_id"]) if job["resource_id"] else None,
                    })
                    async with pool.acquire() as conn:
                        async with conn.transaction():
                            await fail_job(conn, job, exc)
            except asyncio.CancelledError:
                raise
            except Exception:
                logger.exception("freelancer_lifecycle_worker_iteration_failed")
                await asyncio.sleep(POLL_SECONDS)
    finally:
        await pool.close()


if __name__ == "__main__":
    logging.basicConfig(level=os.getenv("LOG_LEVEL", "INFO"))
    asyncio.run(run_worker())
