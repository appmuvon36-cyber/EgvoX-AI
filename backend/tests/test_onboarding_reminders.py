"""Automatic onboarding reminders: delivery per kind and outcome recording (migration 20261223000100)."""
import asyncio
import json
import os

os.environ.setdefault("DATABASE_URL", "postgresql://localhost/egvox_unused")
os.environ.setdefault("SUPABASE_URL", "http://local.test")

import httpx  # noqa: E402

from workers import onboarding_reminders as w  # noqa: E402

ITEMS = [
    {"id": "00000000-0000-0000-0000-0000000000a1", "kind": "confirm_email", "step": 1, "locale": "id", "email": "a@x.test",
     "title": None, "body": None},
    {"id": "00000000-0000-0000-0000-0000000000a2", "kind": "complete_onboarding", "step": 2, "locale": "en", "email": "b@x.test",
     "title": "Complete your EgvoX onboarding", "body": "Finish onboarding in your Workspace."},
]


class FakeConn:
    def __init__(self, log):
        self.log = log

    async def fetchval(self, sql, *args):
        self.log.append(("claim", args))
        return json.dumps(ITEMS)

    async def execute(self, sql, *args):
        self.log.append(("record", args))


class FakePool:
    def __init__(self):
        self.log = []

    def acquire(self):
        pool = self

        class Ctx:
            async def __aenter__(self):
                return FakeConn(pool.log)

            async def __aexit__(self, *exc):
                return False
        return Ctx()


class FakeProvider:
    def __init__(self):
        self.sent = []

    async def send(self, message):
        self.sent.append(message)


def test_each_kind_is_delivered_and_recorded(monkeypatch):
    requests = []

    def handler(request: httpx.Request):
        requests.append(request)
        return httpx.Response(200, json={})

    provider = FakeProvider()
    monkeypatch.setattr(w, "_TRANSPORT", httpx.MockTransport(handler))
    monkeypatch.setattr(w, "default_email_provider", lambda: provider)
    monkeypatch.setattr(w.settings, "supabase_anon_key", "anon-placeholder")
    pool = FakePool()
    assert asyncio.run(w.run_once(pool)) == 2

    # Unconfirmed account: Supabase Auth resends its own confirmation, redirecting to the localized verify page.
    assert len(requests) == 1
    body = json.loads(requests[0].content)
    assert body == {"type": "signup", "email": "a@x.test"} and requests[0].url.path == "/auth/v1/resend"
    assert "%2Fid%2Fverify-email" in str(requests[0].url) and requests[0].headers["apikey"] == "anon-placeholder"
    # Confirmed account: the templated onboarding email links to the Workspace.
    assert len(provider.sent) == 1 and provider.sent[0].recipient == "b@x.test" and "/workspace" in provider.sent[0].text
    records = [args for kind, args in pool.log if kind == "record"]
    assert records == [(ITEMS[0]["id"], "sent", None), (ITEMS[1]["id"], "sent", None)]


def test_missing_auth_key_is_recorded_as_skipped(monkeypatch):
    monkeypatch.setattr(w.settings, "supabase_anon_key", None)
    assert asyncio.run(w.resend_confirmation(ITEMS[0])) == ("skipped", "auth_not_configured")


def test_auth_rejection_is_recorded_as_failed(monkeypatch):
    monkeypatch.setattr(w, "_TRANSPORT", httpx.MockTransport(lambda r: httpx.Response(429, json={})))
    monkeypatch.setattr(w.settings, "supabase_anon_key", "anon-placeholder")
    assert asyncio.run(w.resend_confirmation(ITEMS[0])) == ("failed", "auth_429")
