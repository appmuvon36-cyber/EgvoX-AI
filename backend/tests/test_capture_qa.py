"""Capture C10: a verified recording goes through the existing human QA, is recorded again on request and is accepted once. Synthetic data only."""
import json
from uuid import uuid4

import asyncpg
import pytest

from domains.capture.contracts import _unb64
from test_capture_devices import code, conforms, needs_db, world  # noqa: F401
from test_capture_recordings import send, slot
from test_capture_tasks import key, lab, reserve  # noqa: F401
from test_capture_uploads import Desk, desk, make_video, needs_ffmpeg, sidecar  # noqa: F401

pytestmark = [needs_db, needs_ffmpeg]
NOTES = "Synthetic reason that explains the decision."


class Bench(Desk):
    """The desk of C5 with the QA side of the same Work Order."""
    async def begin(self, video, limit=1):
        await self.start(video)
        await self.lab.raw("update public.work_order_term_versions set terms=terms||jsonb_build_object('revision_limit',$2::int) where work_order_id=$1::uuid", self.wo, limit)
        await self.lab.raw("""insert into public.offers(id,request_id,organization_id,project_id,freelancer_user_id,listing_id,status,sent_at,currency,
          commission_policy_version,created_by) values($1::uuid,$1::uuid,$1::uuid,$1::uuid,$2::uuid,$1::uuid,'accepted',now(),'USD',1,$3::uuid)""",
                           self.wo, self.person.user, self.lab.staff.user)
        self.milestone = str(uuid4())
        await self.lab.raw("""insert into public.work_order_milestones(id,work_order_id,terms_version,sequence,title,amount_minor,currency)
          values($1::uuid,$2::uuid,1,1,'Test milestone',1,'USD')""", self.milestone, self.wo)
        await self.send_files()
        return self

    async def send_files(self):
        await self.upload("video")
        await self.upload("sidecar")
        await self.work()
        assert (await self.recording())["state"] == "SERVER_REGISTERED"

    async def detail(self, person=None, recording=None):
        r = await (person or self.person).call("GET", f"/capture/recordings/{recording or self.id}")
        return conforms("RecordingDetail", r.json()) if r.status_code == 200 else r

    async def submit(self):
        media = (await self.detail())["media_file_id"]
        return await self.person.call("POST", f"/work-orders/{self.wo}/qa/reviews", {"milestone_id": self.milestone, "media_file_ids": [media]}, key=key())

    async def review(self):
        r = await self.submit()
        assert r.status_code == 201, r.text
        self.batch = r.json()["id"]
        r = await self.lab.staff.call("POST", f"/qa/reviews/{self.batch}/assignments", {"reviewer_type": "platform_qa"})
        assert r.status_code == 201, r.text
        return self.batch

    async def decide(self, decision, *reasons):
        item = await self.lab.pool.fetchrow("select id::text,technical_outcome from public.qa_review_items where review_id=$1::uuid", self.batch)
        self.item = item["id"]
        return await self.lab.staff.call("POST", f"/qa/reviews/{self.batch}/decisions", {
            "item_id": self.item, "decision": decision, "reason_codes": list(reasons), "notes": "" if decision == "accepted" else NOTES, "criteria_results": [],
            "evidence": [] if decision == "accepted" else [{"at_ms": 500, "note": "Synthetic moment"}],
            "tolerance_note": "Synthetic test clip, checked by hand" if decision == "accepted" and item["technical_outcome"] == "fail" else None}, key=key())

    async def again(self, video):
        """Another recording for the slot of the last one."""
        self.body = {**self.body, "client_recording_id": str(uuid4())}
        await self.register(video)

    async def reservation(self):
        return await self.lab.pool.fetchval("select state from public.capture_task_reservations where id=$1::uuid", self.body["reservation_id"])


@pytest.fixture
def bench(desk):  # noqa: F811
    return Bench(desk.lab, desk.workers)


async def test_submitting_and_withdrawing_follow_the_batch(bench, tmp_path):
    b = await bench.begin(make_video(tmp_path / "v.mp4"))
    d = await b.detail()
    assert (d["work_order_id"], d["task_title"], d["qa"]["can_submit"], d["qa"]["review"], d["qa"]["decision"]) == (b.wo, "Record a kitchen", True, None, None)
    assert (d["qa"]["revisions_used"], d["qa"]["revision_limit"], d["qa"]["record_again_until"]) == (0, 1, None)
    first = (await b.submit()).json()["id"]
    d = await b.detail()
    assert (d["state"], d["qa"]["can_submit"], d["qa"]["review"]["id"], d["qa"]["review"]["status"]) == ("QA_PENDING", False, first, "submitted")
    assert d["qa"]["review"]["item_id"] and d["qa"]["dispute"] is None
    assert (await b.submit()).status_code == 409
    assert (await b.person.call("POST", f"/qa/reviews/{first}/withdraw")).status_code == 200
    d = await b.detail()
    assert (d["state"], d["qa"]["can_submit"], d["qa"]["review"]) == ("SERVER_REGISTERED", True, None)
    row = await b.recording()
    assert (row["task_title"], row["work_order_id"], row["can_submit"]) == ("Record a kitchen", b.wo, True)
    assert (await b.submit()).status_code == 201
    # Another contributor cannot see it.
    other = await b.lab.contributor()
    assert (await b.detail(other)).status_code == 404


async def test_an_accepted_recording_ends_the_slot(bench, tmp_path):
    b = await bench.begin(make_video(tmp_path / "v.mp4"))
    await b.review()
    assert (await b.decide("accepted")).status_code == 201
    d = await b.detail()
    assert (d["state"], d["reason_codes"], d["qa"]["decision"]["decision"], d["qa"]["record_again_until"]) == ("ACCEPTED", [], "accepted", None)
    assert str(b.lab.staff.user) not in json.dumps(d)
    assert await b.reservation() == "CLOSED"
    # The existing QA route answers both sides, and only the staff side learns who decided.
    seen, staff = [(await p.call("GET", f"/qa/reviews/{b.batch}")).json() for p in (b.person, b.lab.staff)]
    assert b.lab.staff.user not in json.dumps(seen) and seen["items"][0]["technical_results"] == staff["items"][0]["technical_results"]
    assert staff["decisions"][0]["reviewer_user_id"] == staff["assignment"]["reviewer_user_id"] == b.lab.staff.user
    assert code(await send(b.person, {**b.body, "client_recording_id": str(uuid4())})) == (409, "slot_already_recorded")


async def test_a_revision_is_recorded_again_in_the_same_slot_within_the_limit(bench, tmp_path):
    b = await bench.begin(make_video(tmp_path / "v.mp4"))
    await b.review()
    assert (await b.decide("rework", "dispute_decision")).status_code == 422
    assert (await b.decide("rework", "file_corrupt")).status_code == 201
    old, d = b.id, await b.detail()
    assert (d["state"], d["reason_codes"], d["qa"]["revisions_used"]) == ("REVISION_REQUIRED", ["file_corrupt"], 1)
    assert d["qa"]["decision"]["evidence"] == [{"at_ms": 500, "note": "Synthetic moment"}] and d["qa"]["record_again_until"]
    assert await b.reservation() == "SUBMITTED"

    # The app prepares the slot like an active one, also when the rules have to be accepted again.
    slot_now = (await b.person.call("GET", f"/capture/tasks/{b.task}")).json()["reservation"]
    assert (slot_now["id"], slot_now["state"], slot_now["expires_at"]) == (b.body["reservation_id"], "ACTIVE", d["qa"]["record_again_until"])
    assert b.task in [t["id"] for t in (await b.person.call("GET", "/capture/tasks")).json()["items"]]
    package = conforms("Bundle", (await b.person.call("GET", f"/capture/tasks/{b.task}/bundle")).json())
    manifest = json.loads(_unb64(package["manifest"]["payload"]))
    assert (manifest["reservation_id"], manifest["expires_at"]) == (slot_now["id"], slot_now["expires_at"])
    assert (await b.person.call("POST", f"/capture/tasks/{b.task}/consent", b.lab.consent())).status_code == 200

    # Another open slot of the task has to be finished first, and that one is what the app sees.
    held = await slot(b.lab, b.person, b.task)
    assert code(await send(b.person, {**b.body, "client_recording_id": str(uuid4())})) == (409, "other_slot_open")
    assert (await b.person.call("GET", f"/capture/tasks/{b.task}")).json()["reservation"]["id"] == held["reservation_id"]
    await b.lab.pool.execute("update public.capture_task_reservations set state='RELEASED_BY_USER' where id=$1::uuid", held["reservation_id"])

    # A newer slot that is over no longer hides the revision.
    assert (await b.person.call("GET", f"/capture/tasks/{b.task}")).json()["reservation"]["id"] == slot_now["id"]
    await b.again(make_video(tmp_path / "w.mp4"))
    assert b.id != old and await b.reservation() == "ACTIVE"
    assert (await b.detail(recording=old))["qa"]["record_again_until"] is None
    await b.send_files()
    assert (await b.detail())["qa"]["revisions_used"] == 1
    assert code(await b.person.call("GET", f"/capture/tasks/{b.task}/bundle")) == (409, "reservation_expired")
    # The limit counts for the slot, so the new file does not start again at zero.
    await b.review()
    r = await b.decide("rework", "file_corrupt")
    assert r.status_code == 422 and "revision limit" in r.text
    assert (await b.decide("accepted")).status_code == 201
    # The first recording can no longer be accepted too, not even by a dispute.
    with pytest.raises(asyncpg.CheckViolationError, match="already has an accepted recording"):
        await b.lab.pool.execute("update public.qa_review_items set status='accepted' where media_file_id=(select media_file_id from public.capture_recordings where id=$1::uuid)", old)


async def test_a_rejection_is_final_until_a_dispute_overturns_it(bench, tmp_path):
    b = await bench.begin(make_video(tmp_path / "v.mp4"))
    await b.review()
    assert (await b.decide("rejected", "file_corrupt")).status_code == 201
    d = await b.detail()
    assert (d["state"], d["qa"]["record_again_until"], await b.reservation()) == ("REJECTED", None, "CLOSED")
    assert code(await send(b.person, {**b.body, "client_recording_id": str(uuid4())})) == (409, "slot_already_recorded")
    dispute = str(uuid4())
    await b.lab.raw("""insert into public.disputes(id,work_order_id,review_id,organization_id,contributor_user_id,opened_by,opener_role,category,claim,status,
      decision_outcome,decision_rationale,decision_item_ids,decided_by,decided_at,resolution,resolved_at) values($1::uuid,$2::uuid,$3::uuid,$2::uuid,$4::uuid,
      $4::uuid,'contributor','rejection','Synthetic claim for a test','resolved','overturned','Synthetic rationale for a test',array[$5::uuid],$6::uuid,now(),
      'appeal_decided',now())""", dispute, b.wo, b.batch, b.person.user, b.item, b.lab.staff.user)
    await b.lab.pool.execute("insert into public.dispute_items(dispute_id,item_id) values($1::uuid,$2::uuid)", dispute, b.item)
    async with b.lab.pool.acquire() as c, c.transaction():
        await c.execute("select set_config('request.jwt.claims',$1,true)", json.dumps({"sub": b.person.user}))
        assert await c.fetchval("select public.qa_apply_dispute_outcome($1::uuid)", dispute) == 1
    d = await b.detail()
    assert (d["state"], d["qa"]["decision"]["decision"], d["qa"]["decision"]["reason_codes"]) == ("ACCEPTED", "accepted", ["dispute_decision"])
    assert d["qa"]["decision"]["decided_at"]
    assert d["qa"]["dispute"] == {"id": dispute, "status": "resolved", "includes_recording": True}
    for path in ("/qa/disputes", f"/qa/disputes/{dispute}", f"/qa/disputes?work_order_id={b.wo}"):
        r = await b.person.call("GET", path)
        assert r.status_code == 200 and dispute in r.text and b.lab.staff.user not in r.text
    # Staff still see it.
    super_admin = await b.lab.world.session(staff="super_admin")
    assert b.lab.staff.user in (await super_admin.call("GET", f"/admin/disputes/{dispute}")).text
    codes = {c["code"]: c for c in (await b.person.call("GET", "/qa/reason-codes")).json()["items"]}
    assert codes["dispute_decision"]["label_id"] and codes["dispute_decision"]["decisions"] == []


async def test_the_same_video_is_accepted_once(bench, tmp_path):
    video = make_video(tmp_path / "v.mp4")
    b = await bench.begin(video)
    await b.review()
    assert (await b.decide("accepted")).status_code == 201
    second = Bench(b.lab, b.workers)
    await second.begin(video)
    await second.review()
    r = await second.decide("accepted")
    assert r.status_code == 422 and "already accepted" in r.text
    assert (await second.detail())["state"] == "QA_PENDING"
    assert (await second.decide("rejected", "file_corrupt")).status_code == 201


async def test_the_state_cannot_skip_the_review(bench, tmp_path):
    b = await bench.begin(make_video(tmp_path / "v.mp4"))
    with pytest.raises(asyncpg.PostgresError, match="invalid capture recording transition"):
        await b.lab.pool.execute("update public.capture_recordings set state='ACCEPTED' where id=$1::uuid", b.id)
    async with b.lab.pool.acquire() as c, c.transaction():
        await c.execute("set local role egvox_api")
        with pytest.raises(asyncpg.InsufficientPrivilegeError):
            await c.execute("update public.capture_recordings set state='QA_PENDING'")
