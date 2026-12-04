"""Email transport selection and Resend HTTPS error mapping (no network)."""
import asyncio
import os

import httpx
import pytest

os.environ.setdefault("DATABASE_URL", "postgresql://localhost/egvox_unused")
os.environ.setdefault("SUPABASE_URL", "http://local.test")

from shared import email_delivery  # noqa: E402
from shared.email_delivery import (  # noqa: E402
    EmailDeliveryError, OutboundEmail, ResendEmailProvider, SMTPEmailProvider, default_email_provider, email_transport,
)

MAIL = OutboundEmail(recipient="user@example.test", subject="S", text="T", html="<p>T</p>")


def _cfg(monkeypatch, **values):
    for key in ("resend_api_key", "smtp_username", "smtp_password", "smtp_host", "smtp_from"):
        monkeypatch.setattr(email_delivery.settings, key, values.get(key))


def test_resend_api_key_selects_https(monkeypatch):
    _cfg(monkeypatch, resend_api_key="re_test", smtp_from="EgvoX <no-reply@example.test>")
    assert isinstance(default_email_provider(), ResendEmailProvider) and email_transport() == "resend_https"


def test_resend_smtp_credentials_use_https(monkeypatch):
    _cfg(monkeypatch, smtp_username="resend", smtp_password="re_test", smtp_host="smtp.resend.com", smtp_from="a@example.test")
    assert isinstance(default_email_provider(), ResendEmailProvider)


def test_other_smtp_uses_smtp(monkeypatch):
    _cfg(monkeypatch, smtp_username="user", smtp_password="pw", smtp_host="mail.example.test", smtp_from="a@example.test")
    assert isinstance(default_email_provider(), SMTPEmailProvider) and email_transport() == "smtp"


def test_missing_sender_is_not_configured(monkeypatch):
    _cfg(monkeypatch, resend_api_key="re_test")
    assert email_transport() is None
    with pytest.raises(EmailDeliveryError) as err:
        asyncio.run(ResendEmailProvider("re_test").send(MAIL))
    assert err.value.code == "provider_not_configured"


@pytest.mark.parametrize("status,code", [(200, None), (401, "provider_auth_failed"), (422, "provider_rejected_message"),
                                         (500, "provider_delivery_failed")])
def test_resend_status_mapping(monkeypatch, status, code):
    _cfg(monkeypatch, resend_api_key="re_test", smtp_from="a@example.test")
    seen = {}

    def handler(request: httpx.Request) -> httpx.Response:
        seen["auth"] = request.headers.get("authorization")
        seen["body"] = request.content
        return httpx.Response(status, json={"id": "x"})

    real = httpx.AsyncClient
    monkeypatch.setattr(email_delivery.httpx, "AsyncClient", lambda **kw: real(transport=httpx.MockTransport(handler), **kw))
    if code is None:
        asyncio.run(ResendEmailProvider("re_test").send(MAIL))
    else:
        with pytest.raises(EmailDeliveryError) as err:
            asyncio.run(ResendEmailProvider("re_test").send(MAIL))
        assert err.value.code == code
    assert seen["auth"] == "Bearer re_test" and b"user@example.test" in seen["body"]
