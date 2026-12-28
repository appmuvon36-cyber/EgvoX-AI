"""Phase 09 media pipeline worker: technical validation of quarantined uploads, retention and purge.

Runs as the NOLOGIN, RLS-subject role egvox_worker. Jobs are durable, leased and idempotent. Validation streams the
stored object once to a temporary file while computing SHA-256, then checks size, container signature, ffprobe
metadata and a clamd malware scan. Media only leaves quarantine when every check passes; a missing scanner keeps it
quarantined (fail closed) and the job is retried with backoff.

It also serves the separate analysis worker, which has no storage credential: it signs links for the exact objects of a running
job, reads uploaded results back before they count, and deletes derived files with their source.

Queue rules: a worker claims only job types it has a handler for, a running job keeps its lease with a heartbeat, and only
the current lease owner may record results or complete the job. A job that uses all its attempts becomes dead_letter.
"""
from __future__ import annotations

import asyncio
import hashlib
import json
import logging
import os
import random
import re
import tempfile
from datetime import datetime, timezone
from typing import Any
from uuid import UUID, uuid4

import asyncpg

from domains.capture.evaluation import EVALUATOR_VERSION, evaluate_bytes
from domains.capture.media_rules import box_problem, track_problem
from domains.capture.schemas import sidecar_issues
from domains.media.storage import MediaStorage, ScanUnavailable, StorageError, StorageUnavailable, clamd_scan
from shared.config import settings
from shared.media_tools import INPUT_OPTIONS, ToolOutputTooLarge, run_tool

logger = logging.getLogger("egvox.media_worker")
LEASE_SECONDS = 1800
HEARTBEAT_SECONDS = LEASE_SECONDS // 6
SUPPORTED_VIDEO_CODECS = {"h264", "hevc", "vp8", "vp9", "av1", "mpeg4", "prores"}
LOCATION_TAG = re.compile(r"location|gps|iso6709|xyz|latitude|longitude", re.I)
LOCATION_TRACKS = {"gpmd", "camm"}  # GoPro and Android camera motion metadata
# Upload tokens last two hours and a started resumable upload can run for a day, so a late object can still arrive that long.
LATE_UPLOAD_HOURS = 26
DERIVED_BUCKET = "media-derived-private"
ANALYSIS_DOWNLOAD_SECONDS = 3600
# Technical limits that keep one file from occupying the worker: about nine hours of frames at 30 per second.
SIDECAR_LINE_BYTES, SIDECAR_LINES = 1024 * 1024, 1_000_000


class RetryLater(RuntimeError):
    """Transient condition (storage/scanner unavailable): keep media quarantined and retry."""


class LeaseLost(RuntimeError):
    """Another worker owns the job now: discard this result."""


class Reject(RuntimeError):
    """Deterministic validation failure: reject the version with a reason code."""

    def __init__(self, check: str, reason: str, details: dict[str, Any] | None = None):
        super().__init__(reason)
        self.check, self.reason, self.details = check, reason, details or {}


def retry_delay_seconds(attempt: int) -> int:
    return min(6 * 3600, 60 * (2 ** max(0, attempt - 1)))


def with_jitter(delay: int) -> int:
    """Spread retries so that jobs that failed together do not return together."""
    return delay + random.randint(0, delay // 5)


def container_signature_ok(head: bytes, mime: str) -> bool:
    if mime in ("video/mp4", "video/quicktime"):
        return len(head) >= 12 and head[4:8] in (b"ftyp", b"moov", b"mdat", b"wide", b"free")
    if mime in ("video/webm", "video/x-matroska"):
        return head.startswith(bytes.fromhex("1A45DFA3"))
    return False


def contains_location(data: dict[str, Any]) -> bool:
    """True when the file names a place: location tags of the container or a track, or a telemetry track with GPS samples."""
    parts = [data.get("format", {}), *data.get("streams", [])]
    return any(LOCATION_TAG.search(str(tag)) for part in parts for tag in part.get("tags") or {}) \
        or any(str(s.get("codec_tag_string", "")).lower() in LOCATION_TRACKS for s in data.get("streams", []))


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
            "frame_rate": round(fps, 3) if fps > 0 else None, "container": str(data.get("format", {}).get("format_name", ""))[:60] or None,
            "contains_location": contains_location(data)}


async def probe_file(path: str) -> dict[str, Any]:
    """The raw ffprobe output."""
    try:
        code, out, err = await run_tool(["ffprobe", "-v", "error", *INPUT_OPTIONS, "-show_streams", "-show_format", "-of", "json", path], timeout=120)
    except FileNotFoundError as exc:
        raise RetryLater("ffprobe is not installed") from exc
    except TimeoutError as exc:
        raise Reject("probe", "probe_timeout") from exc
    except ToolOutputTooLarge as exc:
        raise Reject("probe", "media_unreadable", {"error": "metadata too large"}) from exc
    if code != 0:
        raise Reject("probe", "media_unreadable", {"error": err.decode("utf-8", "replace")[-300:]})
    return json.loads(out or b"{}")


async def capture_context(conn, session_id) -> dict[str, Any] | None:
    """Facts about a Capture upload, or None for a Marketplace upload."""
    value = await conn.fetchval("select public.capture_upload_context($1::uuid)", session_id) if session_id else None
    return json.loads(value) if value else None


async def capture_result(conn, session_id, outcome: str, reason: str | None = None) -> None:
    """Move the recording on, in the transaction that records the result."""
    await conn.execute("select public.record_capture_upload_result($1::uuid,$2,$3,$4)", session_id, outcome, reason, settings.media_rejected_retention_days)


def capture_outcome(check: str, reason: str) -> tuple[str, str]:
    """(outcome, reason code) of a refused Capture video."""
    if check in ("size", "checksum"):
        return "checksum_mismatch", "checksum_mismatch"
    if check == "metadata":
        return "blocked", reason
    if check in ("signature", "codec"):
        return "rejected", "codec_container_mismatch"
    return "rejected", "duration_out_of_range" if reason == "duration_exceeds_policy" else "file_corrupt"


async def check_capture_file(path: str, probe: dict[str, Any], context: dict[str, Any]) -> None:
    reason = track_problem(probe, context["has_audio"]) or await asyncio.to_thread(box_problem, path)
    if reason:
        raise Reject("probe" if reason == "file_corrupt" else "metadata", reason)


async def _result(conn, version_id, check: str, outcome: str, details: dict[str, Any] | None = None) -> None:
    await conn.execute("insert into public.media_validation_results(version_id,check_name,outcome,details) values($1::uuid,$2,$3,$4::jsonb)",
                       version_id, check, outcome, json.dumps(details or {}))


async def still_validating(conn, version_id) -> bool:
    """False when the version was rejected meanwhile: its sidecar was refused or the contributor discarded the recording."""
    return await conn.fetchval("select status from public.media_file_versions where id=$1::uuid for no key update", version_id) == "technical_validation"


async def validate_version(pool, job, storage: MediaStorage) -> None:
    async with pool.acquire() as conn:
        v = await conn.fetchrow("""select id,object_key,size_bytes,declared_sha256,status,original_filename,upload_session_id,
          (select declared_mime from public.media_upload_sessions s where s.id=upload_session_id) mime
          from public.media_file_versions where id=$1::uuid""", job["version_id"])
    # technical_validation means that an earlier attempt stopped halfway. The lease makes this worker the only one, so resume.
    if not v or v["status"] not in ("quarantined", "technical_validation"):
        return  # already processed or moved on: idempotent no-op
    async with pool.acquire() as conn:
        async with conn.transaction():
            await require_lease(conn, job)
            await conn.execute("update public.media_file_versions set status='technical_validation',status_reason=null where id=$1::uuid", v["id"])
        context = await capture_context(conn, v["upload_session_id"])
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
                    probe = await probe_file(path)
                    meta = parse_probe(probe)
                    await _result(conn, v["id"], "probe", "pass", {k: meta[k] for k in ("duration_ms", "video_codec", "width", "height", "contains_location")})
                    if context:
                        await check_capture_file(path, probe, context)
                        await _result(conn, v["id"], "metadata", "pass")
                except Reject as rej:
                    if not await still_validating(conn, v["id"]):
                        return
                    await _result(conn, v["id"], rej.check, "fail", {"reason": rej.reason, **rej.details})
                    await conn.execute("""update public.media_file_versions set status='rejected',status_reason=$2,
                      retention_until=now()+(public.retention_days_for('rejected_media',$3::int)*interval '1 day') where id=$1::uuid""", v["id"], rej.reason,
                      settings.media_rejected_retention_days)
                    await conn.execute("insert into public.media_access_events(version_id,action,details) values($1::uuid,'validated',$2::jsonb)",
                                       v["id"], json.dumps({"result": "rejected", "reason": rej.reason}))
                    if context:
                        await capture_result(conn, v["upload_session_id"], *capture_outcome(rej.check, rej.reason))
                    await require_lease(conn, job)
                    return
                await require_lease(conn, job)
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
                    await require_lease(conn, job)
            raise RetryLater("malware scan unavailable") from exc
    async with pool.acquire() as conn:
        async with conn.transaction():
            await require_lease(conn, job)
            if not await still_validating(conn, v["id"]):
                return
            if not scan.clean:
                await _result(conn, v["id"], "malware_scan", "fail", {"signature": scan.signature})
                await conn.execute("""update public.media_file_versions set status='rejected',scan_result='infected',status_reason='malware_detected',
                  retention_until=now()+interval '1 day' where id=$1::uuid""", v["id"])
                await conn.execute("insert into public.media_access_events(version_id,action,details) values($1::uuid,'validated',$2::jsonb)",
                                   v["id"], json.dumps({"result": "rejected", "reason": "malware_detected"}))
                if context:
                    await capture_result(conn, v["upload_session_id"], "blocked", "malware_detected")
                return
            await _result(conn, v["id"], "malware_scan", "pass")
            await conn.execute("""update public.media_file_versions set sha256=$2,mime_type=$3,container=$4,video_codec=$5,audio_codec=$6,
              duration_ms=$7,width=$8,height=$9,frame_rate=$10,scan_result='clean',status='human_review',status_reason='awaiting QA review',
              validated_at=now() where id=$1::uuid""", v["id"], sha, v["mime"], meta["container"], meta["video_codec"], meta["audio_codec"],
              meta["duration_ms"], meta["width"], meta["height"], meta["frame_rate"])
            await conn.execute("insert into public.media_access_events(version_id,action,details) values($1::uuid,'validated',$2::jsonb)",
                               v["id"], json.dumps({"result": "human_review"}))
            if context:
                await capture_result(conn, v["upload_session_id"], "verified")


def sidecar_problem(path: str, client_recording_id: str) -> str | None:
    """Read the sensor file line by line. Its closed schema allows only numbers and fixed words, so it needs no malware scan."""
    def lines():
        with open(path, "rb") as file:
            number = 0
            while line := file.readline(SIDECAR_LINE_BYTES):
                number += 1
                if number > SIDECAR_LINES or (len(line) == SIDECAR_LINE_BYTES and not line.endswith(b"\n")):
                    line = b"too much\n"  # not JSON: refused instead of being read as a cut last line
                yield line
    if sidecar_issues(lines()):
        return "sidecar_invalid"
    with open(path, "rb") as file:
        return None if json.loads(file.readline(SIDECAR_LINE_BYTES))["client_recording_id"] == client_recording_id else "sidecar_invalid"


async def validate_sidecar(pool, job, storage: MediaStorage) -> None:
    session_id = job["upload_session_id"]
    async with pool.acquire() as conn:
        context = await capture_context(conn, session_id)
    if not context or context["kind"] != "sidecar" or context["status"] != "registered":
        return
    digest, size = hashlib.sha256(), 0
    with tempfile.TemporaryDirectory(prefix="egvox-sidecar-") as tmp:
        path = os.path.join(tmp, "sidecar")
        try:
            with open(path, "wb") as out:
                async for chunk in storage.stream(context["object_key"]):
                    size += len(chunk)
                    if size > context["size_bytes"]:
                        break
                    digest.update(chunk)
                    out.write(chunk)
        except StorageError as exc:
            raise RetryLater(str(exc)) from exc
        if size != context["size_bytes"] or digest.hexdigest() != context["sha256"]:
            result = ("checksum_mismatch", "checksum_mismatch")
        else:
            problem = await asyncio.to_thread(sidecar_problem, path, context["client_recording_id"])
            result = ("rejected", problem) if problem else ("verified", None)
    async with pool.acquire() as conn:
        async with conn.transaction():
            await require_lease(conn, job)
            await capture_result(conn, session_id, *result)
            await conn.execute("insert into public.media_access_events(upload_session_id,action,details) values($1::uuid,'validated',$2::jsonb)",
                               session_id, json.dumps({"result": result[0], "reason": result[1]}))


async def purge(pool, job, storage: MediaStorage) -> None:
    async with pool.acquire() as conn:
        if job["upload_session_id"]:
            s = await conn.fetchrow("select object_key,status from public.media_upload_sessions where id=$1::uuid", job["upload_session_id"])
            if s and s["status"] in ("canceled", "expired", "failed"):
                await storage.delete([s["object_key"]])
            return
        v = await conn.fetchrow("select id,object_key,status,retention_until from public.media_file_versions where id=$1::uuid", job["version_id"])
    if not v:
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
            await conn.execute("select public.expire_capture_sidecar($1::uuid)", v["id"])
    await purge_derived(pool, v["id"], storage)


async def purge_derived(pool, version_id, storage: MediaStorage) -> None:
    async with pool.acquire() as conn:
        files = await conn.fetch("select file_id,object_key from public.capture_derived_due($1::uuid)", version_id)
    if files:
        await storage.in_bucket(DERIVED_BUCKET).delete([f["object_key"] for f in files])
        async with pool.acquire() as conn:
            await conn.execute("select public.capture_derived_deleted($1::uuid[])", [f["file_id"] for f in files])


async def check_derived(pool, job, storage: MediaStorage) -> None:
    """Read every uploaded result back. The analysis worker only claims what it uploaded; this proves it."""
    async with pool.acquire() as conn:
        files = await conn.fetch("select object_key,sha256,size_bytes from public.capture_derived_check_files($1::uuid)", job["id"])
    derived, same = storage.in_bucket(DERIVED_BUCKET), bool(files)
    for file in files:
        info = await derived.info(file["object_key"])
        if info is None or info.size != file["size_bytes"]:
            same = False
            break
        digest = hashlib.sha256()
        try:
            async for chunk in derived.stream(file["object_key"]):
                digest.update(chunk)
        except StorageError as exc:
            raise RetryLater(str(exc)) from exc
        if digest.hexdigest() != file["sha256"]:
            same = False
            break
    async with pool.acquire() as conn:
        async with conn.transaction():
            await require_lease(conn, job)
            await conn.execute("select public.record_capture_derived_check($1::uuid,$2)", job["id"], same)


async def sign_links(pool, storage: MediaStorage) -> int:
    """Sign the links that a running analysis waits for. Links are never logged."""
    async with pool.acquire() as conn:
        links = await conn.fetch("select * from public.capture_links_to_sign()")
    for link in links:
        bucket = storage.in_bucket(link["bucket"])
        if link["purpose"] == "upload":
            url = await bucket.signed_upload_url(link["object_key"])
        else:
            url = await bucket.signed_download_url(link["object_key"], ANALYSIS_DOWNLOAD_SECONDS, link["purpose"])
        async with pool.acquire() as conn:
            await conn.execute("select public.sign_capture_link($1::uuid,$2)", link["id"], url)
    return len(links)


async def evaluate_recordings(pool) -> int:
    """Stores the automated evidence that is due (FR-C-63). A result is advice; the database refuses to change one."""
    async with pool.acquire() as conn:
        due = [json.loads(r[0]) for r in await conn.fetch("select public.capture_qa_evaluations_due($1,20)", EVALUATOR_VERSION)]
    for item in due:
        try:  # one bad recording must not hold up the others
            decision, result = evaluate_bytes(item)
            async with pool.acquire() as conn:
                await conn.execute("select public.record_capture_qa_evaluation($1::uuid,$2::uuid,$3::uuid,$4,$5,$6)", item["version_id"],
                                   item["policy_version_id"], item["analysis_id"], EVALUATOR_VERSION, decision, result.decode())
        except Exception:
            logger.exception("capture_evaluation_failed", extra={"version_id": item["version_id"]})
    return len(due)


async def _link_signer(pool) -> None:
    """Runs beside the jobs, so an analysis does not wait for a long validation."""
    while True:
        try:
            await evaluate_recordings(pool)
        except Exception:
            logger.exception("capture_evaluation_query_failed")
        try:
            await sign_links(pool, MediaStorage())
        except Exception as exc:  # the message of an HTTP error can contain the link
            logger.warning("capture_link_signing_failed", extra={"error": type(exc).__name__})
        await asyncio.sleep(max(1, settings.media_worker_poll_seconds))


def _now() -> datetime:
    return datetime.now(timezone.utc)


async def enqueue_due(conn) -> None:
    await conn.execute("""update public.media_upload_sessions set status='expired',updated_at=now()
      where status in ('created','uploading') and expires_at < now()""")
    await conn.execute("""insert into public.media_processing_jobs(job_type,upload_session_id,idempotency_key)
      select 'purge',id,'purge-session:'||id from public.media_upload_sessions where status='expired'
      on conflict(idempotency_key) do nothing""")
    # An upload that was already authorized can finish after the first purge, so look once more when no token can work.
    await conn.execute("""insert into public.media_processing_jobs(job_type,upload_session_id,idempotency_key,available_at)
      select 'purge',id,'purge-session-late:'||id,greatest(expires_at,updated_at)+($1::int*interval '1 hour')
      from public.media_upload_sessions where status in ('canceled','expired','failed')
      on conflict(idempotency_key) do nothing""", LATE_UPLOAD_HOURS)
    await conn.execute("""insert into public.media_processing_jobs(job_type,version_id,idempotency_key)
      select 'purge',id,'purge-version:'||id from public.media_file_versions
      where status in ('rejected','rework_required','expired') and retention_until < now() and deleted_at is null
        and not public.media_version_on_hold(id)
      on conflict(idempotency_key) do nothing""")
    # Derived files that a purge of their source could not delete yet, and those of attempts that did not become the result.
    await conn.execute("""insert into public.media_processing_jobs(job_type,version_id,idempotency_key)
      select 'capture_derived_purge',version_id,'capture:derived-purge:'||min(file_id::text) from public.capture_derived_due() group by version_id
      on conflict(idempotency_key) do nothing""")
    # Versions left in technical_validation by a job that already ended: validate them once more.
    await conn.execute("""insert into public.media_processing_jobs(job_type,version_id,idempotency_key)
      select 'validate',v.id,'validate-recover:'||v.id from public.media_file_versions v
      where v.status='technical_validation' and not exists(select 1 from public.media_processing_jobs j
        where j.version_id=v.id and j.job_type='validate' and j.status in ('queued','retry','running'))
      on conflict(idempotency_key) do nothing""")


async def release_version(conn, job, reason: str) -> None:
    """A dead validation job must not leave its version looking busy. It stays quarantined until an operator requeues it."""
    if job["job_type"] == "validate" and job["version_id"]:
        await conn.execute("""update public.media_file_versions set status='quarantined',status_reason=$2
          where id=$1::uuid and status='technical_validation'""", job["version_id"], reason)


async def bury_exhausted(conn) -> None:
    """Jobs whose worker died on the last allowed attempt. Without this they would be reclaimed forever."""
    rows = await conn.fetch("""update public.media_processing_jobs set status='dead_letter',lease_owner=null,lease_expires_at=null,
      last_error='lease expired on the last attempt',completed_at=now(),updated_at=now()
      where id in (select id from public.media_processing_jobs where status='running' and lease_expires_at<now()
        and attempt_count>=max_attempts for update skip locked) returning id,job_type,version_id""")
    for job in rows:
        await release_version(conn, job, "validation_failed")
        logger.error("media_job_dead_letter", extra={"job_id": str(job["id"]), "job_type": job["job_type"]})


async def claim(conn, worker_id: UUID, job_types: list[str] | None = None):
    return await conn.fetchrow("""update public.media_processing_jobs set status='running',attempt_count=attempt_count+1,lease_owner=$1::uuid,
      lease_expires_at=now()+($2::int*interval '1 second'),updated_at=now()
      where id=(select id from public.media_processing_jobs where job_type=any($3::text[])
        and ((status in ('queued','retry') and available_at<=now())
          or (status='running' and lease_expires_at<now() and attempt_count<max_attempts))
        order by available_at limit 1 for update skip locked)
      returning *""", worker_id, LEASE_SECONDS, job_types or list(HANDLERS))


async def require_lease(conn, job) -> None:
    """Call inside the transaction that records a result. Locks the job, so the lease cannot move before the commit."""
    if not await conn.fetchval("""select true from public.media_processing_jobs
      where id=$1::uuid and status='running' and lease_owner=$2::uuid for update""", job["id"], job["lease_owner"]):
        raise LeaseLost(str(job["id"]))


async def extend_lease(conn, job) -> bool:
    return bool(await conn.fetchval("""update public.media_processing_jobs set lease_expires_at=now()+($3::int*interval '1 second'),updated_at=now()
      where id=$1::uuid and status='running' and lease_owner=$2::uuid returning true""", job["id"], job["lease_owner"], LEASE_SECONDS))


async def finish(conn, job, status: str = "succeeded", error: str | None = None, delay: int = 0) -> bool:
    """Complete or reschedule the job. Returns False, and changes nothing, when this worker no longer holds the lease."""
    done = await conn.fetchval("""update public.media_processing_jobs set status=$2,lease_owner=null,lease_expires_at=null,last_error=$3,
      available_at=now()+($4::int*interval '1 second'),completed_at=case when $2 in ('succeeded','dead_letter') then now() end,updated_at=now()
      where id=$1::uuid and status='running' and lease_owner=$5::uuid returning true""", job["id"], status, (error or "")[:1000] or None, delay,
      job["lease_owner"])
    if not done:
        logger.warning("media_job_lease_lost", extra={"job_id": str(job["id"]), "job_type": job["job_type"]})
    return bool(done)


async def fail(conn, job, error: str) -> None:
    dead = job["attempt_count"] >= job["max_attempts"]
    async with conn.transaction():
        if await finish(conn, job, "dead_letter" if dead else "retry", error, with_jitter(retry_delay_seconds(job["attempt_count"]))) and dead:
            await release_version(conn, job, "validation_failed")
            logger.error("media_job_dead_letter", extra={"job_id": str(job["id"]), "job_type": job["job_type"]})


async def purge_derived_job(pool, job, storage: MediaStorage) -> None:
    await purge_derived(pool, job["version_id"], storage)


HANDLERS = {"validate": validate_version, "purge": purge, "capture_sidecar": validate_sidecar, "capture_derived_check": check_derived,
            "capture_derived_purge": purge_derived_job}


async def _heartbeat(pool, job) -> None:
    """Returns only when the lease is lost. A failed attempt is retried: the lease is six heartbeats long."""
    while True:
        await asyncio.sleep(HEARTBEAT_SECONDS)
        try:
            async with pool.acquire() as conn:
                if not await extend_lease(conn, job):
                    return
        except Exception:
            logger.warning("media_job_heartbeat_failed", extra={"job_id": str(job["id"])}, exc_info=True)


async def run_job(pool, job, storage: MediaStorage) -> None:
    """Run the handler while the lease is held. If the lease is lost the handler is cancelled and LeaseLost is raised."""
    work = asyncio.create_task(HANDLERS[job["job_type"]](pool, job, storage))
    beat = asyncio.create_task(_heartbeat(pool, job))
    try:
        await asyncio.wait({work, beat}, return_when=asyncio.FIRST_COMPLETED)
        if not work.done():
            raise LeaseLost(str(job["id"]))
        work.result()
    finally:
        for task in (work, beat):
            task.cancel()
        await asyncio.gather(work, beat, return_exceptions=True)


async def run_media_worker() -> None:
    if not settings.database_url:
        raise RuntimeError("DATABASE_URL is required for the media worker")
    worker_id = uuid4()
    pool = await asyncpg.create_pool(settings.database_url, min_size=1, max_size=3, command_timeout=120,
                                     server_settings={"application_name": "egvox-media-worker"},
                                     init=lambda conn: conn.execute("SET ROLE egvox_worker"))
    logger.info("media_worker_started", extra={"worker_id": str(worker_id)})
    signer = asyncio.create_task(_link_signer(pool))
    try:
        while True:
            try:
                async with pool.acquire() as conn:
                    async with conn.transaction():
                        await enqueue_due(conn)
                        await bury_exhausted(conn)
                        job = await claim(conn, worker_id)
                if not job:
                    await asyncio.sleep(max(1, settings.media_worker_poll_seconds))
                    continue
                try:
                    storage = MediaStorage()
                    await run_job(pool, job, storage)
                    async with pool.acquire() as conn:
                        await finish(conn, job)
                except LeaseLost:
                    logger.warning("media_job_lease_lost", extra={"job_id": str(job["id"]), "job_type": job["job_type"]})
                except (RetryLater, StorageUnavailable, StorageError) as exc:
                    async with pool.acquire() as conn:
                        await fail(conn, job, str(exc))
                except Exception as exc:  # unexpected: record and retry with backoff
                    logger.exception("media_job_failed", extra={"job_id": str(job["id"]), "job_type": job["job_type"]})
                    async with pool.acquire() as conn:
                        await fail(conn, job, type(exc).__name__)
            except asyncio.CancelledError:
                raise
            except Exception:
                logger.exception("media_worker_iteration_failed")
                await asyncio.sleep(max(1, settings.media_worker_poll_seconds))
    finally:
        signer.cancel()
        await asyncio.gather(signer, return_exceptions=True)
        await pool.close()
