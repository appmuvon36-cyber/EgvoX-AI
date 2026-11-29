from __future__ import annotations
import hashlib
import json
import re
from datetime import datetime, timezone
from io import BytesIO
from typing import Literal
from uuid import UUID, uuid4

import httpx
from fastapi import APIRouter, Depends, File, HTTPException, Query, Response, UploadFile
from PIL import Image, ImageDraw, ImageOps, UnidentifiedImageError
from pydantic import BaseModel, ConfigDict, Field, model_validator
from shared.config import settings
from shared.security import Actor, db_connection, public_db_connection, rate_limit, require_actor, require_permission, public_rate_limit

router = APIRouter(tags=["freelancer network"])
Role = Literal["freelancer_contributor","freelancer_annotator","freelancer_qa_specialist"]
Resource = Literal["profile","listing","portfolio","skill"]
Decision = Literal["start_review","approve","publish","reject","request_revision","suspend","restore","archive","takedown"]
ROLE_KEYS = {
 "freelancer_contributor":{"activity_domains","capture_perspective","mounting","devices","camera","resolutions","fps","formats","audio_capability","stabilization","field_of_view"},
 "freelancer_annotator":{"specializations","domain_knowledge","tools","schemas","formats","sample_output_anonymized"},
 "freelancer_qa_specialist":{"qa_capabilities","domain_knowledge","tools","checklists","qualifications","conflict_declaration","independence_notes"},
}
FORBIDDEN_COMMERCIAL={"price","pricing","rate","hourly_rate","unit_rate","price_range","price_per_unit","public_price","budget","fee","fees","currency","cost","compensation","commission"}
COMMERCIAL_TEXT=re.compile(r"\b(price|pricing|rate|hourly|unit\s+rate|price\s+range|budget|fee|fees|cost|charge|compensation|commission|idr|usd|eur|rupiah)\b|[$€£]\s?\d|\b\d+\s*/\s*(hr|hour|day|week|month)\b",re.I)
PUBLIC_ROLE_FIELDS={
 "freelancer_contributor":{"activity_domains","capture_perspective","mounting","devices","camera","resolutions","fps","formats","audio_capability","stabilization","field_of_view"},
 "freelancer_annotator":{"specializations","domain_knowledge","tools","schemas","formats","sample_output_anonymized"},
 "freelancer_qa_specialist":{"qa_capabilities","domain_knowledge","tools","checklists","qualifications","independence_notes"},
}
def _contains_commercial_text(value):
    if isinstance(value,str):
        normalized=re.sub(r"(?<=[a-z0-9])(?=[A-Z])"," ",value)
        normalized=re.sub(r"[_-]+"," ",normalized)
        return bool(COMMERCIAL_TEXT.search(normalized))
    if isinstance(value,dict): return any(_contains_commercial_text(k) or _contains_commercial_text(v) for k,v in value.items())
    if isinstance(value,(list,tuple)): return any(_contains_commercial_text(v) for v in value)
    return False
def _public_role_details(role_id,value):
    if not isinstance(value,dict): return {}
    safe={}
    for key in PUBLIC_ROLE_FIELDS.get(role_id,set()):
        item=value.get(key)
        if isinstance(item,bool): safe[key]=item
        elif isinstance(item,str) and len(item)<=160 and not _contains_commercial_text(item): safe[key]=item
        elif isinstance(item,list):
            values=[v[:160] for v in item if isinstance(v,str) and len(v)<=160 and not _contains_commercial_text(v)]
            if values: safe[key]=values[:100]
    return safe


def _has_commercial(value):
    if isinstance(value,dict):
        return any(str(k).lower() in FORBIDDEN_COMMERCIAL or _has_commercial(v) for k,v in value.items())
    if isinstance(value,list): return any(_has_commercial(v) for v in value)
    return False

class RoleInput(BaseModel):
    model_config=ConfigDict(extra="forbid")
    role_id: Role
    role_details: dict[str,object]=Field(default_factory=dict)

    @model_validator(mode="after")
    def validate_role_details(self):
        if _has_commercial(self.role_details) or _contains_commercial_text(self.role_details):
            raise ValueError("Commercial terms are prohibited in freelancer role details")
        unknown=set(self.role_details)-ROLE_KEYS[self.role_id]
        if unknown:
            raise ValueError("Unsupported role profile fields: "+", ".join(sorted(unknown)))
        if self.role_id=="freelancer_qa_specialist" and not str(self.role_details.get("conflict_declaration","")).strip():
            raise ValueError("QA conflict-of-interest declaration is required")
        return self

class ProfileInput(BaseModel):
    model_config=ConfigDict(extra="forbid")
    public_handle: str=Field(min_length=3,max_length=40,pattern=r"^[a-z0-9][a-z0-9-]+$")
    headline: str=Field(min_length=5,max_length=160)
    biography: str=Field(min_length=20,max_length=3000)
    experience_years: float=Field(ge=0,le=80)
    country_code: str=Field(pattern=r"^[A-Za-z]{2}$")
    city: str=Field(min_length=2,max_length=120)
    coverage: list[str]=Field(default_factory=list,max_length=100)
    capacity_units: int=Field(ge=1,le=100000)
    capacity_period: Literal["day","week","month"]="week"
    availability_status: Literal["available","limited","unavailable"]
    sla_response_hours: int=Field(ge=1,le=720)
    service_scope: str=Field(min_length=10,max_length=3000)
    exclusions: str=Field(default="",max_length=3000)
    roles: list[RoleInput]=Field(min_length=1,max_length=3)
    @model_validator(mode="after")
    def validate_roles(self):
        if _contains_commercial_text([self.headline,self.biography,self.city,self.coverage,self.service_scope,self.exclusions]): raise ValueError("Public profile text cannot contain commercial terms")
        ids=[r.role_id for r in self.roles]
        if len(ids)!=len(set(ids)): raise ValueError("Freelancer roles must be unique")
        for r in self.roles:
            if _contains_commercial_text(r.role_details): raise ValueError("Role details cannot contain commercial terms")
            unknown=set(r.role_details)-ROLE_KEYS[r.role_id]
            if unknown: raise ValueError("Unsupported role profile fields: "+", ".join(sorted(unknown)))
            if r.role_id=="freelancer_qa_specialist" and not str(r.role_details.get("conflict_declaration","")).strip():
                raise ValueError("QA conflict-of-interest declaration is required")
        return self

class SkillInput(BaseModel):
    model_config=ConfigDict(extra="forbid")
    skill_code: str=Field(min_length=2,max_length=80,pattern=r"^[a-z0-9][a-z0-9_.-]+$")
    display_name: str=Field(min_length=2,max_length=120)
    category: Literal["capture","annotation","quality_assurance","domain","tool","format"]
    evidence_reference: str|None=Field(default=None,max_length=500)

class ListingInput(BaseModel):
    model_config=ConfigDict(extra="forbid")
    slug: str=Field(min_length=3,max_length=140,pattern=r"^[a-z0-9]+(?:-[a-z0-9]+)*$")
    role_id: Role
    title: str=Field(min_length=5,max_length=160)
    summary: str=Field(min_length=20,max_length=500)
    description: str=Field(min_length=30,max_length=5000)
    capability_tags: list[str]=Field(default_factory=list,max_length=80)
    equipment_tools: list[str]=Field(default_factory=list,max_length=80)
    qualifications: list[str]=Field(default_factory=list,max_length=80)
    technical_details: dict[str,object]=Field(default_factory=dict)
    skill_ids: list[UUID]=Field(default_factory=list,max_length=100)
    capacity_units: int=Field(ge=1,le=100000)
    capacity_period: Literal["day","week","month"]
    availability_status: Literal["available","limited","unavailable"]
    sla_response_hours: int=Field(ge=1,le=720)
    service_scope: str=Field(min_length=10,max_length=3000)
    exclusions: str=Field(default="",max_length=3000)
    @model_validator(mode="after")
    def no_price(self):
        if _has_commercial(self.technical_details) or _contains_commercial_text([self.title,self.summary,self.description,self.capability_tags,self.equipment_tools,self.qualifications,self.service_scope,self.exclusions,self.technical_details]): raise ValueError("Commercial terms are prohibited in public listings")
        return self

class ListingPatch(BaseModel):
    model_config=ConfigDict(extra="forbid")
    title: str|None=Field(default=None,min_length=5,max_length=160)
    summary: str|None=Field(default=None,min_length=20,max_length=500)
    description: str|None=Field(default=None,min_length=30,max_length=5000)
    capability_tags: list[str]|None=None
    equipment_tools: list[str]|None=None
    qualifications: list[str]|None=None
    technical_details: dict[str,object]|None=None
    skill_ids: list[UUID]|None=None
    capacity_units: int|None=Field(default=None,ge=1,le=100000)
    capacity_period: Literal["day","week","month"]|None=None
    availability_status: Literal["available","limited","unavailable"]|None=None
    sla_response_hours: int|None=Field(default=None,ge=1,le=720)
    service_scope: str|None=Field(default=None,min_length=10,max_length=3000)
    exclusions: str|None=Field(default=None,max_length=3000)
    @model_validator(mode="after")
    def no_price(self):
        if _has_commercial(self.technical_details) or _contains_commercial_text(self.model_dump(exclude_unset=True)):
            raise ValueError("Commercial terms are prohibited in public listings")
        return self

class RightsInput(BaseModel):
    model_config=ConfigDict(extra="forbid")
    listing_id: UUID
    ownership_basis: Literal["created_by_uploader","licensed","authorized_agent"]
    consent_confirmed: Literal[True]
    license_identifier: str=Field(min_length=2,max_length=160)
    permitted_purpose: list[Literal["public_portfolio_preview"]]=Field(min_length=1,max_length=1)
    restriction_notes: str=Field(default="",max_length=2000)
    rights_evidence_reference: str=Field(min_length=3,max_length=500)
    anonymized: bool=False
    consent_expires_at: datetime|None=None
    @model_validator(mode="after")
    def valid_expiry(self):
        if self.consent_expires_at and (self.consent_expires_at.tzinfo is None or self.consent_expires_at<=datetime.now(timezone.utc)):
            raise ValueError("Consent expiry must be a future timezone-aware timestamp")
        return self

class ModerationInput(BaseModel):
    model_config=ConfigDict(extra="forbid")
    decision: Decision
    reason: str|None=Field(default=None,max_length=2000)
    @model_validator(mode="after")
    def reason_required(self):
        if self.decision in {"reject","request_revision","suspend","takedown"} and not (self.reason or "").strip():
            raise ValueError("A reason is required for this moderation decision")
        return self

async def _freelancer_roles(db,user_id):
    rows=await db.fetch("select role_id from public.user_role_assignments where user_id=$1::uuid and organization_id is null and status='active' and role_id=any($2::text[])",user_id,list(ROLE_KEYS))
    roles={r["role_id"] for r in rows}
    if not roles: raise HTTPException(403,"Active Freelancer persona required")
    return roles

def _assert_moderation_transition(resource,status,decision):
    allowed={
      "profile":{"submitted":{"start_review"},"under_review":{"approve","reject","request_revision","suspend"},"approved":{"suspend","archive"},"suspended":{"restore","archive"}},
      "listing":{"submitted":{"start_review"},"under_review":{"approve","reject","request_revision","suspend"},"approved":{"publish","suspend","archive"},"published":{"suspend","archive"},"suspended":{"restore","archive"}},
      "portfolio":{"pending":{"start_review"},"under_review":{"approve","reject","request_revision","suspend","takedown"},"approved":{"suspend","archive","takedown"},"suspended":{"restore","archive","takedown"},"changes_requested":{"start_review"}},
      "skill":{"pending":{"approve","reject","request_revision"},"unverified":{"approve","reject","request_revision"}}
    }
    if decision not in allowed.get(resource,{}).get(status,set()):
        raise HTTPException(409,"Moderation decision is not valid for the current resource state")

async def _event(db,kind,rid,owner,old,new,decision,reason,moderator=None):
    await db.execute("""insert into public.freelancer_moderation_events
    (resource_type,resource_id,freelancer_user_id,previous_status,new_status,decision,reason,moderator_user_id)
    values($1,$2::uuid,$3::uuid,$4,$5,$6,$7,$8::uuid)""",kind,rid,owner,old,new,decision,reason,moderator)

@router.get("/freelancer/profile")
async def get_profile(actor:Actor=Depends(require_actor),db=Depends(db_connection)):
    await require_permission(db,actor,"freelancer.profile.read")
    p=await db.fetchrow("select * from public.freelancer_profiles where user_id=$1::uuid",actor.user_id)
    available=await db.fetch("select role_id from public.user_role_assignments where user_id=$1::uuid and organization_id is null and status='active' and role_id=any($2::text[]) order by role_id",actor.user_id,list(ROLE_KEYS))
    available_roles=[r["role_id"] for r in available]
    if not p: return {"profile":None,"roles":[],"skills":[],"available_roles":available_roles}
    roles=await db.fetch("select role_id,role_details,qualification_status,updated_at from public.freelancer_profile_roles where user_id=$1::uuid order by role_id",actor.user_id)
    skills=await db.fetch("select id::text,skill_code,display_name,category,verification_status,evidence_reference from public.freelancer_skills where user_id=$1::uuid order by display_name",actor.user_id)
    profile=dict(p)
    if isinstance(profile.get("coverage"),str): profile["coverage"]=json.loads(profile["coverage"])
    role_items=[]
    for r in roles:
        item=dict(r)
        if isinstance(item.get("role_details"),str): item["role_details"]=json.loads(item["role_details"])
        role_items.append(item)
    return {"profile":profile,"roles":role_items,"skills":[dict(s) for s in skills],"available_roles":available_roles}

@router.put("/freelancer/profile")
async def save_profile(payload:ProfileInput,_rate=Depends(rate_limit("freelancer.profile_write",20,3600)),actor:Actor=Depends(require_actor),db=Depends(db_connection)):
    await require_permission(db,actor,"freelancer.profile.write")
    active=await _freelancer_roles(db,actor.user_id)
    if not {r.role_id for r in payload.roles}.issubset(active): raise HTTPException(403,"Profile role is not assigned to this account")
    removed_roles=await db.fetch("select distinct role_id from public.service_listings where freelancer_user_id=$1::uuid and not (role_id=any($2::text[]))",actor.user_id,[r.role_id for r in payload.roles])
    if removed_roles: raise HTTPException(409,"Archive or remove existing capability listings before removing their freelancer persona")
    async with db.transaction():
        await db.execute("""insert into public.freelancer_profiles
        (user_id,public_handle,headline,biography,experience_years,country_code,city,coverage,capacity_units,
         capacity_period,availability_status,sla_response_hours,service_scope,exclusions)
        values($1::uuid,$2,$3,$4,$5,$6,$7,$8::jsonb,$9,$10,$11,$12,$13,$14)
        on conflict(user_id) do update set public_handle=excluded.public_handle,headline=excluded.headline,
        biography=excluded.biography,experience_years=excluded.experience_years,country_code=excluded.country_code,
        city=excluded.city,coverage=excluded.coverage,capacity_units=excluded.capacity_units,
        capacity_period=excluded.capacity_period,availability_status=excluded.availability_status,
        sla_response_hours=excluded.sla_response_hours,service_scope=excluded.service_scope,exclusions=excluded.exclusions,
        profile_status='draft',review_reason=null,reviewed_by=null,reviewed_at=null,updated_at=now()""",
        actor.user_id,payload.public_handle,payload.headline,payload.biography,payload.experience_years,
        payload.country_code.upper(),payload.city,json.dumps(payload.coverage),payload.capacity_units,
        payload.capacity_period,payload.availability_status,payload.sla_response_hours,payload.service_scope,payload.exclusions)
        for r in payload.roles:
            await db.execute("""insert into public.freelancer_profile_roles(user_id,role_id,role_details)
            values($1::uuid,$2,$3::jsonb) on conflict(user_id,role_id) do update set
            role_details=excluded.role_details,qualification_status='unverified',updated_at=now() where freelancer_profile_roles.role_details is distinct from excluded.role_details""",
            actor.user_id,r.role_id,json.dumps(r.role_details))
        await db.execute("delete from public.freelancer_profile_roles where user_id=$1::uuid and not (role_id=any($2::text[]))",actor.user_id,[r.role_id for r in payload.roles])
        await _event(db,"profile",actor.user_id,actor.user_id,None,"draft","profile.updated",None)
    return {"status":"draft"}

@router.post("/freelancer/profile/submit")
async def submit_profile(_rate=Depends(rate_limit("freelancer.profile_submit",10,3600)),actor:Actor=Depends(require_actor),db=Depends(db_connection)):
    await require_permission(db,actor,"freelancer.profile.write")
    row=await db.fetchrow("select profile_status from public.freelancer_profiles where user_id=$1::uuid for update",actor.user_id)
    if not row: raise HTTPException(404,"Freelancer profile not found")
    if row["profile_status"] not in {"draft","changes_requested"}: raise HTTPException(409,"Profile is not eligible for submission")
    await db.execute("update public.freelancer_profiles set profile_status='submitted',review_reason=null,updated_at=now() where user_id=$1::uuid",actor.user_id)
    await _event(db,"profile",actor.user_id,actor.user_id,row["profile_status"],"submitted","submitted",None)
    return {"status":"submitted"}

@router.get("/freelancer/skills")
async def own_skills(actor:Actor=Depends(require_actor),db=Depends(db_connection)):
    await require_permission(db,actor,"freelancer.profile.read")
    rows=await db.fetch("""select id::text,skill_code,display_name,category,verification_status,evidence_reference
    from public.freelancer_skills where user_id=$1::uuid order by display_name limit 200""",actor.user_id)
    return {"items":[dict(r) for r in rows]}

@router.post("/freelancer/skills",status_code=201)
async def add_skill(payload:SkillInput,_rate=Depends(rate_limit("freelancer.skill_write",30,3600)),actor:Actor=Depends(require_actor),db=Depends(db_connection)):
    await require_permission(db,actor,"freelancer.profile.write")
    await _freelancer_roles(db,actor.user_id)
    row=await db.fetchrow("""insert into public.freelancer_skills(user_id,skill_code,display_name,category,evidence_reference)
    values($1::uuid,$2,$3,$4,$5) on conflict(user_id,skill_code) do update set display_name=excluded.display_name,
    category=excluded.category,evidence_reference=excluded.evidence_reference,verification_status='pending',
    verified_by=null,verified_at=null returning id::text,skill_code,display_name,category,verification_status""",
    actor.user_id,payload.skill_code,payload.display_name,payload.category,payload.evidence_reference)
    return dict(row)

@router.get("/freelancer/services")
async def own_listings(actor:Actor=Depends(require_actor),db=Depends(db_connection)):
    await require_permission(db,actor,"freelancer.listing.read")
    rows=await db.fetch("""select id::text,slug,role_id,title,summary,description,capability_tags,equipment_tools,qualifications,
    technical_details,capacity_units,capacity_period,availability_status,sla_response_hours,service_scope,exclusions,
    status,review_reason,reviewed_at,published_at,created_at,updated_at,
    coalesce((select array_agg(skill_id::text order by skill_id) from public.service_listing_skills ls where ls.listing_id=service_listings.id),'{}') skill_ids
    from public.service_listings where freelancer_user_id=$1::uuid order by updated_at desc limit 100""",actor.user_id)
    return {"items":[dict(r) for r in rows]}

async def _sync_listing_skills(db,listing_id,owner,skill_ids):
    await db.execute("delete from public.service_listing_skills where listing_id=$1::uuid",listing_id)
    for sid in skill_ids:
        exists=await db.fetchval("select exists(select 1 from public.freelancer_skills where id=$1::uuid and user_id=$2::uuid)",sid,owner)
        if not exists: raise HTTPException(404,"Skill not found")
        await db.execute("insert into public.service_listing_skills(listing_id,skill_id) values($1::uuid,$2::uuid)",listing_id,sid)

@router.post("/freelancer/services",status_code=201)
async def create_listing(payload:ListingInput,_rate=Depends(rate_limit("freelancer.listing_write",30,3600)),actor:Actor=Depends(require_actor),db=Depends(db_connection)):
    await require_permission(db,actor,"freelancer.listing.write")
    active_roles=await _freelancer_roles(db,actor.user_id)
    if payload.role_id not in active_roles: raise HTTPException(403,"Freelancer role is not assigned")
    profile_role=await db.fetchval("select exists(select 1 from public.freelancer_profile_roles where user_id=$1::uuid and role_id=$2)",actor.user_id,payload.role_id)
    if not profile_role: raise HTTPException(409,"Add this persona to your freelancer profile before creating its listing")
    profile=await db.fetchval("select profile_status from public.freelancer_profiles where user_id=$1::uuid",actor.user_id)
    if not profile: raise HTTPException(409,"Complete freelancer profile first")
    async with db.transaction():
        row=await db.fetchrow("""insert into public.service_listings
        (freelancer_user_id,slug,role_id,title,summary,description,capability_tags,equipment_tools,qualifications,
         technical_details,capacity_units,capacity_period,availability_status,sla_response_hours,service_scope,exclusions)
        values($1::uuid,$2,$3,$4,$5,$6,$7,$8,$9,$10::jsonb,$11,$12,$13,$14,$15,$16)
        returning id::text,slug,status""",actor.user_id,payload.slug,payload.role_id,payload.title,payload.summary,
        payload.description,payload.capability_tags,payload.equipment_tools,payload.qualifications,
        json.dumps(payload.technical_details),payload.capacity_units,payload.capacity_period,
        payload.availability_status,payload.sla_response_hours,payload.service_scope,payload.exclusions)
        await _sync_listing_skills(db,row["id"],actor.user_id,payload.skill_ids)
        await _event(db,"listing",row["id"],actor.user_id,None,"draft","created",None)
    return dict(row)

@router.patch("/freelancer/services/{listing_id}")
async def patch_listing(listing_id:UUID,payload:ListingPatch,_rate=Depends(rate_limit("freelancer.listing_write",30,3600)),actor:Actor=Depends(require_actor),db=Depends(db_connection)):
    await require_permission(db,actor,"freelancer.listing.write")
    row=await db.fetchrow("select status from public.service_listings where id=$1::uuid and freelancer_user_id=$2::uuid for update",listing_id,actor.user_id)
    if not row: raise HTTPException(404,"Listing not found")
    if row["status"] not in {"draft","changes_requested"}: raise HTTPException(409,"Only draft or revision-requested listings can be edited")
    values=payload.model_dump(exclude_unset=True); skills=values.pop("skill_ids",None)
    columns={"title","summary","description","capability_tags","equipment_tools","qualifications","technical_details",
    "capacity_units","capacity_period","availability_status","sla_response_hours","service_scope","exclusions"}
    args=[str(listing_id),actor.user_id]; assignments=[]
    for key,value in values.items():
        if key not in columns: continue
        args.append(json.dumps(value) if key=="technical_details" else value)
        assignments.append(f"{key}=${len(args)}"+("::jsonb" if key=="technical_details" else ""))
    if assignments:
        assignments.append("updated_at=now()")
        await db.execute(f"update public.service_listings set {','.join(assignments)} where id=$1::uuid and freelancer_user_id=$2::uuid",*args)
    if skills is not None: await _sync_listing_skills(db,str(listing_id),actor.user_id,skills)
    return {"id":str(listing_id),"status":"draft","updated":True}

@router.post("/freelancer/services/{listing_id}/submit")
async def submit_listing(listing_id:UUID,_rate=Depends(rate_limit("freelancer.listing_submit",20,3600)),actor:Actor=Depends(require_actor),db=Depends(db_connection)):
    await require_permission(db,actor,"freelancer.listing.submit")
    row=await db.fetchrow("select status from public.service_listings where id=$1::uuid and freelancer_user_id=$2::uuid for update",listing_id,actor.user_id)
    if not row: raise HTTPException(404,"Listing not found")
    if row["status"] not in {"draft","changes_requested"}: raise HTTPException(409,"Listing is not eligible for submission")
    profile=await db.fetchval("select profile_status from public.freelancer_profiles where user_id=$1::uuid",actor.user_id)
    if profile not in {"submitted","under_review","approved"}: raise HTTPException(409,"Submit your freelancer profile first")
    await db.execute("update public.service_listings set status='submitted',review_reason=null,updated_at=now() where id=$1::uuid",listing_id)
    await _event(db,"listing",str(listing_id),actor.user_id,row["status"],"submitted","submitted",None)
    return {"id":str(listing_id),"status":"submitted"}

@router.post("/freelancer/services/{listing_id}/archive")
async def archive_listing(listing_id:UUID,_rate=Depends(rate_limit("freelancer.listing_archive",20,3600)),actor:Actor=Depends(require_actor),db=Depends(db_connection)):
    await require_permission(db,actor,"freelancer.listing.write")
    row=await db.fetchrow("select status from public.service_listings where id=$1::uuid and freelancer_user_id=$2::uuid for update",listing_id,actor.user_id)
    if not row: raise HTTPException(404,"Listing not found")
    await db.execute("update public.service_listings set status='archived',updated_at=now() where id=$1::uuid",listing_id)
    await _event(db,"listing",str(listing_id),actor.user_id,row["status"],"archived","archived","Archived by owner")
    return {"id":str(listing_id),"status":"archived"}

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
    anonymized,watermark_applied,consent_expires_at,rights_status,moderation_status,moderation_reason,storage_purge_pending,created_at
    from public.portfolio_assets where freelancer_user_id=$1::uuid order by created_at desc limit 100""",actor.user_id)
    return {"items":[dict(r) for r in rows]}

@router.post("/freelancer/portfolio",status_code=201)
async def upload_portfolio(file:UploadFile=File(...),rights:str="",_rate=Depends(rate_limit("freelancer.portfolio_upload",10,3600)),actor:Actor=Depends(require_actor),db=Depends(db_connection)):
    await require_permission(db,actor,"freelancer.portfolio.manage")
    await _freelancer_roles(db,actor.user_id)
    try: payload=RightsInput.model_validate_json(rights)
    except Exception as exc: raise HTTPException(422,"A valid rights declaration is required") from exc
    if payload.listing_id and not await db.fetchval("select exists(select 1 from public.service_listings where id=$1::uuid and freelancer_user_id=$2::uuid)",payload.listing_id,actor.user_id):
        raise HTTPException(404,"Listing not found")
    raw=await file.read(8*1024*1024+1); source,preview=_sanitize_image(raw,file.content_type or "")
    asset=uuid4(); prefix=f"{actor.user_id}/{asset}"
    src=f"{prefix}/source.webp"; prv=f"{prefix}/preview.webp"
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
    manifest={"version":"1.0","owner":actor.user_id,"ownership_basis":payload.ownership_basis,
    "consent_confirmed":True,"license_identifier":payload.license_identifier,"permitted_purpose":payload.permitted_purpose,
    "redistribution_rights":False,"ai_training_allowed":False,"restriction_notes":payload.restriction_notes,
    "rights_evidence_reference":payload.rights_evidence_reference,
    "consent_expires_at":payload.consent_expires_at.isoformat() if payload.consent_expires_at else None}
    try:
        row=await db.fetchrow("""insert into public.portfolio_assets
        (id,freelancer_user_id,listing_id,storage_path,preview_storage_path,original_filename,mime_type,size_bytes,
        checksum_sha256,ownership_basis,consent_confirmed,license_identifier,permitted_purpose,redistribution_rights,
        ai_training_allowed,restriction_notes,rights_evidence_reference,data_rights_manifest,anonymized,watermark_applied,
        preview_duration_seconds,consent_expires_at)
        values($1::uuid,$2::uuid,$3::uuid,$4,$5,$6,'image/webp',$7,$8,$9,true,$10,$11,false,false,$12,$13,$14::jsonb,$15,true,0,$16)
        returning id::text,moderation_status,rights_status""",asset,actor.user_id,payload.listing_id,src,prv,(file.filename or "portfolio")[:240],
        len(source),hashlib.sha256(source).hexdigest(),payload.ownership_basis,payload.license_identifier,
        payload.permitted_purpose,payload.restriction_notes,payload.rights_evidence_reference,json.dumps(manifest),
        payload.anonymized,payload.consent_expires_at)
        await _event(db,"portfolio",str(asset),actor.user_id,None,"pending","submitted","Rights declaration submitted")
        return dict(row)
    except Exception:
        async with httpx.AsyncClient(timeout=15) as client:
            await client.delete(f"{base}/storage/v1/object/egvox-freelancer-portfolio/{src}",headers=headers)
            await client.delete(f"{base}/storage/v1/object/egvox-freelancer-portfolio/{prv}",headers=headers)
        raise

@router.delete("/freelancer/portfolio/{asset_id}")
async def revoke_portfolio(asset_id:UUID,_rate=Depends(rate_limit("freelancer.portfolio_revoke",20,3600)),actor:Actor=Depends(require_actor),db=Depends(db_connection)):
    await require_permission(db,actor,"freelancer.portfolio.manage")
    row=await db.fetchrow("select rights_status,moderation_status,storage_path,preview_storage_path from public.portfolio_assets where id=$1::uuid and freelancer_user_id=$2::uuid for update",asset_id,actor.user_id)
    if not row: raise HTTPException(404,"Portfolio asset not found")
    await db.execute("update public.portfolio_assets set rights_status='revoked',moderation_status='archived',revoked_at=now(),storage_purge_pending=true,updated_at=now() where id=$1::uuid",asset_id)
    purged=await _purge_portfolio_objects([row["storage_path"],row["preview_storage_path"]])
    await db.execute("update public.portfolio_assets set storage_purge_pending=$2,updated_at=now() where id=$1::uuid",asset_id,not purged)
    await _event(db,"portfolio",str(asset_id),actor.user_id,row["moderation_status"],"archived","consent_revoked","Consent revoked by owner")
    return {"id":str(asset_id),"rights_status":"revoked","public_access":"revoked","storage_purge_pending":not purged}

class PublicSkillDTO(BaseModel):
    display_name: str
    category: str
    verification_status: str

class PublicPreviewDTO(BaseModel):
    id: str
    preview_endpoint: str

class PublicCapabilityDTO(BaseModel):
    id: str
    slug: str
    role_id: Role
    title: str
    summary: str
    description: str
    capability_tags: list[str]
    equipment_tools: list[str]
    qualifications: list[str]
    qualification_status: Literal["unverified","pending","verified","rejected"]
    technical_details: dict[str,object] = Field(default_factory=dict)
    capacity_units: int
    capacity_period: Literal["day","week","month"]
    availability_status: Literal["available","limited","unavailable"]
    sla_response_hours: int
    service_scope: str
    exclusions: str
    published_at: datetime
    public_handle: str
    headline: str
    biography: str
    experience_years: float
    country_code: str
    city: str
    coverage: list[str] = Field(default_factory=list)
    skills: list[PublicSkillDTO] = Field(default_factory=list)
    portfolio_previews: list[PublicPreviewDTO] = Field(default_factory=list)
    recruit_path: str | None = None

class PublicCatalogResponse(BaseModel):
    items: list[PublicCapabilityDTO]
    limit: int
    offset: int

class PublicFreelancer(BaseModel):
    public_handle: str
    headline: str
    biography: str
    experience_years: float
    country_code: str
    city: str
    coverage: list[str] = Field(default_factory=list)

class PublicProfileServiceDTO(BaseModel):
    slug: str
    role_id: Role
    title: str
    summary: str
    capability_tags: list[str]
    availability_status: Literal["available","limited","unavailable"]
    capacity_units: int
    capacity_period: Literal["day","week","month"]
    qualification_status: Literal["unverified","pending","verified","rejected"]

class PublicFreelancerResponse(BaseModel):
    profile: PublicFreelancer
    services: list[PublicProfileServiceDTO]

@router.get("/public/services",response_model=PublicCatalogResponse)
async def public_services(role:Role|None=Query(default=None),category:str|None=Query(default=None,max_length=80),q:str|None=Query(default=None,max_length=120),limit:int=Query(default=24,ge=1,le=100),offset:int=Query(default=0,ge=0,le=10000),_rate=Depends(public_rate_limit("freelancer.public_catalog",120,60)),db=Depends(public_db_connection)):
    if (category and _contains_commercial_text(category)) or (q and _contains_commercial_text(q)): raise HTTPException(422,"Commercial terms are not searchable or filterable in the public catalog")
    rows=await db.fetch("""select l.id::text,l.slug,l.role_id,l.title,l.summary,l.description,l.capability_tags,l.equipment_tools,
    l.qualifications,l.technical_details,l.capacity_units,l.capacity_period,l.availability_status,l.sla_response_hours,
    l.service_scope,l.exclusions,l.published_at,p.public_handle,p.headline,p.biography,p.experience_years,p.country_code,p.city,p.coverage,pr.qualification_status
    from public.service_listings l join public.freelancer_profiles p on p.user_id=l.freelancer_user_id
    join public.freelancer_profile_roles pr on pr.user_id=p.user_id and pr.role_id=l.role_id
    where l.status='published' and p.profile_status='approved' and ($1::text is null or l.role_id=$1)
    and ($2::text is null or $2=any(l.capability_tags))
    and ($3::text is null or l.title ilike '%'||$3||'%' or l.summary ilike '%'||$3||'%' or $3=any(l.capability_tags))
    order by l.published_at desc,l.id limit $4 offset $5""",role,category,q,limit,offset)
    items=[]
    for row in rows:
        item=dict(row)
        for key in ("technical_details","coverage"):
            if isinstance(item.get(key),str): item[key]=json.loads(item[key])
        item["technical_details"]=_public_role_details(item["role_id"],item.get("technical_details"))
        items.append(item)
    return {"items":items,"limit":limit,"offset":offset}

@router.get("/public/services/{slug}",response_model=PublicCapabilityDTO)
async def public_service(slug:str,_rate=Depends(public_rate_limit("freelancer.public_detail",120,60)),db=Depends(public_db_connection)):
    row=await db.fetchrow("""select l.id::text,l.slug,l.role_id,l.title,l.summary,l.description,l.capability_tags,l.equipment_tools,
    l.qualifications,l.technical_details,l.capacity_units,l.capacity_period,l.availability_status,l.sla_response_hours,
    l.service_scope,l.exclusions,l.published_at,p.public_handle,p.headline,p.biography,p.experience_years,p.country_code,p.city,p.coverage,pr.qualification_status
    from public.service_listings l join public.freelancer_profiles p on p.user_id=l.freelancer_user_id
    join public.freelancer_profile_roles pr on pr.user_id=p.user_id and pr.role_id=l.role_id
    where l.slug=$1 and l.status='published' and p.profile_status='approved'""",slug)
    if not row: raise HTTPException(404,"Published capability not found")
    skills=await db.fetch("""select s.display_name,s.category,s.verification_status from public.service_listing_skills ls
    join public.freelancer_skills s on s.id=ls.skill_id where ls.listing_id=$1::uuid and s.verification_status='verified'""",row["id"])
    assets=await db.fetch("""select a.id::text from public.portfolio_assets a where a.listing_id=$1::uuid
    and a.moderation_status='approved' and a.rights_status='active' and a.consent_confirmed
    and (a.consent_expires_at is null or a.consent_expires_at>now()) order by a.created_at desc limit 6""",row["id"])
    out=dict(row)
    for key in ("technical_details","coverage"):
        if isinstance(out.get(key),str): out[key]=json.loads(out[key])
    out["technical_details"]=_public_role_details(out["role_id"],out.get("technical_details"))
    out["skills"]=[dict(s) for s in skills]
    out["portfolio_previews"]=[{"id":a["id"],"preview_endpoint":f"/api/v1/public/freelancers/portfolio/{a['id']}/preview"} for a in assets]
    out["recruit_path"]="/login?next=%2Fworkspace"
    return out

@router.get("/public/freelancers/{username}",response_model=PublicFreelancerResponse)
async def public_freelancer(username:str,_rate=Depends(public_rate_limit("freelancer.public_profile",120,60)),db=Depends(public_db_connection)):
    row=await db.fetchrow("""select public_handle,headline,biography,experience_years,country_code,city,coverage
    from public.freelancer_profiles where public_handle=$1 and profile_status='approved'""",username)
    if not row: raise HTTPException(404,"Published freelancer profile not found")
    services=await db.fetch("""select l.slug,l.role_id,l.title,l.summary,l.capability_tags,l.availability_status,l.capacity_units,l.capacity_period,pr.qualification_status
    from public.service_listings l join public.freelancer_profile_roles pr on pr.user_id=l.freelancer_user_id and pr.role_id=l.role_id
    where l.freelancer_user_id=(select user_id from public.freelancer_profiles where public_handle=$1)
    and l.status='published' order by l.published_at desc limit 50""",username)
    profile=dict(row)
    if isinstance(profile.get("coverage"),str): profile["coverage"]=json.loads(profile["coverage"])
    return {"profile":profile,"services":[dict(s) for s in services]}

@router.get("/public/freelancers/portfolio/{asset_id}/preview")
async def public_portfolio_preview(asset_id:UUID,_rate=Depends(public_rate_limit("freelancer.public_preview",60,60)),db=Depends(public_db_connection)):
    row=await db.fetchrow("""select a.preview_storage_path from public.portfolio_assets a
    join public.service_listings l on l.id=a.listing_id join public.freelancer_profiles p on p.user_id=a.freelancer_user_id
    where a.id=$1::uuid and l.status='published' and p.profile_status='approved' and a.moderation_status='approved'
    and a.rights_status='active' and a.consent_confirmed and (a.consent_expires_at is null or a.consent_expires_at>now())""",asset_id)
    if not row: raise HTTPException(404,"Portfolio preview is not public")
    if not settings.supabase_url or not settings.supabase_service_role_key: raise HTTPException(503,"Portfolio preview is not configured")
    base=str(settings.supabase_url).rstrip("/")
    headers={"apikey":settings.supabase_service_role_key,"Authorization":f"Bearer {settings.supabase_service_role_key}"}
    async with httpx.AsyncClient(timeout=20) as client:
        res=await client.get(f"{base}/storage/v1/object/egvox-freelancer-portfolio/{row['preview_storage_path']}",headers=headers)
    if res.status_code!=200: raise HTTPException(502,"Portfolio preview unavailable")
    return Response(content=res.content,media_type="image/webp",headers={"Cache-Control":"no-store, private","X-Content-Type-Options":"nosniff","Content-Security-Policy":"default-src 'none'; sandbox"})

@router.post("/admin/freelancer/portfolio/{asset_id}/retry-purge")
async def retry_portfolio_purge(asset_id:UUID,_rate=Depends(rate_limit("freelancer.portfolio_purge_retry",30,3600)),actor:Actor=Depends(require_actor),db=Depends(db_connection)):
    await require_permission(db,actor,"freelancer.moderation.decide")
    row=await db.fetchrow("""select rights_status,moderation_status,storage_path,preview_storage_path
    from public.portfolio_assets where id=$1::uuid for update""",asset_id)
    if not row: raise HTTPException(404,"Portfolio asset not found")
    if row["rights_status"] not in {"revoked","takedown"} and row["moderation_status"]!="archived":
        raise HTTPException(409,"Portfolio must be revoked, taken down or archived before purge")
    purged=await _purge_portfolio_objects([row["storage_path"],row["preview_storage_path"]])
    await db.execute("update public.portfolio_assets set storage_purge_pending=$2,updated_at=now() where id=$1::uuid",asset_id,not purged)
    return {"id":str(asset_id),"purged":purged,"storage_purge_pending":not purged}

class QualificationInput(BaseModel):
    model_config=ConfigDict(extra="forbid")
    decision: Literal["verify","reject","request_revision"]
    reason: str|None=Field(default=None,max_length=2000)
    @model_validator(mode="after")
    def reason_required(self):
        if self.decision in {"reject","request_revision"} and not (self.reason or "").strip():
            raise ValueError("A reason is required")
        return self

@router.post("/admin/freelancer/profiles/{user_id}/roles/{role_id}/qualification")
async def moderate_qualification(user_id:UUID,role_id:Role,payload:QualificationInput,_rate=Depends(rate_limit("freelancer.qualification_moderation",60,3600)),
    actor:Actor=Depends(require_actor),db=Depends(db_connection)):
    await require_permission(db,actor,"freelancer.moderation.decide")
    row=await db.fetchrow("""select qualification_status from public.freelancer_profile_roles
    where user_id=$1::uuid and role_id=$2 for update""",user_id,role_id)
    if not row: raise HTTPException(404,"Freelancer role profile not found")
    target={"verify":"verified","reject":"rejected","request_revision":"pending"}[payload.decision]
    decision={"verify":"qualification.verified","reject":"qualification.rejected","request_revision":"qualification.revision_requested"}[payload.decision]
    await db.execute("""update public.freelancer_profile_roles set qualification_status=$3,updated_at=now()
    where user_id=$1::uuid and role_id=$2""",user_id,role_id,target)
    await _event(db,"profile",str(user_id),str(user_id),row["qualification_status"],target,decision,payload.reason,actor.user_id)
    return {"user_id":str(user_id),"role_id":role_id,"qualification_status":target,"moderator_user_id":actor.user_id}

@router.get("/admin/freelancer/portfolio/{asset_id}/preview")
async def admin_portfolio_preview(asset_id:UUID,_rate=Depends(rate_limit("freelancer.portfolio_admin_preview",60,3600)),
    actor:Actor=Depends(require_actor),db=Depends(db_connection)):
    await require_permission(db,actor,"freelancer.moderation.read")
    row=await db.fetchrow("""select preview_storage_path,rights_status,consent_expires_at
    from public.portfolio_assets where id=$1::uuid""",asset_id)
    if not row: raise HTTPException(404,"Portfolio asset not found")
    if row["rights_status"]!="active" or (row["consent_expires_at"] and row["consent_expires_at"]<=datetime.now(timezone.utc)):
        raise HTTPException(410,"Portfolio consent is revoked or expired")
    if not settings.supabase_url or not settings.supabase_service_role_key:
        raise HTTPException(503,"Private portfolio storage is not configured")
    base=str(settings.supabase_url).rstrip("/")
    headers={"apikey":settings.supabase_service_role_key,"Authorization":f"Bearer {settings.supabase_service_role_key}"}
    async with httpx.AsyncClient(timeout=20) as client:
        media=await client.get(f"{base}/storage/v1/object/authenticated/egvox-freelancer-portfolio/{row['preview_storage_path']}",headers=headers)
    if media.status_code!=200: raise HTTPException(502,"Moderation preview is unavailable")
    return Response(content=media.content,media_type="image/webp",headers={"Cache-Control":"private, no-store, max-age=0","X-Content-Type-Options":"nosniff"})

@router.get("/admin/freelancer/moderation")
async def moderation_queue(resource_type:Resource|None=Query(default=None),status:str|None=Query(default=None,max_length=40),role_id:Role|None=Query(default=None),limit:int=Query(default=50,ge=1,le=200),actor:Actor=Depends(require_actor),db=Depends(db_connection)):
    await require_permission(db,actor,"freelancer.moderation.read")
    items=[]
    if resource_type in (None,"profile"):
        rows=await db.fetch("""select 'profile' resource_type,p.user_id::text resource_id,p.user_id::text freelancer_user_id,p.headline title,
        p.profile_status status,null::text role_id,p.created_at,
        jsonb_build_object('headline',p.headline,'biography',p.biography,'experience_years',p.experience_years,
          'city',p.city,'country_code',p.country_code,'coverage',p.coverage,'service_scope',p.service_scope,'exclusions',p.exclusions,
          'roles',coalesce((select jsonb_agg(jsonb_build_object('role_id',r.role_id,'role_details',r.role_details,'qualification_status',r.qualification_status) order by r.role_id)
            from public.freelancer_profile_roles r where r.user_id=p.user_id),'[]'::jsonb)) review_details
        from public.freelancer_profiles p
        where p.profile_status in ('submitted','under_review','changes_requested','suspended') and ($1::text is null or p.profile_status=$1)
        and ($2::text is null or exists(select 1 from public.freelancer_profile_roles pr where pr.user_id=p.user_id and pr.role_id=$2))
        order by p.created_at limit $3""",status,role_id,limit);items.extend(dict(r) for r in rows)
    if resource_type in (None,"listing"):
        rows=await db.fetch("""select 'listing' resource_type,l.id::text resource_id,l.freelancer_user_id::text freelancer_user_id,l.title,l.status,l.role_id,l.created_at,
        jsonb_build_object('summary',l.summary,'description',l.description,'capability_tags',l.capability_tags,
          'equipment_tools',l.equipment_tools,'qualifications',l.qualifications,'technical_details',l.technical_details,
          'capacity_units',l.capacity_units,'capacity_period',l.capacity_period,'availability_status',l.availability_status,
          'sla_response_hours',l.sla_response_hours,'service_scope',l.service_scope,'exclusions',l.exclusions) review_details
        from public.service_listings l where l.status in ('submitted','under_review','changes_requested','suspended')
        and ($1::text is null or l.status=$1) and ($2::text is null or l.role_id=$2) order by l.created_at limit $3""",status,role_id,limit);items.extend(dict(r) for r in rows)
    if resource_type in (None,"skill"):
        rows=await db.fetch("""select 'skill' resource_type,s.id::text resource_id,s.user_id::text freelancer_user_id,
        s.display_name title,s.verification_status status,null::text role_id,s.created_at,
        jsonb_build_object('skill_code',s.skill_code,'category',s.category,'evidence_reference',s.evidence_reference) review_details
        from public.freelancer_skills s where s.verification_status in ('pending','unverified')
        and ($1::text is null or s.verification_status=$1)
        and ($2::text is null or exists(select 1 from public.service_listing_skills ls join public.service_listings l on l.id=ls.listing_id where ls.skill_id=s.id and l.role_id=$2))
        order by s.created_at limit $3""",status,role_id,limit);items.extend(dict(r) for r in rows)
    if resource_type in (None,"portfolio"):
        rows=await db.fetch("""select 'portfolio' resource_type,a.id::text resource_id,a.freelancer_user_id::text freelancer_user_id,
        a.original_filename title,a.moderation_status status,l.role_id,a.created_at,
        jsonb_build_object('ownership_basis',a.ownership_basis,'consent_confirmed',a.consent_confirmed,
          'license_identifier',a.license_identifier,'permitted_purpose',a.permitted_purpose,
          'redistribution_rights',a.redistribution_rights,'ai_training_allowed',a.ai_training_allowed,
          'restriction_notes',a.restriction_notes,'rights_evidence_reference',a.rights_evidence_reference,
          'data_rights_manifest',a.data_rights_manifest,'anonymized',a.anonymized,
          'consent_expires_at',a.consent_expires_at,'rights_status',a.rights_status,'storage_purge_pending',a.storage_purge_pending) review_details
        from public.portfolio_assets a left join public.service_listings l on l.id=a.listing_id
        where a.moderation_status in ('pending','under_review','changes_requested','suspended')
        and ($1::text is null or a.moderation_status=$1) and ($2::text is null or l.role_id=$2) order by a.created_at limit $3""",status,role_id,limit);items.extend(dict(r) for r in rows)
    return {"items":sorted(items,key=lambda x:x["created_at"],reverse=True)[:limit]}

@router.post("/admin/freelancer/moderation/{resource_type}/{resource_id}")
async def moderate(resource_type:Resource,resource_id:UUID,payload:ModerationInput,_rate=Depends(rate_limit("freelancer.moderation",60,3600)),actor:Actor=Depends(require_actor),db=Depends(db_connection)):
    await require_permission(db,actor,"freelancer.moderation.decide")
    if resource_type=="profile":
        row=await db.fetchrow("select user_id::text owner_id,profile_status status from public.freelancer_profiles where user_id=$1::uuid for update",resource_id)
        if not row: raise HTTPException(404,"Profile not found")
        _assert_moderation_transition("profile",row["status"],payload.decision)
        targets={"start_review":"under_review","approve":"approved","reject":"archived","request_revision":"changes_requested","suspend":"suspended","restore":"approved","archive":"archived"}
        if payload.decision not in targets: raise HTTPException(422,"Unsupported profile decision")
        target=targets[payload.decision]
        await db.execute("update public.freelancer_profiles set profile_status=$2,review_reason=$3,reviewed_by=$4::uuid,reviewed_at=now(),updated_at=now() where user_id=$1::uuid",resource_id,target,payload.reason,actor.user_id)
    elif resource_type=="listing":
        row=await db.fetchrow("select freelancer_user_id::text owner_id,status from public.service_listings where id=$1::uuid for update",resource_id)
        if not row: raise HTTPException(404,"Listing not found")
        _assert_moderation_transition("listing",row["status"],payload.decision)
        if payload.decision=="publish":
            approved=await db.fetchval("select profile_status='approved' from public.freelancer_profiles where user_id=$1::uuid",row["owner_id"])
            if not approved: raise HTTPException(409,"Freelancer profile must be approved before publication")
        targets={"start_review":"under_review","approve":"approved","publish":"published","reject":"rejected","request_revision":"changes_requested","suspend":"suspended","restore":"approved","archive":"archived"}
        if payload.decision not in targets: raise HTTPException(422,"Unsupported listing decision")
        if payload.decision=="publish" and row["status"]!="approved": raise HTTPException(409,"Only approved listings can be published")
        target=targets[payload.decision]
        await db.execute("""update public.service_listings set status=$2,review_reason=$3,reviewed_by=$4::uuid,reviewed_at=now(),
        published_at=case when $2='published' then now() else published_at end,updated_at=now() where id=$1::uuid""",resource_id,target,payload.reason,actor.user_id)
    elif resource_type=="portfolio":
        row=await db.fetchrow("select freelancer_user_id::text owner_id,moderation_status status,storage_path,preview_storage_path from public.portfolio_assets where id=$1::uuid for update",resource_id)
        if not row: raise HTTPException(404,"Portfolio not found")
        _assert_moderation_transition("portfolio",row["status"],payload.decision)
        if payload.decision in {"approve","restore"}:
            rights=await db.fetchval("select rights_status='active' and consent_confirmed and (consent_expires_at is null or consent_expires_at>now()) from public.portfolio_assets where id=$1::uuid",resource_id)
            if not rights: raise HTTPException(409,"Active, unexpired consent is required")
        targets={"start_review":"under_review","approve":"approved","reject":"rejected","request_revision":"changes_requested","suspend":"suspended","restore":"approved","archive":"archived","takedown":"archived"}
        if payload.decision not in targets: raise HTTPException(422,"Unsupported portfolio decision")
        target=targets[payload.decision]
        purged=False
        if payload.decision=="takedown":
            await db.execute("update public.portfolio_assets set rights_status='takedown',moderation_status='archived',storage_purge_pending=true,moderation_reason=$2,moderated_by=$3::uuid,moderated_at=now(),updated_at=now() where id=$1::uuid",resource_id,payload.reason,actor.user_id)
            purged=await _purge_portfolio_objects([row["storage_path"],row["preview_storage_path"]])
            await db.execute("update public.portfolio_assets set storage_purge_pending=$2,updated_at=now() where id=$1::uuid",resource_id,not purged)
        else:
            await db.execute("update public.portfolio_assets set moderation_status=$2,moderation_reason=$3,moderated_by=$4::uuid,moderated_at=now(),updated_at=now() where id=$1::uuid",resource_id,target,payload.reason,actor.user_id)
    else:
        row=await db.fetchrow("select user_id::text owner_id,verification_status status from public.freelancer_skills where id=$1::uuid for update",resource_id)
        if not row: raise HTTPException(404,"Freelancer skill not found")
        _assert_moderation_transition("skill",row["status"],payload.decision)
        targets={"approve":"verified","reject":"rejected","request_revision":"pending"}
        target=targets[payload.decision]
        await db.execute("""update public.freelancer_skills set verification_status=$2,
        verified_by=case when $2='verified' then $3::uuid else null end,
        verified_at=case when $2='verified' then now() else null end where id=$1::uuid""",
        resource_id,target,actor.user_id)
    await _event(db,resource_type,str(resource_id),row["owner_id"],row["status"],target,payload.decision,payload.reason,actor.user_id)
    result={"resource_type":resource_type,"resource_id":str(resource_id),"status":target,"moderator_user_id":actor.user_id}
    if resource_type=="portfolio" and payload.decision=="takedown": result["storage_purge_pending"]=not purged
    return result
