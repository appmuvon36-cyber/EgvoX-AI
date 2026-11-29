from __future__ import annotations

import hashlib
import json
from datetime import datetime, timezone
from io import BytesIO
from uuid import UUID, uuid4

import httpx
from fastapi import APIRouter, Depends, File, Form, HTTPException, Request, UploadFile
from starlette.responses import StreamingResponse
from PIL import Image, ImageDraw, ImageOps, UnidentifiedImageError

from shared.config import settings
from shared.security import (
    Actor, db_connection, public_db_connection, public_rate_limit, rate_limit,
    require_actor, require_permission,
)
from .common import RightsInput, _event, _freelancer_roles

router = APIRouter(tags=["freelancer portfolio rights"])

def _sanitize_image(data:bytes,content_type:str):
    if len(data)>8*1024*1024: raise HTTPException(413,"Portfolio image exceeds 8 MiB")
    if content_type not in {"image/jpeg","image/png","image/webp"}: raise HTTPException(415,"Only JPEG, PNG and WebP are accepted")
    try:
        with Image.open(BytesIO(data)) as im: im.verify()
        with Image.open(BytesIO(data)) as im:
            image=ImageOps.exif_transpose(im).convert("RGB")
            if image.width*image.height>24_000_000: raise HTTPException(413,"Image exceeds 24 megapixels")
            clean=BytesIO(); image.save(clean,format="WEBP",quality=88,method=6)
            preview_image=image.copy(); preview_image.thumbnail((1280,1280))
            draw=ImageDraw.Draw(preview_image,"RGBA"); label="EgvoX Portfolio Preview"
            bounds=draw.textbbox((0,0),label); w,h=bounds[2]-bounds[0],bounds[3]-bounds[1]
            x=max(8,preview_image.width-w-24); y=max(8,preview_image.height-h-20)
            draw.rounded_rectangle((x-7,y-5,x+w+7,y+h+5),radius=5,fill=(16,35,38,170))
            draw.text((x,y),label,fill=(255,255,255,240))
            marked=BytesIO(); preview_image.save(marked,format="WEBP",quality=82,method=6)
            return clean.getvalue(),marked.getvalue()
    except (UnidentifiedImageError,OSError,ValueError) as exc: raise HTTPException(415,"Invalid image") from exc

async def _storage_request(method,path,body=None):
    if not settings.supabase_service_role_key or not settings.supabase_url: raise HTTPException(503,"Private portfolio storage is not configured")
    base=str(settings.supabase_url).rstrip("/")
    headers={"apikey":settings.supabase_service_role_key,"Authorization":f"Bearer {settings.supabase_service_role_key}","Content-Type":"application/json"}
    async with httpx.AsyncClient(timeout=30) as client:
        response=await client.request(method,f"{base}/storage/v1/{path}",headers=headers,json=body if isinstance(body,dict) else None,content=body if isinstance(body,bytes) else None)
    return response

async def _purge_portfolio_objects(paths):
    if not settings.supabase_url or not settings.supabase_service_role_key:
        return False
    base=str(settings.supabase_url).rstrip("/")
    headers={"apikey":settings.supabase_service_role_key,"Authorization":f"Bearer {settings.supabase_service_role_key}","Content-Type":"application/json"}
    try:
        async with httpx.AsyncClient(timeout=20) as client:
            response=await client.delete(f"{base}/storage/v1/object/egvox-freelancer-portfolio",headers=headers,json={"prefixes":[p for p in paths if p]})
        return response.status_code in (200,204)
    except httpx.HTTPError:
        return False

@router.get("/freelancer/portfolio")
async def own_portfolio(actor:Actor=Depends(require_actor),db=Depends(db_connection)):
    await require_permission(db,actor,"freelancer.profile.read")
    rows=await db.fetch("""select id::text,listing_id::text,original_filename,mime_type,size_bytes,ownership_basis,
    license_identifier,permitted_purpose,redistribution_rights,ai_training_allowed,restriction_notes,rights_evidence_reference,
    anonymized,watermark_applied,consent_expires_at,preview_expires_at,scheduled_takedown_at,rights_status,moderation_status,moderation_reason,storage_purge_pending,media_kind,media_processing_status,media_error,media_duration_seconds,media_width,media_height,rights_evidence_document_id::text,created_at
    from public.portfolio_assets where freelancer_user_id=$1::uuid order by created_at desc limit 100""",actor.user_id)
    return {"items":[dict(r) for r in rows]}

@router.post("/freelancer/portfolio",status_code=201)
async def upload_portfolio(file:UploadFile=File(...),rights:str=Form(""),_rate=Depends(rate_limit("freelancer.portfolio_upload",10,3600)),actor:Actor=Depends(require_actor),db=Depends(db_connection)):
    await require_permission(db,actor,"freelancer.portfolio.manage")
    await _freelancer_roles(db,actor.user_id)
    try: payload=RightsInput.model_validate_json(rights)
    except Exception as exc: raise HTTPException(422,"A complete rights declaration and evidence document are required") from exc
    if not await db.fetchval("select exists(select 1 from public.service_listings where id=$1::uuid and freelancer_user_id=$2::uuid and status<>'archived')",payload.listing_id,actor.user_id):
        raise HTTPException(404,"Listing not found")
    evidence=await db.fetchrow("select document_status,expires_at from public.rights_evidence_documents where id=$1::uuid and freelancer_user_id=$2::uuid",payload.evidence_document_id,actor.user_id)
    if not evidence or evidence["document_status"]!="approved" or (evidence["expires_at"] and evidence["expires_at"]<=datetime.now(timezone.utc)):
        raise HTTPException(409,"Approved, unexpired rights evidence is required")
    if await db.fetchval("select exists(select 1 from public.portfolio_assets where rights_evidence_document_id=$1::uuid)",payload.evidence_document_id):
        raise HTTPException(409,"Rights evidence is already linked to a portfolio asset")
    raw=await file.read(8*1024*1024+1); source,preview=_sanitize_image(raw,file.content_type or "")
    asset=uuid4(); prefix=f"{actor.user_id}/{asset}/v1"
    src=f"original/{prefix}/source.webp"; prv=f"derived/{prefix}/preview.webp"
    base=str(settings.supabase_url).rstrip("/") if settings.supabase_url else ""
    headers={"apikey":settings.supabase_service_role_key or "","Authorization":f"Bearer {settings.supabase_service_role_key or ''}","Content-Type":"image/webp","x-upsert":"false"}
    if not base or not settings.supabase_service_role_key: raise HTTPException(503,"Private portfolio storage is not configured")
    async with httpx.AsyncClient(timeout=30) as client:
        first=await client.post(f"{base}/storage/v1/object/egvox-freelancer-portfolio/{src}",headers=headers,content=source)
        if first.status_code not in (200,201): raise HTTPException(502,"Portfolio storage upload failed")
        second=await client.post(f"{base}/storage/v1/object/egvox-freelancer-portfolio/{prv}",headers=headers,content=preview)
        if second.status_code not in (200,201):
            await client.delete(f"{base}/storage/v1/object/egvox-freelancer-portfolio/{src}",headers=headers)
            raise HTTPException(502,"Portfolio preview upload failed")
    manifest={"version":"1.1","owner":actor.user_id,
      "ownership":{"basis":payload.ownership_basis,"confirmed":True},
      "consent":{"confirmed":True,"expires_at":payload.consent_expires_at.isoformat() if payload.consent_expires_at else None},
      "license":{"identifier":payload.license_identifier},
      "permissions":{"publish_preview":True,"redistribute":payload.permission_to_redistribute,
        "commercial_use":payload.permission_for_commercial_use,"ai_training":False},
      "permitted_purpose":payload.permitted_purpose,"restriction_notes":payload.restriction_notes,
      "evidence_document_id":str(payload.evidence_document_id),
      "preview_expires_at":payload.preview_expires_at.isoformat() if payload.preview_expires_at else None}
    try:
        row=await db.fetchrow("""insert into public.portfolio_assets
        (id,freelancer_user_id,listing_id,storage_path,preview_storage_path,original_filename,mime_type,size_bytes,
        checksum_sha256,ownership_basis,consent_confirmed,license_identifier,permitted_purpose,redistribution_rights,
        ai_training_allowed,restriction_notes,rights_evidence_reference,data_rights_manifest,anonymized,watermark_applied,
        preview_duration_seconds,consent_expires_at,media_kind,media_processing_status,media_version,preview_mime_type,
        ownership_confirmed,permission_to_publish_preview,permission_to_redistribute,permission_for_commercial_use,
        rights_evidence_document_id,preview_expires_at)
        values($1::uuid,$2::uuid,$3::uuid,$4,$5,$6,'image/webp',$7,$8,$9,true,$10,$11,false,false,$12,$13,$14::jsonb,
        $15,true,0,$16,'image','ready',1,'image/webp',true,true,$17,$18,$19::uuid,$20)
        returning id::text,moderation_status,rights_status,media_kind,media_processing_status""",asset,actor.user_id,payload.listing_id,
        src,prv,(file.filename or "portfolio")[:240],len(source),hashlib.sha256(source).hexdigest(),
        payload.ownership_basis,payload.license_identifier,payload.permitted_purpose,payload.restriction_notes,
        payload.rights_evidence_reference,json.dumps(manifest),payload.anonymized,payload.consent_expires_at,
        payload.permission_to_redistribute,payload.permission_for_commercial_use,payload.evidence_document_id,
        payload.preview_expires_at)
        await _event(db,"portfolio",str(asset),actor.user_id,None,"pending","submitted","Rights declaration and evidence submitted")
        return dict(row)
    except Exception:
        async with httpx.AsyncClient(timeout=15) as client:
            await client.delete(f"{base}/storage/v1/object/egvox-freelancer-portfolio/{src}",headers=headers)
            await client.delete(f"{base}/storage/v1/object/egvox-freelancer-portfolio/{prv}",headers=headers)
        raise

async def _stream_private_object(path: str, mime_type: str, request: Request) -> StreamingResponse:
    if not settings.supabase_url or not settings.supabase_service_role_key:
        raise HTTPException(503,"Private portfolio storage is not configured")
    base=str(settings.supabase_url).rstrip("/")
    headers={"apikey":settings.supabase_service_role_key,"Authorization":f"Bearer {settings.supabase_service_role_key}"}
    if request.headers.get("range"):
        headers["Range"]=request.headers["range"]
    client=httpx.AsyncClient(timeout=90)
    upstream_request=client.build_request("GET",f"{base}/storage/v1/object/egvox-freelancer-portfolio/{path}",headers=headers)
    upstream=await client.send(upstream_request,stream=True)
    if upstream.status_code not in (200,206):
        await upstream.aclose(); await client.aclose()
        raise HTTPException(502,"Private portfolio preview is unavailable")
    response_headers={
        "Cache-Control":"private, no-store, max-age=0",
        "X-Content-Type-Options":"nosniff",
        "Content-Security-Policy":"default-src 'none'; sandbox",
        "Accept-Ranges":upstream.headers.get("accept-ranges","bytes"),
    }
    for key in ("content-length","content-range","etag"):
        if key in upstream.headers: response_headers[key.title()]=upstream.headers[key]
    async def stream():
        try:
            async for chunk in upstream.aiter_bytes():
                yield chunk
        finally:
            await upstream.aclose()
            await client.aclose()
    return StreamingResponse(stream(),status_code=upstream.status_code,
        media_type=mime_type,headers=response_headers)


@router.delete("/freelancer/portfolio/{asset_id}")
async def revoke_portfolio(asset_id:UUID,_rate=Depends(rate_limit("freelancer.portfolio_revoke",20,3600)),actor:Actor=Depends(require_actor),db=Depends(db_connection)):
    await require_permission(db,actor,"freelancer.portfolio.manage")
    row=await db.fetchrow("""select rights_status,moderation_status,media_version,retention_until
      from public.portfolio_assets where id=$1::uuid and freelancer_user_id=$2::uuid for update""",asset_id,actor.user_id)
    if not row: raise HTTPException(404,"Portfolio asset not found")
    retention=await db.fetchval("""update public.portfolio_assets set rights_status='revoked',moderation_status='archived',
      revoked_at=now(),storage_purge_pending=true,retention_until=greatest(retention_until,now()+interval '30 days'),
      updated_at=now() where id=$1::uuid returning retention_until""",asset_id)
    await db.execute("""insert into public.portfolio_lifecycle_jobs
      (job_type,resource_type,resource_id,idempotency_key,available_at)
      values('storage_purge','portfolio_asset',$1::uuid,$2,$3)
      on conflict(idempotency_key) do nothing""",asset_id,f"purge-asset:{asset_id}:{row['media_version']}",retention)
    await db.execute("""insert into public.portfolio_lifecycle_events(resource_type,resource_id,event_type,details)
      values('portfolio_asset',$1::uuid,'portfolio.consent_revoked',$2::jsonb)""",
      asset_id,json.dumps({"owner_id":actor.user_id,"public_access":"blocked","purge_scheduled":True}))
    await _event(db,"portfolio",str(asset_id),actor.user_id,row["moderation_status"],"archived","consent_revoked","Consent revoked by owner")
    return {"id":str(asset_id),"rights_status":"revoked","public_access":"blocked",
      "storage_purge_pending":True,"purge_after":retention.isoformat()}


@router.get("/public/freelancers/portfolio/{asset_id}/preview")
async def public_portfolio_preview(asset_id:UUID,request:Request,
    _rate=Depends(public_rate_limit("freelancer.public_preview",60,60)),db=Depends(public_db_connection)):
    row=await db.fetchrow("""select a.preview_storage_path,a.preview_mime_type from public.portfolio_assets a
      join public.service_listings l on l.id=a.listing_id
      join public.freelancer_profiles p on p.user_id=a.freelancer_user_id
      join public.rights_evidence_documents d on d.id=a.rights_evidence_document_id
      where a.id=$1::uuid and l.status='published' and p.profile_status='approved'
        and a.moderation_status='approved' and a.rights_status='active'
        and a.media_processing_status='ready' and a.ownership_confirmed
        and a.consent_confirmed and a.permission_to_publish_preview
        and d.document_status='approved' and d.revoked_at is null and d.purged_at is null
        and (d.expires_at is null or d.expires_at>now())
        and (a.consent_expires_at is null or a.consent_expires_at>now())
        and (a.preview_expires_at is null or a.preview_expires_at>now()) and (a.scheduled_takedown_at is null or a.scheduled_takedown_at>now())""",asset_id)
    if not row: raise HTTPException(404,"Portfolio preview is not public")
    return await _stream_private_object(row["preview_storage_path"],row["preview_mime_type"],request)


@router.get("/public/freelancers/portfolio/{asset_id}/thumbnail")
async def public_portfolio_thumbnail(asset_id:UUID,request:Request,
    _rate=Depends(public_rate_limit("freelancer.public_thumbnail",60,60)),db=Depends(public_db_connection)):
    row=await db.fetchrow("""select a.thumbnail_storage_path from public.portfolio_assets a
      join public.service_listings l on l.id=a.listing_id
      join public.freelancer_profiles p on p.user_id=a.freelancer_user_id
      join public.rights_evidence_documents d on d.id=a.rights_evidence_document_id
      where a.id=$1::uuid and a.media_kind='video' and a.media_processing_status='ready'
        and l.status='published' and p.profile_status='approved' and a.moderation_status='approved'
        and a.rights_status='active' and a.ownership_confirmed and a.consent_confirmed
        and a.permission_to_publish_preview and d.document_status='approved'
        and d.revoked_at is null and d.purged_at is null
        and (d.expires_at is null or d.expires_at>now())
        and (a.consent_expires_at is null or a.consent_expires_at>now())
        and (a.preview_expires_at is null or a.preview_expires_at>now()) and (a.scheduled_takedown_at is null or a.scheduled_takedown_at>now())""",asset_id)
    if not row or not row["thumbnail_storage_path"]: raise HTTPException(404,"Portfolio thumbnail is not public")
    return await _stream_private_object(row["thumbnail_storage_path"],"image/webp",request)


@router.post("/admin/freelancer/portfolio/{asset_id}/retry-purge")
async def retry_portfolio_purge(asset_id:UUID,_rate=Depends(rate_limit("freelancer.portfolio_purge_retry",30,3600)),
    actor:Actor=Depends(require_actor),db=Depends(db_connection)):
    await require_permission(db,actor,"freelancer.moderation.decide")
    async with db.transaction():
        row=await db.fetchrow("""select a.rights_status,a.moderation_status,a.media_version,a.retention_until,a.legal_hold,
            a.storage_purge_pending,d.legal_hold evidence_legal_hold
          from public.portfolio_assets a left join public.rights_evidence_documents d on d.id=a.rights_evidence_document_id
          where a.id=$1::uuid for update""",asset_id)
        if not row: raise HTTPException(404,"Portfolio asset not found")
        if row["rights_status"] not in {"revoked","expired","takedown"} or not row["storage_purge_pending"]:
            raise HTTPException(409,"Portfolio must be revoked, expired or taken down before purge")
        if row["legal_hold"] or row["evidence_legal_hold"] or row["retention_until"]>datetime.now(timezone.utc):
            raise HTTPException(409,"Retention or legal hold blocks purge")
        active=await db.fetchval("""select exists(select 1 from public.portfolio_lifecycle_jobs
          where job_type='storage_purge' and resource_type='portfolio_asset' and resource_id=$1::uuid
            and status in ('queued','running','retry'))""",asset_id)
        if active:
            return {"id":str(asset_id),"purge_queued":True,"already_queued":True}
        job_key=f"manual-purge:{asset_id}:{row['media_version']}:{datetime.now(timezone.utc).strftime('%Y%m%d%H%M')}"
        queued_id=await db.fetchval("""insert into public.portfolio_lifecycle_jobs
          (job_type,resource_type,resource_id,idempotency_key,status,attempt_count,available_at)
          values('storage_purge','portfolio_asset',$1::uuid,$2,'queued',0,now())
          on conflict(idempotency_key) do nothing returning id::text""",asset_id,job_key)
        if not queued_id:
            return {"id":str(asset_id),"purge_queued":True,"already_queued":True}
        await db.execute("""insert into public.portfolio_lifecycle_events(job_id,resource_type,resource_id,event_type,details)
          values($1::uuid,'portfolio_asset',$2::uuid,'portfolio.purge_manual_retry',$3::jsonb)""",
          queued_id,asset_id,json.dumps({"moderator_id":actor.user_id}))
        return {"id":str(asset_id),"purge_queued":True,"job_id":queued_id}


@router.get("/admin/freelancer/portfolio/{asset_id}/preview")
async def admin_portfolio_preview(asset_id:UUID,request:Request,
    _rate=Depends(rate_limit("freelancer.portfolio_admin_preview",60,3600)),
    actor:Actor=Depends(require_actor),db=Depends(db_connection)):
    await require_permission(db,actor,"freelancer.moderation.read")
    row=await db.fetchrow("""select a.preview_storage_path,a.preview_mime_type,a.rights_status,
      a.consent_expires_at,a.preview_expires_at,a.scheduled_takedown_at,a.media_processing_status,a.rights_evidence_document_id,
      d.document_status evidence_status,d.expires_at evidence_expires_at
      from public.portfolio_assets a left join public.rights_evidence_documents d on d.id=a.rights_evidence_document_id
      where a.id=$1::uuid""",asset_id)
    if not row: raise HTTPException(404,"Portfolio asset not found")
    now=datetime.now(timezone.utc)
    if row["rights_status"]!="active" or row["media_processing_status"]!="ready":
        raise HTTPException(410,"Portfolio media is revoked, expired or not ready")
    if row["consent_expires_at"] and row["consent_expires_at"]<=now: raise HTTPException(410,"Portfolio consent expired")
    if row["preview_expires_at"] and row["preview_expires_at"]<=now: raise HTTPException(410,"Portfolio preview expired")
    if row["scheduled_takedown_at"] and row["scheduled_takedown_at"]<=now: raise HTTPException(410,"Portfolio takedown is effective")
    if row["evidence_status"] not in {"pending","under_review","approved"} or (row["evidence_expires_at"] and row["evidence_expires_at"]<=now):
        raise HTTPException(410,"Rights evidence is not valid")
    return await _stream_private_object(row["preview_storage_path"],row["preview_mime_type"],request)
