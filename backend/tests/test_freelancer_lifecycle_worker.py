from __future__ import annotations

from pathlib import Path
from uuid import uuid4
import shutil

import pytest

from workers.freelancer_lifecycle import (
    LEASE_SECONDS,
    claim_job,
    fail_job,
    ffmpeg_preview_args,
    retry_delay_seconds,
    safe_storage_path,
    StorageClient,
    video_signature_valid,
    _probe,
    _run,
    _write_watermark,
)


def test_storage_paths_are_bound_to_server_owned_resource_ids():
    assert safe_storage_path("quarantine/owner-1/asset-1/v1/source.mp4", "owner-1", "asset-1")
    assert safe_storage_path("derived/owner-1/asset-1/v1/preview.mp4", "owner-1", "asset-1")
    assert not safe_storage_path("quarantine/owner-2/asset-1/v1/source.mp4", "owner-1", "asset-1")
    assert not safe_storage_path("quarantine/owner-1/asset-1/../source.mp4", "owner-1", "asset-1")
    assert not safe_storage_path("/quarantine/owner-1/asset-1/source.mp4", "owner-1", "asset-1")


def test_video_container_signature_validation_is_mime_bound():
    assert video_signature_valid(b"\x00\x00\x00\x18ftypmp42" + b"x" * 32, "video/mp4")
    assert video_signature_valid(bytes.fromhex("1A45DFA3") + b"x" * 32, "video/webm")
    assert not video_signature_valid(b"not a video", "video/mp4")
    assert not video_signature_valid(bytes.fromhex("1A45DFA3") + b"x" * 32, "video/mp4")


def test_preview_transcoding_is_bounded_and_watermarked():
    video, thumbnail = ffmpeg_preview_args("source.mp4", "preview.mp4", "thumbnail.webp", "watermark.png")
    assert any("overlay=W-w-16:H-h-16" in arg for arg in video)
    assert "-t" in video and "30" in video
    assert "libx264" in video and "aac" in video
    assert "watermark.png" in video
    assert any("0.1" == thumbnail[index + 1] for index, value in enumerate(thumbnail[:-1]) if value == "-ss")
    assert "preview.mp4" in thumbnail and "thumbnail.webp" in thumbnail


def test_retry_backoff_is_exponential_and_bounded():
    assert retry_delay_seconds(1) == 5
    assert retry_delay_seconds(2) == 10
    assert retry_delay_seconds(3) == 20
    assert retry_delay_seconds(20) == 3600
    assert LEASE_SECONDS >= 240


class _FakeConnection:
    def __init__(self):
        self.fetchrow_query = ""
        self.fetchrow_args = ()
        self.executions = []

    async def fetchrow(self, query, *args):
        self.fetchrow_query = query
        self.fetchrow_args = args
        return {"id": "job-1"}

    async def execute(self, query, *args):
        self.executions.append((query, args))


@pytest.mark.asyncio
async def test_job_claim_uses_skip_locked_and_reclaims_expired_leases():
    conn = _FakeConnection()
    worker_id = uuid4()
    row = await claim_job(conn, worker_id)
    assert row["id"] == "job-1"
    assert "for update skip locked" in conn.fetchrow_query.lower()
    assert "lease_expires_at<now()" in conn.fetchrow_query
    assert "attempt_count<max_attempts" in conn.fetchrow_query
    assert conn.fetchrow_args[0] == worker_id


@pytest.mark.asyncio
async def test_failed_jobs_are_retried_then_dead_lettered_with_audit():
    conn = _FakeConnection()
    job = {
        "id": uuid4(), "job_type": "video_transcode", "resource_id": uuid4(),
        "resource_type": "portfolio_asset", "attempt_count": 2, "max_attempts": 8,
    }
    await fail_job(conn, job, RuntimeError("ffmpeg transient failure"))
    update_sql, update_args = next((sql,args) for sql,args in conn.executions if "update public.portfolio_lifecycle_jobs" in sql)
    assert "status=$2" in update_sql
    assert update_args[1] == "retry"
    assert update_args[2] == 10
    assert any("portfolio_assets" in sql for sql, _ in conn.executions)
    assert any("portfolio_lifecycle_events" in sql for sql, _ in conn.executions)

    conn = _FakeConnection()
    job["attempt_count"] = 8
    await fail_job(conn, job, RuntimeError("permanent failure"))
    job_update = next(args for sql,args in conn.executions if "update public.portfolio_lifecycle_jobs" in sql)
    assert job_update[1] == "dead_letter"


@pytest.mark.asyncio
async def test_ffmpeg_generates_bounded_watermarked_mp4_and_thumbnail(tmp_path):
    if not shutil.which("ffmpeg") or not shutil.which("ffprobe"):
        pytest.skip("FFmpeg binaries are not installed in this environment")
    source = str(tmp_path / "source.mp4")
    preview = str(tmp_path / "preview.mp4")
    thumbnail = str(tmp_path / "thumbnail.webp")
    watermark = str(tmp_path / "watermark.png")
    await _run([
        "ffmpeg", "-nostdin", "-hide_banner", "-loglevel", "error", "-y",
        "-f", "lavfi", "-i", "color=c=blue:s=320x240:r=24",
        "-f", "lavfi", "-i", "anullsrc=r=44100:cl=stereo",
        "-t", "2", "-c:v", "libx264", "-pix_fmt", "yuv420p",
        "-c:a", "aac", "-shortest", source,
    ])
    metadata = await _probe(source)
    assert metadata["duration"] <= 120
    _write_watermark(watermark)
    video_args, thumb_args = ffmpeg_preview_args(source, preview, thumbnail, watermark)
    await _run(video_args)
    await _run(thumb_args)
    assert (tmp_path / "preview.mp4").stat().st_size > 0
    assert (tmp_path / "thumbnail.webp").stat().st_size > 0
    output = await _probe(preview)
    assert output["video_codec"] == "h264"


def test_media_subprocesses_are_terminated_on_worker_cancellation():
    source = (Path(__file__).resolve().parents[1] / "workers" / "freelancer_lifecycle.py").read_text()
    run = source.split("async def _run", 1)[1].split("\nasync def ", 1)[0]
    probe = source.split("async def _probe", 1)[1].split("\nclass StorageClient", 1)[0]
    assert "except asyncio.CancelledError" in run
    assert "except asyncio.CancelledError" in probe
    assert "process.kill()" in run and "process.kill()" in probe


def test_missing_ffmpeg_does_not_block_database_only_lifecycle_jobs():
    source = (Path(__file__).resolve().parents[1] / "workers" / "freelancer_lifecycle.py").read_text()
    startup = source.split("async def run_worker", 1)[1]
    transcode = source.split("async def transcode_video", 1)[1].split("\nasync def ", 1)[0]
    assert "ffmpeg" not in startup
    assert "ffmpeg" in transcode and "ffprobe" in transcode


def test_storage_credentials_are_lazy_for_database_only_expiry(monkeypatch):
    from workers import freelancer_lifecycle

    monkeypatch.setattr(freelancer_lifecycle.settings, "supabase_url", None)
    monkeypatch.setattr(freelancer_lifecycle.settings, "supabase_service_role_key", None)
    storage = StorageClient()
    with pytest.raises(RuntimeError, match="database-only expiry"):
        storage._require_storage()


def test_worker_renews_job_leases_and_aborts_when_ownership_is_lost():
    source = (Path(__file__).resolve().parents[1] / "workers" / "freelancer_lifecycle.py").read_text()
    renew = source.split("async def renew_job_lease", 1)[1].split("\nasync def _execute_claimed_job", 1)[0]
    runner = source.split("async def run_claimed_job", 1)[1].split("\nasync def run_worker", 1)[0]
    assert "lease_expires_at=now()+" in renew
    assert "lease_owner=$2::uuid" in renew
    assert "status='running'" in renew
    assert "raise LeaseLost" in renew
    assert "asyncio.wait" in runner and "task.cancel()" in runner
    assert "asyncio.gather(work, heartbeat, return_exceptions=True)" in runner
