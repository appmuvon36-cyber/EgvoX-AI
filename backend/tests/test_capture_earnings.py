"""Capture C11: earnings follow the acceptance records, and no order of requests pays twice (scenario 15). Synthetic data and money only."""
import asyncio
import json
from uuid import uuid4

import asyncpg
import pytest

from domains.capture.earnings import estimate, reason
from domains.qa.rules import MILESTONE_CAP
from test_capture_devices import code, conforms, needs_db, world  # noqa: F401
from test_capture_qa import NOTES, Bench, bench  # noqa: F401
from test_capture_recordings import slot
from test_capture_tasks import key, lab  # noqa: F401
from test_capture_uploads import desk, make_video, needs_ffmpeg  # noqa: F401

FEES = {"freelancer_gross_minor": 100_000, "platform_fee_minor": 10_000, "platform_fee_payer": "freelancer", "processing_fee_minor": 0, "withholding_minor": 0,
        "admin_fee_minor": 0, "transaction_fee_minor": 0}


def batch(*items, basis="clip", milestone=100_000, **over):
    return {"work_order_id": "w", "currency": "USD", "terms": {"price_basis": basis, "volume": 4, "freelancer_gross_minor": 100_000}, "fee_snapshot": FEES,
            "milestone_sequence": 1, "milestone_minor": milestone, "milestone_released": 0, "released_minor": 0, "released_units": 0,
            "items": [{"status": s, "duration_ms": 900_000, "capture": True} for s in items], **over}


def shares(*batches):
    out = estimate(list(batches))["USD"]
    return tuple((out[k]["recordings"], out[k]["net_minor"], out[k]["recordings_without_amount"]) for k in ("approved", "pending"))


@pytest.mark.parametrize("expected,batches", [
    (((0, 0, 0), (1, 22_500, 0)), [batch("pending")]),
    (((1, 22_500, 0), (1, 22_500, 0)), [batch("accepted", "pending", "rejected")]),
    (((0, 0, 0), (2, 27_000, 0)), [batch("pending", milestone=30_000), batch("pending", milestone=30_000)]),  # the second one finds 50 USD left
    (((0, 0, 0), (1, 0, 0)), [batch("pending", released_minor=100_000, released_units=4000, milestone_released=100_000)]),
    (((1, 0, 0), (1, 90_000, 0)), [batch("accepted", "pending", basis="milestone")]),
    (((1, 0, 0), (1, 0, 0)), [batch("accepted", "pending", "rework", basis="fixed")]),
    (((1, 90_000, 0), (0, 0, 0)), [batch("accepted", basis="project")]),
    (((0, 0, 0), (1, 5_625, 0)), [batch("pending", basis="accepted_video_hour")]),
    (((0, 0, 0), (1, 0, 1)), [batch("pending", fee_snapshot={})]),
])
def test_an_estimate_uses_the_rules_of_the_release(expected, batches):
    assert shares(*batches) == expected


def test_a_reason_is_a_code():
    assert reason("released", "release", None) is None
    codes = [reason(*x) for x in (("release_blocked", "release", "x"), ("not_payable", "reversal", "x"), ("not_payable", "none", MILESTONE_CAP),
                                          ("not_payable", "none", None), ("not_payable", "none", "unknown text"))]
    assert codes == ["release_waiting", "adjustment_by_finance", "milestone_limit", "no_amount_change", "other"]


class Till(Bench):
    """The bench with a price, a billing profile and committed funds of the organization."""
    async def price(self, funds=1_000_000, milestone=100_000, volume=4, basis="clip"):
        raw = self.lab.raw
        await raw("update public.work_order_term_versions set terms=terms||$2::jsonb,fee_snapshot=$3::jsonb where work_order_id=$1::uuid", self.wo,
                  json.dumps({"price_basis": basis, "volume": volume, "freelancer_gross_minor": 100_000}), json.dumps(FEES))
        await raw("update public.work_order_milestones set amount_minor=$2 where id=$1::uuid", self.milestone, milestone)
        await raw("insert into public.billing_profiles(organization_id,region,country_code,created_by) values($1::uuid,'international','US',$2::uuid)", self.wo, self.lab.staff.user)
        if funds:
            await self.fund(funds)
        return self

    async def fund(self, amount):
        await self.lab.pool.execute("select public.post_ledger_transaction('international','USD','commitment','work_order',$1::uuid,$2,'Test funds',$3::jsonb)", self.wo, key(),
                                    json.dumps([entry("platform", None, "provider_clearing", "debit", amount), entry("organization", self.wo, "recruiter_committed", "credit", amount)]))

    async def finalize(self, review=None, use=None):
        return await self.lab.staff.call("POST", f"/qa/reviews/{review or self.batch}/finalize", key=use or key())

    async def usd(self, person=None):
        r = await (person or self.person).call("GET", "/capture/earnings/summary")
        assert r.status_code == 200, r.text
        row = next(b for b in conforms("CaptureEarningsSummary", r.json())["balances"] if b["currency"] == "USD")
        return row | {k: (row[k]["recordings"], row[k]["net_minor"]) for k in ("pending", "approved")}

    async def history(self, **query):
        r = await self.person.call("GET", "/capture/earnings" + "".join(f"?{k}={v}" for k, v in query.items()))
        assert r.status_code == 200, r.text
        return conforms("CaptureEarningPage", r.json())

    async def balanced(self):
        """Every posting for this Work Order is balanced, and the contributor holds what the records say."""
        rows = await self.lab.pool.fetch("""select a.net_minor*case when a.direction='reversal' then -1 else 1 end net,
          (select sum(case when e.direction='debit' then e.amount_minor else -e.amount_minor end) from public.ledger_entries e where e.transaction_id=a.ledger_transaction_id) off,
          (select count(*) from public.ledger_transactions t where t.reference_type='acceptance_record' and t.reference_id=a.id) postings
          from public.acceptance_records a where a.work_order_id=$1::uuid and a.payment_status in ('released','reversed')""", self.wo)
        assert all((r["off"], r["postings"]) == (0, 1) for r in rows)
        held = await self.lab.pool.fetchval("""select coalesce(sum(balance_minor),0) from public.ledger_account_balances where owner_id=$1::uuid
          and account_type in ('freelancer_payable','payout_pending')""", self.person.user)
        assert held == sum(r["net"] for r in rows)
        return held


def entry(owner_type, owner, account, direction, amount):
    return {"owner_type": owner_type, "owner_id": owner or "", "account_type": account, "direction": direction, "amount_minor": amount}


@pytest.fixture
def till(desk):  # noqa: F811
    return Till(desk.lab, desk.workers)


@needs_db
@needs_ffmpeg
async def test_a_recording_goes_from_estimate_to_payout_and_is_credited_once(till, tmp_path):
    b = await (await till.begin(make_video(tmp_path / "v.mp4"))).price()
    zero = await b.usd()
    assert (zero["region"], zero["pending"], zero["approved"], zero["available_minor"], zero["payout_in_progress_minor"], zero["paid_minor"]) == ("international", (0, 0), (0, 0), 0, 0, 0)
    await b.review()
    assert (await b.usd())["pending"] == (1, 22_500)
    assert (await b.decide("accepted")).status_code == 201
    seen = await b.usd()
    assert (seen["pending"], seen["approved"], seen["available_minor"], (await b.history())["items"]) == ((0, 0), (1, 22_500), 0, [])

    results = await asyncio.gather(*(b.finalize() for _ in range(4)))
    assert sorted(r.status_code for r in results) == [200, 409, 409, 409]
    seen = await b.usd()
    assert (seen["approved"], seen["available_minor"], await b.balanced()) == ((0, 0), 22_500, 22_500)
    page = await b.history()
    [row] = page["items"]
    assert page["next_cursor"] is None and row["review_id"] == b.batch and row["work_order_id"] == b.wo
    assert {k: row[k] for k in ("kind", "direction", "status", "reason", "currency", "gross_minor", "deductions_minor", "net_minor", "units_milli", "price_basis", "dispute_id")} == {
        "kind": "acceptance", "direction": "release", "status": "released", "reason": None, "currency": "USD", "gross_minor": 25_000, "deductions_minor": 2_500,
        "net_minor": 22_500, "units_milli": 1000, "price_basis": "clip", "dispute_id": None}
    assert row["batch_files"] == 1 and row["recordings"] == [{"id": b.id, "task_title": "Record a kitchen", "state": "ACCEPTED"}]
    assert await b.lab.pool.fetchval("select count(*) from public.audit_events where target_id=$1::uuid", row["id"]) + await b.lab.pool.fetchval(
        "select count(*) from public.qa_audit_events where target_id=$1", row["id"]) == 1

    # The existing payout workflow takes it from here, also when the button is pressed twice.
    route = "/payments/international/payouts"
    await b.lab.raw("insert into public.freelancer_profiles(user_id,public_handle,headline,biography,city,service_scope,country_code) values($1::uuid,$2,'Test headline',repeat('Synthetic text. ',20),'Test city',repeat('Synthetic scope. ',5),'US')", b.person.user, f"t{uuid4().hex[:12]}")
    await b.lab.raw("""insert into public.payout_accounts(freelancer_user_id,region,provider,provider_account_ref,display_hint,status)
      values($1::uuid,'international','stripe',$2,'Test','active')""", b.person.user, f"acct_{uuid4().hex}")
    before = (await b.person.call("GET", f"{route}/eligibility")).json()
    assert (before["payable_minor"], before["eligible"], before["reason_code"]) == (22_500, True, None), before
    paid = await asyncio.gather(*(b.person.call("POST", route, {"amount_minor": 22_500}, key=key()) for _ in range(3)))
    assert sorted(r.status_code == 201 for r in paid) == [False, False, True], [r.text for r in paid]
    assert (await b.person.call("GET", f"{route}/eligibility")).json()["reason_code"] == "nothing_payable"
    seen = await b.usd()
    assert (seen["available_minor"], seen["payout_in_progress_minor"], await b.balanced()) == (0, 22_500, 22_500)
    # Nobody sees the earnings of somebody else.
    other = await b.lab.contributor()
    assert (await b.usd(other))["available_minor"] == 0 and (await other.call("GET", "/capture/earnings")).json()["items"] == []


@needs_db
@needs_ffmpeg
async def test_two_batches_closed_at_the_same_time_share_one_milestone(till, tmp_path):
    b = await (await till.begin(make_video(tmp_path / "v.mp4"))).price(milestone=30_000)
    await b.review()
    assert (await b.decide("accepted")).status_code == 201
    first, b.body = b.batch, await slot(b.lab, b.person, b.task)
    await b.register(make_video(tmp_path / "w.mp4"))
    await b.send_files()
    await b.review()
    assert (await b.decide("accepted")).status_code == 201
    assert (await b.usd())["approved"] == (2, 27_000)
    results = await asyncio.gather(b.finalize(first), b.finalize())
    assert [r.status_code for r in results] == [200, 200], [r.text for r in results]
    assert sorted(r.json()["acceptance_record"]["gross_minor"] for r in results) == [5_000, 25_000]
    assert await b.balanced() == (await b.usd())["available_minor"] == 27_000
    newest = await b.history(limit=1)
    older = await b.history(cursor=newest["next_cursor"])
    assert {newest["items"][0]["review_id"], older["items"][0]["review_id"]} == {first, b.batch} and older["next_cursor"] is None
    assert code(await b.person.call("GET", "/capture/earnings?cursor=x"))[0] == 422


@needs_db
@needs_ffmpeg
async def test_a_payment_without_funds_waits_and_a_dispute_takes_it_back_once(till, tmp_path):
    b = await (await till.begin(make_video(tmp_path / "v.mp4"))).price(funds=0)
    await b.review()
    assert (await b.decide("accepted")).status_code == 201
    assert (await b.finalize()).json()["acceptance_record"]["payment_status"] == "release_blocked"
    [row] = (await b.history())["items"]
    assert (row["status"], row["reason"], (await b.usd())["approved"], await b.balanced()) == ("release_waiting", "release_waiting", (1, 22_500), 0)
    await b.fund(25_000)
    retries = await asyncio.gather(*(b.person.call("POST", f"/qa/acceptance-records/{row['id']}/retry-release") for _ in range(3)))
    assert sorted(r.status_code for r in retries) == [200, 409, 409], [r.text for r in retries]
    seen = await b.usd()
    assert (seen["approved"], seen["available_minor"], await b.balanced()) == ((0, 0), 22_500, 22_500)

    # The organization disputes the acceptance; the contributor agrees last, so the reversal runs with their rights.
    owner, judge = await b.lab.world.session(), await b.lab.world.session(staff="super_admin")
    await b.lab.raw("insert into public.organization_members(organization_id,user_id,role_id,status,created_by) values($1::uuid,$2::uuid,'vendor_owner','active',$2::uuid)", b.wo, owner.user)
    await b.lab.raw("insert into public.user_preferences(user_id,active_organization_id) values($1::uuid,$2::uuid) on conflict(user_id) do update set active_organization_id=excluded.active_organization_id", owner.user, b.wo)
    r = await owner.call("POST", "/qa/disputes", {"review_id": b.batch, "category": "acceptance", "item_ids": [b.item], "claim": NOTES}, key=key())
    assert r.status_code == 201, r.text
    dispute = r.json()["id"]
    assert (await judge.call("POST", f"/admin/disputes/{dispute}/assign", {})).status_code == 200
    r = await judge.call("POST", f"/admin/disputes/{dispute}/decision", {"outcome": "overturned", "rationale": NOTES, "item_ids": [b.item]}, key=key())
    assert r.status_code == 200, r.text
    assert (await owner.call("POST", f"/qa/disputes/{dispute}/respond", {"action": "accept"})).status_code == 200
    replies = await asyncio.gather(*(b.person.call("POST", f"/qa/disputes/{dispute}/respond", {"action": "accept"}) for _ in range(3)))
    assert sorted(r.status_code for r in replies) == [200, 409, 409], [r.text for r in replies]
    rows = (await b.history())["items"]
    assert [(r["kind"], r["direction"], r["status"], r["net_minor"]) for r in rows] == [("adjustment", "reversal", "reversed", 22_500), ("acceptance", "release", "released", 22_500)]
    assert rows[0]["dispute_id"] == dispute and rows[0]["recordings"] == [{"id": b.id, "task_title": "Record a kitchen", "state": "REJECTED"}]
    assert ((await b.usd())["available_minor"], await b.balanced()) == (0, 0)


@needs_db
async def test_two_postings_cannot_overdraw_an_account_together(lab):  # noqa: F811
    org = str(uuid4())

    async def post(credit, debit, amount):
        async with lab.pool.acquire() as c, c.transaction():
            await c.execute("select public.post_ledger_transaction('international','USD','reservation','work_order',$1::uuid,$2,'Test',$3::jsonb)", org, key(), json.dumps([
                entry(*debit, "debit", amount), entry(*credit, "credit", amount)]))
            await c.execute("select pg_sleep(0.2)")
    clearing, committed, free = ("platform", None, "provider_clearing"), ("organization", org, "recruiter_committed"), ("organization", org, "recruiter_available")
    await post(committed, clearing, 110)
    await post(free, committed, 10)  # now both accounts exist, so creating one does not make the postings wait
    results = await asyncio.gather(post(free, committed, 60), post(free, committed, 60), return_exceptions=True)
    assert sorted(type(r) is asyncpg.CheckViolationError for r in results) == [False, True] and None in results
    assert await lab.pool.fetchval("select balance_minor from public.ledger_account_balances where owner_id=$1::uuid and account_type='recruiter_committed'", org) == 40
