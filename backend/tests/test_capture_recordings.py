"""Capture C4: recordings bound to one slot, idempotent registration and an append-only event log. Synthetic data only."""
import asyncio
import copy
import json
from datetime import datetime, timedelta
from uuid import uuid4

import asyncpg
import pytest

from domains.capture.api import recordings, uploads
from test_capture_devices import PACKAGES, SPEC, code, conforms, needs_db, world  # noqa: F401
from test_capture_tasks import at, key, lab, refusal, reserve  # noqa: F401

LOG = json.loads((PACKAGES / "json-schemas/capture/examples/recording-event-log.json").read_text())


async def prepared(lab, **over):  # noqa: F811
    """A contributor who holds a slot and accepted the rules, with the body for a finished recording."""
    person, wo, task = await lab.ready(**over)
    return person, wo, task, await slot(lab, person, task)


async def slot(lab, person, task):  # noqa: F811
    held = (await reserve(person, task)).json()
    assert (await person.call("POST", f"/capture/tasks/{task}/consent", lab.consent())).status_code == 200
    t = await lab.pool.fetchrow("select profile_version_id::text p,spec_version_id::text s from public.capture_tasks where id=$1::uuid", task)
    return {"client_recording_id": str(uuid4()), "reservation_id": held["id"], "profile_version_id": t["p"], "specification_version_id": t["s"],
            "started_at": at(minutes=-30), "duration_ms": 61_000, "width": 1920, "height": 1080, "fps_milli": 30_000, "video_codec": "hevc",
            "has_audio": False, "orientation": "landscape", "timezone_offset_minutes": 420, "sidecar": {"sha256": "a" * 64, "size_bytes": 4096}}


async def send(person, body, use=None):
    return await person.call("POST", "/capture/recordings", body, key=use or key())


@needs_db
async def test_a_recording_is_registered_once_and_starts_one_session(lab):  # noqa: F811
    person, wo, task, body = await prepared(lab)
    use = key()
    first = await send(person, body, use)
    assert first.status_code == 201, first.text
    recording = conforms("Recording", first.json())
    assert (recording["state"], recording["pending_uploads"], recording["sha256_verified"], recording["task_id"]) == ("CREATED", ["video", "sidecar"], False, task)
    # The same request, with the same key or a new one, never makes a second recording.
    results = await asyncio.gather(*(send(person, body, k) for k in (use, use, key(), key())))
    assert {(r.status_code, r.json()["id"]) for r in results} == {(201, recording["id"])}
    session = await lab.pool.fetchrow("select * from public.capture_sessions where id=$1::uuid", recording["capture_session_id"])
    assert (str(session["work_order_id"]), str(session["reservation_id"]), session["status"], session["camera_mounting"]) == (wo, body["reservation_id"], "in_progress", "head")
    assert (await person.call("GET", f"/capture/tasks/{task}")).json()["reservation"]["state"] == "ACTIVE"
    assert await lab.pool.fetchval("select count(*) from public.capture_sessions where reservation_id=$1::uuid", body["reservation_id"]) == 1

    changed = {**body, "duration_ms": 1}
    assert code(await send(person, changed)) == (409, "idempotency_key_conflict")
    assert code(await send(person, {**body, "client_recording_id": str(uuid4())}, use)) == (409, "idempotency_key_conflict")
    assert code(await send(person, {**body, "client_recording_id": str(uuid4())})) == (409, "slot_already_recorded")
    # The Marketplace page cannot close or cancel the session under a recording.
    r = await person.call("POST", f"/capture-sessions/{session['id']}/status", {"status": "canceled"})
    assert r.status_code == 409 and "manages this session" in r.json()["error"]["message"]
    # A retry still answers after the task is gone.
    assert (await lab.staff.call("POST", f"/admin/capture/tasks/{task}/revoke", {"reason": "Test revocation"})).status_code == 200
    assert (await send(person, body)).json()["id"] == recording["id"]


@needs_db
async def test_parallel_recordings_for_one_slot_leave_one(lab):  # noqa: F811
    person, _, _, body = await prepared(lab)
    results = await asyncio.gather(*(send(person, {**body, "client_recording_id": str(uuid4())}) for _ in range(6)))
    assert sorted(r.status_code for r in results) == [201] + [409] * 5


@needs_db
async def test_what_refuses_a_recording(lab):  # noqa: F811
    person, wo, task, body = await prepared(lab)
    for change in ({"profile_version_id": str(uuid4())}, {"specification_version_id": str(uuid4())}, {"has_audio": True}, {"width": 0}, {"width": 2**31},
                   {"started_at": "2026-02-30T00:00:00.000Z"}, {"started_at": "2026-02-03T00:00:00Z"}, {"has_audio": "false"}, {"gps": [1, 2]},
                   {"capture_session_id": str(uuid4())}, {"sidecar": {"sha256": "A" * 64, "size_bytes": 1}}, {"sidecar": None}, {"timezone_offset_minutes": 841}):
        assert code(await send(person, {**body, **change})) == (422, "VALIDATION_ERROR"), change
    assert (await person.call("POST", "/capture/recordings", body)).status_code == 428
    assert code(await send(person, {**body, "reservation_id": str(uuid4())})) == (409, "reservation_expired")

    async def under(sql, undo, expected, *args):
        await lab.raw(sql, *args)
        assert refusal(await send(person, body)) == expected, sql
        await lab.raw(undo, *args)
    await under("update public.work_orders set status='canceled' where id=$1::uuid", "update public.work_orders set status='active' where id=$1::uuid",
                (403, "task_not_eligible", ["work_order_not_active"]), wo)
    await under(f"update public.country_configurations set capture_minimum_age=25 where country_code='{lab.country}'",
                f"update public.country_configurations set capture_minimum_age=21 where country_code='{lab.country}'",
                (409, "capture_acknowledgement_required", None))
    await under("update public.capture_tasks set window_start=now()-interval '3 days',window_end=now()-interval '25 hours' where id=$1::uuid",
                "update public.capture_tasks set window_end=now()+interval '1 day' where id=$1::uuid", (410, "task_expired", None), task)
    assert (await send(person, body)).status_code == 201


async def end(lab, ago, reservation=None, task=None):  # noqa: F811
    """Let a reservation or a task end some time ago."""
    if reservation:
        await lab.raw("""update public.capture_task_reservations set created_at=now()-interval '5 days',expires_at=now()-$2::text::interval
          where id=$1::uuid""", reservation, ago)
    if task:
        await lab.raw("update public.capture_tasks set window_start=now()-interval '9 days',window_end=now()-$2::text::interval where id=$1::uuid", task, ago)


def until(reservation):
    return datetime.fromisoformat(reservation["recording_accept_until"])


@needs_db
async def test_a_recording_made_offline_is_accepted_for_a_day(lab):  # noqa: F811
    # Reservation over, task still open.
    person, _, task, body = await prepared(lab)
    body["started_at"] = at(hours=-30)
    await end(lab, "24 hours 1 minute", body["reservation_id"])
    assert code(await send(person, body)) == (409, "reservation_expired")
    await end(lab, "23 hours", body["reservation_id"])
    mine = conforms("Reservation", (await person.call("GET", f"/capture/tasks/{task}")).json()["reservation"])
    assert mine["state"] == "EXPIRED" and until(mine) == datetime.fromisoformat(mine["expires_at"]) + timedelta(hours=24)
    assert code(await send(person, {**body, "started_at": at(hours=-22)})) == (409, "reservation_expired")  # it claims to have started too late
    assert (await send(person, body)).status_code == 201
    mine = (await person.call("GET", f"/capture/tasks/{task}")).json()
    assert mine["reservation"]["state"] == "ACTIVE" and until(mine["reservation"]) == datetime.fromisoformat(mine["window_end"]) + timedelta(hours=24)

    # Task over too.
    person, _, task, body = await prepared(lab)
    body["started_at"] = at(hours=-30)
    await end(lab, "24 hours 1 minute", body["reservation_id"], task)
    assert code(await send(person, body)) == (410, "task_expired")
    await end(lab, "23 hours", body["reservation_id"], task)
    assert code(await send(person, {**body, "started_at": at(hours=-22)})) == (410, "task_expired")
    assert (await send(person, body)).status_code == 201


@needs_db
async def test_the_grace_period_never_takes_a_slot_or_a_revoked_task(lab):  # noqa: F811
    # The contributor reserved again: the old reservation is closed, the new one takes the recording.
    person, _, task, body = await prepared(lab)
    body["started_at"] = at(hours=-3)
    await end(lab, "1 hour", body["reservation_id"])
    again = (await reserve(person, task)).json()["id"]
    assert again != body["reservation_id"]
    assert code(await send(person, body)) == (409, "reservation_expired")
    assert (await send(person, {**body, "reservation_id": again})).status_code == 201
    # Someone else holds the last slot; marked as expired by that reservation.
    person, _, task, body = await prepared(lab)
    body["started_at"] = at(hours=-3)
    await end(lab, "1 hour", body["reservation_id"])
    await lab.raw("update public.capture_task_reservations set state='EXPIRED' where id=$1::uuid", body["reservation_id"])
    slots = await lab.pool.fetchval("select slots_total from public.capture_tasks where id=$1::uuid", task)
    other = await lab.contributor()
    for _ in range(slots):
        await lab.raw("""insert into public.capture_task_reservations(task_id,work_order_id,contributor_user_id,device_id,expires_at,state)
          select task_id,work_order_id,$2::uuid,device_id,now()+interval '1 hour','SUBMITTED' from public.capture_task_reservations where id=$1::uuid""",
                      body["reservation_id"], other.user)
    assert code(await send(person, body)) == (409, "reservation_expired")
    await lab.raw("update public.capture_task_reservations set state='EXPIRED' where contributor_user_id=$1::uuid", other.user)
    assert (await send(person, body)).status_code == 201
    # Revoked.
    person, _, task, body = await prepared(lab)
    await end(lab, "1 hour", body["reservation_id"])
    assert (await lab.staff.call("POST", f"/admin/capture/tasks/{task}/revoke", {"reason": "Test revocation"})).status_code == 200
    assert code(await send(person, {**body, "started_at": at(hours=-3)})) == (410, "task_expired")
    assert (await person.call("GET", f"/capture/tasks/{task}")).json()["reservation"]["recording_accept_until"] is None


@needs_db
async def test_events_are_appended_once_and_in_order(lab):  # noqa: F811
    person, _, _, body = await prepared(lab)
    recording = (await send(person, body)).json()
    path = f"/capture/recordings/{recording['id']}/events"

    async def post(document, use=None):
        return await person.call("POST", path, document, key=use or key())
    use, one = key(), {**copy.deepcopy(LOG), "client_recording_id": body["client_recording_id"]}
    size = len(LOG["events"])
    for _ in range(2):
        r = await post(one, use)
        assert r.status_code == 200 and conforms("EventAck", r.json()) == {"accepted": size, "duplicates": 0, "last_seq": size}
    assert (await post(one)).json() == {"accepted": 0, "duplicates": size, "last_seq": size}
    stored = await lab.pool.fetch("select seq,event_type,data from public.capture_recording_events where recording_id=$1::uuid order by seq", recording["id"])
    assert [(e["seq"], e["event_type"], json.loads(e["data"])) for e in stored] == [(e["seq"], e["type"], e["data"]) for e in LOG["events"]]

    template = {**one, "events": [{"seq": size, **{k: v for k, v in one["events"][-1].items() if k != "seq"}},
                                  {"seq": size + 1, "type": "recording_started", "offset_ms": 20_000, "at": "2026-01-01T00:00:20.000Z", "data": {}}]}
    assert code(await post(template, use)) == (409, "idempotency_key_conflict")
    assert (await post(template)).json() == {"accepted": 1, "duplicates": 1, "last_seq": size + 1}
    gap, back, altered = (copy.deepcopy(template) for _ in range(3))
    gap["events"] = [{**template["events"][1], "seq": size + 3}]
    back["events"] = [{**template["events"][1], "seq": size + 2, "offset_ms": 19_999}]
    altered["events"][0]["data"] = {"duration_ms": 1}
    for bad in (gap, back, altered):
        r = await post(bad)
        assert code(r) == (409, "event_sequence_conflict") and r.json()["error"]["details"] == {"last_seq": size + 1}
    located, free, other, unordered, date = (copy.deepcopy(one) for _ in range(5))
    located["events"][0]["data"] = {"latitude": 1}
    free["events"][0]["note"] = "text"
    other["client_recording_id"] = str(uuid4())
    unordered["events"].reverse()
    date["events"][0]["at"] = "2026-02-30T00:00:00.000Z"
    for bad in (located, free, other, unordered, date, {}):
        assert code(await post(bad)) == (422, "VALIDATION_ERROR")
    assert (await lab.world.client.post("/api/v1" + path, content="x" * (256 * 1024 + 1))).status_code == 413
    # Parallel retries: every event is stored once.
    more = {**one, "events": [{"seq": size + 2 + i, "type": "recording_started", "offset_ms": 30_000 + i, "at": "2026-01-01T00:00:30.000Z", "data": {}} for i in range(500)]}
    results = [r.json() for r in await asyncio.gather(*(post(more) for _ in range(4)))]
    assert sorted(r["accepted"] for r in results) == [0, 0, 0, 500] and {r["last_seq"] for r in results} == {size + 501}
    with pytest.raises(asyncpg.PostgresError):
        await lab.pool.execute("delete from public.capture_recording_events where recording_id=$1::uuid", recording["id"])


@needs_db
async def test_only_the_owner_on_the_recording_phone_can_write(lab):  # noqa: F811
    person, _, _, body = await prepared(lab)
    recording = (await send(person, body)).json()
    stranger, unbound = await lab.contributor(), await lab.world.session(person.user)
    path, document = f"/capture/recordings/{recording['id']}/events", {**LOG, "client_recording_id": body["client_recording_id"]}
    for method_path, content, foreign in (("/capture/recordings", body, 409), (path, document, 404)):
        assert (await lab.world.client.post("/api/v1" + method_path, json=content)).status_code == 401
        assert (await stranger.call("POST", method_path, content, key=key())).status_code == foreign
        assert (await unbound.call("POST", method_path, content, device=person.device, key=key())).status_code == 403
    second = await lab.world.session(person.user)
    await second.register()
    assert (await second.call("POST", path, document, key=key())).status_code == 404
    assert (await second.call("POST", "/capture/recordings", {**body, "client_recording_id": str(uuid4())}, key=key())).status_code == 409
    # The API role reads its own rows only and cannot write around the functions.
    async with lab.pool.acquire() as c:
        for who, rows in ((person, 1), (stranger, 0)):
            async with c.transaction():
                await c.execute("select set_config('request.jwt.claims',$1,true)", json.dumps({"sub": who.user, "aal": "aal1"}))
                await c.execute("set local role egvox_api")
                assert await c.fetchval("select count(*) from public.capture_recordings where id=$1::uuid", recording["id"]) == rows
        with pytest.raises(asyncpg.InsufficientPrivilegeError):
            async with c.transaction():
                await c.execute("set local role egvox_api")
                await c.execute("update public.capture_recordings set state='ACCEPTED'")


def test_routes_match_the_contract():
    routes = {(m, r.path) for router in (recordings.router, uploads.router) for r in router.routes for m in r.methods}
    assert routes == {(m.upper(), p) for p, item in SPEC["paths"].items() for m, op in item.items() if op["x-phase"] in ("C4", "C5")
                      or p == "/capture/recordings/{id}"}
    assert {"slot_already_recorded", "reservation_expired"} <= set(SPEC["paths"]["/capture/recordings"]["post"]["responses"]["409"]["x-error-codes"])
    assert set(recordings.RecordingInput.model_fields) == set(SPEC["components"]["schemas"]["RecordingInput"]["properties"])
