"""Capture C8: the analysis queue, signed links, the check of uploaded results and their deletion. The analysis itself is a stand-in here."""
import asyncio
import hashlib
import json
import types
from dataclasses import dataclass
from pathlib import Path
from uuid import uuid4

import asyncpg
import httpx
import pytest
import pytest_asyncio

from domains.media.storage import StorageError
from shared.config import settings
from test_capture_devices import URL, needs_db, world  # noqa: F401
from test_capture_tasks import lab  # noqa: F401
from test_capture_uploads import Desk, Storage, desk, make_video, needs_ffmpeg  # noqa: F401
from workers import capture_analysis as ca
from workers import media_pipeline as mp

VERSION = 1


class Linked(Storage):
    """The shared storage in memory, with links that work like the signed ones."""
    uploads: list[str] = []

    def in_bucket(self, bucket):
        return self

    async def signed_upload_url(self, object_key):
        return f"https://storage.test/up/{object_key}?token=secret"

    async def signed_download_url(self, object_key, expires_in, filename):
        return f"https://storage.test/down/{object_key}?token=secret"

    @staticmethod
    async def handle(request):
        way, object_key = request.url.path[1:].split("/", 1)
        assert "authorization" not in request.headers and "apikey" not in request.headers
        if way == "down":
            return httpx.Response(200, content=Storage.objects[object_key]) if object_key in Storage.objects else httpx.Response(404)
        if object_key in Storage.objects:
            return httpx.Response(400, json={"statusCode": "409", "error": "Duplicate"})
        Storage.objects[object_key] = await request.aread()
        Linked.uploads.append(object_key)
        return httpx.Response(200)


@dataclass
class Artefact:
    kind: str
    name: str
    sha256: str
    size_bytes: int
    media_type: str


class Engine:
    ANALYSIS_VERSION = VERSION

    class AnalysisError(Exception):
        def __init__(self, reason):
            self.reason = reason

    class Params:
        pass

    def __init__(self):
        self.seen, self.error, self.during = [], None, None

    async def analyse(self, video, side, out, params):
        self.seen.append((Path(video).read_bytes(), Path(side).read_bytes()))
        if self.during:
            await self.during()
        if self.error:
            raise self.error
        files = [("signals", "signals.jsonl", b"{}\n", "application/x-ndjson"), ("frame", "frames/000001.jpg", b"jpeg", "image/jpeg")]
        for _, name, data, _ in files:
            (Path(out) / name).parent.mkdir(exist_ok=True)
            (Path(out) / name).write_bytes(data)
        return types.SimpleNamespace(summary={"frames": 20}, artefacts=[Artefact(k, n, hashlib.sha256(d).hexdigest(), len(d), m) for k, n, d, m in files])


class Bench:
    def __init__(self, d, pool):
        self.d, self.pool, self.engine, self.worker = d, pool, Engine(), uuid4()

    async def run(self):
        """One turn of the analysis worker, with the media worker signing links beside it. None when there is no job."""
        job = await ca.claim(self.pool, self.worker, VERSION)
        if not job:
            return None

        async def signer():
            while True:
                await mp.sign_links(self.d.workers, Linked())
                await asyncio.sleep(0.02)
        signing = asyncio.create_task(signer())
        try:
            return await ca.run_job(job, self.engine)
        finally:
            signing.cancel()
            await asyncio.gather(signing, return_exceptions=True)

    async def result(self):
        return await self.d.lab.pool.fetchrow("""select a.*,(select count(*) from public.capture_derived_files f where f.analysis_id=a.id and f.stored_at is not null) stored
          from public.capture_analyses a where a.recording_id=$1::uuid""", self.d.id)

    async def job(self):
        return await self.d.lab.pool.fetchrow("""select j.* from public.media_processing_jobs j where j.job_type='analyse' and j.version_id=$1""", (await self.d.version())["id"])

    async def retry_now(self):
        await self.d.lab.pool.execute("update public.media_processing_jobs set available_at=now() where status='retry'")

    async def age(self):
        """Pretend that the upload links have expired."""
        await self.d.lab.raw("update public.capture_derived_files set created_at=created_at-interval '4 hours' where deleted_at is null")

    def derived(self):
        return sorted(k for k in Storage.objects if k.startswith("derived/"))


async def drain(d):
    """Run the media worker until its queue is empty, with links in memory."""
    async with d.workers.acquire() as c:
        await mp.enqueue_due(c)
    ran = []
    while True:
        async with d.workers.acquire() as c:
            job = await mp.claim(c, uuid4())
        if not job:
            return ran
        await mp.run_job(d.workers, job, Linked())
        async with d.workers.acquire() as c:
            await mp.finish(c, job)
        ran.append(job["job_type"])


@pytest_asyncio.fixture
async def bench(desk, tmp_path, monkeypatch):  # noqa: F811
    monkeypatch.setattr(ca, "_TRANSPORT", httpx.MockTransport(Linked.handle))
    monkeypatch.setattr(ca, "LINK_POLL_SECONDS", 0.02)
    # Recordings of earlier tests must not be picked up here.
    await desk.lab.raw("update public.capture_recordings set state='PROCESSING_FAILED' where state='SERVER_REGISTERED'")
    async with desk.workers.acquire() as c:
        await mp.enqueue_due(c)
    await desk.lab.pool.execute("update public.media_processing_jobs set status='cancelled' where status='queued'")
    d = await desk.start(make_video(tmp_path / "v.mp4"))
    await d.upload("video")
    await d.upload("sidecar")
    assert sorted(await drain(d)) == ["capture_sidecar", "validate"] and (await d.recording())["state"] == "SERVER_REGISTERED"
    # The owner of a Supabase database is no superuser: it created the role, but may become it only after this grant. The owner is named,
    # because `to current_user` ends the server process of the local Supabase stack.
    owner = await desk.lab.pool.fetchval("select quote_ident(current_user)")
    await desk.lab.pool.execute(f"grant egvox_analysis to {owner}")
    pool = await asyncpg.create_pool(URL, min_size=1, max_size=2, init=lambda c: c.execute("set role egvox_analysis"))
    yield Bench(d, pool)
    await pool.close()


@needs_db
@needs_ffmpeg
async def test_a_verified_recording_is_analysed_once_and_counts_after_the_check(bench):
    assert await bench.run() == "ok"
    assert bench.engine.seen == [(bench.d.files["video"], bench.d.files["sidecar"])]
    result = await bench.result()
    assert (result["status"], result["stored"], json.loads(result["summary"])) == ("checking", 0, {"frames": 20})
    assert await drain(bench.d) == ["capture_derived_check"]
    result = await bench.result()
    assert (result["status"], result["stored"]) == ("succeeded", 2) and result["completed_at"]
    version = (await bench.d.version())["id"]
    assert bench.derived() == [f"derived/{version}/1/1/frames/000001.jpg", f"derived/{version}/1/1/signals.jsonl"]
    assert await bench.run() is None and await drain(bench.d) == []
    assert await bench.d.lab.pool.fetchval("select count(*) from public.capture_analysis_links") == 0
    assert (await bench.d.recording())["state"] == "SERVER_REGISTERED" and (await bench.d.version())["status"] == "human_review"
    # A new analysis version makes a new job and keeps the old result.
    assert (await ca.claim(bench.pool, bench.worker, 2)).data["version_id"] == str(version)


@needs_db
@needs_ffmpeg
async def test_a_changed_upload_is_analysed_again(bench):
    assert await bench.run() == "ok"
    Storage.objects[bench.derived()[0]] = b"JPEG"  # same size, other bytes
    await drain(bench.d)
    assert (await bench.result())["status"] == "storing" and (await bench.job())["status"] == "retry"
    await bench.retry_now()
    assert await bench.run() == "ok" and await drain(bench.d) == ["capture_derived_check"]
    assert ((await bench.result())["status"], (await bench.result())["stored"], len(bench.derived())) == ("succeeded", 2, 4)
    # The files of the first attempt go away once nobody can upload them any more.
    await bench.age()
    assert await drain(bench.d) == ["capture_derived_purge"]
    assert [k.split("/")[3] for k in bench.derived()] == ["2", "2"]


@needs_db
@needs_ffmpeg
async def test_failures(bench):
    # Storage trouble is tried again, until the job is a dead letter.
    kept = dict(Storage.objects)
    Storage.objects.clear()
    assert await bench.run() == "retry" and (await bench.job())["last_error"] == "download_failed_404"
    await bench.d.lab.pool.execute("update public.media_processing_jobs set max_attempts=2 where id=$1", (await bench.job())["id"])
    await bench.retry_now()
    assert await bench.run() == "dead_letter" and await bench.result() is None
    # An unexpected error keeps no message: it could contain a link.
    Storage.objects.update(kept)
    await bench.d.lab.pool.execute("update public.media_processing_jobs set status='retry',completed_at=null,max_attempts=6 where id=$1", (await bench.job())["id"])
    await bench.retry_now()
    bench.engine.error = ValueError("https://storage.test/x?token=secret")
    assert await bench.run() == "retry" and (await bench.job())["last_error"] == "ValueError"
    # A file that cannot be analysed is a result. The recording stays with the reviewers.
    bench.engine.error = Engine.AnalysisError("video_unreadable")
    await bench.retry_now()
    assert await bench.run() == "succeeded"
    assert ((await bench.result())["status"], (await bench.result())["reason"]) == ("failed", "video_unreadable")
    assert await bench.run() is None and (await bench.d.version())["status"] == "human_review"


@needs_db
@needs_ffmpeg
async def test_a_lost_lease_changes_nothing(bench):
    async def takeover():
        await bench.d.lab.pool.execute("update public.media_processing_jobs set lease_owner=$2 where id=$1", (await bench.job())["id"], uuid4())
    bench.engine.during = takeover
    assert await bench.run() == "lost" and await bench.result() is None and bench.derived() == []
    job = await bench.job()
    assert job["status"] == "running"
    thief = ca.Job(bench.pool, uuid4(), {"job_id": str(job["id"])})
    assert await thief.call("capture_analysis_urls", False) is None and not await thief.extend()
    assert await thief.call("complete_capture_analysis", "{}") == "lost"


@needs_db
@needs_ffmpeg
async def test_a_refused_recording_stops_the_analysis_and_its_files_go_with_the_source(bench):
    pool = bench.d.lab.pool

    async def refuse():
        await pool.execute("update public.media_file_versions set status='rejected',status_reason='test',retention_until=now()-interval '1 minute' where id=$1",
                           (await bench.d.version())["id"])
    bench.engine.during = refuse
    assert await bench.run() == "cancelled" and bench.derived() == [] and await bench.run() is None


@needs_db
@needs_ffmpeg
async def test_derived_files_are_deleted_with_their_source_unless_a_hold_keeps_it(bench, monkeypatch):
    pool, version = bench.d.lab.pool, (await bench.d.version())["id"]
    assert await bench.run() == "ok" and await drain(bench.d) == ["capture_derived_check"]
    await pool.execute("update public.media_file_versions set status='rejected',status_reason='test',retention_until=now()-interval '1 minute' where id=$1", version)
    hold = "create or replace function public.media_version_on_hold(p_version_id uuid) returns boolean language sql stable security definer set search_path=pg_catalog,public as $$ select true $$"
    original = await pool.fetchval("select pg_get_functiondef('public.media_version_on_hold(uuid)'::regprocedure)")
    await pool.execute(hold.replace("p_version_id", original.split("(")[1].split(" ")[0]))
    try:
        assert await drain(bench.d) == [] and len(bench.derived()) == 2
    finally:
        await pool.execute(original)
    # Storage trouble in the middle: the source is gone, and the derived files follow later.
    delete = Linked.delete

    async def fail_derived(self, keys):
        if keys[0].startswith("derived/"):
            raise StorageError("offline")
        await delete(self, keys)
    monkeypatch.setattr(Linked, "delete", fail_derived)
    with pytest.raises(StorageError):
        await drain(bench.d)
    assert (await bench.d.version())["status"] == "deleted" and len(bench.derived()) == 2
    monkeypatch.setattr(Linked, "delete", delete)
    assert "capture_derived_purge" in await drain(bench.d) and bench.derived() == []
    assert await pool.fetchval("""select count(*) from public.capture_derived_files f join public.capture_analyses a on a.id=f.analysis_id
      where a.version_id=$1 and f.deleted_at is null""", version) == 0


@needs_db
@needs_ffmpeg
async def test_a_source_deleted_before_the_check_leaves_no_file_behind(bench):
    pool, version = bench.d.lab.pool, (await bench.d.version())["id"]
    assert await bench.run() == "ok"
    await bench.d.lab.raw("update public.media_file_versions set status='deleted',deleted_at=now() where id=$1", version)
    assert await drain(bench.d) == ["capture_derived_check"] and len(bench.derived()) == 2  # an upload link could still be alive
    assert (await bench.result())["status"] == "storing" and (await bench.job())["status"] == "cancelled"
    await bench.age()
    assert await drain(bench.d) == ["capture_derived_purge"] and bench.derived() == []
    assert await pool.fetchval("select count(*) from public.capture_analyses where version_id=$1 and status='succeeded'", version) == 0


def test_the_worker_refuses_secrets_that_it_must_not_have():
    # GPG_KEY is public and set by the Python image.
    ca.refuse_secrets({"DATABASE_URL": "x", "SUPABASE_SERVICE_ROLE_KEY": "", "GPG_KEY": "x", "LOG_LEVEL": "INFO", "RAILWAY_SERVICE_NAME": "x"})
    for name in ("SUPABASE_SERVICE_ROLE_KEY", "SUPABASE_JWT_SECRET", "CAPTURE_SIGNING_PRIVATE_KEY", "PLAY_INTEGRITY_SERVICE_ACCOUNT_JSON", "STRIPE_WEBHOOK_SECRET",
                 "INQUIRY_RATE_LIMIT_SECRET", "EXPO_PUSH_ACCESS_TOKEN", "MIDTRANS_SERVER_KEY", "RESEND_API_KEY", "AWS_SECRET_ACCESS_KEY", "PGPASSWORD"):
        with pytest.raises(RuntimeError, match=name) as refused:
            ca.refuse_secrets({name: "the-value"})
        assert "the-value" not in str(refused.value)


@needs_db
async def test_the_worker_needs_its_own_narrow_login(lab):  # noqa: F811
    async with lab.pool.acquire() as c:
        with pytest.raises(RuntimeError):
            await ca.refuse_other_roles(c)  # the owner can become other roles
    password = uuid4().hex
    await lab.raw(f"alter role egvox_analysis_app password '{password}'")
    c = await asyncpg.connect(URL, user="egvox_analysis_app", password=password)
    try:
        await ca.refuse_other_roles(c)
        await c.execute("set role egvox_analysis")
        for sql in ("select 1 from public.media_processing_jobs", "select 1 from public.capture_analysis_links", "select public.capture_links_to_sign()",
                    "select public.capture_analysis_lease(gen_random_uuid(),gen_random_uuid())"):
            with pytest.raises(asyncpg.InsufficientPrivilegeError):
                await c.execute(sql)
        for role in ("egvox_api", "egvox_worker"):
            with pytest.raises(asyncpg.InsufficientPrivilegeError):
                await c.execute(f"set role {role}")
    finally:
        await c.close()
        await lab.raw("alter role egvox_analysis_app password null")


def test_the_media_worker_builds_an_upload_link_for_one_object(monkeypatch):
    from domains.media import storage
    monkeypatch.setattr(settings, "supabase_url", "https://x.test")
    monkeypatch.setattr(settings, "supabase_service_role_key", "k")

    def handle(request):
        assert request.url.path == "/storage/v1/object/upload/sign/media-derived-private/derived/a.jpg" and "x-upsert" not in request.headers
        return httpx.Response(200, json={"url": "/object/upload/sign/media-derived-private/derived/a.jpg?token=abc"})
    monkeypatch.setattr(storage, "_TRANSPORT", lambda: httpx.MockTransport(handle))
    url = asyncio.run(storage.MediaStorage().in_bucket(mp.DERIVED_BUCKET).signed_upload_url("derived/a.jpg"))
    assert url == "https://x.test/storage/v1/object/upload/sign/media-derived-private/derived/a.jpg?token=abc"


@needs_db
@needs_ffmpeg
async def test_the_real_analysis_runs_through_the_queue(bench):
    from domains.capture import analysis
    bench.engine = analysis
    assert analysis.ANALYSIS_VERSION == VERSION
    assert await bench.run() == "ok" and await drain(bench.d) == ["capture_derived_check"]
    kinds = await bench.d.lab.pool.fetch("select kind from public.capture_derived_files where analysis_id=$1 and stored_at is not null order by kind", (await bench.result())["id"])
    assert (await bench.result())["status"] == "succeeded" and [k["kind"] for k in kinds] == ["proxy", "signals"]


def test_the_database_accepts_every_type_of_the_analysis():
    from domains.capture import analysis
    sql = (Path(__file__).parents[2] / "supabase/migrations/20261228000700_capture_c8_analysis.sql").read_text()
    for kind, media_type in analysis.ARTEFACT_TYPES.items():
        assert f"'{kind}'" in sql and f"'{media_type}'" in sql
