"""Capture C6: model files, signed bundles, revocation and what a phone may download. Synthetic bytes, storage in memory."""
import copy
import hashlib
import json
from uuid import uuid4

import asyncpg
import pytest
import pytest_asyncio

from domains.capture.api import models, uploads
from domains.capture.contracts import open_envelope
from domains.capture.schemas import document_issues
from domains.media import storage as media_storage
from domains.media.storage import ObjectInfo, StorageError
from shared.config import settings
from test_capture_devices import PACKAGES, code, conforms, needs_db, world  # noqa: F401
from test_capture_openapi import SPEC
from test_capture_tasks import KEY_ID, PUBLIC, lab, reserve  # noqa: F401

EXAMPLE = json.loads((PACKAGES / "json-schemas/capture/examples/model-bundle-manifest.json").read_text())
FILES, BUNDLES, REVOCATIONS = "/admin/capture/model-files", "/admin/capture/model-bundles", "/admin/capture/model-revocations"


class Storage:
    objects: dict[str, bytes] = {}
    down = False

    def __init__(self, bucket):
        assert bucket == "capture-models-private"

    def _up(self):
        if Storage.down:
            raise StorageError("offline")

    async def create_signed_upload(self, object_key):
        self._up()
        assert object_key not in Storage.objects  # storage refuses a second upload to a key
        return "token-" + uuid4().hex

    async def info(self, object_key):
        self._up()
        data = Storage.objects.get(object_key)
        return None if data is None else ObjectInfo(len(data), None)

    async def stream(self, object_key):
        self._up()
        for i in range(0, len(Storage.objects[object_key]), 7):
            yield Storage.objects[object_key][i:i + 7]

    async def delete(self, object_keys):
        for object_key in object_keys:
            Storage.objects.pop(object_key, None)

    async def signed_download_url(self, object_key, expires_in, filename):
        self._up()
        return f"https://storage.test/{object_key}?token=t&expires={expires_in}"


@pytest_asyncio.fixture
async def shop(lab, monkeypatch):  # noqa: F811
    monkeypatch.setattr(uploads, "MediaStorage", Storage)
    Storage.objects, Storage.down = {}, False
    return lab


def declared(data, format="tflite"):
    return {"sha256": hashlib.sha256(data).hexdigest(), "size_bytes": len(data), "format": format}


async def stored(shop, data, format="tflite"):
    """Register, upload and verify one file."""
    r = await shop.staff.call("POST", FILES, declared(data, format))
    assert r.status_code == 200, r.text
    Storage.objects[r.json()["upload"]["metadata"]["objectName"]] = data
    r = await shop.staff.call("POST", f"{FILES}/{r.json()['sha256']}/complete")
    assert r.status_code == 200 and r.json()["status"] == "verified", r.text
    return declared(data, format)


def bundle_input(*files, **over):
    """One Android model per file, each with another role."""
    manifest = {**copy.deepcopy(EXAMPLE), "bundle_version_id": str(uuid4()), "bundle_key": f"test-{uuid4()}", **over}
    manifest["models"] = [{**copy.deepcopy(EXAMPLE["models"][0]), "model_version_id": str(uuid4()), "role": role, "files": [{"name": "main", **f}]}
                          for role, f in zip(("objects", "hands"), files)]
    return {"manifest": manifest, "provenance": [{"model_version_id": m["model_version_id"], "source": "Synthetic", "license": "None",
                                                  "rights_reference": "Test"} for m in manifest["models"]]}


async def published(shop, *files):
    body = bundle_input(*files)
    r = await shop.staff.call("POST", BUNDLES, body)
    assert r.status_code == 201, r.text
    r = await shop.staff.call("POST", f"{BUNDLES}/{r.json()['id']}/publish")
    assert r.status_code == 200, r.text
    return conforms("AdminModelBundle", r.json())


async def refused(shop, bundle_id):
    r = await shop.staff.call("POST", f"{BUNDLES}/{bundle_id}/publish")
    assert code(r) == (422, "model_bundle_invalid"), r.text
    return [(i["path"], i["rule"]) for i in r.json()["error"]["details"]["issues"]]


async def revoke(shop, version_id, reason="Synthetic reason"):
    return await shop.staff.call("POST", REVOCATIONS, {"version_id": version_id, "reason": reason})


async def task_with(shop, bundle_id):
    """A held slot whose profile names the bundle. No profile with detection can be published yet, so the row is changed directly."""
    person, _, task = await shop.ready()
    await shop.raw("""update public.capture_profile_versions p set profile=jsonb_set(p.profile,'{detection}',p.profile->'detection'||$2::jsonb)
      from public.capture_tasks t where t.profile_version_id=p.id and t.id=$1::uuid""", task,
      json.dumps({"enabled": True, "model_version_id": bundle_id, "evaluation_report_id": str(uuid4()), "sample_hz": 5, "max_result_gap_ms": 500,
                  "required_objects": [{"key": "target_component", "grace_ms": 1, "missing_threshold_ms": 2, "recovery_ms": 1, "min_confidence_permille": 1}]}))
    profile = json.loads(await shop.pool.fetchval("""select p.profile from public.capture_profile_versions p join public.capture_tasks t
      on t.profile_version_id=p.id where t.id=$1::uuid""", task))
    assert document_issues("capture-profile", profile) == []
    await reserve(person, task)
    r = await person.call("POST", f"/capture/tasks/{task}/consent", shop.consent())
    assert r.status_code == 200, r.text
    return person, task


# --------------------------------------------------------------------------------------------------------------- files
@needs_db
async def test_a_file_counts_only_after_the_server_has_read_it(shop):
    data = uuid4().bytes * 3
    body = declared(data)
    first = conforms("AdminModelFile", (await shop.staff.call("POST", FILES, body)).json())
    name = first["upload"]["metadata"]["objectName"]
    assert (first["status"], first["verified_at"], name) == ("pending", None, f"models/{body['sha256']}")
    assert first["upload"]["metadata"]["bucketName"] == "capture-models-private" and first["upload"]["metadata"]["cacheControl"] == "private, max-age=0"
    again = (await shop.staff.call("POST", FILES, body)).json()
    assert again["upload"]["headers"]["x-signature"] != first["upload"]["headers"]["x-signature"] and again["created_at"] == first["created_at"]
    for other in ({"size_bytes": 1}, {"format": "task"}):
        assert code(await shop.staff.call("POST", FILES, {**body, **other})) == (409, "model_file_conflict")
    complete = f"{FILES}/{body['sha256']}/complete"
    assert code(await shop.staff.call("POST", complete)) == (409, "upload_incomplete")
    for wrong in (b"x" * len(data), data + b"x"):
        Storage.objects[name] = wrong
        assert code(await shop.staff.call("POST", complete)) == (422, "checksum_mismatch")
        assert name not in Storage.objects
    Storage.objects[name] = data
    done = [conforms("AdminModelFile", (await shop.staff.call("POST", complete)).json()) for _ in range(2)]
    assert done[0] == done[1] and done[0]["status"] == "verified" and done[0]["upload"] is None
    assert (await shop.staff.call("POST", FILES, body)).json() == done[0]
    page = conforms("AdminModelFilePage", (await shop.staff.call("GET", f"{FILES}?limit=1")).json())
    assert page["items"] == [done[0]]
    actions = await shop.pool.fetch("select action from public.audit_events where metadata->>'sha256'=$1 order by created_at,action", body["sha256"])
    assert [a["action"] for a in actions] == ["capture.model_file_registered", "capture.model_file_verified"]


@needs_db
async def test_an_uploaded_file_without_its_check_is_checked_when_it_is_registered_again(shop):
    data = uuid4().bytes
    name = (await shop.staff.call("POST", FILES, declared(data))).json()["upload"]["metadata"]["objectName"]
    Storage.objects[name] = b"y" * len(data)
    assert (await shop.staff.call("POST", FILES, declared(data))).json()["upload"] is not None and name not in Storage.objects
    Storage.objects[name] = data
    r = (await shop.staff.call("POST", FILES, declared(data))).json()
    assert r["status"] == "verified" and r["upload"] is None


@needs_db
async def test_two_checks_of_one_file_never_run_together_and_storage_may_be_down(shop):
    data = uuid4().bytes
    body = declared(data)
    await shop.staff.call("POST", FILES, body)
    Storage.objects[f"models/{body['sha256']}"] = data
    async with shop.pool.acquire() as c, c.transaction():
        await c.execute("select pg_advisory_xact_lock(hashtextextended('capture_model_file:'||$1,0))", body["sha256"])
        assert code(await shop.staff.call("POST", f"{FILES}/{body['sha256']}/complete")) == (409, "upload_incomplete")
    Storage.down = True
    assert (await shop.staff.call("POST", f"{FILES}/{body['sha256']}/complete")).status_code == 503
    assert (await shop.staff.call("POST", FILES, declared(uuid4().bytes))).status_code == 503
    Storage.down = False
    assert (await shop.staff.call("POST", f"{FILES}/{body['sha256']}/complete")).json()["status"] == "verified"


# ------------------------------------------------------------------------------------------------------------- bundles
@needs_db
async def test_a_bundle_is_edited_as_a_draft_and_frozen_when_signed(shop):
    body = bundle_input(await stored(shop, uuid4().bytes))
    bundle_id = body["manifest"]["bundle_version_id"]
    draft = conforms("AdminModelBundle", (await shop.staff.call("POST", BUNDLES, body)).json())
    assert (draft["id"], draft["status"], draft["sha256"], draft["provenance"]) == (bundle_id, "draft", None, body["provenance"])
    path = f"{BUNDLES}/{bundle_id}"
    assert code(await shop.staff.call("POST", BUNDLES, body)) == (422, "VALIDATION_ERROR")
    same_version = bundle_input(**{k: body["manifest"][k] for k in ("bundle_key", "version")})
    same_version["manifest"]["models"] = body["manifest"]["models"]
    assert code(await shop.staff.call("POST", BUNDLES, {**same_version, "provenance": []})) == (422, "VALIDATION_ERROR")
    other = bundle_input({**declared(b"z")})
    assert code(await shop.staff.call("PUT", path, other)) == (422, "VALIDATION_ERROR")
    assert (await shop.staff.call("PUT", f"{BUNDLES}/{other['manifest']['bundle_version_id']}", other)).status_code == 404
    for change in ({"unknown": 1}, {"version": 1.0}, {"models": body["manifest"]["models"] * 2}):
        assert code(await shop.staff.call("PUT", path, {**body, "manifest": {**body["manifest"], **change}})) == (422, "VALIDATION_ERROR"), change
    for provenance in (body["provenance"] * 2, [{**body["provenance"][0], "model_version_id": str(uuid4())}]):
        assert code(await shop.staff.call("PUT", path, {**body, "provenance": provenance})) == (422, "VALIDATION_ERROR")
    body["manifest"]["version"] = 2
    assert (await shop.staff.call("PUT", path, body)).json()["manifest"]["version"] == 2
    done = conforms("AdminModelBundle", (await shop.staff.call("POST", f"{path}/publish")).json())
    assert done["status"] == "published" and done["key_id"] == KEY_ID and done["published_at"]
    envelope = json.loads(await shop.pool.fetchval("select envelope from public.capture_model_bundles where id=$1::uuid", bundle_id))
    assert open_envelope(envelope, PUBLIC, "model_bundle_manifest") == body["manifest"] and envelope["sha256"] == done["sha256"]
    for call in (("PUT", path, body), ("POST", f"{path}/publish", None)):
        assert code(await shop.staff.call(*call)) == (409, "model_bundle_immutable")
    assert conforms("AdminModelBundlePage", (await shop.staff.call("GET", f"{BUNDLES}?limit=1")).json())["items"] == [done]
    actions = await shop.pool.fetch("select action from public.audit_events where target_id=$1::uuid order by created_at", bundle_id)
    assert [a["action"] for a in actions] == ["capture.model_bundle_created", "capture.model_bundle_updated", "capture.model_bundle_published"]


@needs_db
async def test_publishing_names_every_problem(shop, monkeypatch):
    good, pending = await stored(shop, uuid4().bytes), declared(uuid4().bytes)
    await shop.staff.call("POST", FILES, pending)
    body = bundle_input({**good, "size_bytes": good["size_bytes"] + 1}, pending)
    body["provenance"].pop()
    bundle_id = (await shop.staff.call("POST", BUNDLES, body)).json()["id"]
    assert await refused(shop, bundle_id) == [("/models/0/files/0", "file_mismatch"), ("/models/1/files/0", "file_not_verified"),
                                              ("/models/1/model_version_id", "provenance_missing")]
    # A published model version keeps its content; an unchanged one may be used again.
    first = await published(shop, good)
    model = first["manifest"]["models"][0]
    for change, expected in (({}, None), ({"decoder": "other_v1"}, [("/models/0", "model_version_changed")])):
        reuse = bundle_input(good)
        reuse["manifest"]["models"][0] = {**model, **change}
        reuse["provenance"][0]["model_version_id"] = model["model_version_id"]
        reuse_id = (await shop.staff.call("POST", BUNDLES, reuse)).json()["id"]
        if expected:
            assert await refused(shop, reuse_id) == expected
        else:
            assert (await shop.staff.call("POST", f"{BUNDLES}/{reuse_id}/publish")).status_code == 200
    # A revoked draft or model can never be published.
    draft = bundle_input(good)
    draft_id = (await shop.staff.call("POST", BUNDLES, draft)).json()["id"]
    with monkeypatch.context() as m:
        m.setattr(settings, "capture_signing_private_key", None)
        assert code(await shop.staff.call("POST", f"{BUNDLES}/{draft_id}/publish")) == (503, "signing_unavailable")
    assert (await revoke(shop, draft["manifest"]["models"][0]["model_version_id"])).json()["kind"] == "model"
    assert (await revoke(shop, draft_id)).json()["kind"] == "bundle"
    assert await refused(shop, draft_id) == [("/bundle_version_id", "version_revoked"), ("/models/0/model_version_id", "version_revoked")]


# --------------------------------------------------------------------------------------------------- phones and revocation
@needs_db
async def test_a_phone_gets_the_signed_bundle_and_only_its_files(shop):
    one, two, unrelated = [await stored(shop, uuid4().bytes) for _ in range(3)]
    bundle = await published(shop, one, two)
    await published(shop, unrelated)
    person, task = await task_with(shop, bundle["id"])
    other, _ = await task_with(shop, str(uuid4()))
    received = conforms("Bundle", (await person.call("GET", f"/capture/tasks/{task}/bundle")).json())
    manifest = open_envelope(received["manifest"], PUBLIC, "task_bundle_manifest")
    assert manifest["models"] == [{"version_id": bundle["id"], "sha256": bundle["sha256"]}]
    assert [open_envelope(e, PUBLIC, "model_bundle_manifest") for e in received["models"]] == [bundle["manifest"]]
    path = "/capture/model-files/"
    file = conforms("ModelFile", (await person.call("GET", path + one["sha256"])).json())
    assert (file["sha256"], file["size_bytes"]) == (one["sha256"], one["size_bytes"]) and f"models/{one['sha256']}" in file["url"]
    for who, sha256 in ((person, unrelated["sha256"]), (person, "0" * 64), (other, one["sha256"])):
        assert (await who.call("GET", path + sha256)).status_code == 404
    assert (await person.call("GET", path + "nope")).status_code == 422
    Storage.down = True
    assert (await person.call("GET", path + one["sha256"])).status_code == 503
    Storage.down = False

    # One revoked model: its file is gone, the other one stays. The bundle itself is still sent; the app skips that model.
    version = bundle["manifest"]["models"][0]["model_version_id"]
    first = conforms("AdminModelRevocation", (await revoke(shop, version, "First reason")).json())
    assert (await revoke(shop, version, "Second reason")).json() == first and first["reason"] == "First reason"
    assert code(await person.call("GET", path + one["sha256"])) == (410, "model_revoked")
    assert (await person.call("GET", path + two["sha256"])).status_code == 200
    assert len((await person.call("GET", f"/capture/tasks/{task}/bundle")).json()["models"]) == 1
    # The whole bundle revoked: nothing is left, and the task still works without detection.
    assert (await revoke(shop, bundle["id"])).status_code == 200
    assert code(await person.call("GET", path + two["sha256"])) == (410, "model_revoked")
    received = (await person.call("GET", f"/capture/tasks/{task}/bundle")).json()
    assert received["models"] == [] == open_envelope(received["manifest"], PUBLIC, "task_bundle_manifest")["models"]

    listed = conforms("ModelRevocations", (await person.call("GET", "/capture/model-revocations")).json())
    assert {version, bundle["id"]} <= set(listed["revoked"]) and "reason" not in json.dumps(listed)
    page = conforms("AdminModelRevocationPage", (await shop.staff.call("GET", f"{REVOCATIONS}?limit=2")).json())
    assert [r["version_id"] for r in page["items"]] == [bundle["id"], version]
    assert next(b for b in (await shop.staff.call("GET", BUNDLES)).json()["items"] if b["id"] == bundle["id"])["revoked_at"]
    assert (await revoke(shop, str(uuid4()))).status_code == 404
    assert code(await revoke(shop, version, "  ")) == (422, "VALIDATION_ERROR")
    assert await shop.pool.fetchval("select count(*) from public.audit_events where action='capture.model_revoked' and target_id=$1::uuid", version) == 1


@needs_db
async def test_files_need_a_live_slot_enabled_detection_and_a_trusted_key(shop, monkeypatch):
    file = await stored(shop, uuid4().bytes)
    bundle = await published(shop, file)
    person, task = await task_with(shop, bundle["id"])
    path = f"/capture/model-files/{file['sha256']}"
    assert (await person.call("GET", path)).status_code == 200
    with monkeypatch.context() as m:
        # The bundle signed with a revoked key is left out. The same key signed the profile here, so look at the function alone.
        m.setattr(settings, "capture_signing_key_id", "cap-202701-01")
        m.setattr(settings, "capture_signing_private_key", "22" * 32)
        await shop.raw("""update public.capture_profile_versions p set key_id='cap-202701-01' from public.capture_tasks t
          where t.profile_version_id=p.id and t.id=$1::uuid""", task)
        m.setattr(settings, "capture_revoked_key_ids", KEY_ID)
        assert (await person.call("GET", f"/capture/tasks/{task}/bundle")).json()["models"] == []
    changes = (("capture_profile_versions", "profile=jsonb_set(profile,'{detection,enabled}','false')", "id=(select profile_version_id from public.capture_tasks where id=$1::uuid)"),
               ("capture_task_reservations", "state='SUBMITTED'", "task_id=$1::uuid"),
               ("capture_task_reservations", "expires_at=now(),created_at=now()-interval '1 day'", "task_id=$1::uuid"),
               ("capture_tasks", "state='revoked',revoked_at=now(),revoked_by=created_by,revoke_reason='Synthetic'", "id=$1::uuid"))
    for table, change, where in changes:
        before = await shop.pool.fetchrow(f"select * from public.{table} where {where}", task)
        await shop.raw(f"update public.{table} set {change} where {where}", task)
        assert (await person.call("GET", path)).status_code == 404, change
        columns = [c for c in ("profile", "state", "expires_at", "created_at", "revoked_at", "revoked_by", "revoke_reason") if c in before]
        await shop.raw(f"update public.{table} set {','.join(f'{c}=${i}' for i, c in enumerate(columns, 2))} where {where}", task, *(before[c] for c in columns))
        assert (await person.call("GET", path)).status_code == 200, change


# ----------------------------------------------------------------------------------------------- authorization matrix
def matrix(sha256="0" * 64, bundle_id="x", body=None):
    return {
        ("GET", "/capture/model-files/{sha256}"): (f"/capture/model-files/{sha256}", None),
        ("GET", "/capture/model-revocations"): ("/capture/model-revocations", None),
        ("GET", FILES): (FILES, None), ("POST", FILES): (FILES, declared(b"m")),
        ("POST", FILES + "/{sha256}/complete"): (f"{FILES}/{sha256}/complete", None),
        ("GET", BUNDLES): (BUNDLES, None), ("POST", BUNDLES): (BUNDLES, body), ("PUT", BUNDLES + "/{id}"): (f"{BUNDLES}/{bundle_id}", body),
        ("POST", BUNDLES + "/{id}/publish"): (f"{BUNDLES}/{bundle_id}/publish", None),
        ("GET", REVOCATIONS): (REVOCATIONS, None), ("POST", REVOCATIONS): (REVOCATIONS, {"version_id": bundle_id, "reason": "Not allowed"}),
    }


def test_the_matrix_covers_every_route_and_the_contract():
    routes = {(m, r.path) for r in models.router.routes for m in r.methods}
    assert routes == set(matrix()) == {(m.upper(), p) for p, item in SPEC["paths"].items() for m, op in item.items() if op["x-phase"] == "C6"}


@needs_db
async def test_denials_for_every_route(shop):
    file, world = await stored(shop, uuid4().bytes), shop.world  # noqa: F811
    body = bundle_input(file)
    bundle_id = (await shop.staff.call("POST", BUNDLES, body)).json()["id"]
    owner, reviewer = await shop.contributor(), await world.session(staff="qa_reviewer")
    no_mfa = await world.session(staff="data_operations", mfa=False)
    unbound = await world.session(owner.user)
    for (method, template), (path, payload) in matrix(file["sha256"], bundle_id, body).items():
        where = f"{method} {template}"
        assert (await world.client.request(method, "/api/v1" + path, json=payload)).status_code == 401, where
        if template.startswith("/admin/"):
            for person in (owner, reviewer, no_mfa):
                assert (await person.call(method, path, payload)).status_code == 403, where
        else:
            assert (await unbound.call(method, path, payload, device=owner.device)).status_code == 403, where
    assert await shop.pool.fetchval("select status from public.capture_model_bundles where id=$1::uuid", bundle_id) == "draft"
    # The database refuses the same, whatever the API does.
    for statement in ("select public.revoke_capture_model($1::uuid,'Not allowed')", "select public.capture_model_bundle_issues($1::uuid)"):
        async with shop.pool.acquire() as c, c.transaction():
            await c.execute("select set_config('request.jwt.claims',$1,true)", json.dumps({"sub": no_mfa.user, "aal": "aal1"}))
            with pytest.raises(asyncpg.InsufficientPrivilegeError):
                await c.execute(statement, bundle_id)


def test_storage_keeps_the_buckets_apart(monkeypatch):
    monkeypatch.setattr(settings, "supabase_url", "https://x.supabase.co")
    monkeypatch.setattr(settings, "supabase_service_role_key", "k")
    assert media_storage.MediaStorage().bucket == "media-raw-private" and media_storage.MediaStorage(models.BUCKET).bucket == "capture-models-private"
    assert media_storage.public_upload_contract("t", "o", "m")["metadata"]["bucketName"] == "media-raw-private"
