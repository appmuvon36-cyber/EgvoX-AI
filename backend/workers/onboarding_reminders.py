"""Automatic reminders for accounts that have not finished registering (migration 20261223000100).

Runs as the NOLOGIN, RLS-subject role egvox_worker. Each cycle claims due reminders (24 h and 72 h after sign-up, at most two
per kind, accounts younger than 30 days):
* confirm_email: Supabase Auth resends its own signup confirmation email, which carries a fresh link;
* complete_onboarding: the database already created the in-app notification, and this worker sends the matching email.
Every outcome is recorded (sent / failed / skipped + short code). No addresses or provider responses are logged.
"""
from __future__ import annotations

import asyncio
import json
import logging
from html import escape
from typing import Any
from urllib.parse import quote

import asyncpg
import httpx

from shared.config import settings
from shared.email_delivery import OutboundEmail, default_email_provider, deliver_with_retry

logger = logging.getLogger("egvox.onboarding_reminders")
BATCH = 25
_TRANSPORT: httpx.AsyncBaseTransport | None = None  # tests inject httpx.MockTransport


def _web(locale: str, path: str) -> str:
    return f"{settings.public_web_url.rstrip('/')}{'/id' if locale == 'id' else ''}{path}"


def onboarding_email(item: dict[str, Any]) -> OutboundEmail:
    locale = item.get("locale") or "en"
    url = _web(locale, "/workspace")
    cta = "Buka Workspace EgvoX" if locale == "id" else "Open your EgvoX Workspace"
    title, body = str(item["title"]), str(item["body"])
    return OutboundEmail(
        recipient=str(item["email"]), subject=f"EgvoX — {title}", text=f"{title}\n\n{body}\n\n{cta}: {url}",
        html=f"<p><strong>{escape(title)}</strong></p><p>{escape(body)}</p><p><a href=\"{escape(url, quote=True)}\">{escape(cta)}</a></p>")


async def resend_confirmation(item: dict[str, Any]) -> tuple[str, str | None]:
    """Asks Supabase Auth to resend the signup confirmation. Returns (status, error_code)."""
    if not settings.supabase_url or not settings.supabase_anon_key:
        return "skipped", "auth_not_configured"
    redirect = quote(_web(item.get("locale") or "en", "/verify-email"), safe="")
    url = f"{str(settings.supabase_url).rstrip('/')}/auth/v1/resend?redirect_to={redirect}"
    headers = {"apikey": settings.supabase_anon_key, "Content-Type": "application/json"}
    try:
        async with httpx.AsyncClient(timeout=15, transport=_TRANSPORT) as client:
            res = await client.post(url, json={"type": "signup", "email": item["email"]}, headers=headers)
    except httpx.HTTPError:
        return "failed", "auth_unreachable"
    if res.status_code < 300:
        return "sent", None
    return "failed", f"auth_{res.status_code}"


async def deliver(item: dict[str, Any]) -> tuple[str, str | None]:
    if item["kind"] == "confirm_email":
        return await resend_confirmation(item)
    status, _attempts, error_code = await deliver_with_retry(default_email_provider(), onboarding_email(item), max_attempts=2)
    return status, error_code


async def run_once(pool) -> int:
    async with pool.acquire() as conn:
        raw = await conn.fetchval("select public.onboarding_reminders_claim($1)", BATCH)
    items = json.loads(raw) if isinstance(raw, str) else list(raw or [])
    for item in items:
        try:
            status, code = await deliver(item)
        except Exception:  # never leave a claimed reminder pending because of an unexpected transport error
            logger.exception("onboarding_reminder_delivery_error")
            status, code = "failed", "unexpected_error"
        async with pool.acquire() as conn:
            await conn.execute("select public.onboarding_reminder_record($1::uuid,$2,$3)", item["id"], status, code)
    if items:
        logger.info("onboarding_reminders_processed", extra={"count": len(items)})
    return len(items)


async def run_onboarding_reminder_worker() -> None:
    if not settings.database_url:
        raise RuntimeError("DATABASE_URL is required for the onboarding reminder worker")
    pool = await asyncpg.create_pool(settings.database_url, min_size=1, max_size=2, command_timeout=60,
                                     server_settings={"application_name": "egvox-onboarding-reminders"},
                                     init=lambda conn: conn.execute("SET ROLE egvox_worker"))
    logger.info("onboarding_reminder_worker_started")
    try:
        while True:
            try:
                processed = await run_once(pool)
            except asyncpg.PostgresError:
                logger.exception("onboarding_reminder_cycle_failed")
                processed = 0
            if processed < BATCH:
                await asyncio.sleep(max(60, settings.onboarding_reminder_poll_seconds))
    finally:
        await pool.close()
