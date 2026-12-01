from __future__ import annotations

import hashlib
import json
from datetime import datetime, timezone
from typing import Literal
from uuid import UUID, uuid4

import httpx
from fastapi import APIRouter, Depends, File, HTTPException, UploadFile
from pydantic import BaseModel, ConfigDict, Field, model_validator
from starlette.responses import Response

from shared.config import settings
from shared.security import Actor, db_connection, rate_limit, require_actor, require_permission

router = APIRouter(tags=["freelancer rights evidence"])
MAX_EVIDENCE_BYTES = 10 * 1024 * 1024
EVIDENCE_BUCKET = "egvox-freelancer-rights-evidence"


class EvidenceReviewInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    decision: Literal["approve", "reject", "request_revision"]
    reason: str | None = Field(default=None, max_length=2000)
    expires_at: datetime | None = None

    @model_validator(mode="after")
    def validate_review(self):
        if self.decision in {"reject", "request_revision"} and not (self.reason or "").strip():
            raise ValueError("A reason is required")
        if self.expires_at and (self.expires_at.tzinfo is None or self.expires_at <= datetime.now(timezone.utc)):
            raise ValueError("Evidence expiry must be a future timezone-aware timestamp")
        return self


def _valid_document(data: bytes, mime: str) -> bool:
    if mime == "application/pdf":
        return data.startswith(b"%PDF-")
    if mime == "image/jpeg":
        return data.startswith(bytes.fromhex("FFD8FF"))
    if mime == "image/png":
        return data.startswith(bytes.fromhex("89504E470D0A1A0A"))
    return False


async def _storage_upload(path: str, data: bytes, mime: str) -> None:
    if not settings.supabase_url or not settings.supabase_service_role_key:
        raise HTTPException(503, "Private rights evidence storage is not configured")
    base = str(settings.supabase_url).rstrip("/")
    headers = {
        "apikey": settings.supabase_service_role_key,
        "Authorization": f"Bearer {settings.supabase_service_role_key}",
        "Content-Type": mime,
        "x-upsert": "false",
    }
    async with httpx.AsyncClient(timeout=45) as client:
        response = await client.post(
            f"{base}/storage/v1/object/{EVIDENCE_BUCKET}/{path}", headers=headers, content=data
        )
    if response.status_code not in (200, 201):
        raise HTTPException(502, "Private evidence upload failed")


async def _storage_read(path: str) -> bytes:
    if not settings.supabase_url or not settings.supabase_service_role_key:
        raise HTTPException(503, "Private rights evidence storage is not configured")
    base = str(settings.supabase_url).rstrip("/")
    headers = {
        "apikey": settings.supabase_service_role_key,
        "Authorization": f"Bearer {settings.supabase_service_role_key}",
    }
    async with httpx.AsyncClient(timeout=45) as client:
        response = await client.get(
            f"{base}/storage/v1/object/{EVIDENCE_BUCKET}/{path}", headers=headers
        )
    if response.status_code != 200:
        raise HTTPException(502, "Evidence document is unavailable")
    return response.content


@router.get("/freelancer/portfolio/rights-documents")
async def own_evidence_documents(
    actor: Actor = Depends(require_actor), db=Depends(db_connection)
):
    await require_permission(db, actor, "freelancer.portfolio.manage")
    rows = await db.fetch("""
      select id::text,evidence_type,document_version,original_filename,mime_type,size_bytes,
        checksum_sha256,document_status,reviewer_reason,expires_at,retention_until,legal_hold,scan_result,
        (scan_result='clean' and purged_at is null and document_status not in ('revoked','expired','rejected')) usable_as_rights_evidence,
        created_at,(document_status='approved' and revoked_at is null and purged_at is null
          and (expires_at is null or expires_at>now())) is_eligible
      from public.rights_evidence_documents
      where freelancer_user_id=$1::uuid order by evidence_type,document_version desc
    """, actor.user_id)
    return {"items": [dict(row) for row in rows]}


@router.post("/freelancer/portfolio/rights-documents", status_code=201)
async def upload_evidence_document(
    evidence_type: Literal["ownership", "consent", "license", "release", "authorization", "other"],
    file: UploadFile = File(...),
    _rate=Depends(rate_limit("freelancer.rights_evidence_upload", 10, 3600)),
    actor: Actor = Depends(require_actor),
    db=Depends(db_connection),
):
    await require_permission(db, actor, "freelancer.portfolio.manage")
    data = await file.read(MAX_EVIDENCE_BYTES + 1)
    if not data or len(data) > MAX_EVIDENCE_BYTES:
        raise HTTPException(413, "Evidence document exceeds 10 MiB")
    mime = file.content_type or ""
    if not _valid_document(data, mime):
        raise HTTPException(415, "Only validated PDF, JPEG or PNG evidence is accepted")
    # Phase 17: malware scan before the document is stored; infected files are refused, an unavailable scanner leaves the
    # document unusable as rights evidence until a rescan passes.
    from domains.media.storage import ScanUnavailable, clamd_scan, scanner_configured
    scan_result = "unavailable"
    if scanner_configured():
        try:
            result = await clamd_scan([data])
            if not result.clean:
                raise HTTPException(422, "Malware was detected; the evidence document was not stored")
            scan_result = "clean"
        except ScanUnavailable:
            scan_result = "unavailable"
    document_id = uuid4()
    async with db.transaction():
        await db.execute(
            "select pg_advisory_xact_lock(hashtextextended($1,0))",
            f"{actor.user_id}:{evidence_type}",
        )
        version = await db.fetchval("""
          select coalesce(max(document_version),0)+1 from public.rights_evidence_documents
          where freelancer_user_id=$1::uuid and evidence_type=$2
        """, actor.user_id, evidence_type)
        ext = {"application/pdf": "pdf", "image/jpeg": "jpg", "image/png": "png"}[mime]
        path = f"evidence/{actor.user_id}/{document_id}/v{version}/document.{ext}"
        await _storage_upload(path, data, mime)
        try:
            await db.execute("""
              insert into public.rights_evidence_documents
                (id,freelancer_user_id,evidence_type,document_version,storage_path,original_filename,
                 mime_type,size_bytes,checksum_sha256,uploaded_by,scan_result,scanned_at)
              values($1::uuid,$2::uuid,$3,$4,$5,$6,$7,$8,$9,$2::uuid,$10,case when $10='clean' then now() end)
            """, document_id, actor.user_id, evidence_type, version, path,
                (file.filename or "evidence")[:240], mime, len(data), hashlib.sha256(data).hexdigest(), scan_result)
            await db.execute("""
              insert into public.portfolio_lifecycle_events
                (resource_type,resource_id,event_type,details)
              values('rights_evidence_document',$1::uuid,'evidence.uploaded',$2::jsonb)
            """, document_id, json.dumps({"owner_id": actor.user_id, "evidence_type": evidence_type,
                "version": version, "sha256": hashlib.sha256(data).hexdigest()}))
        except Exception:
            base = str(settings.supabase_url).rstrip("/")
            headers = {"apikey": settings.supabase_service_role_key or "",
                "Authorization": f"Bearer {settings.supabase_service_role_key or ''}"}
            async with httpx.AsyncClient(timeout=15) as client:
                await client.delete(
                    f"{base}/storage/v1/object/{EVIDENCE_BUCKET}/{path}", headers=headers
                )
            raise
    return {"id": str(document_id), "evidence_type": evidence_type,
        "document_version": version, "document_status": "pending", "scan_result": scan_result,
        "checksum_sha256": hashlib.sha256(data).hexdigest(),
        "message": "Evidence stored privately and queued for moderator review"}


@router.get("/freelancer/portfolio/rights-documents/{document_id}/download")
async def download_own_evidence(
    document_id: UUID,
    inline: bool = False,
    actor: Actor = Depends(require_actor),
    db=Depends(db_connection)
):
    await require_permission(db, actor, "freelancer.portfolio.manage")
    row = await db.fetchrow("""
      select storage_path,original_filename,mime_type,document_status,purged_at
      from public.rights_evidence_documents
      where id=$1::uuid and freelancer_user_id=$2::uuid
    """, document_id, actor.user_id)
    if not row:
        raise HTTPException(404, "Evidence document not found")
    if row["purged_at"]:
        raise HTTPException(410, "Evidence object has been purged under retention policy")
    data = await _storage_read(row["storage_path"])
    await db.execute("""
      insert into public.portfolio_lifecycle_events(resource_type,resource_id,event_type,details)
      values('rights_evidence_document',$1::uuid,'evidence.owner_accessed',$2::jsonb)
    """, document_id, json.dumps({"actor_id": actor.user_id, "disposition": "inline" if inline else "attachment"}))
    filename = "".join(ch for ch in row["original_filename"] if ch.isalnum() or ch in "._- ")[:180] or "evidence-document"
    return Response(data, media_type=row["mime_type"], headers={
        "Content-Disposition": ("inline" if inline else "attachment") + f'; filename="{filename}"',
        "Cache-Control": "private, no-store, max-age=0",
        "X-Content-Type-Options": "nosniff",
        "Content-Security-Policy": "default-src 'none'; sandbox",
    })


@router.get("/admin/freelancer/rights-documents")
async def evidence_review_queue(
    status: Literal["pending", "under_review", "approved", "rejected", "expired"] | None = None,
    limit: int = 50,
    actor: Actor = Depends(require_actor),
    db=Depends(db_connection),
):
    await require_permission(db, actor, "freelancer.moderation.read")
    limit = min(max(limit, 1), 200)
    rows = await db.fetch("""
      select id::text,freelancer_user_id::text,evidence_type,document_version,
        original_filename,mime_type,size_bytes,checksum_sha256,document_status,
        reviewer_reason,expires_at,retention_until,legal_hold,created_at
      from public.rights_evidence_documents
      where ($1::text is null or document_status=$1)
      order by created_at limit $2
    """, status, limit)
    return {"items": [dict(row) for row in rows]}


@router.get("/admin/freelancer/rights-documents/{document_id}/download")
async def download_evidence_for_review(
    document_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)
):
    await require_permission(db, actor, "freelancer.moderation.read")
    row = await db.fetchrow("""
      select storage_path,original_filename,mime_type,document_status,purged_at
      from public.rights_evidence_documents where id=$1::uuid
    """, document_id)
    if not row:
        raise HTTPException(404, "Evidence document not found")
    if row["purged_at"]:
        raise HTTPException(410, "Evidence object has been purged under retention policy")
    data = await _storage_read(row["storage_path"])
    await db.execute("""
      insert into public.portfolio_lifecycle_events(resource_type,resource_id,event_type,details)
      values('rights_evidence_document',$1::uuid,'evidence.review_accessed',$2::jsonb)
    """, document_id, json.dumps({"moderator_id": actor.user_id}))
    filename = "".join(ch for ch in row["original_filename"] if ch.isalnum() or ch in "._- ")[:180] or "evidence-document"
    return Response(data, media_type=row["mime_type"], headers={
        "Content-Disposition": f'inline; filename="{filename}"',
        "Cache-Control": "private, no-store, max-age=0",
        "X-Content-Type-Options": "nosniff",
        "Content-Security-Policy": "default-src 'none'; sandbox",
    })


@router.post("/admin/freelancer/rights-documents/{document_id}/review")
async def review_evidence_document(
    document_id: UUID,
    payload: EvidenceReviewInput,
    actor: Actor = Depends(require_actor),
    db=Depends(db_connection),
):
    await require_permission(db, actor, "freelancer.moderation.decide")
    async with db.transaction():
        row = await db.fetchrow("""
          select freelancer_user_id::text owner_id,document_status
          from public.rights_evidence_documents where id=$1::uuid for update
        """, document_id)
        if not row:
            raise HTTPException(404, "Evidence document not found")
        if row["document_status"] not in {"pending", "under_review"}:
            raise HTTPException(409, "Evidence document is not awaiting review")
        target = {"approve": "approved", "reject": "rejected", "request_revision": "pending"}[payload.decision]
        await db.execute("""
          update public.rights_evidence_documents set document_status=$2,reviewer_reason=$3,
            reviewed_by=$4::uuid,reviewed_at=now(),expires_at=$5,updated_at=now()
          where id=$1::uuid
        """, document_id, target, payload.reason, actor.user_id, payload.expires_at)
        await db.execute("""
          insert into public.portfolio_lifecycle_events(resource_type,resource_id,event_type,details)
          values('rights_evidence_document',$1::uuid,'evidence.review_decision',$2::jsonb)
        """, document_id, json.dumps({"moderator_id": actor.user_id,
            "previous_status": row["document_status"], "new_status": target,
            "decision": payload.decision, "reason": payload.reason}))
        return {"id": str(document_id), "document_status": target, "reviewed_by": actor.user_id}


@router.delete("/freelancer/portfolio/rights-documents/{document_id}")
async def revoke_own_evidence(
    document_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)
):
    await require_permission(db, actor, "freelancer.portfolio.manage")
    async with db.transaction():
        row = await db.fetchrow("""
          select document_status,retention_until from public.rights_evidence_documents
          where id=$1::uuid and freelancer_user_id=$2::uuid for update
        """, document_id, actor.user_id)
        if not row:
            raise HTTPException(404, "Evidence document not found")
        if row["document_status"] in {"revoked", "expired"}:
            return {"id": str(document_id), "document_status": row["document_status"]}
        await db.execute("""
          update public.rights_evidence_documents set document_status='revoked',revoked_at=now(),retention_until=greatest(retention_until,now()+interval '365 days'),updated_at=now()
          where id=$1::uuid
        """, document_id)
        await db.execute("""
          update public.portfolio_assets set rights_status='revoked',moderation_status='archived',
            revoked_at=now(),storage_purge_pending=true,retention_until=greatest(retention_until,now()+interval '30 days'),updated_at=now()
          where rights_evidence_document_id=$1::uuid and rights_status='active'
        """, document_id)
        await db.execute("""
          insert into public.portfolio_lifecycle_events(resource_type,resource_id,event_type,details)
          values('rights_evidence_document',$1::uuid,'evidence.revoked',$2::jsonb)
        """, document_id, json.dumps({"owner_id": actor.user_id, "public_assets_blocked": True}))
        return {"id": str(document_id), "document_status": "revoked", "public_access": "blocked"}
