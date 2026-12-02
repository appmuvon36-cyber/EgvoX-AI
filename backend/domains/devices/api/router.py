"""Phase 18 — device registration for native push notifications (Master PRD v1.3 Phase 18 "Notifications").

The Expo app registers its push token for the signed-in user and revokes it on sign-out. Tokens are stored server-side only;
the push worker delivers notifications the user can already read in the app.
"""
from __future__ import annotations

from typing import Literal

from fastapi import APIRouter, Depends
from pydantic import BaseModel, ConfigDict, Field

from shared.security import Actor, db_connection, rate_limit, require_actor

router = APIRouter(tags=["devices"])
TOKEN = r"^(ExponentPushToken|ExpoPushToken)\[[A-Za-z0-9_-]{10,200}\]$"


class PushTokenInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    token: str = Field(pattern=TOKEN)
    platform: Literal["ios", "android"]
    device_name: str | None = Field(default=None, max_length=120)


class PushTokenRevoke(BaseModel):
    model_config = ConfigDict(extra="forbid")
    token: str = Field(pattern=TOKEN)


@router.post("/me/push-tokens", status_code=201)
async def register(payload: PushTokenInput, _rate=Depends(rate_limit("devices.push_token", 30, 3600)), actor: Actor = Depends(require_actor),
                   db=Depends(db_connection)):
    token_id = await db.fetchval("select public.register_push_token($1,$2,$3)", payload.token, payload.platform, payload.device_name)
    return {"id": str(token_id), "status": "active"}


@router.post("/me/push-tokens/revoke")
async def revoke(payload: PushTokenRevoke, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    return {"revoked": bool(await db.fetchval("select public.revoke_push_token($1)", payload.token))}


@router.get("/me/push-tokens")
async def list_tokens(actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    rows = await db.fetch("""select id::text,platform,device_name,status,created_at,last_seen_at from public.device_push_tokens
      where user_id=$1::uuid order by last_seen_at desc limit 20""", actor.user_id)
    return {"items": [dict(r) for r in rows]}
