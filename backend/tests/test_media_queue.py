"""Media queue rules against a real, disposable database: claim by type, bounded attempts, lease fencing, resume and heartbeat.

Runs when CAPTURE_TEST_DATABASE_URL points to a local database with every migration applied; CI sets it. Each test uses one
transaction as egvox_worker and rolls it back, so now() stands still and leases expire by moving their timestamp.
"""
import asyncio
import hashlib
import os
import re
from contextlib import asynccontextmanager
from uuid import uuid4

import asyncpg
import pytest
import pytest_asyncio

os.environ.setdefault("DATABASE_URL", "postgresql://localhost/egvox_unused")
os.environ.setdefault("SUPABASE_URL", "http://local.test")

from domains.media.storage import ScanResult, StorageError  # noqa: E402
from workers import media_pipeline as mp  # noqa: E402

URL = os.environ.get("CAPTURE_TEST_DATABASE_URL", "")
needs_db = pytest.mark.skipif(not re.search(r"@(127\.0\.0\.1|localhost)(:\d+)?/", URL), reason="CAPTURE_TEST_DATABASE_URL is not a local database")
BODY = b"\x00\x00\x00\x18ftypmp42" + b"\x00" * 100
META = {"duration_ms": 1000, "video_codec": "h264", "audio_codec": None, "width": 1920, "height": 1080, "frame_rate": 30, "container": "mov,mp4", "contains_location": False}


class OneConnection:
    """Pool stand-in: every acquire returns the test's connection, so all work stays in its transaction."""

    def __init__(self, conn):
        self.conn = conn

    @asynccontextmanager
    async def _held(self):
        yield self.conn

    def acquire(self):
        return self._held()


class Storage:
    def __init__(self, error=None, during=None):
        self.error, self.during = error, during

    async def stream(self, _key):
        if self.during:
            await self.during()
        if self.error:
            raise self.error
        yield BODY


@pytest_asyncio.fixture
async def db():
    conn = await asyncpg.connect(URL)
    tx = conn.transaction()
    await tx.start()
    try:
        await conn.execute("update public.media_processing_jobs set status='cancelled',lease_owner=null,lease_expires_at=null")
        await conn.execute("alter table public.media_upload_sessions drop constraint media_upload_sessions_work_order_id_fkey")
        await conn.execute("alter table public.media_files drop constraint media_files_work_order_id_fkey")
        yield conn
    finally:
        await tx.rollback()
        await conn.close()


async def add_version(conn, status="quarantined"):
    user, org, wo, up, file, ver = (uuid4() for _ in range(6))
    sha, key = hashlib.sha256(BODY).hexdigest(), f"wo/{wo}/{user}/{up}.mp4"
    await conn.execute("insert into auth.users(id,email) values($1,$2)", user, f"{user}@queue.test")
    await conn.execute("""insert into public.organizations(id,kind,legal_name,country_code,registration_identifier,business_email,industry,contact_person,
      authorized_representative,business_purpose,terms_accepted_at,terms_version,verification_status,catalog_publishing_enabled,created_by)
      values($1,'vendor','Queue Test','ID',$3,'q@queue.test','data','A','A','c',now(),'v1','approved',true,$2)""", org, user, str(org))
    await conn.execute("""insert into public.media_upload_sessions(id,work_order_id,uploader_user_id,original_filename,declared_mime,declared_size_bytes,
      declared_sha256,object_key,idempotency_key_hash,expires_at) values($1,$2,$3,'clip.mp4','video/mp4',$4,$5,$6,$7,now()+interval '1 hour')""",
                       up, wo, user, len(BODY), sha, key, hashlib.sha256(up.bytes).hexdigest())
    await conn.execute("insert into public.media_files(id,work_order_id,organization_id,freelancer_user_id,title) values($1,$2,$3,$4,'clip')", file, wo, org, user)
    await conn.execute("""insert into public.media_file_versions(id,media_file_id,version,upload_session_id,bucket,object_key,original_filename,size_bytes,
      declared_sha256,uploaded_by,status) values($1,$2,1,$3,'media-raw-private',$4,'clip.mp4',$5,$6,$7,$8)""", ver, file, up, key, len(BODY), sha, user, status)
    return ver


async def add_job(conn, version, job_type="validate", max_attempts=6):
    return await conn.fetchval("""insert into public.media_processing_jobs(job_type,version_id,idempotency_key,max_attempts)
      values($1,$2,$3,$4) returning id""", job_type, version, f"queue-test:{uuid4()}", max_attempts)


async def expire(conn, job_id):
    await conn.execute("update public.media_processing_jobs set lease_expires_at=now()-interval '1 second' where id=$1", job_id)


async def job_row(conn, job_id):
    return await conn.fetchrow("select * from public.media_processing_jobs where id=$1", job_id)


async def version_status(conn, version):
    return await conn.fetchval("select status from public.media_file_versions where id=$1", version)


async def as_worker(conn):
    await conn.execute("set local role egvox_worker")


@pytest.fixture
def clean_media(monkeypatch):
    async def probe(_path):
        return {}

    async def scan(_chunks):
        return ScanResult(clean=True, signature=None)

    monkeypatch.setattr(mp, "probe_file", probe)
    monkeypatch.setattr(mp, "parse_probe", lambda _probe: dict(META))
    monkeypatch.setattr(mp, "clamd_scan", scan)


@needs_db
async def test_only_known_job_types_are_claimed(db):
    await db.execute("alter table public.media_processing_jobs drop constraint media_processing_jobs_job_type_check")
    version = await add_version(db)
    unknown, known = await add_job(db, version, "frames"), await add_job(db, version, "purge")
    await as_worker(db)
    assert (await mp.claim(db, uuid4()))["id"] == known
    assert await mp.claim(db, uuid4()) is None
    assert (await job_row(db, unknown))["status"] == "queued"


@needs_db
async def test_a_job_that_keeps_crashing_becomes_dead_letter(db):
    version = await add_version(db)
    job_id = await add_job(db, version, max_attempts=2)
    await as_worker(db)
    for _ in range(2):
        assert (await mp.claim(db, uuid4()))["id"] == job_id
        await expire(db, job_id)
    await db.execute("update public.media_file_versions set status='technical_validation' where id=$1", version)
    assert await mp.claim(db, uuid4()) is None
    await mp.bury_exhausted(db)
    row = await job_row(db, job_id)
    assert (row["status"], row["attempt_count"]) == ("dead_letter", 2) and row["completed_at"]
    assert await version_status(db, version) == "quarantined"


@needs_db
async def test_a_worker_without_the_lease_changes_nothing(db):
    job_id = await add_job(db, await add_version(db))
    await as_worker(db)
    stale = await mp.claim(db, uuid4())
    await expire(db, job_id)
    current = await mp.claim(db, uuid4())
    assert not await mp.finish(db, stale) and not await mp.extend_lease(db, stale)
    await mp.fail(db, stale, "late")
    with pytest.raises(mp.LeaseLost):
        await mp.require_lease(db, stale)
    row = await job_row(db, job_id)
    assert (row["status"], row["lease_owner"], row["last_error"]) == ("running", current["lease_owner"], None)
    assert await mp.extend_lease(db, current) and await mp.finish(db, current)
    assert (await job_row(db, job_id))["status"] == "succeeded"


@needs_db
async def test_results_are_discarded_when_the_lease_moves_during_validation(db, clean_media):
    version = await add_version(db)
    job_id = await add_job(db, version)
    await as_worker(db)
    job = await mp.claim(db, uuid4())

    async def lose():
        await expire(db, job_id)
        await mp.claim(db, uuid4())

    with pytest.raises(mp.LeaseLost):
        await mp.validate_version(OneConnection(db), job, Storage(during=lose))
    assert await db.fetchval("select count(*) from public.media_validation_results where version_id=$1", version) == 0
    assert await version_status(db, version) == "technical_validation"


@needs_db
async def test_validation_resumes_after_a_storage_failure(db, clean_media):
    version = await add_version(db)
    job_id = await add_job(db, version)
    await as_worker(db)
    pool, job = OneConnection(db), await mp.claim(db, uuid4())
    with pytest.raises(mp.RetryLater):
        await mp.validate_version(pool, job, Storage(error=StorageError("503")))
    await mp.fail(db, job, "503")
    assert (await job_row(db, job_id))["status"] == "retry"
    await db.execute("update public.media_processing_jobs set available_at=now() where id=$1", job_id)
    job = await mp.claim(db, uuid4())
    await mp.run_job(pool, job, Storage())
    assert await mp.finish(db, job)
    assert await version_status(db, version) == "human_review"


@needs_db
async def test_last_failed_attempt_returns_the_version_to_quarantine(db):
    version = await add_version(db)
    job_id = await add_job(db, version, max_attempts=1)
    await as_worker(db)
    job = await mp.claim(db, uuid4())
    with pytest.raises(mp.RetryLater):
        await mp.validate_version(OneConnection(db), job, Storage(error=StorageError("503")))
    await mp.fail(db, job, "503")
    assert (await job_row(db, job_id))["status"] == "dead_letter"
    assert await version_status(db, version) == "quarantined"


@needs_db
async def test_a_version_stuck_by_an_ended_job_is_validated_once_more(db):
    stuck, active = await add_version(db, "technical_validation"), await add_version(db, "technical_validation")
    await add_job(db, active)
    await as_worker(db)
    await mp.enqueue_due(db)
    await mp.enqueue_due(db)
    keys = [r[0] for r in await db.fetch("select idempotency_key from public.media_processing_jobs where idempotency_key like 'validate-recover:%'")]
    assert keys == [f"validate-recover:{stuck}"]


async def test_heartbeat_stops_the_handler_when_the_lease_is_lost(monkeypatch):
    beats, stopped = [], asyncio.Event()

    async def handler(_pool, _job, _storage):
        try:
            await asyncio.sleep(30)
        finally:
            stopped.set()

    async def extend(_conn, _job):
        beats.append(1)
        if len(beats) == 1:
            raise OSError("connection reset")  # a failed heartbeat is not a lost lease
        return len(beats) < 3

    monkeypatch.setattr(mp, "HANDLERS", {"slow": handler})
    monkeypatch.setattr(mp, "HEARTBEAT_SECONDS", 0.01)
    monkeypatch.setattr(mp, "extend_lease", extend)
    with pytest.raises(mp.LeaseLost):
        await asyncio.wait_for(mp.run_job(OneConnection(None), {"id": uuid4(), "job_type": "slow"}, None), 5)
    assert stopped.is_set() and len(beats) == 3


def test_retry_jitter_stays_within_a_fifth():
    values = {mp.with_jitter(600) for _ in range(500)}
    assert min(values) >= 600 and max(values) <= 720 and len(values) > 1
