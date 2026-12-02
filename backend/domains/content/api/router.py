from __future__ import annotations

import hashlib
import hmac
import json
import re
from datetime import datetime, timezone
from io import BytesIO
from typing import Literal
from uuid import UUID, uuid4

import asyncpg
import httpx
from fastapi import APIRouter, Depends, File, HTTPException, Query, Request, UploadFile
from PIL import Image, ImageOps, UnidentifiedImageError
from pydantic import AnyHttpUrl, BaseModel, ConfigDict, EmailStr, Field, field_validator

from shared.config import settings
from shared.security import Actor, db_connection, public_db_connection, rate_limit, require_actor, require_permission

router = APIRouter(tags=["public content and CMS"])
ContentType = Literal["landing_section", "faq", "resource"]
ContentStatus = Literal["draft", "published", "scheduled", "archived"]
InquiryStatus = Literal["submitted", "reviewing", "contacted", "qualified", "closed"]

class ContentFields(BaseModel):
    model_config = ConfigDict(extra="forbid")

    @field_validator("featured_image_url")
    @classmethod
    def require_secure_featured_image(cls, value):
        if value is not None and value.scheme != "https":
            raise ValueError("Featured image URLs must use HTTPS")
        return value

    @field_validator("slug", "title", "body", mode="before")
    @classmethod
    def strip_required_content(cls, value):
        if isinstance(value, str):
            value = value.strip()
        if not isinstance(value, str) or not value:
            raise ValueError("This field must not be blank")
        return value
    content_type: ContentType
    slug: str = Field(min_length=2,max_length=120,pattern=r"^[a-z0-9]+(?:-[a-z0-9]+)*$")
    locale: Literal["id","en"]
    title: str = Field(min_length=2,max_length=180)
    summary: str | None = Field(default=None,max_length=500)
    body: str = Field(min_length=1,max_length=30000)
    seo_title: str | None = Field(default=None,max_length=70)
    seo_description: str | None = Field(default=None,max_length=180)
    featured_image_url: AnyHttpUrl | None = None
    sort_order: int = Field(default=0,ge=-10000,le=10000)
class ContentCreate(ContentFields): pass
class ContentUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    @field_validator("featured_image_url")
    @classmethod
    def require_secure_featured_image(cls, value):
        if value is not None and value.scheme != "https":
            raise ValueError("Featured image URLs must use HTTPS")
        return value

    @field_validator("slug", "title", "body", mode="before")
    @classmethod
    def strip_non_null_content(cls, value):
        if value is None:
            raise ValueError("This field cannot be null")
        if isinstance(value, str):
            value = value.strip()
        if not isinstance(value, str) or not value:
            raise ValueError("This field must not be blank")
        return value
    slug: str | None = Field(default=None,min_length=2,max_length=120,pattern=r"^[a-z0-9]+(?:-[a-z0-9]+)*$")
    locale: Literal["id","en"] | None = None
    title: str | None = Field(default=None,min_length=2,max_length=180)
    summary: str | None = Field(default=None,max_length=500)
    body: str | None = Field(default=None,min_length=1,max_length=30000)
    seo_title: str | None = Field(default=None,max_length=70)
    seo_description: str | None = Field(default=None,max_length=180)
    featured_image_url: AnyHttpUrl | None = None
    sort_order: int | None = Field(default=None,ge=-10000,le=10000)
class PublishInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    publish_at: datetime | None = None
from shared.countries import normalize_country  # noqa: E402
from shared.onboarding_options import InquirySpecification  # noqa: E402


class EnterpriseInquiryCreate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    @field_validator("company_name", "country", "contact_person", "contact_phone",
                     "domain_category", "estimated_volume", "requirement_summary", mode="before")
    @classmethod
    def strip_required_inquiry_fields(cls, value):
        if isinstance(value, str):
            value = value.strip()
        if not isinstance(value, str) or not value:
            raise ValueError("This field must not be blank")
        return value
    company_name: str = Field(min_length=2,max_length=180)
    country: str = Field(min_length=2,max_length=80)
    specification: InquirySpecification | None = None

    @field_validator("country", mode="after")
    @classmethod
    def iso_country(cls, value: str) -> str:
        return normalize_country(value)
    company_website: AnyHttpUrl | None = None
    business_email: EmailStr
    contact_person: str = Field(min_length=2,max_length=160)
    contact_phone: str = Field(min_length=8,max_length=40)
    domain_category: str = Field(min_length=2,max_length=120)
    estimated_volume: str = Field(min_length=2,max_length=80)
    delivery_format: str | None = Field(default=None,max_length=120)
    target_deadline: str | None = Field(default=None,max_length=120)
    requirement_summary: str = Field(min_length=20,max_length=5000)
    consent_to_contact: Literal[True]
    locale: Literal["id","en"] = "id"
    source: Literal["corporate_website","enterprise_partnership"] = "corporate_website"
    fax_number: str | None = Field(default=None,max_length=120)
class InquiryStatusUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")
    status: InquiryStatus

INQUIRY_TRANSITIONS = {
    "submitted": {"reviewing", "closed"},
    "reviewing": {"contacted", "qualified", "closed"},
    "contacted": {"qualified", "closed"},
    "qualified": {"closed"},
    "closed": set(),
}


def validate_inquiry_transition(previous: str, requested: str) -> None:
    if requested != previous and requested not in INQUIRY_TRANSITIONS[previous]:
        raise HTTPException(409, f"Invalid inquiry status transition: {previous} -> {requested}")


def inquiry_rate_limit_key(email: str, pepper: str) -> str:
    normalized = email.strip().lower()
    return hmac.new(pepper.encode("utf-8"), normalized.encode("utf-8"), hashlib.sha256).hexdigest()


MAX_FEATURED_IMAGE_BYTES = 4 * 1024 * 1024
FEATURED_IMAGE_FORMATS = {
    "JPEG": ("image/jpeg", "jpg"),
    "PNG": ("image/png", "png"),
    "WEBP": ("image/webp", "webp"),
}


def sanitize_featured_image(content: bytes, declared_type: str | None = None) -> tuple[bytes, str, str]:
    if not content or len(content) > MAX_FEATURED_IMAGE_BYTES:
        raise HTTPException(413, "Image must be between 1 byte and 4 MiB")
    try:
        with Image.open(BytesIO(content)) as probe:
            image_format = probe.format
            width, height = probe.size
            if image_format not in FEATURED_IMAGE_FORMATS:
                raise HTTPException(415, "Only JPEG, PNG and WebP images are accepted")
            if width < 1 or height < 1 or width * height > 40_000_000:
                raise HTTPException(413, "Image dimensions exceed the allowed limit")
            if getattr(probe, "is_animated", False):
                raise HTTPException(415, "Animated images are not accepted")
            probe.verify()
        mime_type, extension = FEATURED_IMAGE_FORMATS[image_format]
        if declared_type and declared_type not in (mime_type, "application/octet-stream"):
            raise HTTPException(415, "Image MIME type does not match its file content")
        with Image.open(BytesIO(content)) as image:
            image = ImageOps.exif_transpose(image)
            if image_format == "JPEG":
                image = image.convert("RGB")
            elif image_format == "PNG" and image.mode not in ("RGB", "RGBA"):
                image = image.convert("RGBA")
            elif image_format == "WEBP" and image.mode not in ("RGB", "RGBA"):
                image = image.convert("RGBA")
            output = BytesIO()
            image.save(output, format=image_format, optimize=True, quality=88)
            sanitized = output.getvalue()
        if not sanitized or len(sanitized) > MAX_FEATURED_IMAGE_BYTES:
            raise HTTPException(413, "Optimized image exceeds the 4 MiB limit")
        return sanitized, mime_type, extension
    except HTTPException:
        raise
    except (UnidentifiedImageError, OSError, ValueError, Image.DecompressionBombError) as exc:
        raise HTTPException(415, "Image file is invalid or cannot be decoded") from exc


CONTENT_COLUMNS={"slug","locale","title","summary","body","seo_title","seo_description","featured_image_url","sort_order"}
CONTENT_SELECT="""id::text,content_type,slug,locale,title,summary,body,seo_title,seo_description,
featured_image_url,sort_order,status,publish_at,published_at,created_by::text,updated_by::text,created_at,updated_at"""
PUBLIC_CONTENT_SELECT="""id::text,content_type,slug,locale,title,summary,body,seo_title,seo_description,
featured_image_url,sort_order,updated_at"""

def _content_row(row):
    item=dict(row)
    if item.get("featured_image_url") is not None: item["featured_image_url"]=str(item["featured_image_url"])
    return item

async def _publish_due_content(db):
    due=await db.fetch("""update public.public_content set status='published',published_at=now(),updated_at=now()
        where status='scheduled' and publish_at is not null and publish_at<=now()
        returning id::text,content_type,slug,locale""")
    for item in due:
        await db.execute("""insert into public.content_audit_events(actor_user_id,action,target_type,target_id,metadata)
            values(null,'content.auto_published','public_content',$1::uuid,$2::jsonb)""",
            item["id"],json.dumps({k:item[k] for k in ("content_type","slug","locale")}))

@router.get("/content")
async def public_content_list(content_type: ContentType | None = Query(default=None),
    locale: Literal["id","en"] = Query(default="id"),limit: int = Query(default=100,ge=1,le=100),
    offset: int = Query(default=0,ge=0,le=100000),db=Depends(public_db_connection)):
    await _publish_due_content(db)
    rows=await db.fetch(f"""select {PUBLIC_CONTENT_SELECT} from public.public_content c
        where c.status='published' and c.published_at is not null and c.published_at<=now()
        and ($2::text is null or c.content_type=$2)
        and (c.locale=$1 or not exists (
          select 1 from public.public_content translated
          where translated.content_type=c.content_type and translated.slug=c.slug
            and translated.locale=$1 and translated.status='published'
            and translated.published_at is not null and translated.published_at<=now()
        ))
        order by c.content_type,c.sort_order,c.created_at desc,c.id limit $3 offset $4""",locale,content_type,limit,offset)
    return {"items":[_content_row(row) for row in rows]}

@router.get("/content/{content_type}/{slug}")
async def public_content_detail(content_type: ContentType,slug: str,
    locale: Literal["id","en"] = Query(default="id"),db=Depends(public_db_connection)):
    await _publish_due_content(db)
    row=await db.fetchrow(f"""select {PUBLIC_CONTENT_SELECT} from public.public_content c
        where c.content_type=$1 and c.slug=$2
          and c.locale in ($3,case when $3='en' then 'id' else 'en' end)
          and c.status='published' and c.published_at is not null and c.published_at<=now()
        order by case when c.locale=$3 then 0 else 1 end
        limit 1""",content_type,slug,locale)
    if not row: raise HTTPException(404,"Published content not found")
    return _content_row(row)

@router.post("/public/enterprise-inquiries",status_code=201)
async def create_enterprise_inquiry(payload: EnterpriseInquiryCreate,request: Request,db=Depends(public_db_connection)):
    allowed_origin = str(settings.public_web_url).rstrip("/")
    if request.headers.get("origin") != allowed_origin:
        raise HTTPException(403,"Request origin is not allowed")
    if payload.fax_number and payload.fax_number.strip(): raise HTTPException(400,"Request could not be accepted")
    normalized_email=str(payload.business_email).strip().lower()
    pepper=settings.inquiry_rate_limit_secret or settings.supabase_service_role_key or settings.supabase_jwt_secret or settings.database_url
    if not pepper:
        raise HTTPException(503,"Inquiry intake is temporarily unavailable")
    key_hash=inquiry_rate_limit_key(normalized_email,pepper)
    normalized_phone=re.sub(r"[^0-9+]","",payload.contact_phone)
    if len(normalized_phone)<8:
        raise HTTPException(422,"A valid contact phone number is required")
    if payload.specification and payload.specification.activity_slugs:
        known=await db.fetchval("select count(*) from public.capture_taxonomy_nodes where status='active' and slug=any($1::text[])",payload.specification.activity_slugs)
        if known!=len(payload.specification.activity_slugs):
            raise HTTPException(422,"Unknown activity category")
    hit=await db.fetchval("""insert into public.public_inquiry_rate_limits(key_hash,window_started_at,hit_count)
        values($1,date_trunc('hour',now()),1)
        on conflict(key_hash,window_started_at) do update
        set hit_count=public.public_inquiry_rate_limits.hit_count+1
        where public.public_inquiry_rate_limits.hit_count<5 returning hit_count""",key_hash)
    if hit is None: raise HTTPException(429,"Too many inquiries. Please try again later.",headers={"Retry-After":"3600"})
    await db.execute("delete from public.public_inquiry_rate_limits where window_started_at<now()-interval '2 days'")
    row=await db.fetchrow("""insert into public.enterprise_inquiries
        (company_name,country,company_website,business_email,contact_person,contact_phone,domain_category,
        estimated_volume,delivery_format,target_deadline,requirement_summary,consent_to_contact,locale,source,specification)
        values($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,true,$12,$13,$14::jsonb) returning id::text,status,created_at""",
        payload.company_name.strip(),payload.country.strip(),str(payload.company_website) if payload.company_website else None,
        normalized_email,payload.contact_person.strip(),normalized_phone,
        payload.domain_category.strip(),payload.estimated_volume.strip(),payload.delivery_format,payload.target_deadline,
        payload.requirement_summary.strip(),payload.locale,payload.source,
        payload.specification.model_dump_json() if payload.specification else "{}")
    await db.execute("""insert into public.content_audit_events(actor_user_id,action,target_type,target_id,metadata)
        values(null,'inquiry.submitted','enterprise_inquiry',$1::uuid,jsonb_build_object('source',$2::text,'locale',$3::text))""",
        row["id"],payload.source,payload.locale)
    return dict(row)

@router.post("/admin/content/media",status_code=201)
async def upload_content_media(file: UploadFile = File(...),
    _rate=Depends(rate_limit("cms.content_media_upload",30,3600)),
    actor: Actor = Depends(require_actor),db=Depends(db_connection)):
    await require_permission(db,actor,"content.media.upload")
    raw=await file.read(MAX_FEATURED_IMAGE_BYTES+1)
    sanitized,mime_type,extension=sanitize_featured_image(raw,file.content_type)
    if not settings.supabase_url or not settings.supabase_service_role_key:
        raise HTTPException(503,"CMS media storage is not configured")
    object_path=f"{uuid4().hex}.{extension}"
    base=str(settings.supabase_url).rstrip("/")
    storage_url=f"{base}/storage/v1/object/egvox-public-content/{object_path}"
    service_key=settings.supabase_service_role_key
    try:
        async with httpx.AsyncClient(timeout=20) as client:
            response=await client.post(storage_url,content=sanitized,headers={
                "Authorization":f"Bearer {service_key}",
                "apikey":service_key,
                "Content-Type":mime_type,
                "x-upsert":"false",
            })
        if response.status_code not in (200,201):
            raise HTTPException(502,"CMS media storage rejected the upload")
    except httpx.HTTPError as exc:
        raise HTTPException(502,"CMS media storage is unavailable") from exc
    await db.execute("""insert into public.content_audit_events(actor_user_id,action,target_type,metadata)
        values($1::uuid,'content.media_uploaded','public_content',
          jsonb_build_object('object_path',$2::text,'mime_type',$3::text,'size_bytes',$4::bigint))""",
        actor.user_id,object_path,mime_type,len(sanitized))
    public_url=f"{base}/storage/v1/object/public/egvox-public-content/{object_path}"
    return {"url":public_url,"mime_type":mime_type,"size_bytes":len(sanitized)}


@router.get("/admin/content")
async def admin_content_list(content_type: ContentType | None = Query(default=None),
    status: ContentStatus | None = Query(default=None),locale: Literal["id","en"] | None = Query(default=None),
    actor: Actor = Depends(require_actor),db=Depends(db_connection)):
    await require_permission(db,actor,"content.read")
    rows=await db.fetch(f"""select {CONTENT_SELECT} from public.public_content
        where ($1::text is null or content_type=$1) and ($2::text is null or status=$2)
        and ($3::text is null or locale=$3) order by content_type,sort_order,locale,updated_at desc""",
        content_type,status,locale)
    return {"items":[_content_row(row) for row in rows]}

@router.post("/admin/content",status_code=201)
async def admin_content_create(payload: ContentCreate,_rate=Depends(rate_limit("cms.content_create",30,3600)),
    actor: Actor = Depends(require_actor),db=Depends(db_connection)):
    await require_permission(db,actor,"content.create")
    try:
        row=await db.fetchrow(f"""insert into public.public_content
            (content_type,slug,locale,title,summary,body,seo_title,seo_description,featured_image_url,
            sort_order,status,created_by,updated_by)
            values($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,'draft',$11::uuid,$11::uuid) returning {CONTENT_SELECT}""",
            payload.content_type,payload.slug,payload.locale,payload.title.strip(),payload.summary,payload.body,
            payload.seo_title,payload.seo_description,str(payload.featured_image_url) if payload.featured_image_url else None,
            payload.sort_order,actor.user_id)
    except asyncpg.UniqueViolationError as exc:
        raise HTTPException(409,"A content item with this type, slug and locale already exists") from exc
    await db.execute("""insert into public.content_audit_events(actor_user_id,action,target_type,target_id,metadata)
        values($1::uuid,'content.created','public_content',$2::uuid,jsonb_build_object('content_type',$3::text,'slug',$4::text,'locale',$5::text))""",
        actor.user_id,row["id"],payload.content_type,payload.slug,payload.locale)
    return _content_row(row)

@router.patch("/admin/content/{content_id}")
async def admin_content_update(content_id: UUID,payload: ContentUpdate,
    _rate=Depends(rate_limit("cms.content_update",60,3600)),actor: Actor = Depends(require_actor),db=Depends(db_connection)):
    await require_permission(db,actor,"content.update")
    values=payload.model_dump(exclude_unset=True)
    if not values: raise HTTPException(422,"At least one content field must be supplied")
    if any(values.get(key) is None for key in ("slug","locale","title","body","sort_order") if key in values):
        raise HTTPException(422,"Required content fields cannot be null")
    assignments,params=[],[str(content_id)]
    for key,value in values.items():
        if key not in CONTENT_COLUMNS: continue
        if key=="featured_image_url" and value is not None: value=str(value)
        params.append(value)
        assignments.append("{}=$".format(key)+str(len(params)))
    params.append(actor.user_id)
    assignments.extend(["updated_by=$"+str(len(params))+"::uuid","updated_at=now()"])
    try:
        row=await db.fetchrow(f"""update public.public_content set {','.join(assignments)}
            where id=$1::uuid returning {CONTENT_SELECT}""",*params)
    except asyncpg.UniqueViolationError as exc:
        raise HTTPException(409,"A content item with this type, slug and locale already exists") from exc
    if not row: raise HTTPException(404,"Content item not found")
    await db.execute("""insert into public.content_audit_events(actor_user_id,action,target_type,target_id,metadata)
        values($1::uuid,'content.updated','public_content',$2::uuid,jsonb_build_object('fields',$3::text[]))""",
        actor.user_id,content_id,sorted(values.keys()))
    return _content_row(row)

@router.post("/admin/content/{content_id}/publish")
async def admin_content_publish(content_id: UUID,payload: PublishInput,
    _rate=Depends(rate_limit("cms.content_publish",30,3600)),actor: Actor = Depends(require_actor),db=Depends(db_connection)):
    await require_permission(db,actor,"content.publish")
    publish_at=payload.publish_at or datetime.now(timezone.utc)
    if publish_at.tzinfo is None: publish_at=publish_at.replace(tzinfo=timezone.utc)
    scheduled=publish_at>datetime.now(timezone.utc)
    row=await db.fetchrow(f"""update public.public_content set status=$2,publish_at=$3,
        published_at=case when $2='published' then now() else null end,updated_by=$4::uuid,updated_at=now()
        where id=$1::uuid returning {CONTENT_SELECT}""",content_id,"scheduled" if scheduled else "published",publish_at,actor.user_id)
    if not row: raise HTTPException(404,"Content item not found")
    await db.execute("""insert into public.content_audit_events(actor_user_id,action,target_type,target_id,metadata)
        values($1::uuid,$2,'public_content',$3::uuid,jsonb_build_object('publish_at',$4::timestamptz))""",
        actor.user_id,"content.scheduled" if scheduled else "content.published",content_id,publish_at)
    return _content_row(row)

@router.post("/admin/content/{content_id}/archive")
async def admin_content_archive(content_id: UUID,_rate=Depends(rate_limit("cms.content_archive",30,3600)),
    actor: Actor = Depends(require_actor),db=Depends(db_connection)):
    await require_permission(db,actor,"content.archive")
    row=await db.fetchrow(f"""update public.public_content set status='archived',updated_by=$2::uuid,updated_at=now()
        where id=$1::uuid and status<>'archived' returning {CONTENT_SELECT}""",content_id,actor.user_id)
    if not row: raise HTTPException(404,"Content item not found")
    await db.execute("""insert into public.content_audit_events(actor_user_id,action,target_type,target_id)
        values($1::uuid,'content.archived','public_content',$2::uuid)""",actor.user_id,content_id)
    return _content_row(row)

@router.get("/admin/enterprise-inquiries")
async def admin_enterprise_inquiries(status: InquiryStatus | None = Query(default=None),
    actor: Actor = Depends(require_actor),db=Depends(db_connection)):
    await require_permission(db,actor,"enterprise.inquiry.read")
    rows=await db.fetch("""select id::text,company_name,country,company_website,business_email,contact_person,
        contact_phone,domain_category,estimated_volume,delivery_format,target_deadline,requirement_summary,
        locale,source,status,created_at,updated_at from public.enterprise_inquiries
        where ($1::text is null or status=$1) order by created_at desc limit 250""",status)
    return {"items":[dict(row) for row in rows]}

@router.patch("/admin/enterprise-inquiries/{inquiry_id}")
async def admin_update_enterprise_inquiry(inquiry_id: UUID,payload: InquiryStatusUpdate,
    _rate=Depends(rate_limit("cms.inquiry_update",60,3600)),actor: Actor = Depends(require_actor),db=Depends(db_connection)):
    await require_permission(db,actor,"enterprise.inquiry.update")
    current=await db.fetchrow("select status from public.enterprise_inquiries where id=$1::uuid for update",inquiry_id)
    if not current: raise HTTPException(404,"Enterprise inquiry not found")
    previous=current["status"]
    validate_inquiry_transition(previous,payload.status)
    if payload.status==previous:
        row=await db.fetchrow("select id::text,status,updated_at from public.enterprise_inquiries where id=$1::uuid",inquiry_id)
        return dict(row)
    row=await db.fetchrow("""update public.enterprise_inquiries set status=$2,updated_at=now()
        where id=$1::uuid returning id::text,status,updated_at""",inquiry_id,payload.status)
    await db.execute("""insert into public.content_audit_events(actor_user_id,action,target_type,target_id,metadata)
        values($1::uuid,'inquiry.status_updated','enterprise_inquiry',$2::uuid,
          jsonb_build_object('from',$3::text,'to',$4::text))""",
        actor.user_id,inquiry_id,previous,payload.status)
    return dict(row)
