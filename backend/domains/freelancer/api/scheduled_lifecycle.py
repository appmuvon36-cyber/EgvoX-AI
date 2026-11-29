from __future__ import annotations

import json
from datetime import datetime, timezone
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, ConfigDict, model_validator

from shared.security import Actor, db_connection, require_actor, require_permission

router = APIRouter(tags=["freelancer scheduled portfolio lifecycle"])


class ScheduledTakedownInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    scheduled_at: datetime | None = None

    @model_validator(mode="after")
    def validate_schedule(self):
        if self.scheduled_at and (
            self.scheduled_at.tzinfo is None or self.scheduled_at <= datetime.now(timezone.utc)
        ):
            raise ValueError("Scheduled takedown must be a future timezone-aware timestamp")
        return self


@router.post("/freelancer/portfolio/{asset_id}/schedule-takedown")
async def schedule_portfolio_takedown(
    asset_id: UUID,
    payload: ScheduledTakedownInput,
    actor: Actor = Depends(require_actor),
    db=Depends(db_connection),
):
    await require_permission(db, actor, "freelancer.portfolio.manage")
    async with db.transaction():
        row = await db.fetchrow("""
          select rights_status,scheduled_takedown_at from public.portfolio_assets
          where id=$1::uuid and freelancer_user_id=$2::uuid for update
        """, asset_id, actor.user_id)
        if not row:
            raise HTTPException(404, "Portfolio asset not found")
        if row["rights_status"] != "active":
            raise HTTPException(409, "Only active portfolio assets can be scheduled for takedown")
        await db.execute("""
          update public.portfolio_assets set scheduled_takedown_at=$2,updated_at=now()
          where id=$1::uuid
        """, asset_id, payload.scheduled_at)
        if payload.scheduled_at:
            job_key = "scheduled-takedown:" + str(asset_id) + ":" + str(int(payload.scheduled_at.timestamp()))
            await db.execute("""
              insert into public.portfolio_lifecycle_jobs
                (job_type,resource_type,resource_id,idempotency_key,available_at)
              values('portfolio_expiry','portfolio_asset',$1::uuid,$2,$3)
              on conflict(idempotency_key) do nothing
            """, asset_id, job_key, payload.scheduled_at)
        await db.execute("""
          insert into public.portfolio_lifecycle_events(resource_type,resource_id,event_type,details)
          values('portfolio_asset',$1::uuid,'portfolio.takedown_schedule_changed',$2::jsonb)
        """, asset_id, json.dumps({
            "owner_id": actor.user_id,
            "scheduled_at": payload.scheduled_at.isoformat() if payload.scheduled_at else None,
        }))
        return {
            "id": str(asset_id),
            "scheduled_takedown_at": payload.scheduled_at.isoformat() if payload.scheduled_at else None,
        }
