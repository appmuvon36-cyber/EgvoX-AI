from __future__ import annotations

from uuid import uuid4

import pytest

from workers.freelancer_lifecycle import (
    LEASE_SECONDS,
    claim_job,
    fail_job,
    ffmpeg_preview_args,
    retry_delay_seconds,
    safe_storage_path,
    video_signature_valid,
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
    assert "overlay=W-w-16:H-h-16" in video
    assert "-t" in video and "30" in video
    assert "libx264" in video and "aac" in video
    assert "watermark.png" in video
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
