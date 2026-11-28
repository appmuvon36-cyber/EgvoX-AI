from __future__ import annotations

import asyncio
import smtplib
import ssl
from dataclasses import dataclass
from email.message import EmailMessage as SMTPMessage
from html import escape
from typing import Protocol
from urllib.parse import quote

from shared.config import settings


@dataclass(frozen=True)
class OutboundEmail:
    recipient: str
    subject: str
    text: str
    html: str


class EmailProvider(Protocol):
    async def send(self, message: OutboundEmail) -> None: ...


class EmailDeliveryError(RuntimeError):
    def __init__(self, code: str):
        super().__init__(code)
        self.code = code


class SMTPEmailProvider:
    """Provider adapter. SMTP is one transport; domain code depends only on EmailProvider."""

    async def send(self, message: OutboundEmail) -> None:
        cfg = settings
        if not all((cfg.smtp_host, cfg.smtp_from)):
            raise EmailDeliveryError("provider_not_configured")
        await asyncio.to_thread(self._send_sync, message)

    @staticmethod
    def _send_sync(message: OutboundEmail) -> None:
        cfg = settings
        if not cfg.smtp_host or not cfg.smtp_from:
            raise EmailDeliveryError("provider_not_configured")
        mail = SMTPMessage()
        mail["From"] = cfg.smtp_from
        mail["To"] = message.recipient
        mail["Subject"] = message.subject
        mail.set_content(message.text)
        mail.add_alternative(message.html, subtype="html")
        try:
            if cfg.smtp_use_ssl:
                with smtplib.SMTP_SSL(cfg.smtp_host, cfg.smtp_port, timeout=cfg.smtp_timeout_seconds,
                                      context=ssl.create_default_context()) as client:
                    if cfg.smtp_username:
                        client.login(cfg.smtp_username, cfg.smtp_password or "")
                    client.send_message(mail)
            else:
                with smtplib.SMTP(cfg.smtp_host, cfg.smtp_port, timeout=cfg.smtp_timeout_seconds) as client:
                    client.ehlo()
                    if cfg.smtp_use_starttls:
                        client.starttls(context=ssl.create_default_context())
                        client.ehlo()
                    if cfg.smtp_username:
                        client.login(cfg.smtp_username, cfg.smtp_password or "")
                    client.send_message(mail)
        except (smtplib.SMTPException, OSError, TimeoutError) as exc:
            # Never persist provider responses: they may contain addresses or server details.
            raise EmailDeliveryError("provider_delivery_failed") from exc


def invitation_email(
    recipient: str, organization_name: str, role_id: str, invitation_url: str, expires_at: str
) -> OutboundEmail:
    org = escape(organization_name)
    role = escape(role_id.replace("_", " ").title())
    url = escape(invitation_url, quote=True)
    expiry = escape(expires_at)
    return OutboundEmail(
        recipient=recipient,
        subject=f"Invitation to join {organization_name} on EgvoX",
        text=(
            f"You have been invited to join {organization_name} on EgvoX as {role}.\n"
            f"Accept the invitation: {invitation_url}\n"
            f"This one-time link expires at {expires_at}. If you did not expect this invitation, ignore it."
        ),
        html=(
            f"<p>You have been invited to join <strong>{org}</strong> on EgvoX as {role}.</p>"
            f'<p><a href="{url}">Review and accept invitation</a></p>'
            f"<p>This one-time link expires at {expiry}. If you did not expect this invitation, ignore it.</p>"
        ),
    )


async def deliver_with_retry(
    provider: EmailProvider, message: OutboundEmail, max_attempts: int = 3
) -> tuple[str, int, str | None]:
    if max_attempts < 1 or max_attempts > 5:
        raise ValueError("max_attempts must be between 1 and 5")
    for attempt in range(1, max_attempts + 1):
        try:
            await provider.send(message)
            return "sent", attempt, None
        except EmailDeliveryError as exc:
            if exc.code == "provider_not_configured":
                return "failed", attempt - 1, exc.code
            if attempt == max_attempts:
                return "failed", attempt, exc.code
            await asyncio.sleep(0.1 * attempt)
        except Exception:
            if attempt == max_attempts:
                return "failed", attempt, "provider_delivery_failed"
            await asyncio.sleep(0.1 * attempt)
    return "failed", max_attempts, "provider_delivery_failed"


def invitation_link(base_url: str, token: str) -> str:
    # Keep the one-time token in the URL fragment: it is not sent in HTTP requests or referrers.\n    return f"{base_url.rstrip('/')}/accept-invitation#token={quote(token, safe='')}"
