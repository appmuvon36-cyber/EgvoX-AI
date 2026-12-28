"""Capture C3 against a real, disposable database: profiles, release gate, eligibility, reservations, consent and bundle.

Same setup as test_capture_devices.py. The Work Order chain is inserted without its commercial parents (offers, agreements).
"""
import asyncio
import base64
import copy
import hashlib
import json
import random
import string
from datetime import datetime, timedelta, timezone
from uuid import uuid4

import asyncpg
import pytest
import pytest_asyncio
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

from domains.capture import signing
from domains.capture.api import admin_tasks, tasks
from domains.capture.catalog import canonical_sha256
from domains.capture.contracts import open_envelope
from domains.capture.errors import CaptureError
from shared.config import settings
from test_capture_devices import PACKAGES, SPEC, code, conforms, needs_db, world  # noqa: F401

KEY_ID, SEED = "cap-202612-01", "11" * 32
PUBLIC = {KEY_ID: Ed25519PrivateKey.from_private_bytes(bytes.fromhex(SEED)).public_key().public_bytes_raw()}
EXAMPLE = json.loads((PACKAGES / "json-schemas/capture/examples/capture-profile.json").read_text())
GATE = dict.fromkeys(admin_tasks.GATE, True)
FIELDS = {"audio": {"requirement": "required", "value": "forbidden"}, "camera_mounting": {"requirement": "required", "value": ["head"]}}
SOP = "Tell other people that you are recording. Stop when somebody objects. 停止"
TERMS = {"price_basis": "accepted_video_hour", "currency": "USD", "freelancer_gross_minor": 125000, "volume": 12.5}


def text(value):
    return {"en": value, "id": value + " (ID)"}


def at(**delta):
    return (datetime.now(timezone.utc) + timedelta(**delta)).isoformat(timespec="milliseconds").replace("+00:00", "Z")


def profile_document(**video):
    doc = copy.deepcopy(EXAMPLE)
    doc["profile_version_id"], doc["profile_key"] = str(uuid4()), f"test-{uuid4()}"
    doc["video"].update({"audio": "off", **video})
    return doc


class Lab:
    """Fixtures around the shared World: a country with rules, staff, a published profile and Work Orders."""
    def __init__(self, shared, staff, country):
        self.world, self.pool, self.staff, self.country, self.docs = shared, shared.pool, staff, country, {}

    async def raw(self, sql, *args):
        """Insert without foreign keys and triggers."""
        async with self.pool.acquire() as c, c.transaction():
            await c.execute("set local session_replication_role=replica")
            return await c.execute(sql, *args)

    async def publish_document(self, kind, locale, version="2026-12-01"):
        row = await self.pool.fetchval("""insert into public.country_legal_documents(document_kind,country_code,locale,version,title,body,created_by)
          values($1,$2,$3,$4,'Test document',$5,$6::uuid) returning id::text""", kind, self.country, locale, version, "Synthetic text for a test. " * 3, self.staff.user)
        await self.pool.execute("update public.country_legal_documents set status='published' where id=$1::uuid", row)
        self.docs[kind, locale] = row

    async def contributor(self, country=None, verified=True, user=None):
        s = await self.world.session(user)
        if user is None:
            await self.pool.execute("insert into public.user_role_assignments(user_id,role_id,status) values($1::uuid,'freelancer_contributor','active')", s.user)
            await self.pool.execute("update public.profiles set country_code=$2 where id=$1::uuid", s.user, country or self.country)
            if verified:
                await self.raw("""insert into public.verification_cases(subject_type,subject_id,case_type,status,submitted_by)
                  values('freelancer',$1::uuid,'identity','approved',$1::uuid)""", s.user)
        await s.register()
        return s

    async def specification(self, fields=FIELDS, sop=SOP):
        spec, version, sop_id, org = str(uuid4()), str(uuid4()), str(uuid4()) if sop else None, str(uuid4())
        await self.raw("insert into public.capture_specifications(id,organization_id,project_id,title,created_by) values($1::uuid,$2::uuid,$2::uuid,'Test spec',$3::uuid)",
                       spec, org, self.staff.user)
        await self.raw("""insert into public.capture_specification_versions(id,specification_id,version,fields,fields_sha256,created_by)
          values($1::uuid,$2::uuid,1,$3::jsonb,$4,$5::uuid)""", version, spec, json.dumps(fields), canonical_sha256(fields), self.staff.user)
        if sop:
            await self.raw("""insert into public.capture_sop_versions(id,specification_id,version,title,body,body_sha256,created_by)
              values($1::uuid,$2::uuid,1,'Test SOP',$3,$4,$5::uuid)""", sop_id, spec, sop, hashlib.sha256(sop.encode()).hexdigest(), self.staff.user)
        return version, sop_id

    async def bind(self, work_order, spec, binding=1):
        await self.raw("""insert into public.work_order_capture_bindings(work_order_id,binding_version,spec_version_id,sop_version_id,change_request_id,bound_by)
          values($1::uuid,$2,$3::uuid,$4::uuid,$5::uuid,$6::uuid)""", work_order, binding, spec[0], spec[1], str(uuid4()) if binding > 1 else None, self.staff.user)

    async def work_order(self, person, spec=None, status="active"):
        wo = str(uuid4())
        await self.raw("""insert into public.work_orders(id,code,agreement_id,offer_id,organization_id,project_id,freelancer_user_id,status,currency)
          values($1::text::uuid,$2,$1::text::uuid,$1::text::uuid,$1::text::uuid,$1::text::uuid,$3::uuid,$4,'USD')""", wo, f"WO-20261228-{wo[:8].upper()}", person.user, status)
        await self.raw("""insert into public.work_order_term_versions(work_order_id,version_number,terms,fee_snapshot,source,created_by)
          values($1::uuid,1,$2::jsonb,'{}','accepted_offer',$3::uuid)""", wo, json.dumps(TERMS), person.user)
        await self.bind(wo, spec or await self.specification())
        return wo

    async def package(self, people, spec=None):
        """An active official work package in which every person has an accepted allocation and a Work Order."""
        spec, project, package = spec or await self.specification(), str(uuid4()), str(uuid4())
        await self.raw("""insert into public.official_projects(id,code,contract_id,request_id,organization_id,requirement_version_id,specification,
          specification_sha256,title,currency,budget_minor,project_manager_user_id,created_by,status) values($1::text::uuid,$2,$1::text::uuid,$1::text::uuid,
          $1::text::uuid,$1::text::uuid,'{}',$3,'Test project','USD',1,$4::uuid,$4::uuid,'active')""", project, f"OP-20261228-{project[:8]}", "0" * 64, self.staff.user)
        await self.raw("""insert into public.official_project_work_packages(id,project_id,code,title,scope,role_id,target_quantity,quantity_unit,required_capacity,
          created_by,status) values($1::uuid,$2::uuid,'WP-01','Test package','Record the test scenes','freelancer_contributor',1,'clips',1,$3::uuid,'in_progress')""",
          package, project, self.staff.user)
        for person in people:
            allocation, wo = str(uuid4()), await self.work_order(person, spec)
            await self.raw("""insert into public.workforce_allocations(id,project_id,work_package_id,freelancer_user_id,listing_id,role_id,capacity_units,
              capacity_period,invited_by,expires_at,status) values($1::uuid,$2::uuid,$3::uuid,$4::uuid,$1::uuid,'freelancer_contributor',1,'week',$5::uuid,
              now()+interval '1 day','active')""", allocation, project, package, person.user, self.staff.user)
            await self.raw("insert into public.official_engagements(project_id,allocation_id,work_order_id) values($1::uuid,$2::uuid,$3::uuid)", project, allocation, wo)
        return {"kind": "official_work_package", "work_package_id": package}

    async def profile(self, publish=True, **video):
        doc = profile_document(**video)
        assert (await self.staff.call("POST", "/admin/capture/profiles", {"profile": doc})).status_code == 201
        if publish:
            assert (await self.staff.call("POST", f"/admin/capture/profiles/{doc['profile_version_id']}/publish")).status_code == 200
        return doc

    async def task_input(self, source, slots=2, **over):
        return {"source": source, "title": "Record a kitchen", "profile_version_id": (await self.profile())["profile_version_id"],
                "content": {"purpose": text("Research on household tasks"), "steps": [text("Mount the phone"), text("Record")],
                            "required_objects": [{"key": "target_component", "label": text("Cup")}], "acceptance_criteria": [text("The cup is visible")]},
                "slots_total": slots, "slots_per_contributor": slots, "window_start": at(hours=-1), "window_end": at(days=2),
                "allowed_countries": [self.country], "reservation_ttl_seconds": 3600, **over}

    async def task(self, source, release=True, **over):
        r = await self.staff.call("POST", "/admin/capture/tasks", await self.task_input(source, **over))
        assert r.status_code == 201, r.text
        if release:
            r = await self.staff.call("POST", f"/admin/capture/tasks/{r.json()['id']}/release", GATE)
            assert r.status_code == 200, r.text
        return conforms("AdminTask", r.json())["id"]

    async def ready(self, **over):
        person = await self.contributor()
        wo = await self.work_order(person)
        return person, wo, await self.task({"kind": "work_order_binding", "work_order_id": wo, "binding_version": 1}, **over)

    def consent(self, locale="en", **over):
        return {"binding_version": 1, "consent_document_id": self.docs["capture_consent", locale],
                "prohibited_scenes_document_id": self.docs["capture_prohibited_scenes", locale], "minimum_age_confirmed": True, **over}


@pytest_asyncio.fixture
async def lab(world, monkeypatch):  # noqa: F811
    monkeypatch.setattr(settings, "capture_signing_key_id", KEY_ID)
    monkeypatch.setattr(settings, "capture_signing_private_key", SEED)
    staff = await world.session(staff="data_operations")
    used = {r["c"] for r in await world.pool.fetch("select country_code::text c from public.country_configurations")}
    country = random.choice([a + b for a in "QX" for b in string.ascii_uppercase if a + b not in used])
    lab = Lab(world, staff, country)
    await lab.raw("""insert into public.country_configurations(country_code,name_en,name_id,default_locale,default_timezone,address_format,
      registration_label_en,registration_label_id,capture_minimum_age) values($1,'Testland','Testland','en','UTC','{"fields":["line1"],"required":["line1"]}','No.','No.',21)""", country)
    for kind in ("capture_consent", "capture_prohibited_scenes"):
        for locale in ("en", "id"):
            await lab.publish_document(kind, locale)
    await lab.raw("update public.retention_policies set review_status='approved',approved_by=$1::uuid,approved_at=now()", staff.user)
    yield lab
    await lab.raw("update public.retention_policies set review_status='owner_review_required',approved_by=null,approved_at=null")
    for table in ("country_configurations", "country_legal_documents"):
        await lab.raw(f"delete from public.{table} where country_code=$1", country)


def key():
    return f"test-{uuid4()}"


async def reserve(person, task, use=None):
    return await person.call("POST", f"/capture/tasks/{task}/reservations", key=use or key())


def refusal(r):
    return r.status_code, r.json()["error"]["code"], r.json()["error"]["details"].get("reasons")


# ------------------------------------------------------------------------------------------------------------- journey
@needs_db
async def test_a_contributor_goes_from_the_list_to_a_verified_bundle(lab):
    person, wo, task = await lab.ready()
    page = conforms("TaskSummaryPage", (await person.call("GET", "/capture/tasks")).json())
    assert [(t["id"], t["work_order_id"], t["slots_remaining"], t["reservation"]) for t in page["items"]] == [(task, wo, 2, None)]
    assert page["items"][0]["reward"] == {"price_basis": "accepted_video_hour", "currency": "USD", "gross_minor": 125000, "volume_milli": 12500, "terms_version": 1}
    detail = conforms("Task", (await person.call("GET", f"/capture/tasks/{task}?locale=id")).json())
    assert detail["ineligible_reasons"] == [] and detail["sop"]["body"] == SOP and detail["consent"] == {
        "accepted": False, "minimum_age": 21,
        **{f"{name}_document": {"id": lab.docs[f"capture_{name}", "id"], "kind": f"capture_{name}", "country_code": lab.country, "locale": "id",
                                "version": "2026-12-01", "title": "Test document"} for name in ("consent", "prohibited_scenes")}}
    assert code(await person.call("POST", f"/capture/tasks/{task}/consent", lab.consent())) == (409, "reservation_expired")

    reservation = conforms("Reservation", (await reserve(person, task)).json())
    assert reservation["state"] == "HELD" and reservation["device_id"] == person.device and reservation["work_order_id"] == wo
    assert code(await person.call("GET", f"/capture/tasks/{task}/bundle")) == (409, "capture_acknowledgement_required")
    for _ in range(2):
        r = await person.call("POST", f"/capture/tasks/{task}/consent", lab.consent("id"))
        assert r.status_code == 200 and conforms("Task", r.json())["consent"]["accepted"] is True
    assert await lab.pool.fetchval("select count(*) from public.capture_consents where task_id=$1::uuid", task) == 1

    bundle = conforms("Bundle", (await person.call("GET", f"/capture/tasks/{task}/bundle")).json())
    assert bundle["max_video_bytes"] == 50_000_000  # the Supabase Free plan; the app ends the recording before that
    manifest = open_envelope(bundle["manifest"], PUBLIC, "task_bundle_manifest")
    assert (manifest["task_id"], manifest["reservation_id"], manifest["device_id"], manifest["work_order_id"], manifest["expires_at"]) == (
        task, reservation["id"], person.device, wo, reservation["expires_at"])
    assert open_envelope(bundle["capture_profile"], PUBLIC, "capture_profile")["video"]["audio"] == "off"
    assert manifest["capture_profile"]["sha256"] == bundle["capture_profile"]["sha256"]
    for name in ("specification", "sop"):
        content = base64.urlsafe_b64decode(bundle[name]["content"] + "==")
        assert hashlib.sha256(content).hexdigest() == bundle[name]["sha256"] == manifest[name]["sha256"]
        assert manifest[name]["version_id"] == bundle[name]["version_id"]
    assert content.decode() == SOP


@needs_db
async def test_consent_must_name_the_current_rules_and_is_asked_again_after_a_change(lab):
    person, wo, task = await lab.ready()
    await reserve(person, task)
    outdated = (409, "consent_outdated")
    swapped = {"consent_document_id": lab.docs["capture_prohibited_scenes", "en"]}
    for wrong in ({"binding_version": 2}, {"consent_document_id": str(uuid4())}, swapped):
        assert code(await person.call("POST", f"/capture/tasks/{task}/consent", lab.consent(**wrong))) == outdated
    assert await lab.pool.fetchval("select count(*) from public.capture_acknowledgements where work_order_id=$1::uuid", wo) == 0  # rolled back
    assert (await person.call("POST", f"/capture/tasks/{task}/consent", lab.consent(minimum_age_confirmed=False))).status_code == 422
    old = lab.consent()
    assert (await person.call("POST", f"/capture/tasks/{task}/consent", old)).status_code == 200
    await lab.publish_document("capture_consent", "en", "2026-12-02")
    assert code(await person.call("GET", f"/capture/tasks/{task}/bundle")) == (409, "capture_acknowledgement_required")
    assert code(await person.call("POST", f"/capture/tasks/{task}/consent", old)) == outdated
    assert (await person.call("POST", f"/capture/tasks/{task}/consent", lab.consent())).status_code == 200
    assert (await person.call("GET", f"/capture/tasks/{task}/bundle")).status_code == 200
    await lab.raw("update public.country_configurations set capture_minimum_age=25 where country_code=$1", lab.country)
    assert code(await person.call("GET", f"/capture/tasks/{task}/bundle")) == (409, "capture_acknowledgement_required")


# --------------------------------------------------------------------------------------------------------- eligibility
@needs_db
async def test_only_the_assigned_eligible_contributor_can_reserve(lab):
    person, wo, task = await lab.ready()
    stranger = await lab.contributor()
    assert (await stranger.call("GET", "/capture/tasks")).json() == {"items": [], "next_cursor": None}
    assert (await stranger.call("GET", f"/capture/tasks/{task}")).status_code == 404
    assert (await reserve(stranger, task)).status_code == 404
    pool, user = lab.pool, person.user

    async def refused(reason, change, undo, *args):
        await lab.raw(change, *args)
        assert refusal(await reserve(person, task)) == (403, "task_not_eligible", [reason])
        assert (await person.call("GET", f"/capture/tasks/{task}")).json()["ineligible_reasons"] == [reason]
        await lab.raw(undo, *args)
    await refused("identity_not_verified", "update public.verification_cases set status='expired' where subject_id=$1::uuid",
                  "update public.verification_cases set status='approved' where subject_id=$1::uuid", user)
    await refused("identity_not_verified", "update public.verification_cases set expires_at=now()-interval '1 day' where subject_id=$1::uuid",
                  "update public.verification_cases set expires_at=null where subject_id=$1::uuid", user)
    home = f"update public.profiles set country_code='{lab.country}' where id=$1::uuid"
    await refused("country_not_allowed", "update public.profiles set country_code='ID' where id=$1::uuid", home, user)
    await refused("country_not_set", "update public.profiles set country_code=null where id=$1::uuid", home, user)
    await refused("work_order_not_active", "update public.work_orders set status='funding_pending' where id=$1::uuid",
                  "update public.work_orders set status='active' where id=$1::uuid", wo)
    await refused("window_not_open", "update public.capture_tasks set window_start=now()+interval '1 hour' where id=$1::uuid",
                  "update public.capture_tasks set window_start=now()-interval '1 hour' where id=$1::uuid", task)
    assert (await reserve(person, task)).status_code == 201
    await lab.bind(wo, await lab.specification(), 2)
    assert (await person.call("GET", f"/capture/tasks/{task}")).json()["ineligible_reasons"] == ["specification_changed"]
    assert refusal(await person.call("GET", f"/capture/tasks/{task}/bundle")) == (403, "task_not_eligible", ["specification_changed"])
    await lab.raw("update public.capture_tasks set window_end=now() where id=$1::uuid", task)
    assert code(await reserve(person, task)) == (410, "task_expired")
    assert code(await person.call("GET", f"/capture/tasks/{task}/bundle")) == (410, "task_expired")
    assert (await person.call("GET", "/capture/tasks")).json()["items"] == []
    assert await pool.fetchval("select count(*) from public.capture_task_reservations where task_id=$1::uuid", task) == 1


# -------------------------------------------------------------------------------------------------------- reservations
@needs_db
async def test_reservations_are_idempotent_limited_and_free_the_slot(lab):
    person, _, task = await lab.ready(slots=1)
    first = key()
    held = (await reserve(person, task, first)).json()
    assert (await reserve(person, task, first)).json() == held
    assert (await reserve(person, task)).json()["id"] == held["id"]  # one open slot at a time
    assert (await person.call("POST", f"/capture/tasks/{task}/reservations")).status_code == 428
    other = await lab.contributor(user=person.user)
    assert code(await reserve(other, task, first)) == (409, "idempotency_key_conflict")
    assert (await reserve(other, task)).json()["device_id"] == person.device
    assert code(await other.call("GET", f"/capture/tasks/{task}/bundle")) == (409, "reservation_expired")
    listed = (await other.call("GET", "/capture/tasks")).json()["items"][0]
    assert listed["slots_remaining"] == 0 and listed["reservation"]["id"] == held["id"]
    for _ in range(2):  # from another phone of the same person, and again
        assert (await other.call("POST", f"/capture/reservations/{held['id']}/release")).json()["state"] == "RELEASED_BY_USER"
    detail = conforms("Task", (await person.call("GET", f"/capture/tasks/{task}")).json())
    assert detail["reservation"] is None and detail["slots_remaining"] == 1

    second = (await reserve(person, task)).json()
    await lab.raw("update public.capture_task_reservations set created_at=created_at-interval '2 hours',expires_at=expires_at-interval '2 hours' where task_id=$1::uuid", task)
    assert (await person.call("GET", f"/capture/tasks/{task}")).json()["reservation"]["state"] == "EXPIRED"
    assert code(await person.call("POST", f"/capture/reservations/{second['id']}/release")) == (409, "reservation_expired")
    assert code(await person.call("GET", f"/capture/tasks/{task}/bundle")) == (409, "reservation_expired")
    third = (await reserve(person, task)).json()
    assert third["id"] != second["id"]
    await lab.raw("update public.capture_task_reservations set state='SUBMITTED' where id=$1::uuid", third["id"])
    assert code(await reserve(person, task)) == (409, "slots_exhausted")
    assert (await person.call("GET", "/capture/tasks")).json()["items"] == []
    stranger = await lab.contributor()
    assert (await stranger.call("POST", f"/capture/reservations/{held['id']}/release")).status_code == 404


@needs_db
async def test_a_race_for_the_last_slots_never_exceeds_them(lab):
    people = [await lab.contributor() for _ in range(8)]
    task = await lab.task(await lab.package(people), slots=3, slots_per_contributor=1)
    results = await asyncio.gather(*(reserve(p, task) for p in people for _ in range(2)))
    assert sorted({code(r) if r.status_code != 201 else 201 for r in results}, key=str) == [(409, "slots_exhausted"), 201]
    assert len({r.json()["id"] for r in results if r.status_code == 201}) == 3
    assert await lab.pool.fetchval("select count(*) from public.capture_task_reservations where task_id=$1::uuid", task) == 3
    winner = next(p for p, r in zip([p for p in people for _ in range(2)], results) if r.status_code == 201)
    await lab.raw("update public.capture_task_reservations set state='SUBMITTED' where contributor_user_id=$1::uuid", winner.user)
    assert code(await reserve(winner, task)) == (409, "slots_exhausted")  # personal limit
    await lab.raw("update public.workforce_allocations set status='released' where freelancer_user_id=$1::uuid", winner.user)
    assert (await winner.call("GET", "/capture/tasks")).json()["items"] == []
    assert (await winner.call("GET", f"/capture/tasks/{task}")).json()["ineligible_reasons"] == ["work_order_not_active"]


@needs_db
async def test_revoking_a_task_ends_its_reservations_and_is_audited(lab):
    person, _, task = await lab.ready()
    held = (await reserve(person, task)).json()
    r = await lab.staff.call("POST", f"/admin/capture/tasks/{task}/revoke", {"reason": "Wrong specification"})
    assert r.status_code == 200 and conforms("AdminTask", r.json())["state"] == "revoked" and r.json()["slots_held"] == 0
    detail = (await person.call("GET", f"/capture/tasks/{task}")).json()
    assert detail["reservation"] == {**held, "state": "REVOKED_BY_OPS", "recording_accept_until": None} and detail["ineligible_reasons"] == ["window_not_open"]
    for method, path in (("POST", "reservations"), ("GET", "bundle")):
        assert code(await person.call(method, f"/capture/tasks/{task}/{path}", key=key())) == (410, "task_expired")
    events = await lab.pool.fetch("select action,actor_user_id::text from public.audit_events where target_id=$1::uuid order by id", task)
    assert [tuple(e) for e in events] == [(f"capture.task_{x}", lab.staff.user) for x in ("created", "released", "revoked")]


# ------------------------------------------------------------------------------------------------------- rights gate
@needs_db
async def test_release_needs_every_item_and_the_server_checks_its_own_records(lab):
    person = await lab.contributor()
    wo = await lab.work_order(person, await lab.specification(sop=None))
    task = await lab.task({"kind": "work_order_binding", "work_order_id": wo, "binding_version": 1}, release=False)
    path = f"/admin/capture/tasks/{task}/release"
    assert (await person.call("GET", "/capture/tasks")).json()["items"] == [] and (await person.call("GET", f"/capture/tasks/{task}")).status_code == 404
    listed = conforms("AdminTaskPage", (await lab.staff.call("GET", "/admin/capture/tasks?limit=100")).json())["items"]
    assert next(t for t in listed if t["id"] == task)["rights_gate"] == {
        **GATE, "bystander_rules_ready": False, "training_permission_recorded": False, "export_scope_recorded": False}

    async def missing(gate=GATE):
        r = await lab.staff.call("POST", path, gate)
        assert code(r) == (409, "rights_gate_incomplete")
        return r.json()["error"]["details"]["missing"]
    assert await missing({**GATE, "export_scope_recorded": False}) == ["bystander_rules_ready", "export_scope_recorded"]
    await lab.raw("update public.country_configurations set capture_minimum_age=null where country_code=$1", lab.country)
    await lab.raw("update public.country_legal_documents set status='retired',retired_at=now() where id=$1::uuid", lab.docs["capture_consent", "id"])
    await lab.raw("update public.retention_policies set review_status='owner_review_required',approved_by=null,approved_at=null where category='rejected_media'")
    assert await missing() == ["contributor_consent_ready", "bystander_rules_ready", "prohibited_scenes_ready", "retention_ready"]
    assert await lab.pool.fetchval("select state from public.capture_tasks where id=$1::uuid", task) == "draft"


@needs_db
async def test_the_country_fallback_never_counts_as_capture_rules(lab):
    await lab.raw("delete from public.country_legal_documents where country_code='ZZ' and document_kind='capture_consent'")
    country, lab.country = lab.country, "ZZ"
    await lab.publish_document("capture_consent", "en")
    try:
        r = await lab.world.client.get(f"/api/v1/global/legal/capture_consent?country={country}&locale=en")
        assert r.status_code == 200 and r.json()["country_code"] == country
        assert (await lab.world.client.get("/api/v1/global/legal/capture_consent?country=SG&locale=en")).status_code == 404
    finally:
        await lab.raw("delete from public.country_legal_documents where id=$1::uuid", lab.docs["capture_consent", "en"])


@needs_db
async def test_a_task_needs_a_matching_profile_and_a_current_source(lab):
    person = await lab.contributor()
    spec = await lab.specification({**FIELDS, "audio": {"requirement": "required", "value": "required"},
                                    "gps_location_policy": {"requirement": "required", "value": "precise_with_consent"}})
    wo = await lab.work_order(person, spec)
    source = {"kind": "work_order_binding", "work_order_id": wo, "binding_version": 1}
    r = await lab.staff.call("POST", "/admin/capture/tasks", await lab.task_input(source))
    assert code(r) == (409, "profile_specification_mismatch") and r.json()["error"]["details"]["fields"] == ["audio", "gps_location_policy"]
    good = await lab.work_order(person)
    base = {**source, "work_order_id": good}
    draft = (await lab.profile(publish=False))["profile_version_id"]
    objects = [{"key": "another_object", "label": text("x")}]
    valid = await lab.task_input(base)
    for body in ({"source": {**base, "binding_version": 2}}, {"source": {**base, "work_order_id": str(uuid4())}}, {"profile_version_id": draft},
                 {"content": {**valid["content"], "required_objects": objects}}, {"slots_per_contributor": 1}, {"window_end": at(hours=-2)},
                 {"allowed_countries": ["ZZ"]}, {"allowed_countries": [lab.country] * 2}, {"window_start": "2026-02-30T00:00:00.000Z"}, {"price": 1},
                 {"title": "bad\x00title"}, {"content": {**valid["content"], "purpose": {"en": "a\x00b", "id": "x"}}}):
        assert code(await lab.staff.call("POST", "/admin/capture/tasks", {**valid, **body})) == (422, "VALIDATION_ERROR"), body
    created = await lab.staff.call("POST", "/admin/capture/tasks", valid)
    assert created.status_code == 201
    await lab.bind(good, await lab.specification(), 2)
    assert code(await lab.staff.call("POST", f"/admin/capture/tasks/{created.json()['id']}/release", GATE)) == (409, "profile_specification_mismatch")


@needs_db
async def test_a_package_with_different_specifications_is_refused(lab):
    a, b = await lab.contributor(), await lab.contributor()
    one, two = await lab.package([a]), await lab.package([b])
    await lab.raw("update public.workforce_allocations set work_package_id=$1::uuid where work_package_id=$2::uuid", one["work_package_id"], two["work_package_id"])
    r = await lab.staff.call("POST", "/admin/capture/tasks", await lab.task_input(one))
    assert r.status_code == 422 and "different specification versions" in r.json()["error"]["message"]
    r = await lab.staff.call("POST", "/admin/capture/tasks", await lab.task_input(two))
    assert r.status_code == 422 and "No capture specification" in r.json()["error"]["message"]


# ------------------------------------------------------------------------------------------------ profiles and signing
@needs_db
async def test_profiles_are_edited_as_drafts_and_frozen_when_signed(lab):
    doc = await lab.profile(publish=False)
    path = f"/admin/capture/profiles/{doc['profile_version_id']}"
    doc["video"]["fps"] = 60
    assert conforms("AdminProfile", (await lab.staff.call("PUT", path, {"profile": doc})).json())["profile"]["video"]["fps"] == 60
    for bad in ({**doc, "extra": 1}, {**doc, "version": 1.0}, {**doc, "profile_version_id": str(uuid4())}, {}):
        assert code(await lab.staff.call("PUT", path, {"profile": bad})) == (422, "VALIDATION_ERROR")
    assert code(await lab.staff.call("POST", "/admin/capture/profiles", {"profile": doc})) == (422, "VALIDATION_ERROR")
    again = {**doc, "profile_version_id": str(uuid4())}
    assert code(await lab.staff.call("POST", "/admin/capture/profiles", {"profile": again})) == (422, "VALIDATION_ERROR")  # same key and version
    assert (await lab.staff.call("PUT", f"/admin/capture/profiles/{again['profile_version_id']}", {"profile": {**again, "version": 2}})).status_code == 404
    published = conforms("AdminProfile", (await lab.staff.call("POST", path + "/publish")).json())
    assert published["status"] == "published" and published["key_id"] == KEY_ID
    stored = json.loads(await lab.pool.fetchval("select envelope from public.capture_profile_versions where id=$1::uuid", doc["profile_version_id"]))
    assert open_envelope(stored, PUBLIC, "capture_profile") == doc
    immutable = (409, "profile_immutable")
    assert code(await lab.staff.call("PUT", path, {"profile": doc})) == immutable and code(await lab.staff.call("POST", path + "/publish")) == immutable
    conforms("AdminProfilePage", (await lab.staff.call("GET", "/admin/capture/profiles?limit=100")).json())
    actions = await lab.pool.fetch("select action from public.audit_events where target_id=$1::uuid order by id", doc["profile_version_id"])
    assert [a["action"] for a in actions] == ["capture.profile_created", "capture.profile_updated", "capture.profile_published"]


def test_image_quality_checks_can_be_named_but_not_enabled_yet():
    admin_tasks._check_publishable({**profile_document(), "quality": None})
    with pytest.raises(CaptureError) as refused:
        admin_tasks._check_publishable({**profile_document(), "quality": {"enabled": True}})
    assert (refused.value.code, refused.value.details) == ("feature_not_available", {"fields": ["quality"]})


@needs_db
async def test_publishing_waits_for_owner_decisions_and_later_phases(lab):
    undecided = profile_document(audio={"owner_decision": "OD-C6", "status": "unset"})
    enabled = profile_document()
    enabled["guidance"].update(voice_enabled=True, prompt_catalog_version_id=str(uuid4()), evaluation_report_id=str(uuid4()), global_cooldown_ms=1,
                               cooldowns_ms={"object_missing": 1})
    for doc, expected in ((undecided, "owner_decision_unset"), (enabled, "feature_not_available")):
        assert (await lab.staff.call("POST", "/admin/capture/profiles", {"profile": doc})).status_code == 201
        assert code(await lab.staff.call("POST", f"/admin/capture/profiles/{doc['profile_version_id']}/publish")) == (422, expected)


@needs_db
async def test_a_missing_public_or_revoked_key_signs_nothing(lab, monkeypatch, caplog):
    person, _, task = await lab.ready()
    await reserve(person, task)
    await person.call("POST", f"/capture/tasks/{task}/consent", lab.consent())
    draft = await lab.profile(publish=False)
    calls = (lambda: person.call("GET", f"/capture/tasks/{task}/bundle"), lambda: lab.staff.call("POST", f"/admin/capture/profiles/{draft['profile_version_id']}/publish"))
    unavailable = (503, "signing_unavailable")
    rfc8032_test_1 = "9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60"
    for change in ({"capture_signing_private_key": None}, {"capture_signing_key_id": None}, {"capture_signing_private_key": rfc8032_test_1},
                   {"capture_signing_private_key": "not-hex"}, {"capture_signing_key_id": "wrong"}, {"capture_revoked_key_ids": f"cap-202601-01, {KEY_ID}"}):
        with monkeypatch.context() as m:
            for name, value in change.items():
                m.setattr(settings, name, value)
            for call in calls:
                assert code(await call()) == unavailable, change
    # Rotation: the profile keeps its old signature, the manifest uses the new key.
    with monkeypatch.context() as m:
        m.setattr(settings, "capture_signing_key_id", "cap-202701-01")
        m.setattr(settings, "capture_signing_private_key", "22" * 32)
        bundle = (await calls[0]()).json()
        assert bundle["manifest"]["key_id"] == "cap-202701-01" and bundle["capture_profile"]["key_id"] == KEY_ID
        m.setattr(settings, "capture_revoked_key_ids", KEY_ID)
        assert code(await calls[0]()) == unavailable
    signing._load.cache_clear()
    assert (await calls[0]()).status_code == 200
    signing._load.cache_clear()
    with caplog.at_level("INFO", logger="egvox.capture"):
        signing.announce_signing_key()
        assert f"public_key={PUBLIC[KEY_ID].hex()}" in caplog.text
        for bad in (rfc8032_test_1, "not-hex", None):
            monkeypatch.setattr(settings, "capture_signing_private_key", bad)
            caplog.clear()
            signing.announce_signing_key()  # never stops the API
            assert "capture_signing_key_refused" in caplog.text
        monkeypatch.setattr(settings, "capture_signing_key_id", None)
        signing.announce_signing_key()
        assert "capture_signing_key_absent" in caplog.text
    assert not any(seed in caplog.text for seed in (SEED, rfc8032_test_1, "22" * 32))


# ----------------------------------------------------------------------------------------------- authorization matrix
def matrix(task="x", reservation="x", profile="x"):
    body = {"profile": EXAMPLE}
    return {
        ("GET", "/capture/tasks"): ("/capture/tasks", None),
        ("GET", "/capture/tasks/{id}"): (f"/capture/tasks/{task}", None),
        ("POST", "/capture/tasks/{id}/reservations"): (f"/capture/tasks/{task}/reservations", None),
        ("POST", "/capture/tasks/{id}/consent"): (f"/capture/tasks/{task}/consent", {
            "binding_version": 1, "consent_document_id": str(uuid4()), "prohibited_scenes_document_id": str(uuid4()), "minimum_age_confirmed": True}),
        ("POST", "/capture/reservations/{id}/release"): (f"/capture/reservations/{reservation}/release", None),
        ("GET", "/capture/tasks/{id}/bundle"): (f"/capture/tasks/{task}/bundle", None),
        ("GET", "/admin/capture/profiles"): ("/admin/capture/profiles", None),
        ("POST", "/admin/capture/profiles"): ("/admin/capture/profiles", body),
        ("PUT", "/admin/capture/profiles/{id}"): (f"/admin/capture/profiles/{profile}", body),
        ("POST", "/admin/capture/profiles/{id}/publish"): (f"/admin/capture/profiles/{profile}/publish", None),
        ("GET", "/admin/capture/task-sources"): ("/admin/capture/task-sources?kind=work_order_binding", None),
        ("GET", "/admin/capture/tasks"): ("/admin/capture/tasks", None),
        ("POST", "/admin/capture/tasks"): ("/admin/capture/tasks", None),
        ("POST", "/admin/capture/tasks/{id}/release"): (f"/admin/capture/tasks/{task}/release", GATE),
        ("POST", "/admin/capture/tasks/{id}/revoke"): (f"/admin/capture/tasks/{task}/revoke", {"reason": "Not allowed to"}),
    }


@needs_db
async def test_staff_find_the_source_of_a_task(lab):
    person, other = await lab.contributor(), await lab.contributor()
    spec = await lab.specification()
    wo = await lab.work_order(person, spec)
    await lab.bind(wo, spec, 2)
    canceled = await lab.work_order(person, spec, status="canceled")

    async def find(kind, q):
        r = await lab.staff.call("GET", f"/admin/capture/task-sources?kind={kind}&q={q}")
        assert r.status_code == 200 and person.user not in r.text and str(TERMS["freelancer_gross_minor"]) not in r.text
        return conforms("AdminTaskSourceList", r.json())["items"]
    [item] = await find("work_order_binding", f"wo-20261228-{wo[:8]}")
    assert item["source"] == {"kind": "work_order_binding", "work_order_id": wo, "binding_version": 2}
    assert (item["outcome"], item["has_sop"], item["specification"]) == ("ok", True, {"title": "Test spec", "version": 1, "fields": FIELDS})
    assert await find("work_order_binding", canceled[:8]) == []
    task = await lab.task(item["source"], release=False)
    listed = (await lab.staff.call("GET", "/admin/capture/tasks")).json()["items"]
    assert next(t for t in listed if t["id"] == task)["source_summary"] == {k: item[k] for k in ("code", "title", "organization_name")}

    for people, outcome in ((([person, other]), "ok"), ([], "specification_missing")):
        package = (await lab.package(people, spec))["work_package_id"]
        code_ = await lab.pool.fetchval("select p.code from public.official_projects p join public.official_project_work_packages w on w.project_id=p.id where w.id=$1::uuid", package)
        [item] = await find("official_work_package", code_)
        assert (item["code"], item["outcome"]) == (f"{code_} / WP-01", outcome)
        assert item["source"] == ({"kind": "official_work_package", "work_package_id": package} if people else None)
        assert (item["specification"] is None) == (not people)


@needs_db
async def test_a_legal_text_with_undecided_points_cannot_be_published(lab):
    row = await lab.world.pool.fetchval("""insert into public.country_legal_documents(document_kind,country_code,locale,version,title,body,created_by)
      values('capture_consent',$1,'en','2026-12-09','Test document',$2,$3::uuid) returning id::text""",
      lab.country, "[[Undecided]] " + "Synthetic text for a test. " * 3, lab.staff.user)
    r = await (await lab.world.session(staff="super_admin")).call("POST", f"/admin/global/legal-documents/{row}/publish")
    assert r.status_code == 409 and "undecided points" in r.json()["error"]["message"]
    with pytest.raises(asyncpg.CheckViolationError):
        await lab.world.pool.execute("update public.country_legal_documents set status='published' where id=$1::uuid", row)


def test_the_matrix_covers_every_route_and_the_contract():
    routes = {(m, r.path) for module in (tasks, admin_tasks) for r in module.router.routes for m in r.methods}
    contract = {(m.upper(), p) for p, item in SPEC["paths"].items() for m, op in item.items() if op["x-phase"] == "C3"}
    assert routes == set(matrix()) == contract


@needs_db
async def test_denials_for_every_route(lab):
    owner, _, task = await lab.ready()
    held = (await reserve(owner, task)).json()["id"]
    draft = (await lab.profile(publish=False))["profile_version_id"]
    world, stranger, suspended = lab.world, await lab.contributor(), await lab.contributor()  # noqa: F811
    await lab.pool.execute("update public.profiles set status='suspended' where id=$1::uuid", suspended.user)
    unbound = await world.session(owner.user)
    reviewer, no_mfa = await world.session(staff="qa_reviewer"), await world.session(staff="data_operations", mfa=False)
    routes = matrix(task, held, draft)
    routes["POST", "/admin/capture/tasks"] = ("/admin/capture/tasks", await lab.task_input({"kind": "official_work_package", "work_package_id": str(uuid4())}))
    for (method, template), (path, body) in routes.items():
        where = f"{method} {template}"
        assert (await world.client.request(method, "/api/v1" + path, json=body)).status_code == 401, where
        assert (await suspended.call(method, path, body, key=key())).status_code == 403, where
        if template.startswith("/admin/"):
            for person in (owner, stranger, reviewer, no_mfa):
                assert (await person.call(method, path, body)).status_code == 403, where
        else:
            assert (await unbound.call(method, path, body, device=owner.device, key=key())).status_code == 403, where
            if template != "/capture/tasks":
                assert (await stranger.call(method, path, body, key=key())).status_code == 404, where
    assert (await stranger.call("GET", "/capture/tasks")).json()["items"] == []
    # The database refuses staff functions without a recent second factor, whatever the API does.
    async with lab.pool.acquire() as c, c.transaction():
        await c.execute("select set_config('request.jwt.claims',$1,true)", json.dumps({"sub": no_mfa.user, "aal": "aal1"}))
        with pytest.raises(asyncpg.InsufficientPrivilegeError):
            await c.execute("select public.revoke_capture_task($1::uuid,'Not allowed to')", task)
    assert await lab.pool.fetchval("select state from public.capture_task_reservations where id=$1::uuid", held) == "HELD"
    assert await lab.pool.fetchval("select state from public.capture_tasks where id=$1::uuid", task) == "released"
