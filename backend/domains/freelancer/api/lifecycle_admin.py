from __future__ import annotations

import json
from datetime import datetime, timezone
from typing import Literal
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel, ConfigDict, Field

from shared.security import Actor, db_connection, require_actor, require_permission

router = APIRouter(tags=["freelancer lifecycle operations"])


class LegalHoldInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    enabled: bool
    reason: str = Field(min_length=5, max_length=1000)


@router.get("/admin/freelancer/lifecycle-jobs")
async def lifecycle_jobs(
    status: Literal["queued", "running", "retry", "succeeded", "dead_letter", "cancelled"] | None = None,
    limit: int = Query(default=100, ge=1, le=300),
    actor: Actor = Depends(require_actor),
    db=Depends(db_connection),
):
    await require_permission(db, actor, "freelancer.moderation.read")
    counts = await db.fetch("""
      select status,count(*)::integer count,min(created_at) oldest_created_at
      from public.portfolio_lifecycle_jobs
      group by status order by status
    """)
    rows = await db.fetch("""
      select id::text,job_type,resource_type,resource_id::text,status,attempt_count,max_attempts,
        available_at,lease_expires_at,last_error,created_at,updated_at,completed_at
      from public.portfolio_lifecycle_jobs
      where ($1::text is null or status=$1)
      order by case when status='dead_letter' then 0 when status='retry' then 1 else 2 end,
        available_at,created_at desc limit $2
    """, status, limit)
    return {"counts": [dict(row) for row in counts], "items": [dict(row) for row in rows]}


@router.get("/admin/freelancer/lifecycle-events")
async def lifecycle_events(
    resource_type: Literal["portfolio_asset", "rights_evidence_document", "system"] | None = None,
    limit: int = Query(default=100, ge=1, le=300),
    actor: Actor = Depends(require_actor),
    db=Depends(db_connection),
):
    await require_permission(db, actor, "freelancer.moderation.read")
    rows = await db.fetch("""
      select id,job_id::text,resource_type,resource_id::text,event_type,details,created_at
      from public.portfolio_lifecycle_events
      where ($1::text is null or resource_type=$1)
      order by created_at desc limit $2
    """, resource_type, limit)
    return {"items": [dict(row) for row in rows]}


@router.post("/admin/freelancer/lifecycle-jobs/{job_id}/retry")
async def retry_lifecycle_job(
    job_id: UUID,
    actor: Actor = Depends(require_actor),
    db=Depends(db_connection),
):
    await require_permission(db, actor, "freelancer.moderation.decide")
    async with db.transaction():
        job = await db.fetchrow("""
          select job_type,resource_type,resource_id,status,attempt_count
          from public.portfolio_lifecycle_jobs where id=$1::uuid for update
        """, job_id)
        if not job:
            raise HTTPException(404, "Lifecycle job not found")
        if job["status"] not in {"dead_letter", "retry"}:
            raise HTTPException(409, "Only retryable or dead-letter jobs can be manually retried")
        new_key = f"manual-retry:{job_id}:{job['attempt_count']}"
        payload = {"manual_retry_of": str(job_id), "moderator_id": actor.user_id}
        if job["resource_type"] == "portfolio_asset" and job["resource_id"]:
            asset = await db.fetchrow("""
              select a.media_kind,a.media_version,a.media_processing_status,a.rights_status,a.retention_until,
                a.legal_hold,a.storage_purge_pending,d.legal_hold evidence_legal_hold
              from public.portfolio_assets a left join public.rights_evidence_documents d on d.id=a.rights_evidence_document_id
              where a.id=$1::uuid for update
            """, job["resource_id"])
            if not asset:
                raise HTTPException(404, "Portfolio asset not found")
            if job["job_type"] == "video_transcode":
                if asset["media_kind"] != "video" or asset["rights_status"] != "active":
                    raise HTTPException(409, "Only active video assets can be transcoded")
                await db.execute("""
                  update public.portfolio_assets set media_processing_status='queued',media_error=null,updated_at=now()
                  where id=$1::uuid
                """, job["resource_id"])
                payload["media_version"] = asset["media_version"]
            elif job["job_type"] in {"consent_expiry", "portfolio_expiry"}:
                due = await db.fetchval("""
                  select exists(select 1 from public.portfolio_assets
                    where id=$1::uuid and rights_status='active' and (
                      (consent_expires_at is not null and consent_expires_at<=now())
                      or (preview_expires_at is not null and preview_expires_at<=now())
                      or (scheduled_takedown_at is not null and scheduled_takedown_at<=now())
                    ))
                """, job["resource_id"])
                if not due:
                    raise HTTPException(409, "Portfolio expiry or scheduled takedown is not due")
            elif job["job_type"] == "storage_purge":
                if asset["rights_status"] not in {"revoked", "expired", "takedown"} or not asset["storage_purge_pending"]:
                    raise HTTPException(409, "Portfolio asset is not eligible for purge")
                if asset["legal_hold"] or asset["evidence_legal_hold"] or asset["retention_until"] > datetime.now(timezone.utc):
                    raise HTTPException(409, "Retention or legal hold blocks purge")
                payload["media_version"] = asset["media_version"]
            else:
                raise HTTPException(409, "This portfolio job type cannot be manually retried")
        elif job["resource_type"] == "rights_evidence_document" and job["resource_id"]:
            document = await db.fetchrow("""
              select document_version,document_status,retention_until,legal_hold,purged_at
              from public.rights_evidence_documents where id=$1::uuid for update
            """, job["resource_id"])
            if not document:
                raise HTTPException(404, "Rights evidence document not found")
            if job["job_type"] == "evidence_expiry":
                due = await db.fetchval("""
                  select exists(select 1 from public.rights_evidence_documents
                    where id=$1::uuid and document_status='approved' and expires_at<=now())
                """, job["resource_id"])
                if not due:
                    raise HTTPException(409, "Evidence expiry is not due")
            elif job["job_type"] == "storage_purge":
                if document["document_status"] not in {"revoked", "expired"}:
                    raise HTTPException(409, "Evidence document is not eligible for purge")
                if document["legal_hold"] or document["retention_until"] > datetime.now(timezone.utc):
                    raise HTTPException(409, "Evidence retention or legal hold blocks purge")
                if document["purged_at"]:
                    raise HTTPException(409, "Evidence document is already purged")
            else:
                raise HTTPException(409, "Unsupported evidence lifecycle recovery target")
            payload["document_version"] = document["document_version"]
        elif job["resource_type"] == "system" and job["job_type"] == "storage_reconcile":
            pass
        else:
            raise HTTPException(409, "Unsupported lifecycle recovery target")
        queued_id = await db.fetchval("""
          insert into public.portfolio_lifecycle_jobs
            (job_type,resource_type,resource_id,idempotency_key,payload)
          values($1,$2,$3::uuid,$4,$5::jsonb)
          on conflict(idempotency_key) do nothing
          returning id::text
        """, job["job_type"], job["resource_type"], job["resource_id"], new_key, json.dumps(payload))
        if not queued_id:
            return {"previous_job_id": str(job_id), "retry_queued": True, "already_queued": True}
        await db.execute("""
          insert into public.portfolio_lifecycle_events(job_id,resource_type,resource_id,event_type,details)
          values($1::uuid,$2,$3::uuid,'job.manual_retry',$4::jsonb)
        """, queued_id, job["resource_type"], job["resource_id"], json.dumps(payload))
        return {"previous_job_id": str(job_id), "retry_queued": True}


@router.post("/admin/freelancer/portfolio/{asset_id}/legal-hold")
async def set_portfolio_legal_hold(
    asset_id: UUID,
    payload: LegalHoldInput,
    actor: Actor = Depends(require_actor),
    db=Depends(db_connection),
):
    await require_permission(db, actor, "freelancer.moderation.decide")
    async with db.transaction():
        row = await db.fetchrow("""
          select rights_status,media_version,retention_until from public.portfolio_assets
          where id=$1::uuid for update
        """, asset_id)
        if not row:
            raise HTTPException(404, "Portfolio asset not found")
        await db.execute("""
          update public.portfolio_assets set legal_hold=$2,updated_at=now() where id=$1::uuid
        """, asset_id, payload.enabled)
        await db.execute("""
          insert into public.portfolio_lifecycle_events(resource_type,resource_id,event_type,details)
          values('portfolio_asset',$1::uuid,'portfolio.legal_hold_changed',$2::jsonb)
        """, asset_id, json.dumps({"moderator_id": actor.user_id, "enabled": payload.enabled, "reason": payload.reason}))
        return {"id": str(asset_id), "legal_hold": payload.enabled}


@router.post("/admin/freelancer/rights-documents/{document_id}/legal-hold")
async def set_evidence_legal_hold(
    document_id: UUID,
    payload: LegalHoldInput,
    actor: Actor = Depends(require_actor),
    db=Depends(db_connection),
):
    await require_permission(db, actor, "freelancer.moderation.decide")
    async with db.transaction():
        row = await db.fetchrow("""
          select document_status,document_version from public.rights_evidence_documents
          where id=$1::uuid for update
        """, document_id)
        if not row:
            raise HTTPException(404, "Rights evidence document not found")
        await db.execute("""
          update public.rights_evidence_documents set legal_hold=$2,updated_at=now() where id=$1::uuid
        """, document_id, payload.enabled)
        await db.execute("""
          insert into public.portfolio_lifecycle_events(resource_type,resource_id,event_type,details)
          values('rights_evidence_document',$1::uuid,'evidence.legal_hold_changed',$2::jsonb)
        """, document_id, json.dumps({"moderator_id": actor.user_id, "enabled": payload.enabled, "reason": payload.reason}))
        return {"id": str(document_id), "legal_hold": payload.enabled}
