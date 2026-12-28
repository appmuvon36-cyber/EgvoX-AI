"""Capture C5: upload sessions, server verification by the worker and the processing monitor. Synthetic files, storage in memory."""
import asyncio
import hashlib
import json
import shutil
import struct
import subprocess
from pathlib import Path
from uuid import uuid4

import asyncpg
import httpx
import pytest
import pytest_asyncio

from domains.capture import media_rules
from domains.capture.api import uploads
from domains.media.storage import ObjectInfo, ScanResult, StorageError
from shared.config import settings
from test_capture_devices import PACKAGES, URL, code, conforms, needs_db, world  # noqa: F401
from test_capture_recordings import prepared, send
from test_capture_tasks import key, lab  # noqa: F401
from workers import media_pipeline as mp

LINES = (PACKAGES / "json-schemas/capture/examples/recording-sidecar.jsonl").read_bytes().splitlines(keepends=True)
needs_ffmpeg = pytest.mark.skipif(not shutil.which("ffmpeg"), reason="ffmpeg is not installed")
sha = lambda data: hashlib.sha256(data).hexdigest()  # noqa: E731


def make_video(path: Path, *options, sound=False) -> bytes:
    audio = ["-f", "lavfi", "-i", "anullsrc=r=44100:cl=mono", "-c:a", "aac"] if sound else []
    subprocess.run(["ffmpeg", "-y", "-v", "error", "-f", "lavfi", "-i", f"testsrc=s=64x64:r=10:d=2,hue=h={uuid4().int % 360}", *audio, "-t", "2",
                    "-c:v", "libx264", "-g", "10", "-metadata:s:v", f"handler_name={uuid4().hex}",
                    "-movflags", "empty_moov+default_base_moof+frag_keyframe", *options, str(path)], check=True)
    return path.read_bytes()


def sidecar(client_id, *changes) -> bytes:
    lines = [json.loads(line) for line in LINES]
    lines[0]["client_recording_id"] = client_id
    for index, field, value in changes:
        lines[index][field] = value
    return b"".join(json.dumps(line).encode() + b"\n" for line in lines)


class Storage:
    """Private storage in memory. An object appears when the test uploads it."""
    objects: dict[str, bytes] = {}
    down = False

    def __init__(self, bucket=None):
        pass

    async def create_signed_upload(self, object_key):
        if Storage.down:
            raise httpx.ConnectError("offline")
        return "token-" + uuid4().hex

    async def info(self, object_key):
        if Storage.down:
            raise StorageError("offline")
        data = Storage.objects.get(object_key)
        return None if data is None else ObjectInfo(len(data), None)

    async def stream(self, object_key):
        if Storage.down or object_key not in Storage.objects:
            raise StorageError("object download failed (404)")
        yield Storage.objects[object_key]

    async def delete(self, object_keys):
        for object_key in object_keys:
            Storage.objects.pop(object_key, None)


class Desk:
    """One contributor with a registered recording, the storage and a worker with the production database role."""
    def __init__(self, lab, pool):  # noqa: F811
        self.lab, self.workers = lab, pool

    async def start(self, video, side=None, **body):
        self.person, self.wo, self.task, self.body = await prepared(self.lab)
        await self.lab.raw("""insert into public.organizations(id,kind,legal_name,country_code,registration_identifier,business_email,industry,contact_person,
          authorized_representative,business_purpose,terms_accepted_at,terms_version,verification_status,catalog_publishing_enabled,created_by)
          select w.organization_id,'vendor','Upload Test','ID',w.organization_id::text,'u@upload.test','data','A','A','c',now(),'v1','approved',true,$2::uuid
          from public.work_orders w where w.id=$1::uuid""", self.wo, self.lab.staff.user)
        await self.register(video, side, **body)
        return self

    async def register(self, video, side=None, **body):
        side = side or sidecar(self.body["client_recording_id"])
        self.files = {"video": video, "sidecar": side}
        r = await send(self.person, {**self.body, **body, "sidecar": {"sha256": sha(side), "size_bytes": len(side)}})
        assert r.status_code == 201, r.text
        self.id = r.json()["id"]

    def declared(self, kind):
        data = self.files[kind]
        return {"kind": kind, "mime_type": "video/mp4" if kind == "video" else "application/x-ndjson", "size_bytes": len(data), "sha256": sha(data)}

    async def open(self, kind, use=None, person=None, over=None):
        return await (person or self.person).call("POST", f"/capture/recordings/{self.id}/upload-session", {**self.declared(kind), **(over or {})}, key=use or key())

    async def complete(self, session, kind, use=None, person=None, **over):
        body = {"upload_session_id": session, "sha256": sha(self.files[kind]), "size_bytes": len(self.files[kind]), **over}
        return await (person or self.person).call("POST", f"/capture/recordings/{self.id}/complete", body, key=use or key())

    async def upload(self, kind, stored=None):
        r = await self.open(kind)
        assert r.status_code == 201, r.text
        session = r.json()
        Storage.objects[session["upload"]["metadata"]["objectName"]] = self.files[kind] if stored is None else stored
        done = await self.complete(session["id"], kind)
        assert done.status_code == 200, done.text
        return conforms("Recording", done.json()), session["id"]

    async def work(self):
        """Run the worker until the queue is empty."""
        ran = []
        while True:
            async with self.workers.acquire() as c, c.transaction():
                job = await mp.claim(c, uuid4())
            if not job:
                return ran
            try:
                await mp.run_job(self.workers, job, Storage())
                async with self.workers.acquire() as c:
                    await mp.finish(c, job)
                ran.append(job["job_type"])
            except mp.RetryLater as exc:
                async with self.workers.acquire() as c:
                    await mp.fail(c, job, str(exc))
                ran.append("failed")

    async def recording(self):
        items = conforms("RecordingPage", (await self.person.call("GET", "/capture/recordings")).json())["items"]
        return next(x for x in items if x["id"] == self.id)

    async def version(self):
        return await self.lab.pool.fetchrow("""select v.* from public.media_file_versions v join public.capture_recordings r on r.media_file_id=v.media_file_id
          where r.id=$1::uuid order by v.version desc limit 1""", self.id)


@pytest_asyncio.fixture
async def desk(lab, monkeypatch):  # noqa: F811
    Storage.objects, Storage.down = {}, False
    monkeypatch.setattr(uploads, "_storage", Storage)
    monkeypatch.setattr(settings, "supabase_anon_key", None)

    async def scan(chunks):
        data = b"".join([c async for c in chunks])
        return ScanResult(b"SYNTHETIC-MALWARE" not in data, None if b"SYNTHETIC-MALWARE" not in data else "Test")
    monkeypatch.setattr(mp, "clamd_scan", scan)
    await lab.pool.execute("update public.media_processing_jobs set status='cancelled',lease_owner=null,lease_expires_at=null where status not in ('succeeded','cancelled')")
    pool = await asyncpg.create_pool(URL, min_size=1, max_size=3, init=lambda c: c.execute("set role egvox_worker"))
    yield Desk(lab, pool)
    await pool.close()


# ----------------------------------------------------------------------------------------------------------------- uploads
@needs_db
@needs_ffmpeg
async def test_both_files_are_verified_before_the_recording_is_registered(desk, tmp_path):
    d = await desk.start(make_video(tmp_path / "v.mp4"))
    opened = await d.open("video")
    session = conforms("UploadSession", opened.json())
    assert session["upload"]["endpoint"].endswith("/upload/resumable/sign") and session["upload"]["metadata"]["cacheControl"] == "private, max-age=0"
    recording, _ = await d.upload("video")
    assert (recording["state"], recording["pending_uploads"], recording["sha256_verified"]) == ("UPLOADING", ["video", "sidecar"], False)
    assert await d.work() == ["validate"]
    recording = await d.recording()
    assert (recording["state"], recording["pending_uploads"]) == ("UPLOADING", ["sidecar"])
    recording, _ = await d.upload("sidecar")
    assert (recording["state"], recording["sha256_verified"]) == ("UPLOADED", False)
    assert await d.work() == ["capture_sidecar"]
    recording = await d.recording()
    assert (recording["state"], recording["pending_uploads"], recording["sha256_verified"], recording["reason_codes"]) == ("SERVER_REGISTERED", [], True, [])
    version = await d.version()
    assert (version["status"], version["scan_result"], version["duration_ms"], str(version["media_file_id"])) == ("human_review", "clean", 2000, recording["media_file_id"])
    assert (await d.person.call("GET", f"/capture/tasks/{d.task}")).json()["reservation"]["state"] == "SUBMITTED"
    assert await d.lab.pool.fetchval("select count(*) from public.capture_session_media where media_file_id=$1", version["media_file_id"]) == 1
    for kind in ("video", "sidecar"):
        assert code(await d.open(kind)) == (409, "recording_already_registered")


@needs_db
@needs_ffmpeg
async def test_the_other_order_and_repeats_create_one_file(desk, tmp_path):
    d = await desk.start(make_video(tmp_path / "v.mp4"))
    await d.upload("sidecar")
    assert await d.work() == ["capture_sidecar"]
    use, done = key(), key()
    sessions = await asyncio.gather(*(d.open("video", use) for _ in range(4)))
    assert {r.status_code for r in sessions} == {201} and len({r.json()["id"] for r in sessions}) == 1
    assert len({r.json()["upload"]["headers"]["x-signature"] for r in sessions}) == 4  # every answer carries a fresh token
    assert code(await d.open("video", use, over={"size_bytes": 1})) == (409, "idempotency_key_conflict")
    session = sessions[0].json()["id"]
    assert code(await d.complete(session, "video")) == (409, "upload_incomplete")
    Storage.objects[sessions[0].json()["upload"]["metadata"]["objectName"]] = d.files["video"]
    results = await asyncio.gather(*(d.complete(session, "video", k) for k in (done, done, key(), key())))
    assert {(r.status_code, r.json()["state"]) for r in results} == {(200, "UPLOADED")}
    assert code(await d.complete(session, "video", done, size_bytes=1)) == (409, "idempotency_key_conflict")
    assert await d.lab.pool.fetchval("""select count(*) from public.media_file_versions v join public.capture_recordings r on r.media_file_id=v.media_file_id
      where r.id=$1::uuid""", d.id) == 1
    assert await d.work() == ["validate"] and (await d.recording())["state"] == "SERVER_REGISTERED"


@needs_db
@needs_ffmpeg
async def test_a_changed_file_is_refused_and_can_be_sent_again(desk, tmp_path):
    d = await desk.start(make_video(tmp_path / "v.mp4"))
    await d.upload("sidecar")
    broken = bytearray(d.files["video"])
    broken[-1] ^= 1
    await d.upload("video", bytes(broken))
    await d.work()
    recording = await d.recording()
    assert (recording["state"], recording["reason_codes"], recording["pending_uploads"]) == ("CHECKSUM_MISMATCH", ["checksum_mismatch"], ["video"])
    await d.upload("video")
    await d.work()
    recording, version = await d.recording(), await d.version()
    assert (recording["state"], recording["reason_codes"], version["version"], version["status"]) == ("SERVER_REGISTERED", [], 2, "human_review")


@needs_db
async def test_a_changed_or_invalid_sidecar(desk):
    d = await desk.start(b"video")
    _, first = await d.upload("sidecar", sidecar(str(uuid4())))
    await d.work()
    assert (await d.recording())["state"] == "CHECKSUM_MISMATCH"
    assert await d.lab.pool.fetchval("select status from public.media_upload_sessions where id=$1::uuid", first) == "failed"
    await d.upload("sidecar")
    await d.work()
    assert (await d.recording())["pending_uploads"] == ["video"]
    for side in (sidecar(str(uuid4())), sidecar(str(uuid4()), (1, "latitude", 1)), b'{"type":"header"}\n', b"\n", b"x" * (mp.SIDECAR_LINE_BYTES + 5)):
        assert mp.sidecar_problem(write(side), "another") == "sidecar_invalid"
    d = await desk.start(b"video", sidecar(str(uuid4())))  # the hash is right but the file belongs to another recording
    await d.upload("video")
    await d.upload("sidecar")
    await d.lab.pool.execute("update public.media_processing_jobs set status='cancelled' where job_type='validate' and status='queued'")
    await d.work()
    recording, version = await d.recording(), await d.version()
    assert (recording["state"], recording["reason_codes"]) == ("REJECTED", ["sidecar_invalid"])
    assert (version["status"], version["retention_until"] is not None) == ("rejected", True)
    # The slot is free again for a new recording.
    d.body = {**d.body, "client_recording_id": str(uuid4())}
    await d.register(b"other")


def write(data, path=Path("/tmp") / f"egvox-sidecar-{uuid4().hex}"):
    path.write_bytes(data)
    return str(path)


@needs_db
@needs_ffmpeg
async def test_private_metadata_malware_and_audio_block_the_recording(desk, tmp_path):
    xmp = struct.pack(">I", 40) + b"uuid" + b"\xbe\x7a\xcf\xcb\x97\xa9\x42\xe8\x9c\x71\x99\x94\x91\xe3\xaf\xac" + b"GPSLatitude=1.23"
    cases = [(make_video(tmp_path / "gps.mp4", "-metadata", "location=+01.0000+002.0000/"), "POLICY_BLOCKED", "embedded_metadata"),
             (make_video(tmp_path / "note.mp4", "-metadata", "comment=-6.2000, 106.8000"), "POLICY_BLOCKED", "embedded_metadata"),
             (make_video(tmp_path / "xmp.mp4") + xmp, "POLICY_BLOCKED", "embedded_metadata"),
             (make_video(tmp_path / "sound.mp4", sound=True), "POLICY_BLOCKED", "audio_requirement_not_met"),
             (make_video(tmp_path / "bad.mp4") + struct.pack(">I", 25) + b"free" + b"SYNTHETIC-MALWARE", "POLICY_BLOCKED", "malware_detected"),
             (make_video(tmp_path / "ok.mp4")[:12] + b"nothing else", "REJECTED", "file_corrupt")]
    d = await desk.start(cases[0][0])
    for index, (video, state, reason) in enumerate(cases):
        if index:
            d.body = {**d.body, "client_recording_id": str(uuid4())}
            await d.register(video)
        waiting = (await d.open("sidecar")).json()["id"]
        await d.upload("video")
        await d.work()
        recording = await d.recording()
        assert (recording["state"], recording["reason_codes"]) == (state, [reason]), index
        assert (await d.version())["status"] == "rejected"
        assert await d.lab.pool.fetchval("select status from public.media_upload_sessions where id=$1::uuid", waiting) == "canceled"
        assert code(await d.open("sidecar")) == (409, "recording_already_registered")


@needs_db
@needs_ffmpeg
async def test_the_same_video_twice_is_flagged(desk, tmp_path):
    video = make_video(tmp_path / "v.mp4")
    for expected in ([], ["duplicate_content"]):
        d = await desk.start(video)
        await d.upload("video")
        await d.upload("sidecar")
        await d.work()
        recording = await d.recording()
        assert (recording["state"], recording["reason_codes"]) == ("SERVER_REGISTERED", expected)


@needs_db
async def test_what_refuses_an_upload(desk):
    d = await desk.start(b"video-bytes")
    for over in ({"kind": "audio"}, {"mime_type": "application/x-ndjson"}, {"mime_type": "video/webm"}, {"sha256": "x"}, {"size_bytes": 0},
                 {"size_bytes": 5_368_709_121}, {"object_key": "x"}):
        assert code(await d.open("video", over=over)) == (422, "VALIDATION_ERROR"), over
    assert code(await d.open("sidecar", over={"sha256": "a" * 64})) == (422, "VALIDATION_ERROR")
    session = (await d.open("video")).json()
    for over in ({"sha256": "a" * 64}, {"size_bytes": 1}):
        assert code(await d.complete(session["id"], "video", **over)) == (422, "checksum_mismatch")
    Storage.objects[session["upload"]["metadata"]["objectName"]] = b"short"
    assert code(await d.complete(session["id"], "video")) == (422, "checksum_mismatch")
    # Another account, another phone and a missing key.
    stranger, phone = await d.lab.contributor(), await d.lab.world.session(d.person.user)
    await phone.register()
    for other in (stranger, phone):
        assert (await d.open("video", person=other)).status_code == 404
        assert (await d.complete(session["id"], "video", person=other)).status_code == 404
    assert (await d.person.call("POST", f"/capture/recordings/{d.id}/upload-session", d.declared("video"))).status_code == 428
    # The Marketplace routes do not reach the session of a recording.
    for action in ("cancel", "complete"):
        assert (await d.person.call("POST", f"/media/upload-sessions/{session['id']}/{action}")).status_code == 404
    # A new session replaces the open one, and an ended key opens nothing.
    use = key()
    again = (await d.open("video", use)).json()
    assert again["id"] != session["id"] and code(await d.complete(session["id"], "video")) == (410, "upload_session_expired")
    await d.lab.raw("update public.media_upload_sessions set created_at=now()-interval '2 days',expires_at=now()-interval '1 minute' where id=$1::uuid", again["id"])
    assert code(await d.open("video", use)) == (409, "idempotency_key_conflict")
    assert code(await d.complete(again["id"], "video")) == (410, "upload_session_expired")
    Storage.down = True
    assert (await d.open("video")).status_code == 503
    assert await d.lab.pool.fetchval("select count(*) from public.media_upload_sessions where capture_recording_id=$1::uuid and status='created'", d.id) == 1
    Storage.down = False
    # No new token after the task was revoked or while the Work Order is not funded.
    await d.lab.raw("update public.work_orders set status='canceled' where id=$1::uuid", d.wo)
    assert (await d.open("video")).status_code == 403
    await d.lab.raw("update public.work_orders set status='active' where id=$1::uuid", d.wo)
    open_key = key()
    assert (await d.open("video", open_key)).status_code == 201
    assert (await d.lab.staff.call("POST", f"/admin/capture/tasks/{d.task}/revoke", {"reason": "Test revocation"})).status_code == 200
    assert (await d.open("video", open_key)).status_code == 403


@needs_db
async def test_marketplace_uploads_cannot_join_a_capture_recording(desk):
    d = await desk.start(b"video-bytes")
    recording, _ = await d.upload("video")
    async with d.lab.pool.acquire() as c:
        for sql, args in (
            ("""insert into public.media_file_versions(media_file_id,version,upload_session_id,bucket,object_key,original_filename,size_bytes,declared_sha256,uploaded_by)
              values($1::uuid,2,gen_random_uuid(),'media-raw-private','k','f',1,repeat('a',64),$2::uuid)""", (recording["media_file_id"], d.person.user)),
            ("insert into public.capture_session_media(session_id,media_file_id,linked_by) values($1::uuid,$2::uuid,$3::uuid)",
             (recording["capture_session_id"], recording["media_file_id"], d.person.user))):
            with pytest.raises(asyncpg.InsufficientPrivilegeError):
                async with c.transaction():
                    await c.execute("select set_config('request.jwt.claims',$1,true)", json.dumps({"sub": d.person.user, "aal": "aal1"}))
                    await c.execute("set local role egvox_api")
                    await c.execute(sql, *args)


@needs_db
@needs_ffmpeg
async def test_an_incomplete_recording_can_be_discarded(desk, tmp_path, monkeypatch):
    d = await desk.start(make_video(tmp_path / "v.mp4"))

    async def discard(reason="local_file_damaged", person=None):
        return await (person or d.person).call("POST", f"/capture/recordings/{d.id}/discard", {"reason": reason})
    for bad in ("other", None):
        assert (await discard(bad)).status_code == 422
    assert (await discard(person=await d.lab.contributor())).status_code == 404
    _, side = await d.upload("sidecar")
    waiting = (await d.open("video")).json()["id"]
    results = await asyncio.gather(*(discard() for _ in range(4)))
    assert {(r.status_code, r.json()["state"]) for r in results} == {(200, "DISCARDED_BY_USER")}
    assert conforms("Recording", results[0].json())["pending_uploads"] == []
    status = await d.lab.pool.fetch("select id::text,status from public.media_upload_sessions where capture_recording_id=$1::uuid", d.id)
    assert {r["id"]: r["status"] for r in status} == {side: "failed", waiting: "canceled"}
    audit = await d.lab.pool.fetch("select metadata->>'reason' r from public.audit_events where action='capture.recording_discarded' and target_id=$1::uuid", d.id)
    assert [a["r"] for a in audit] == ["local_file_damaged"]
    assert await d.work() == ["capture_sidecar"] and (await d.recording())["state"] == "DISCARDED_BY_USER"
    assert code(await d.open("video")) == (409, "recording_already_registered")
    # The slot takes a new recording. This one is discarded while the worker scans its video, and the late result changes nothing.
    d.body = {**d.body, "client_recording_id": str(uuid4())}
    await d.register(make_video(tmp_path / "w.mp4"))
    await d.upload("video")

    async def scan(chunks):
        assert (await discard("not_wanted")).status_code == 200
        return ScanResult(True, None)
    monkeypatch.setattr(mp, "clamd_scan", scan)
    assert await d.work() == ["validate"]
    version = await d.version()
    assert (version["status"], version["status_reason"], (await d.recording())["state"]) == ("rejected", "discarded", "DISCARDED_BY_USER")
    assert version["retention_until"] is not None
    # A complete recording stays.
    d.body = {**d.body, "client_recording_id": str(uuid4())}
    await d.register(b"video")
    await d.upload("video")
    await d.upload("sidecar")
    assert code(await discard()) == (409, "recording_not_discardable")


@needs_db
async def test_the_sidecar_is_deleted_with_the_video(desk):
    d = await desk.start(b"not a video")
    _, side = await d.upload("sidecar")
    await d.upload("video", b"not a vide0")
    await d.work()
    version = await d.version()
    assert (await d.recording())["state"] == "CHECKSUM_MISMATCH" and version["status"] == "rejected"
    await d.lab.pool.execute("update public.media_file_versions set retention_until=now()-interval '1 minute' where id=$1", version["id"])
    async with d.workers.acquire() as c:
        await mp.enqueue_due(c)
    assert "purge" in await d.work()
    recording = await d.recording()
    assert (recording["state"], recording["reason_codes"]) == ("PROCESSING_FAILED", ["files_deleted"])
    assert await d.lab.pool.fetchval("select status from public.media_upload_sessions where id=$1::uuid", side) == "failed"


# ----------------------------------------------------------------------------------------------------------------- monitor
@needs_db
async def test_staff_watch_the_queue_and_requeue_a_dead_job(desk):
    d = await desk.start(b"video")
    await d.upload("sidecar")
    job = await d.lab.pool.fetchval("update public.media_processing_jobs set max_attempts=1 where job_type='capture_sidecar' and status='queued' returning id::text")
    Storage.down = True
    assert await d.work() == ["failed"]
    Storage.down = False
    staff, path = d.lab.staff, f"/admin/capture/processing/jobs/{job}/requeue"
    page = conforms("ProcessingJobPage", (await staff.call("GET", "/admin/capture/processing?status=dead_letter&limit=1")).json())
    assert page["counts"]["dead_letter"] == 1 and page["counts"]["running"] == 0
    assert (page["items"][0]["id"], page["items"][0]["recording_id"], page["items"][0]["attempt_count"]) == (job, d.id, 1)
    assert (await d.recording())["state"] == "UPLOADING"  # a failure on our side never blames the contributor
    r = await staff.call("POST", path, {"reason": "Storage is back"})
    assert r.status_code == 202 and conforms("ProcessingJob", r.json())["status"] == "queued"
    assert code(await staff.call("POST", path, {"reason": "Storage is back"})) == (409, "job_not_requeueable")
    assert (await staff.call("POST", path, {"reason": "no"})).status_code == 422
    assert (await staff.call("POST", f"/admin/capture/processing/jobs/{uuid4()}/requeue", {"reason": "Storage is back"})).status_code == 404
    assert await d.work() == ["capture_sidecar"] and (await d.recording())["pending_uploads"] == ["video"]
    assert await d.lab.pool.fetchval("select metadata->>'reason' from public.audit_events where action='capture.job_requeued' and target_id=$1::uuid", job) == "Storage is back"
    first = (await staff.call("GET", "/admin/capture/processing?limit=1")).json()
    second = (await staff.call("GET", f"/admin/capture/processing?limit=1&cursor={first['next_cursor']}")).json()
    assert first["items"][0]["id"] != second["items"][0]["id"]
    for method, url, body in (("GET", "/admin/capture/processing", None), ("POST", path, {"reason": "Not allowed"})):
        assert (await d.person.call(method, url, body)).status_code == 403
        assert (await d.lab.world.client.request(method, "/api/v1" + url, json=body)).status_code == 401


@needs_db
async def test_recordings_are_listed_for_their_owner_only(desk):
    d = await desk.start(b"video")
    first = d.id
    person, _, _, body = await prepared(d.lab)
    assert (await person.call("GET", "/capture/recordings")).json() == {"items": [], "next_cursor": None}
    assert (await send(person, body)).status_code == 201
    mine = (await d.person.call("GET", "/capture/recordings?state=CREATED")).json()
    assert [x["id"] for x in mine["items"]] == [first] and (await d.person.call("GET", "/capture/recordings?state=ACCEPTED")).json()["items"] == []
    assert (await d.person.call("GET", "/capture/recordings?state=UNKNOWN")).status_code == 422
    assert (await d.lab.world.client.get("/api/v1/capture/recordings")).status_code == 401


# -------------------------------------------------------------------------------------------------------------- file rules
def box(kind, content=b""):
    return struct.pack(">I", 8 + len(content)) + kind + content


@pytest.mark.parametrize("data, expected", [
    (box(b"ftyp", b"isom") + box(b"moov", box(b"trak") + box(b"udta", b"\0\0\0\0")) + box(b"mdat", b"x"), None),
    (box(b"ftyp") + struct.pack(">I", 0) + b"mdat" + b"rest", None),
    (box(b"ftyp") + box(b"moov", box(b"trak", box(b"uuid", b"x" * 16))), "embedded_metadata"),
    (box(b"ftyp") + box(b"moov", box(b"udta", box(b"\xa9xyz", b"+1+2/"))), "embedded_metadata"),
    (box(b"ftyp") + box(b"moov", box(b"udta", box(b"XMP_", b"x"))), "embedded_metadata"),
    (box(b"ftyp") + box(b"meta", b"x"), "embedded_metadata"),
    (box(b"ftyp") + struct.pack(">I", 99) + b"mdat", "file_corrupt"),
    (box(b"ftyp") + b"\0\0", "file_corrupt"),
])
def test_box_rules(tmp_path, data, expected):
    path = tmp_path / "f.mp4"
    path.write_bytes(data)
    assert media_rules.box_problem(str(path)) == expected


def test_track_rules():
    video = {"codec_type": "video", "tags": {"handler_name": "VideoHandle", "language": "und"}}
    assert media_rules.track_problem({"streams": [video], "format": {"tags": {"com.android.version": "16"}}}, False) is None
    assert media_rules.track_problem({"streams": [video, {"codec_type": "audio"}]}, True) is None
    for probe, reason in (({"streams": [video, {"codec_type": "audio"}]}, "audio_requirement_not_met"),
                          ({"streams": [video, {"codec_type": "data", "codec_tag_string": "mebx"}]}, "embedded_metadata"),
                          ({"streams": [video, video]}, "embedded_metadata"),
                          ({"streams": [video], "format": {"tags": {"comment": "x"}}}, "embedded_metadata"),
                          ({"streams": [{"codec_type": "video", "tags": {"handler_name": "-6.2000 106.8166"}}]}, "embedded_metadata")):
        assert media_rules.track_problem(probe, False) == reason
