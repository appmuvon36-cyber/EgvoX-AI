"""Capture FR-C-07: the list of phones is advice that staff keep on the server. The phones here are made up."""
import json
from uuid import uuid4

from domains.capture.api.phone_models import PhoneModelInput
from test_capture_devices import PACKAGES, code, conforms, needs_db, world  # noqa: F401
from test_capture_tasks import lab  # noqa: F401

ADMIN = "/admin/capture/phone-models"
DRAFTS = json.loads((PACKAGES / "api-contracts/capture/phone-models.draft.json").read_text())


def phone(*codes, **over):
    return {"platform": "android", "brand": "Test", "name": "Test phone", "recommendation": "recommended", "camera_note": {"en": "Test note", "id": "Catatan uji"},
            "identifiers": list(codes), "source_url": "https://example.com/phone", "test_report": None, "status": "active", **over}


def test_the_drafts_in_the_repository_are_valid_and_share_no_code():
    seen = set()
    for row in DRAFTS:
        entry = PhoneModelInput(**row)
        assert (entry.status, entry.test_report) == ("draft", None)
        codes = {(entry.platform, i.lower()) for i in entry.identifiers}
        assert not codes & seen
        seen |= codes


@needs_db
async def test_staff_keep_the_list_and_every_answer_names_the_phone(lab):  # noqa: F811
    tag = uuid4().hex[:8].upper()
    model, longer, iphone = f"T_{tag}%", f"X T_{tag}%", f"iTest{tag},1"
    person, staff = await lab.contributor(), await lab.world.session(staff="super_admin")

    async def add(body):
        return await staff.call("POST", ADMIN, body)

    async def seen(reported, platform="android"):
        await lab.pool.execute("update public.capture_devices set model=$2,platform=$3 where id=$1::uuid", person.device, reported, platform)
        [device] = (await person.call("GET", "/capture/devices")).json()["items"]
        found = conforms("Device", device)["phone_model"]
        return found and found["name"]

    # Nothing is refused or invented for a phone that is not listed.
    assert await seen(f"Maker {model}") is None
    r = await add(phone(model.lower(), name="Short", status="draft"))
    assert r.status_code == 201, r.text
    row = conforms("AdminPhoneModel", r.json())
    assert await seen(f"Maker {model}") is None  # a draft stays with the staff
    assert (await staff.call("PUT", f"{ADMIN}/{row['id']}", phone(model, name="Short"))).status_code == 200
    assert (await add(phone(longer, name="Long", recommendation="known", source_url=None))).status_code == 201
    assert (await add(phone(iphone, platform="ios", name="iPhone", test_report="Test report 1"))).status_code == 201
    names = [await seen(m) for m in (model, f"Maker {model.lower()}", f"Maker {longer}", f"Maker{model}", f"Maker {model}2", f"Maker T-{tag}1")]
    assert names == ["Short", "Short", "Long", None, None, None]
    assert [await seen(m, "ios") for m in (iphone, f"Apple {iphone}", model)] == ["iPhone", None, None]
    admin = (await staff.call("GET", "/admin/capture/devices?limit=100")).json()["items"]
    assert all(conforms("AdminDevice", d) for d in admin)

    items = {p["name"]: p for p in conforms("PhoneModelList", (await person.call("GET", "/capture/phone-models")).json())["items"] if p["name"] in ("Short", "Long", "iPhone")}
    assert "Long" not in items and (items["Short"]["verification"], items["iPhone"]["verification"]) == ("published_specification", "team_tested")

    r = await add(phone(f"new{tag}", model.lower()))
    assert code(r) == (409, "phone_model_taken") and r.json()["error"]["details"]["identifiers"] == [model.lower()]
    assert (await add(phone(model, status="draft"))).status_code == 201
    assert (await add(phone(model, platform="ios"))).status_code == 201
    assert (await staff.call("PUT", f"{ADMIN}/{row['id']}", phone(model, platform="ios"))).status_code == 422
    assert (await staff.call("PUT", f"{ADMIN}/{uuid4()}", phone(model))).status_code == 404
    for bad in ({"source_url": None}, {"source_url": "http://example.com"}, {"identifiers": []}, {"identifiers": ["abc", "ABC "]}, {"extra": 1}):
        r = await add({**phone(f"bad{tag}"), **bad})
        assert code(r) == (422, "VALIDATION_ERROR"), bad
    assert (await staff.call("PUT", f"{ADMIN}/{row['id']}", phone(model, status="retired"))).status_code == 200
    assert await seen(f"Maker {model}") is None
    page = conforms("AdminPhoneModelPage", (await staff.call("GET", f"{ADMIN}?limit=2")).json())
    more = conforms("AdminPhoneModelPage", (await staff.call("GET", f"{ADMIN}?limit=100&cursor={page['next_cursor']}")).json())
    assert row["id"] in {p["id"] for p in more["items"]}
    assert await lab.pool.fetchval("select count(*) from public.audit_events where target_type='capture_phone_model' and target_id=$1::uuid", row["id"]) == 3
    # The list belongs to staff with a recent second factor.
    for who in (person, await lab.world.session(staff="super_admin", mfa=False)):
        assert (await who.call("GET", ADMIN)).status_code == 403 and (await who.call("POST", ADMIN, phone(f"z{tag}"))).status_code == 403
