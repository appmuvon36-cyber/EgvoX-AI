"""Capture C12: deleting an account ends the Capture work, deletes videos that QA has not accepted and the sign-in data. Synthetic data only."""
import json

import pytest_asyncio

import workers.media_pipeline as mp
from test_capture_devices import needs_db, world  # noqa: F401
from test_capture_qa import NOTES, bench  # noqa: F401
from test_capture_tasks import lab  # noqa: F401
from test_capture_uploads import Storage, desk, make_video, needs_ffmpeg  # noqa: F401

pytestmark = [needs_db, needs_ffmpeg]


class Office:
    """A compliance officer who handles one request of the contributor."""
    def __init__(self, b, staff):
        self.b, self.staff = b, staff

    async def request(self, kind):
        r = await self.b.person.call("POST", "/privacy/requests", {"request_type": kind, "description": "Synthetic request of a test account."})
        assert r.status_code == 201, r.text
        self.id = r.json()["id"]
        r = await self.act("status", {"status": "in_progress", "note": NOTES})
        assert r.status_code == 200, r.text

    async def act(self, step, body=None):
        return await self.staff.call("POST", f"/compliance/dsr/{self.id}/{step}", body)

    async def assessment(self):
        a = (await self.staff.call("GET", f"/compliance/dsr/{self.id}")).json()["erasure_assessment"]
        return {k: {x["category"] for x in a[k]} for k in ("blocking", "retained")}

    async def end_work_order(self):
        await self.b.lab.raw("update public.work_orders set status='canceled' where id=$1::uuid", self.b.wo)


@pytest_asyncio.fixture
async def office(bench, tmp_path):  # noqa: F811
    async def open_office(kind="deletion", start=bench.begin):
        await start(make_video(tmp_path / "v.mp4"))
        o = Office(bench, await bench.lab.world.session(staff="compliance_officer"))
        await o.request(kind)
        return o
    return open_office


async def purge(b):
    """Let the retention period of the video pass and run the worker."""
    await b.lab.pool.execute("update public.media_file_versions set retention_until=now()-interval '1 minute' where id=$1", (await b.version())["id"])
    ran = []
    for _ in range(2):  # the second round deletes the sidecar, whose session ended in the first one
        async with b.workers.acquire() as c:
            await mp.enqueue_due(c)
        await b.lab.pool.execute("update public.media_processing_jobs set available_at=now() where idempotency_key like 'purge-session-late:%' and status='queued'")
        ran += await b.work()
    return ran


async def test_a_video_without_a_decision_is_deleted_with_the_account(office):
    o = await office()
    b, pool = o.b, o.b.lab.pool
    user = b.person.user
    assert "open_work_orders" in (await o.assessment())["blocking"]
    assert (await o.act("erasure")).status_code == 409
    await o.end_work_order()
    await pool.execute("insert into auth.identities(id,user_id,provider,provider_id,identity_data) values(gen_random_uuid(),$1::uuid,'email',$1::text,'{}')", user)
    assert await o.assessment() == {"blocking": set(), "retained": {"contracts", "capture_evidence"}}
    r = await o.act("erasure")
    assert r.status_code == 200, r.text

    version = await b.version()
    days = await pool.fetchval("select retention_days from public.retention_policies where category='rejected_media'")
    assert (version["status"], version["status_reason"]) == ("rejected", "account_deleted")
    assert 0 <= (version["retention_until"] - version["updated_at"]).days <= days
    # Nobody can sign in, the address is free again, and the open session is refused at once.
    row = await pool.fetchrow("select email,phone,encrypted_password,banned_until>now()+interval '50 years' banned from auth.users where id=$1::uuid", user)
    assert tuple(row) == (f"deleted-{user}@deleted.invalid", None, "", True)
    for table in ("sessions", "identities", "mfa_factors", "one_time_tokens"):
        assert await pool.fetchval(f"select count(*) from auth.{table} where user_id=$1::uuid", user) == 0
    assert (await b.person.call("GET", "/capture/recordings")).status_code in (401, 403)
    assert await pool.fetchval("select revoked_source from public.capture_devices where id=$1::uuid", b.person.device) == "account_deleted"
    # The normal worker deletes both files.
    assert Storage.objects
    assert "purge" in await purge(b)
    assert (await b.version())["status"] == "deleted" and not Storage.objects
    assert (await o.act("erasure")).json()["already_applied"] is True


async def test_an_unfinished_upload_is_discarded_and_its_slot_ends(office, bench):  # noqa: F811
    b = bench

    async def half(video):
        await b.start(video)
        await b.upload("sidecar")
    o = await office(start=half)
    await o.end_work_order()
    assert (await o.act("erasure")).status_code == 200
    pool = b.lab.pool
    assert await pool.fetchval("select state from public.capture_recordings where id=$1::uuid", b.id) == "DISCARDED_BY_USER"
    assert await b.reservation() == "REVOKED_BY_OPS"
    assert {x["status"] for x in await pool.fetch("select status from public.media_upload_sessions where capture_recording_id=$1::uuid", b.id)} <= {"failed", "canceled"}


async def test_an_accepted_video_is_kept_and_an_open_review_blocks(office):
    o = await office()
    b = o.b
    await b.review()
    await o.end_work_order()
    assert (await o.assessment())["blocking"] == {"open_capture_reviews"}
    assert (await o.act("erasure")).status_code == 409
    assert (await b.decide("accepted")).status_code == 201
    await b.lab.raw("update public.qa_reviews set status='finalized',finalized_at=now(),finalized_by=$2::uuid where id=$1::uuid", b.batch, b.lab.staff.user)
    await o.end_work_order()
    r = await o.act("erasure")
    assert r.status_code == 200, r.text
    assert "accepted_capture_recordings" in {x["category"] for x in r.json()["retained"]}
    version = await b.version()
    assert (version["status"], version["retention_until"]) == ("accepted", None)
    assert (await o.act("close", {"outcome_summary": NOTES})).json()["status"] == "partially_fulfilled"


async def test_an_export_contains_the_capture_records_without_storage_keys(office):
    o = await office("access")
    b = o.b
    r = await o.act("export")
    assert r.status_code == 201, r.text
    content = json.loads(await b.lab.pool.fetchval("select content::text from public.dsr_exports where id=$1::uuid", r.json()["id"]))
    capture = content["capture"]
    assert {k: len(v) for k, v in capture.items()} == {"devices": 1, "reservations": 1, "consents": 1, "acknowledgements": 1, "recordings": 1}
    assert capture["recordings"][0]["id"] == b.id and capture["devices"][0]["id"] == b.person.device
    key = (await b.version())["object_key"]
    assert key not in json.dumps(content) and b.lab.staff.user not in json.dumps(capture)
    # Only the compliance functions reach these helpers.
    for fn in ("capture_erase_account(uuid)", "erase_sign_in(uuid)", "capture_account_export(uuid)"):
        for role in ("anon", "authenticated", "service_role", "egvox_api", "egvox_worker", "egvox_analysis"):
            assert not await b.lab.pool.fetchval("select has_function_privilege($1,$2,'execute')", role, f"public.{fn}")
