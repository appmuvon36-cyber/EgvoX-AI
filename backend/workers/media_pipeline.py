"""Phase 09 media pipeline worker: technical validation of quarantined uploads, retention and purge.

Runs as the NOLOGIN, RLS-subject role egvox_worker. Jobs are durable, leased and idempotent. Validation streams the
stored object once to a temporary file while computing SHA-256, then checks size, container signature, ffprobe
metadata and a clamd malware scan. Media only leaves quarantine when every check passes; a missing scanner keeps it
quarantined (fail closed) and the job is retried with backoff.
"""
from __future__ import annotations

import asyncio
import hashlib
import json
import logging
import os
import tempfile
from datetime import datetime, timezone
from typing import Any
from uuid import UUID, uuid4

import asyncpg

from domains.media.storage import MediaStorage, ScanUnavailable, StorageError, StorageUnavailable, clamd_scan
from shared.config import settings

logger = logging.getLogger("egvox.media_worker")
LEASE_SECONDS = 1800
SUPPORTED_VIDEO_CODECS = {"h264", "hevc", "vp8", "vp9", "av1", "mpeg4", "prores"}


class RetryLater(RuntimeError):
    """Transient condition (storage/scanner unavailable): keep media quarantined and retry."""


class Reject(RuntimeError):
    """Deterministic validation failure: reject the version with a reason code."""

    def __init__(self, check: str, reason: str, details: dict[str, Any] | None = None):
        super().__init__(reason)
        self.check, self.reason, self.details = check, reason, details or {}


def retry_delay_seconds(attempt: int) -> int:
    return min(6 * 3600, 60 * (2 ** max(0, attempt - 1)))


def container_signature_ok(head: bytes, mime: str) -> bool:
    if mime in ("video/mp4", "video/quicktime"):
        return len(head) >= 12 and head[4:8] in (b"ftyp", b"moov", b"mdat", b"wide", b"free")
    if mime in ("video/webm", "video/x-matroska"):
        return head.startswith(bytes.fromhex("1A45DFA3"))
    return False


def parse_probe(data: dict[str, Any]) -> dict[str, Any]:
    streams = data.get("streams", [])
    video = next((s for s in streams if s.get("codec_type") == "video"), None)
    audio = next((s for s in streams if s.get("codec_type") == "audio"), None)
    if not video:
        raise Reject("probe", "video_stream_missing")
    codec = str(video.get("codec_name", "")).lower()
    if codec not in SUPPORTED_VIDEO_CODECS:
        raise Reject("codec", "unsupported_video_codec", {"codec": codec})
    duration = float(video.get("duration") or data.get("format", {}).get("duration") or 0)
    if duration <= 0:
        raise Reject("duration", "duration_unreadable")
    if duration > settings.media_max_duration_seconds:
        raise Reject("duration", "duration_exceeds_policy", {"duration_seconds": round(duration, 3)})
    rate = str(video.get("avg_frame_rate") or video.get("r_frame_rate") or "0/1")
    try:
        num, den = rate.split("/", 1)
        fps = float(num) / max(float(den), 1.0)
    except (ValueError, ZeroDivisionError):
        fps = 0.0
    return {"duration_ms": int(duration * 1000), "video_codec": codec, "audio_codec": str(audio.get("codec_name")).lower() if audio else None,
            "width": int(video.get("width") or 0) or None, "height": int(video.get("height") or 0) or None,
            "frame_rate": round(fps, 3) if fps > 0 else None, "container": str(data.get("format", {}).get("format_name", ""))[:60] or None}


async def ffprobe(path: str) -> dict[str, Any]:
    try:
        process = await asyncio.create_subprocess_exec("ffprobe", "-v", "error", "-show_streams", "-show_format", "-of", "json", path,
                                                       stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.PIPE)
    except FileNotFoundError as exc:
        raise RetryLater("ffprobe is not installed") from exc
    try:
        out, err = await asyncio.wait_for(process.communicate(), timeout=120)
    except TimeoutError:
        process.kill()
        await process.wait()
        raise Reject("probe", "probe_timeout")
    if process.returncode != 0:
        raise Reject("probe", "media_unreadable", {"error": err.decode("utf-8", "replace")[-300:]})
    return parse_probe(json.loads(out or b"{}"))


async def _result(conn, version_id, check: str, outcome: str, details: dict[str, Any] | None = None) -> None:
    await conn.execute("insert into public.media_validation_results(version_id,check_name,outcome,details) values($1::uuid,$2,$3,$4::jsonb)",
                       version_id, check, outcome, json.dumps(details or {}))


async def validate_version(pool, job, storage: MediaStorage) -> None:
    async with pool.acquire() as conn:
        v = await conn.fetchrow("""select id,object_key,size_bytes,declared_sha256,status,original_filename,
          (select declared_mime from public.media_upload_sessions s where s.id=upload_session_id) mime
          from public.media_file_versions where id=$1::uuid""", job["version_id"])
    if not v or v["status"] != "quarantined":
        return  # already processed or moved on: idempotent no-op
    async with pool.acquire() as conn:
        await conn.execute("update public.media_file_versions set status='technical_validation',status_reason=null where id=$1::uuid", v["id"])
    digest, size, head = hashlib.sha256(), 0, b""
    with tempfile.TemporaryDirectory(prefix="egvox-media-") as tmp:
        path = os.path.join(tmp, "source")
        try:
            with open(path, "wb") as out:
                async for chunk in storage.stream(v["object_key"]):
                    if len(head) < 64:
                        head += chunk[: 64 - len(head)]
                    digest.update(chunk)
                    size += len(chunk)
                    if size > v["size_bytes"]:
                        break
                    out.write(chunk)
        except StorageError as exc:
            raise RetryLater(str(exc)) from exc
        async with pool.acquire() as conn:
            async with conn.transaction():
                try:
                    await _result(conn, v["id"], "object_present", "pass")
                    if size != v["size_bytes"]:
                        raise Reject("size", "size_mismatch", {"declared": v["size_bytes"], "stored": size})
                    await _result(conn, v["id"], "size", "pass", {"bytes": size})
                    sha = digest.hexdigest()
                    if sha != v["declared_sha256"]:
                        raise Reject("checksum", "checksum_mismatch")
                    await _result(conn, v["id"], "checksum", "pass", {"algorithm": "sha256"})
                    if not container_signature_ok(head, v["mime"]):
                        raise Reject("signature", "container_signature_mismatch", {"declared_mime": v["mime"]})
                    await _result(conn, v["id"], "signature", "pass")
                    meta = await ffprobe(path)
                    await _result(conn, v["id"], "probe", "pass", {k: meta[k] for k in ("duration_ms", "video_codec", "width", "height")})
                except Reject as rej:
                    await _result(conn, v["id"], rej.check, "fail", {"reason": rej.reason, **rej.details})
                    await conn.execute("""update public.media_file_versions set status='rejected',status_reason=$2,
                      retention_until=now()+(public.retention_days_for('rejected_media',$3::int)*interval '1 day') where id=$1::uuid""", v["id"], rej.reason,
                      settings.media_rejected_retention_days)
                    await conn.execute("insert into public.media_access_events(version_id,action,details) values($1::uuid,'validated',$2::jsonb)",
                                       v["id"], json.dumps({"result": "rejected", "reason": rej.reason}))
                    return
        # Malware scan (outside the transaction: may take minutes).
        try:
            def file_chunks():
                async def gen():
                    with open(path, "rb") as f:
                        while chunk := f.read(1024 * 1024):
                            yield chunk
                return gen()
            scan = await clamd_scan(file_chunks())
        except ScanUnavailable as exc:
            async with pool.acquire() as conn:
                async with conn.transaction():
                    await _result(conn, v["id"], "malware_scan", "unavailable", {"reason": str(exc)[:200]})
                    await conn.execute("""update public.media_file_versions set status='quarantined',scan_result='unavailable',
                      status_reason='malware_scan_unavailable' where id=$1::uuid""", v["id"])
            raise RetryLater("malware scan unavailable") from exc
    async with pool.acquire() as conn:
        async with conn.transaction():
            if not scan.clean:
                await _result(conn, v["id"], "malware_scan", "fail", {"signature": scan.signature})
                await conn.execute("""update public.media_file_versions set status='rejected',scan_result='infected',status_reason='malware_detected',
                  retention_until=now()+interval '1 day' where id=$1::uuid""", v["id"])
                await conn.execute("insert into public.media_access_events(version_id,action,details) values($1::uuid,'validated',$2::jsonb)",
                                   v["id"], json.dumps({"result": "rejected", "reason": "malware_detected"}))
                return
            await _result(conn, v["id"], "malware_scan", "pass")
            await conn.execute("""update public.media_file_versions set sha256=$2,mime_type=$3,container=$4,video_codec=$5,audio_codec=$6,
              duration_ms=$7,width=$8,height=$9,frame_rate=$10,scan_result='clean',status='human_review',status_reason='awaiting QA review',
              validated_at=now() where id=$1::uuid""", v["id"], sha, v["mime"], meta["container"], meta["video_codec"], meta["audio_codec"],
              meta["duration_ms"], meta["width"], meta["height"], meta["frame_rate"])
            await conn.execute("insert into public.media_access_events(version_id,action,details) values($1::uuid,'validated',$2::jsonb)",
                               v["id"], json.dumps({"result": "human_review"}))


async def purge(pool, job, storage: MediaStorage) -> None:
    async with pool.acquire() as conn:
        if job["upload_session_id"]:
            s = await conn.fetchrow("select object_key,status from public.media_upload_sessions where id=$1::uuid", job["upload_session_id"])
            if s and s["status"] in ("canceled", "expired", "failed"):
                await storage.delete([s["object_key"]])
            return
        v = await conn.fetchrow("select id,object_key,status,retention_until from public.media_file_versions where id=$1::uuid", job["version_id"])
    if not v or v["status"] == "deleted":
        return
    if v["status"] not in ("rejected", "rework_required", "expired") or not v["retention_until"] or v["retention_until"] > _now():
        return
    async with pool.acquire() as conn:
        if await conn.fetchval("select public.media_version_on_hold($1::uuid)", v["id"]):
            return  # Phase 17: a legal hold suspends deletion; the job completes and is re-enqueued after release
    await storage.delete([v["object_key"]])
    async with pool.acquire() as conn:
        async with conn.transaction():
            if v["status"] != "expired":
                await conn.execute("update public.media_file_versions set status='expired' where id=$1::uuid", v["id"])
            await conn.execute("update public.media_file_versions set status='deleted',deleted_at=now() where id=$1::uuid", v["id"])
            await conn.execute("insert into public.media_access_events(version_id,action) values($1::uuid,'purged')", v["id"])


def _now() -> datetime:
    return datetime.now(timezone.utc)


async def enqueue_due(conn) -> None:
    await conn.execute("""update public.media_upload_sessions set status='expired',updated_at=now()
      where status in ('created','uploading') and expires_at < now()""")
    await conn.execute("""insert into public.media_processing_jobs(job_type,upload_session_id,idempotency_key)
      select 'purge',id,'purge-session:'||id from public.media_upload_sessions where status='expired'
      on conflict(idempotency_key) do nothing""")
    await conn.execute("""insert into public.media_processing_jobs(job_type,version_id,idempotency_key)
      select 'purge',id,'purge-version:'||id from public.media_file_versions
      where status in ('rejected','rework_required','expired') and retention_until < now() and deleted_at is null
        and not public.media_version_on_hold(id)
      on conflict(idempotency_key) do nothing""")


async def claim(conn, worker_id: UUID):
    return await conn.fetchrow("""update public.media_processing_jobs set status='running',attempt_count=attempt_count+1,lease_owner=$1::uuid,
      lease_expires_at=now()+($2::int*interval '1 second'),updated_at=now()
      where id=(select id from public.media_processing_jobs where (status in ('queued','retry') and available_at<=now())
        or (status='running' and lease_expires_at<now()) order by available_at limit 1 for update skip locked)
      returning *""", worker_id, LEASE_SECONDS)


async def finish(conn, job, status: str = "succeeded", error: str | None = None, delay: int = 0) -> None:
    await conn.execute("""update public.media_processing_jobs set status=$2,lease_owner=null,lease_expires_at=null,last_error=$3,
      available_at=now()+($4::int*interval '1 second'),completed_at=case when $2 in ('succeeded','dead_letter') then now() end,updated_at=now()
      where id=$1::uuid""", job["id"], status, (error or "")[:1000] or None, delay)


async def run_media_worker() -> None:
    if not settings.database_url:
        raise RuntimeError("DATABASE_URL is required for the media worker")
    worker_id = uuid4()
    pool = await asyncpg.create_pool(settings.database_url, min_size=1, max_size=3, command_timeout=120,
                                     server_settings={"application_name": "egvox-media-worker"},
                                     init=lambda conn: conn.execute("SET ROLE egvox_worker"))
    logger.info("media_worker_started", extra={"worker_id": str(worker_id)})
    try:
        while True:
            try:
                async with pool.acquire() as conn:
                    async with conn.transaction():
                        await enqueue_due(conn)
                        job = await claim(conn, worker_id)
                if not job:
                    await asyncio.sleep(max(1, settings.media_worker_poll_seconds))
                    continue
                try:
                    storage = MediaStorage()
                    if job["job_type"] == "validate":
                        await validate_version(pool, job, storage)
                    else:
                        await purge(pool, job, storage)
                    async with pool.acquire() as conn:
                        await finish(conn, job)
                except (RetryLater, StorageUnavailable, StorageError) as exc:
                    async with pool.acquire() as conn:
                        dead = job["attempt_count"] >= job["max_attempts"]
                        await finish(conn, job, "dead_letter" if dead else "retry", str(exc), retry_delay_seconds(job["attempt_count"]))
                except Exception as exc:  # unexpected: record and retry with backoff
                    logger.exception("media_job_failed", extra={"job_id": str(job["id"]), "job_type": job["job_type"]})
                    async with pool.acquire() as conn:
                        dead = job["attempt_count"] >= job["max_attempts"]
                        await finish(conn, job, "dead_letter" if dead else "retry", type(exc).__name__, retry_delay_seconds(job["attempt_count"]))
            except asyncio.CancelledError:
                raise
            except Exception:
                logger.exception("media_worker_iteration_failed")
                await asyncio.sleep(max(1, settings.media_worker_poll_seconds))
    finally:
        await pool.close()
