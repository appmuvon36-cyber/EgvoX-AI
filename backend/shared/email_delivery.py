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


_INVITATION_COPY = {
    "en": {
        "subject": "Invitation to join {org} on EgvoX",
        "lead": "You have been invited to join {org} on EgvoX as {role}.",
        "accept_text": "Accept the invitation: {url}",
        "accept_link": "Review and accept invitation",
        "expiry": "This one-time link expires at {expiry}. If you did not expect this invitation, ignore it.",
    },
    "id": {
        "subject": "Undangan bergabung dengan {org} di EgvoX",
        "lead": "Anda diundang bergabung dengan {org} di EgvoX sebagai {role}.",
        "accept_text": "Terima undangan: {url}",
        "accept_link": "Tinjau dan terima undangan",
        "expiry": "Tautan sekali pakai ini berlaku hingga {expiry}. Jika Anda tidak mengharapkan undangan ini, abaikan email ini.",
    },
}


def invitation_email(
    recipient: str, organization_name: str, role_id: str, invitation_url: str, expires_at: str, locale: str = "en"
) -> OutboundEmail:
    """Localized invitation (PRD §13.2). Unknown locales fall back to English; content is HTML-escaped."""
    copy = _INVITATION_COPY.get(locale) or _INVITATION_COPY.get(locale.split("-", 1)[0]) or _INVITATION_COPY["en"]
    role_label = role_id.replace("_", " ").title()
    org = escape(organization_name)
    role = escape(role_label)
    url = escape(invitation_url, quote=True)
    expiry = escape(expires_at)
    return OutboundEmail(
        recipient=recipient,
        subject=copy["subject"].format(org=organization_name),
        text=(
            copy["lead"].format(org=organization_name, role=role_label) + "\n"
            + copy["accept_text"].format(url=invitation_url) + "\n"
            + copy["expiry"].format(expiry=expires_at)
        ),
        html=(
            f"<p>{copy['lead'].format(org=f'<strong>{org}</strong>', role=role)}</p>"
            f'<p><a href="{url}">{escape(copy["accept_link"])}</a></p>'
            f"<p>{copy['expiry'].format(expiry=expiry)}</p>"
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


def invitation_link(base_url: str, token: str, locale: str = "en") -> str:
    # Keep the one-time token in the URL fragment: it is not sent in HTTP requests or referrers.
    prefix = "/id" if locale == "id" else ""
    return f"{base_url.rstrip('/')}{prefix}/accept-invitation#token={quote(token, safe='')}"
