from pathlib import Path

import pytest

from shared.email_delivery import (
    EmailDeliveryError,
    OutboundEmail,
    deliver_with_retry,
    invitation_email,
    invitation_link,
)


class FlakyProvider:
    def __init__(self, failures: int):
        self.failures = failures
        self.calls = 0

    async def send(self, message: OutboundEmail) -> None:
        self.calls += 1
        if self.calls <= self.failures:
            raise EmailDeliveryError("provider_delivery_failed")


@pytest.mark.asyncio
async def test_invitation_delivery_retries_transient_provider_errors():
    provider = FlakyProvider(failures=2)
    message = OutboundEmail("member@example.test", "Invitation", "text", "<p>html</p>")
    status, attempts, error = await deliver_with_retry(provider, message, max_attempts=3)
    assert (status, attempts, error) == ("sent", 3, None)
    assert provider.calls == 3


@pytest.mark.asyncio
async def test_invitation_delivery_stops_after_bounded_attempts():
    provider = FlakyProvider(failures=5)
    message = OutboundEmail("member@example.test", "Invitation", "text", "<p>html</p>")
    status, attempts, error = await deliver_with_retry(provider, message, max_attempts=3)
    assert (status, attempts, error) == ("failed", 3, "provider_delivery_failed")
    assert provider.calls == 3


@pytest.mark.asyncio
async def test_missing_provider_does_not_claim_delivery_or_retry():
    class MissingProvider:
        async def send(self, message: OutboundEmail) -> None:
            raise EmailDeliveryError("provider_not_configured")

    message = OutboundEmail("member@example.test", "Invitation", "text", "<p>html</p>")
    assert await deliver_with_retry(MissingProvider(), message) == (
        "failed", 0, "provider_not_configured"
    )


def test_invitation_template_escapes_content_and_encodes_token():
    token = "raw/token?&value"
    url = invitation_link("https://egvox.com/", token)
    assert url == "https://egvox.com/accept-invitation#token=raw%2Ftoken%3F%26value"
    mail = invitation_email(
        "member@example.test", "<Acme & Co>", "enterprise_member", url,
        "2026-12-01T00:00:00+00:00",
    )
    assert "&lt;Acme &amp; Co&gt;" in mail.html
    assert "&lt;Acme &amp; Co&gt;" in mail.subject or "<Acme & Co>" in mail.subject
    assert token not in mail.html


def test_invitation_api_never_returns_raw_token_and_outbox_never_persists_it():
    root = Path(__file__).resolve().parents[2]
    router = (root / "backend/domains/organizations/api/router.py").read_text()
    migration = (root / "supabase/migrations/20261129000100_invitation_email_delivery.sql").read_text()
    invitation_route = router.split('@router.post("/organizations/{oid}/invitations"', 1)[1].split(
        '@router.post("/organizations/invitations/accept")', 1
    )[0]
    resend_route = router.split('@router.post("/organizations/{oid}/invitations/{iid}/resend")', 1)[1].split(
        '@router.patch("/organizations/{oid}/members/{mid}")', 1
    )[0]
    assert '"token": raw' not in invitation_route
    assert '"token":raw' not in resend_route
    assert "raw_token" not in migration.lower()
    assert "invitation_url" not in migration.lower()
    assert "message_body" not in migration.lower()
    assert "last_error_code" in migration
    assert "delivery_attempts" in router
