"""Phase 18 push worker contracts (no database; the Expo push service is mocked)."""
import asyncio
import json
import os

import httpx
import pytest
from pydantic import ValidationError

os.environ.setdefault("DATABASE_URL", "postgresql://localhost/egvox_unused")
os.environ.setdefault("SUPABASE_URL", "http://local.test")

from domains.devices.api.router import PushTokenInput  # noqa: E402
from workers import push_notifications as push  # noqa: E402

ROW = {"token": "ExponentPushToken[AAAAAAAAAAAAAAAAAAAA]", "title": "Work Order created", "body": "Work Order WO-1 was created (funding confirmed).",
       "resource_type": "work_order", "resource_id": "11111111-1111-1111-1111-111111111111", "notification_id": "22222222-2222-2222-2222-222222222222",
       "locale": "id"}


def test_push_message_is_the_localized_in_app_notification():
    m = push.message(ROW)
    assert m["to"] == ROW["token"] and m["title"] == "Work Order dibuat" and m["data"]["resource_type"] == "work_order"
    assert set(m["data"]) == {"notification_id", "resource_type", "resource_id"}


def test_send_posts_a_batch_and_requires_one_ticket_per_message():
    seen = {}
    def handler(request: httpx.Request):
        seen["body"] = json.loads(request.content)
        return httpx.Response(200, json={"data": [{"status": "ok", "id": "ticket-1"}]})
    push._TRANSPORT = httpx.MockTransport(handler)
    try:
        assert asyncio.run(push.send([ROW]))[0]["status"] == "ok" and seen["body"][0]["to"] == ROW["token"]
        push._TRANSPORT = httpx.MockTransport(lambda r: httpx.Response(200, json={"data": []}))
        with pytest.raises(RuntimeError):
            asyncio.run(push.send([ROW]))
        push._TRANSPORT = httpx.MockTransport(lambda r: httpx.Response(503, json={}))
        with pytest.raises(RuntimeError):
            asyncio.run(push.send([ROW]))
    finally:
        push._TRANSPORT = None


def test_only_expo_tokens_and_known_platforms_register():
    PushTokenInput.model_validate({"token": ROW["token"], "platform": "android"})
    for bad in ({"token": "abc"}, {"platform": "windows"}):
        with pytest.raises(ValidationError):
            PushTokenInput.model_validate({"token": ROW["token"], "platform": "android", **bad})
