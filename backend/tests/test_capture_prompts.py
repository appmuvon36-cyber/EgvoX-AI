"""Capture C7: prompt catalogs are drafted, approved by publishing, and reach the phone through the profile that names them."""
import copy
import json
from uuid import uuid4

from domains.capture.api import prompts
from domains.capture.contracts import open_envelope
from shared.config import settings
from test_capture_devices import PACKAGES, code, conforms, needs_db, world  # noqa: F401
from test_capture_openapi import SPEC
from test_capture_tasks import KEY_ID, PUBLIC, lab, profile_document, reserve  # noqa: F401

EXAMPLE = json.loads((PACKAGES / "json-schemas/capture/examples/prompt-catalog.json").read_text())
CATALOGS = "/admin/capture/prompt-catalogs"


def catalog_document(**over):
    return {**copy.deepcopy(EXAMPLE), "catalog_version_id": str(uuid4()), **over}


async def draft(lab, **over):  # noqa: F811
    if "version" not in over:  # versions are unique in the whole table
        over["version"] = await lab.pool.fetchval("select coalesce(max(version),0)+1 from public.capture_prompt_catalogs")
    doc = catalog_document(**over)
    r = await lab.staff.call("POST", CATALOGS, {"catalog": doc})
    assert r.status_code == 201, r.text
    return doc, f"{CATALOGS}/{doc['catalog_version_id']}"


def naming(doc, **cooldowns):
    profile = profile_document()
    profile["guidance"].update(prompt_catalog_version_id=doc["catalog_version_id"], global_cooldown_ms=1, cooldowns_ms=cooldowns)
    return profile


COOLDOWNS = dict.fromkeys({p["cooldown_key"] for p in EXAMPLE["prompts"]}, 1)


@needs_db
async def test_a_catalog_is_edited_as_a_draft_and_frozen_when_published(lab, monkeypatch):  # noqa: F811
    doc, path = await draft(lab)
    for catalog in (doc, catalog_document(version=doc["version"])):  # the id, then the version, exists
        assert code(await lab.staff.call("POST", CATALOGS, {"catalog": catalog})) == (422, "VALIDATION_ERROR")
    seven_words = copy.deepcopy(doc)
    seven_words["prompts"][0]["text"]["id"] = "satu dua tiga empat lima enam tujuh"
    for bad in ({**doc, "extra": 1}, {**doc, "version": 1.0}, catalog_document(), seven_words, {**doc, "prompts": doc["prompts"] * 2}):
        assert code(await lab.staff.call("PUT", path, {"catalog": bad})) == (422, "VALIDATION_ERROR")
    unknown = catalog_document()
    assert (await lab.staff.call("PUT", f"{CATALOGS}/{unknown['catalog_version_id']}", {"catalog": unknown})).status_code == 404
    doc["prompts"][0]["text"]["en"] = "Show the target object."
    changed = conforms("AdminPromptCatalog", (await lab.staff.call("PUT", path, {"catalog": doc})).json())
    assert (changed["status"], changed["sha256"], changed["catalog"]) == ("draft", None, doc)
    with monkeypatch.context() as m:
        m.setattr(settings, "capture_signing_private_key", None)
        assert code(await lab.staff.call("POST", f"{path}/publish")) == (503, "signing_unavailable")
    done = conforms("AdminPromptCatalog", (await lab.staff.call("POST", f"{path}/publish")).json())
    assert done["status"] == "published" and done["key_id"] == KEY_ID and done["published_at"]
    for call in (("PUT", path, {"catalog": doc}), ("POST", f"{path}/publish", None)):
        assert code(await lab.staff.call(*call)) == (409, "prompt_catalog_immutable")
    assert conforms("AdminPromptCatalogPage", (await lab.staff.call("GET", f"{CATALOGS}?limit=1")).json())["items"] == [done]
    actions = await lab.pool.fetch("select action from public.audit_events where target_id=$1::uuid order by created_at", doc["catalog_version_id"])
    assert [a["action"] for a in actions] == [f"capture.prompt_catalog_{x}" for x in ("created", "updated", "published")]


@needs_db
async def test_a_draft_edited_during_publishing_is_not_signed(lab, monkeypatch):  # noqa: F811
    doc, path = await draft(lab)
    sign = prompts.sign_document
    monkeypatch.setattr(prompts, "sign_document", lambda document: sign({**document, "version": document["version"] + 1}))
    r = await lab.staff.call("POST", f"{path}/publish")
    assert code(r) == (422, "prompt_catalog_invalid") and r.json()["error"]["details"]["issues"] == [{"path": "/", "rule": "draft_changed"}]


@needs_db
async def test_a_profile_needs_a_published_catalog_with_every_cooldown_and_voice_stays_off(lab):  # noqa: F811
    doc, path = await draft(lab)

    async def publish(profile):
        assert (await lab.staff.call("POST", "/admin/capture/profiles", {"profile": profile})).status_code == 201
        return await lab.staff.call("POST", f"/admin/capture/profiles/{profile['profile_version_id']}/publish")

    def issues(r):
        assert code(r) == (422, "profile_invalid"), r.text
        return [(i["path"], i["rule"]) for i in r.json()["error"]["details"]["issues"]]
    for named in (doc, catalog_document()):
        assert issues(await publish(naming(named, **COOLDOWNS))) == [("/guidance/prompt_catalog_version_id", "prompt_catalog_not_published")]
    assert (await lab.staff.call("POST", f"{path}/publish")).status_code == 200
    first = min(COOLDOWNS)
    assert issues(await publish(naming(doc, **{k: v for k, v in COOLDOWNS.items() if k != first}))) == [(f"/guidance/cooldowns_ms/{first}", "cooldown_missing")]
    voice = naming(doc, **COOLDOWNS)
    voice["guidance"].update(voice_enabled=True, evaluation_report_id=str(uuid4()))
    assert code(await publish(voice)) == (422, "feature_not_available")
    assert (await publish(naming(doc, **COOLDOWNS))).status_code == 200


@needs_db
async def test_the_phone_receives_the_catalog_its_profile_names(lab, monkeypatch):  # noqa: F811
    doc, path = await draft(lab)
    done = (await lab.staff.call("POST", f"{path}/publish")).json()
    person, _, task = await lab.ready()
    await lab.raw("""update public.capture_profile_versions p set profile=jsonb_set(p.profile,'{guidance}',$2::jsonb)
      from public.capture_tasks t where t.profile_version_id=p.id and t.id=$1::uuid""", task, json.dumps(naming(doc, **COOLDOWNS)["guidance"]))
    await reserve(person, task)
    assert (await person.call("POST", f"/capture/tasks/{task}/consent", lab.consent())).status_code == 200
    bundle = conforms("Bundle", (await person.call("GET", f"/capture/tasks/{task}/bundle")).json())
    assert open_envelope(bundle["prompt_catalog"], PUBLIC, "prompt_catalog") == doc
    manifest = open_envelope(bundle["manifest"], PUBLIC, "task_bundle_manifest")
    assert manifest["prompt_catalog"] == {"version_id": doc["catalog_version_id"], "sha256": done["sha256"]}
    # A catalog signed with a revoked key is never sent, and the recording cannot start without it.
    monkeypatch.setattr(settings, "capture_signing_key_id", "cap-202701-01")
    monkeypatch.setattr(settings, "capture_signing_private_key", "22" * 32)
    monkeypatch.setattr(settings, "capture_revoked_key_ids", KEY_ID)
    await lab.raw("""update public.capture_profile_versions p set key_id='cap-202701-01' from public.capture_tasks t
      where t.profile_version_id=p.id and t.id=$1::uuid""", task)
    assert code(await person.call("GET", f"/capture/tasks/{task}/bundle")) == (503, "signing_unavailable")


def matrix(catalog_id="x", body=None):
    return {("GET", CATALOGS): (CATALOGS, None), ("POST", CATALOGS): (CATALOGS, body),
            ("PUT", CATALOGS + "/{id}"): (f"{CATALOGS}/{catalog_id}", body), ("POST", CATALOGS + "/{id}/publish"): (f"{CATALOGS}/{catalog_id}/publish", None)}


def test_the_matrix_covers_every_route_and_the_contract():
    routes = {(m, r.path) for r in prompts.router.routes for m in r.methods}
    assert routes == set(matrix()) == {(m.upper(), p) for p, item in SPEC["paths"].items() for m, op in item.items() if op["x-phase"] == "C7"}


@needs_db
async def test_denials_for_every_route(lab):  # noqa: F811
    doc, _ = await draft(lab)
    people = [await lab.contributor(), await lab.world.session(staff="qa_reviewer"), await lab.world.session(staff="data_operations", mfa=False)]
    for (method, _template), (path, body) in matrix(doc["catalog_version_id"], {"catalog": doc}).items():
        assert (await lab.world.client.request(method, "/api/v1" + path, json=body)).status_code == 401, path
        for person in people:
            assert (await person.call(method, path, body)).status_code == 403, path
    assert await lab.pool.fetchval("select status from public.capture_prompt_catalogs where id=$1::uuid", doc["catalog_version_id"]) == "draft"
