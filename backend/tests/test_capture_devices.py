"""Capture C2 device API against a real, disposable database (SEC-API-1 to 5, 8, 10).

Runs when CAPTURE_TEST_DATABASE_URL points to a local database with every migration applied; CI sets it. The rows stay in that
database. Provider calls are replaced, so no network is used.
"""
import json
import os
import re
import time
from pathlib import Path
from uuid import uuid4

import asyncpg
import httpx
import jwt
import pytest
import pytest_asyncio
import yaml
from jsonschema import Draft202012Validator
from referencing import Registry, Resource

os.environ.setdefault("DATABASE_URL", "postgresql://localhost/egvox_unused")
os.environ.setdefault("SUPABASE_URL", "http://local.test")

from app.main import app, require_restricted_login  # noqa: E402
from domains.capture import attestation  # noqa: E402
from domains.capture.api import devices, phone_models  # noqa: E402
from shared.config import settings  # noqa: E402

URL = os.environ.get("CAPTURE_TEST_DATABASE_URL", "")
LOCAL = bool(re.search(r"@(127\.0\.0\.1|localhost)(:\d+)?/", URL))
needs_db = pytest.mark.skipif(not LOCAL, reason="CAPTURE_TEST_DATABASE_URL is not a local database")
SECRET = "test-only-hs256-secret-of-sufficient-length"
PACKAGES = Path(__file__).resolve().parents[2] / "packages"
SPEC = yaml.safe_load((PACKAGES / "api-contracts/capture/openapi-c2-c5.draft.yaml").read_text())
SCHEMAS = {p.name: json.loads(p.read_text()) for p in sorted((PACKAGES / "json-schemas/capture").glob("*.schema.json"))}


def conforms(name, value):
    def refs(node):
        if isinstance(node, dict):
            return {k: refs(v) if k != "$ref" else "urn:api" + v if v.startswith("#") else v.replace(
                "../../json-schemas/capture/", "https://schemas.egvox.com/capture/1.0/") for k, v in node.items()}
        return [refs(x) for x in node] if isinstance(node, list) else node
    api = {"$schema": "https://json-schema.org/draft/2020-12/schema", "components": refs(SPEC["components"])}
    registry = Registry().with_resources([("urn:api", Resource.from_contents(api)),
                                          *((s["$id"], Resource.from_contents(s)) for s in SCHEMAS.values())])
    Draft202012Validator({"$ref": f"urn:api#/components/schemas/{name}"}, registry=registry).validate(value)
    return value


class World:
    def __init__(self, pool, client):
        self.pool, self.client = pool, client

    async def session(self, user=None, staff=None, mfa=True):
        """A signed-in session; creates the account when none is given."""
        sid = str(uuid4())
        if user is None:
            user = str(uuid4())
            await self.pool.execute("insert into auth.users(id,email) values($1::uuid,$2)", user, f"{user}@c2.test")
            if staff:
                await self.pool.execute("insert into public.user_role_assignments(user_id,role_id,status) values($1::uuid,$2,'active')", user, staff)
        await self.pool.execute("insert into auth.sessions(id,user_id) values($1::uuid,$2::uuid)", sid, user)
        await self.pool.execute("insert into auth.refresh_tokens(token,user_id,session_id,revoked) values($1,$2,$3::uuid,false)", sid, user, sid)
        now = int(time.time())
        claims = {"sub": user, "session_id": sid, "role": "authenticated", "aud": "authenticated", "iss": settings.issuer, "iat": now,
                  "exp": now + 600, "email": f"{user}@c2.test", "aal": "aal2" if staff and mfa else "aal1",
                  "amr": [{"method": "totp", "timestamp": now}] if staff and mfa else []}
        return Session(self, user, sid, jwt.encode(claims, SECRET, algorithm="HS256"))


class Session:
    def __init__(self, world, user, sid, token):
        self.world, self.user, self.sid, self.token, self.device = world, user, sid, token, None

    async def call(self, method, path, body=None, device=None, key=None):
        headers = {"Authorization": f"Bearer {self.token}", **({"Idempotency-Key": key} if key else {})}
        if device or self.device:
            headers["X-Egvox-Device-Id"] = device or self.device
        return await self.world.client.request(method, "/api/v1" + path, json=body, headers=headers)

    async def register(self, install=None, **over):
        r = await self.call("POST", "/capture/devices", device_body(install, **over))
        if r.status_code == 200:
            self.device = r.json()["id"]
        return r


def device_body(install=None, **over):
    return {"install_id": install or str(uuid4()), "platform": "android", "model": "Test Phone", "os_version": "16", "app_version": "0.1.0",
            "capabilities": {"video_modes": [{"width": 1920, "height": 1080, "fps": 30, "codec": "hevc"}], "imu": True, "accelerators": ["gpu"]}, **over}


METRICS = {"metrics": [{"name": "camera_start_ms", "value": 210, "at": "2026-12-28T01:02:03.004Z"},
                       {"name": "camera_start_ms", "value": 190, "at": "2026-12-28T01:02:04.004Z"}]}


def code(r):
    return r.status_code, r.json()["error"]["code"]


@pytest_asyncio.fixture
async def world(monkeypatch):
    monkeypatch.setattr(settings, "supabase_url", "http://local.test")  # another module may have loaded the settings first
    monkeypatch.setattr(settings, "supabase_jwt_secret", SECRET)
    monkeypatch.setattr(settings, "capture_android_package_name", None)
    monkeypatch.setattr(settings, "app_attest_app_id", None)
    pool = await asyncpg.create_pool(URL, min_size=1, max_size=3)
    # The API uses the same login as production (created there by hand), so missing grants show up here. The password is for this disposable database.
    await pool.execute("""do $$ begin
      if not exists(select 1 from pg_roles where rolname='egvox_app') then create role egvox_app login noinherit; end if; end $$;
      grant egvox_api,egvox_worker,egvox_payments to egvox_app;
      alter role egvox_app password 'local-test-only'""")
    app.state.pool = await asyncpg.create_pool(URL, user="egvox_app", password="local-test-only", min_size=1, max_size=10)
    async with httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url="http://api.test") as client:
        yield World(pool, client)
    await app.state.pool.close()
    del app.state.pool
    await pool.close()


@needs_db
async def test_startup_accepts_only_a_login_bound_by_rls(world):
    await require_restricted_login(app.state.pool)
    with pytest.raises(RuntimeError, match="egvox_app"):
        await require_restricted_login(world.pool)


# ------------------------------------------------------------------------------------------------------ registration
@needs_db
async def test_registration_is_idempotent_and_matches_the_contract(world):
    a = await world.session()
    first = conforms("Device", (await a.register()).json())
    again = await a.register(first["install_id"], app_version="0.2.0")
    assert again.status_code == 200 and again.json()["id"] == first["id"] and again.json()["app_version"] == "0.2.0"
    page = conforms("DevicePage", (await a.call("GET", "/capture/devices")).json())
    assert [d["id"] for d in page["items"]] == [first["id"]] and page["next_cursor"] is None


@needs_db
async def test_install_id_belongs_to_one_account_only(world):
    a, b = await world.session(), await world.session()
    install = str(uuid4())
    assert (await a.register(install)).json()["id"] != (await b.register(install)).json()["id"]


@needs_db
async def test_device_pages_follow_the_cursor(world):
    a = await world.session()
    ids = {(await a.register()).json()["id"] for _ in range(3)}
    first = (await a.call("GET", "/capture/devices?limit=2")).json()
    second = (await a.call("GET", f"/capture/devices?limit=2&cursor={first['next_cursor']}")).json()
    assert {d["id"] for d in first["items"] + second["items"]} == ids and second["next_cursor"] is None
    assert (await a.call("GET", "/capture/devices?cursor=bogus")).status_code == 422


@needs_db
async def test_a_device_id_is_refused_from_another_session(world):
    a = await world.session()
    await a.register()
    other = await world.session(a.user)
    assert code(await other.call("POST", "/capture/telemetry", METRICS, device=a.device)) == (403, "HTTP_ERROR")
    # The reinstalled app of the same session takes over; its previous installation stops working.
    old = a.device
    await a.register()
    assert code(await a.call("POST", "/capture/telemetry", METRICS, device=old)) == (403, "HTTP_ERROR")
    assert (await a.call("POST", "/capture/telemetry", METRICS)).status_code == 202


# -------------------------------------------------------------------------------------------------------- revocation
@needs_db
async def test_revoking_another_of_my_devices_ends_its_session(world):
    phone = await world.session()
    install = (await phone.register()).json()["install_id"]
    web = await world.session(phone.user)
    assert (await web.call("DELETE", f"/capture/devices/{phone.device}")).status_code == 204
    assert (await web.call("DELETE", f"/capture/devices/{phone.device}")).status_code == 204
    assert (await phone.call("POST", "/capture/telemetry", METRICS)).status_code == 401
    assert code(await web.call("POST", "/capture/telemetry", METRICS, device=phone.device)) == (403, "device_revoked")
    signed_in_again = await world.session(phone.user)
    assert code(await signed_in_again.register(install)) == (409, "device_revoked")
    assert (await signed_in_again.register()).status_code == 200


@needs_db
async def test_a_revoked_session_is_refused_everywhere(world):
    a = await world.session()
    await a.register()
    revoked = a.device
    assert (await a.call("DELETE", f"/capture/devices/{revoked}")).status_code == 204
    other = await world.session(a.user)
    await other.register()
    assert code(await a.register()) == (409, "device_revoked")
    assert code(await a.call("POST", "/capture/telemetry", METRICS)) == (403, "device_revoked")
    assert code(await a.call("POST", f"/capture/devices/{revoked}/attestation-challenge")) == (403, "device_revoked")
    body = {"provider": "play_integrity", "challenge": "c" * 43, "token": "t"}
    assert code(await a.call("POST", f"/capture/devices/{revoked}/attestation", body)) == (403, "device_revoked")
    assert code(await a.call("DELETE", f"/capture/devices/{other.device}")) == (403, "device_revoked")


@needs_db
async def test_staff_revocation_is_audited_ends_the_session_and_marks_later_devices(world):
    a, staff = await world.session(), await world.session(staff="super_admin")
    await a.register()
    r = await staff.call("POST", f"/admin/capture/devices/{a.device}/revoke", {"reason": "Reported as stolen"})
    body = conforms("AdminDevice", r.json())
    assert r.status_code == 200 and body["revoked_at"] and body["user_id"] == a.user and body["revoke_reason"] == "Reported as stolen"
    assert (await a.call("GET", "/capture/devices")).status_code == 401
    event = await world.pool.fetchrow("select actor_user_id::text,metadata from public.audit_events where action='capture.device_revoked' and target_id=$1::uuid", a.device)
    assert event["actor_user_id"] == staff.user
    assert json.loads(event["metadata"]) == {"source": "staff", "reason": "Reported as stolen", "device_user_id": a.user, "session_ended": True}
    later = await world.session(a.user)
    new = (await later.register()).json()
    assert "review_required" not in new
    page = conforms("AdminDevicePage", (await staff.call("GET", "/admin/capture/devices?limit=100")).json())
    assert next(d for d in page["items"] if d["id"] == new["id"])["review_required"] is True
    assert (await staff.call("POST", f"/admin/capture/devices/{uuid4()}/revoke", {"reason": "Reported as stolen"})).status_code == 404


# ------------------------------------------------------------------------------------------------ authorization matrix
PHONE = {"platform": "android", "brand": "Test", "name": "Test", "recommendation": "known", "camera_note": None, "identifiers": ["TEST-1"], "source_url": None,
         "test_report": None, "status": "draft"}


def matrix(device):
    """(method, path, body) for every C2 route; a new route must be added here."""
    token = {"provider": "play_integrity", "challenge": "c" * 43, "token": "t"}
    return {
        ("POST", "/capture/devices"): ("/capture/devices", device_body()),
        ("GET", "/capture/devices"): ("/capture/devices", None),
        ("DELETE", "/capture/devices/{id}"): (f"/capture/devices/{device}", None),
        ("POST", "/capture/devices/{id}/attestation-challenge"): (f"/capture/devices/{device}/attestation-challenge", None),
        ("POST", "/capture/devices/{id}/attestation"): (f"/capture/devices/{device}/attestation", token),
        ("POST", "/capture/telemetry"): ("/capture/telemetry", METRICS),
        ("GET", "/admin/capture/devices"): ("/admin/capture/devices", None),
        ("POST", "/admin/capture/devices/{id}/revoke"): (f"/admin/capture/devices/{device}/revoke", {"reason": "Reported as stolen"}),
        ("GET", "/capture/phone-models"): ("/capture/phone-models", None),
        ("GET", "/admin/capture/phone-models"): ("/admin/capture/phone-models", None),
        ("POST", "/admin/capture/phone-models"): ("/admin/capture/phone-models", PHONE),
        ("PUT", "/admin/capture/phone-models/{id}"): (f"/admin/capture/phone-models/{uuid4()}", PHONE),
    }


def test_the_matrix_covers_every_route_and_the_contract():
    routes = {(m, r.path) for r in (*devices.router.routes, *phone_models.router.routes) for m in r.methods}
    contract = {(m.upper(), p) for p, item in SPEC["paths"].items() for m, op in item.items() if op["x-phase"] == "C2"}
    assert routes == set(matrix("x")) == contract


@needs_db
async def test_denials_for_every_route(world):
    owner, stranger, suspended = await world.session(), await world.session(), await world.session()
    vendor, reviewer = await world.session(), await world.session(staff="qa_reviewer")
    await owner.register()
    signed_out = await world.session()
    await world.pool.execute("delete from auth.sessions where id=$1::uuid", signed_out.sid)
    await world.pool.execute("delete from auth.refresh_tokens where session_id=$1::uuid", signed_out.sid)
    await world.pool.execute("update public.profiles set status='suspended' where id=$1::uuid", suspended.user)
    org = str(uuid4())
    await world.pool.execute("""insert into public.organizations(id,kind,legal_name,country_code,registration_identifier,business_email,industry,
      contact_person,authorized_representative,business_purpose,terms_accepted_at,terms_version,created_by)
      values($1::text::uuid,'vendor','C2 Test Vendor','ID',$1::text,'v@c2.test','test','Test','Test','Test',now(),'1',$2::uuid)""", org, vendor.user)
    await world.pool.execute("""insert into public.organization_members(organization_id,user_id,role_id,created_by)
      values($1::uuid,$2::uuid,'vendor_owner',$2::uuid)""", org, vendor.user)
    no_mfa = await world.session(staff="super_admin", mfa=False)
    for (method, template), (path, body) in matrix(owner.device).items():
        where = f"{method} {template}"
        anonymous = await world.client.request(method, "/api/v1" + path, json=body, headers={"X-Egvox-Device-Id": owner.device})
        assert anonymous.status_code == 401, where
        assert (await signed_out.call(method, path, body, device=owner.device)).status_code == 401, where
        assert (await suspended.call(method, path, body, device=owner.device)).status_code == 403, where
        if template == "/capture/devices":
            continue  # own data only: covered by the listing check below
        for other in (stranger, vendor):
            assert (await other.call(method, path, body, device=owner.device)).status_code == (404 if method == "DELETE" else 403), where
        if template.startswith("/admin/"):
            for person in (owner, reviewer, no_mfa):
                assert (await person.call(method, path, body)).status_code == 403, where
    assert (await stranger.call("GET", "/capture/devices")).json()["items"] == []
    assert (await owner.call("POST", "/capture/telemetry", METRICS)).status_code == 202  # still active after every attempt


# ------------------------------------------------------------------------------------------------------- attestation
async def challenge(s):
    r = await s.call("POST", f"/capture/devices/{s.device}/attestation-challenge")
    assert r.status_code == 201
    return conforms("AttestationChallenge", r.json())["challenge"]


async def attest(s, value, **over):
    return await s.call("POST", f"/capture/devices/{s.device}/attestation", {"provider": "play_integrity", "challenge": value, "token": "secret-token", **over})


@needs_db
async def test_without_provider_configuration_the_result_is_unavailable_and_blocks_nothing(world):
    a = await world.session()
    await a.register()
    r = await attest(a, await challenge(a))
    assert r.status_code == 200 and conforms("Integrity", r.json())["status"] == "unavailable"
    assert (await a.call("POST", "/capture/telemetry", METRICS)).status_code == 202


@needs_db
async def test_replayed_expired_replaced_and_foreign_challenges_fail(world, monkeypatch):
    seen = []

    async def failed(*args):
        seen.append(args)
        return attestation.Attested("failed", "app_not_recognized", {"app_recognition": "UNRECOGNIZED_VERSION"})
    monkeypatch.setattr(attestation, "verify", failed)
    a, b = await world.session(), await world.session()
    await a.register()
    await b.register()
    used = await challenge(a)
    assert (await attest(a, used)).json()["status"] == "failed"
    invalid = (409, "attestation_challenge_invalid")
    assert code(await attest(a, used)) == invalid
    replaced = await challenge(a)
    current = await challenge(a)
    assert code(await attest(a, replaced)) == invalid
    assert code(await attest(b, current)) == invalid
    await world.pool.execute("update public.capture_devices set challenge_expires_at=now()-interval '1 second' where id=$1::uuid", a.device)
    assert code(await attest(a, current)) == invalid
    assert len(seen) == 1
    # A failed result is only a signal, and the token is stored nowhere.
    assert (await a.call("POST", "/capture/telemetry", METRICS)).status_code == 202
    rows = await world.pool.fetch("select t::text as row from public.capture_device_attestations t where device_id=$1::uuid", a.device)
    assert len(rows) == 1 and "secret-token" not in rows[0]["row"]


@needs_db
async def test_provider_outage_uses_the_challenge_and_returns_503(world, monkeypatch):
    async def down(*_):
        raise attestation.ProviderUnavailable("timeout")
    monkeypatch.setattr(attestation, "verify", down)
    a = await world.session()
    await a.register()
    value = await challenge(a)
    assert (await attest(a, value)).status_code == 503
    assert code(await attest(a, value)) == (409, "attestation_challenge_invalid")
    assert (await a.call("GET", "/capture/devices")).json()["items"][0]["integrity"]["status"] == "unavailable"


@needs_db
async def test_revocation_during_the_provider_call_wins(world, monkeypatch):
    a, staff = await world.session(), await world.session(staff="super_admin")
    await a.register()

    async def slow(*_):
        await staff.call("POST", f"/admin/capture/devices/{a.device}/revoke", {"reason": "Reported as stolen"})
        return attestation.Attested("passed")
    monkeypatch.setattr(attestation, "verify", slow)
    assert code(await attest(a, await challenge(a))) == (403, "device_revoked")
    assert not await world.pool.fetchval("select count(*) from public.capture_device_attestations where device_id=$1::uuid", a.device)


@needs_db
async def test_an_app_attest_key_works_for_one_device_and_the_result_ends_with_the_session(world, monkeypatch):
    key = str(uuid4())

    async def passed(*_):
        return attestation.Attested("passed", None, {}, key, b"\x04" + bytes(64))
    monkeypatch.setattr(attestation, "verify", passed)
    a, b = await world.session(), await world.session()
    install = (await a.register(platform="ios")).json()["install_id"]
    await b.register(platform="ios")
    ios = {"provider": "app_attest", "key_id": key}
    assert (await attest(a, await challenge(a), **ios)).json()["status"] == "passed"
    assert (await attest(b, await challenge(b), **ios)).json()["status"] == "failed"
    assert (await attest(a, "c" * 43)).status_code == 422  # wrong provider for the platform
    later = await world.session(a.user)
    assert (await later.register(install, platform="ios")).json()["integrity"] == {"status": "not_checked", "checked_at": None}


# --------------------------------------------------------------------------------------------- telemetry and input rules
@needs_db
async def test_telemetry_is_summarised_without_identity(world, monkeypatch):
    lines = []
    monkeypatch.setattr(devices.logger, "info", lambda msg, *args: lines.append(msg % args))
    a = await world.session()
    await a.register()
    r = await a.call("POST", "/capture/telemetry", METRICS)
    assert r.status_code == 202 and not r.content
    summary = json.loads(lines[0].split(" ", 1)[1])
    assert summary["metrics"] == {"camera_start_ms": {"count": 2, "min": 190, "max": 210, "sum": 400}} and summary["model"] == "Test Phone"
    assert not any(x in lines[0] for x in (a.user, a.device, a.sid))


@needs_db
async def test_input_limits(world):
    a = await world.session()
    await a.register()
    metric = METRICS["metrics"][0]
    for body in ({"metrics": []}, {"metrics": [metric] * 201}, {"metrics": [{**metric, "note": "x"}]}, {"metrics": [{**metric, "value": -1}]},
                 {"metrics": [{**metric, "name": "latitude"}]}, {"metrics": [{**metric, "at": "2026-12-28T01:02:03Z"}]}):
        assert code(await a.call("POST", "/capture/telemetry", body)) == (422, "VALIDATION_ERROR")
    assert code(await a.call("POST", "/capture/telemetry", {"metrics": [metric], "pad": "x" * 70_000})) == (413, "PAYLOAD_TOO_LARGE")
    for bad in ({"platform": "web"}, {"model": ""}, {"model": "a\nb"}, {"role": "admin"}, {"capabilities": {"video_modes": [], "imu": True, "accelerators": ["gpu", "gpu"]}}):
        assert (await a.register(**bad)).status_code == 422, bad
    no_header = await world.client.post("/api/v1/capture/telemetry", json=METRICS, headers={"Authorization": f"Bearer {a.token}"})
    assert no_header.status_code == 422


@needs_db
async def test_registration_is_rate_limited(world):
    a = await world.session()
    install = str(uuid4())
    assert {(await a.register(install)).status_code for _ in range(30)} == {200}
    assert (await a.register(install)).status_code == 429


def test_capture_messages_are_translated():
    from shared.messages_id import MESSAGES_ID
    from domains.capture.errors import device_revoked
    assert device_revoked().detail in MESSAGES_ID and "The attestation challenge is invalid, expired or already used" in MESSAGES_ID
