"""Phase 18 push delivery worker (Master PRD v1.3 Phase 18 "Notifications").

Runs as the NOLOGIN, RLS-subject role egvox_worker. Every new in-app notification is delivered once to each active device of
its recipient that registered before the notification was created (no backlog flooding), through the Expo push service.
Deliveries are recorded per device, retried with a cap, and tokens reported as DeviceNotRegistered are revoked. Message
content is the notification the user already sees in the app, localized to the user's preferred language.
"""
from __future__ import annotations

import asyncio
import logging
from typing import Any

import asyncpg
import httpx

from shared.config import settings
from shared.i18n import localize_notification

logger = logging.getLogger("egvox.push")
EXPO_PUSH_URL = "https://exp.host/--/api/v2/push/send"
BATCH = 100
MAX_ATTEMPTS = 5
_TRANSPORT: httpx.AsyncBaseTransport | None = None  # tests inject httpx.MockTransport


async def enqueue(conn) -> int:
    """Queue deliveries for notifications of the last 24 hours to devices registered before each notification."""
    result = await conn.execute("""insert into public.push_deliveries(notification_id,token_id)
      select n.id,t.id from public.notifications n join public.device_push_tokens t on t.user_id=n.recipient_user_id and t.status='active'
      where n.created_at>now()-interval '24 hours' and n.created_at>=t.created_at
      on conflict(notification_id,token_id) do nothing""")
    return int(result.split()[-1]) if result else 0


async def due(conn) -> list[asyncpg.Record]:
    return await conn.fetch("""select d.id,d.attempts,t.id token_id,t.token,n.id notification_id,n.title,n.body,n.resource_type,n.resource_id,
        coalesce(p.locale,'en') locale
      from public.push_deliveries d join public.device_push_tokens t on t.id=d.token_id and t.status='active'
      join public.notifications n on n.id=d.notification_id left join public.user_preferences p on p.user_id=t.user_id
      where d.status='queued' and d.attempts<$1 order by d.id limit $2 for update of d skip locked""", MAX_ATTEMPTS, BATCH)


def message(row: Any) -> dict[str, Any]:
    item = localize_notification({"title": row["title"], "body": row["body"]}, "id" if row["locale"] == "id" else "en")
    return {"to": row["token"], "title": item["title"][:180], "body": (item["body"] or "")[:1000], "sound": "default", "priority": "high",
            "data": {"notification_id": str(row["notification_id"]), "resource_type": row["resource_type"],
                     "resource_id": str(row["resource_id"]) if row["resource_id"] else None}}


async def send(rows: list[Any]) -> list[dict[str, Any]]:
    headers = {"Accept": "application/json", "Content-Type": "application/json"}
    if settings.expo_push_access_token:
        headers["Authorization"] = f"Bearer {settings.expo_push_access_token}"
    async with httpx.AsyncClient(timeout=20, transport=_TRANSPORT) as client:
        res = await client.post(EXPO_PUSH_URL, json=[message(r) for r in rows], headers=headers)
    if res.status_code >= 500 or res.status_code == 429:
        raise RuntimeError(f"push service unavailable ({res.status_code})")
    data = res.json().get("data")
    if not isinstance(data, list) or len(data) != len(rows):
        raise RuntimeError("unexpected push service response")
    return data


async def deliver_once(pool) -> int:
    async with pool.acquire() as conn:
        async with conn.transaction():
            await enqueue(conn)
            rows = await due(conn)
            if not rows:
                return 0
            try:
                tickets = await send(rows)
            except (httpx.HTTPError, RuntimeError, ValueError) as exc:
                await conn.execute("""update public.push_deliveries set attempts=attempts+1,last_error=$2,updated_at=now(),
                    status=case when attempts+1>=$3 then 'failed' else 'queued' end where id=any($1::bigint[])""",
                    [r["id"] for r in rows], str(exc)[:300], MAX_ATTEMPTS)
                return 0
            for row, ticket in zip(rows, tickets):
                if ticket.get("status") == "ok":
                    await conn.execute("update public.push_deliveries set status='sent',attempts=attempts+1,provider_ticket=$2,updated_at=now() where id=$1",
                                       row["id"], str(ticket.get("id") or "")[:200] or None)
                    continue
                error = str((ticket.get("details") or {}).get("error") or ticket.get("message") or "error")[:300]
                if error == "DeviceNotRegistered":
                    await conn.execute("""update public.device_push_tokens set status='revoked',revoked_at=now(),revoked_reason='device_not_registered'
                        where id=$1 and status='active'""", row["token_id"])
                    await conn.execute("update public.push_deliveries set status='failed',attempts=attempts+1,last_error=$2,updated_at=now() where id=$1", row["id"], error)
                else:
                    await conn.execute("""update public.push_deliveries set attempts=attempts+1,last_error=$2,updated_at=now(),
                        status=case when attempts+1>=$3 then 'failed' else 'queued' end where id=$1""", row["id"], error, MAX_ATTEMPTS)
            return len(rows)


async def run_push_worker() -> None:
    if not settings.database_url:
        raise RuntimeError("DATABASE_URL is required for the push worker")
    pool = await asyncpg.create_pool(settings.database_url, min_size=1, max_size=2, command_timeout=60,
                                     server_settings={"application_name": "egvox-push-worker"},
                                     init=lambda conn: conn.execute("SET ROLE egvox_worker"))
    logger.info("push_worker_started")
    try:
        while True:
            try:
                sent = await deliver_once(pool)
            except asyncpg.PostgresError:
                logger.exception("push_worker_cycle_failed")
                sent = 0
            if not sent:
                await asyncio.sleep(max(2, settings.push_worker_poll_seconds))
    finally:
        await pool.close()
