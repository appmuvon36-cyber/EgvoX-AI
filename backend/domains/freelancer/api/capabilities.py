from __future__ import annotations

import json
from datetime import datetime
from typing import Literal
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException, Query, Request
from pydantic import BaseModel, Field

from shared.security import (
    Actor, db_connection, public_db_connection, public_rate_limit, rate_limit,
    require_actor, require_permission,
)
from .common import (
    ListingInput, ListingPatch, Role, _contains_commercial_text, _event,
    _freelancer_roles, _public_role_details,
)

router = APIRouter(tags=["freelancer capabilities"])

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

class PublicSkillDTO(BaseModel):
    display_name: str
    category: str
    verification_status: str

class PublicPreviewDTO(BaseModel):
    id: str
    media_kind: Literal["image", "video"]
    preview_endpoint: str
    thumbnail_endpoint: str | None = None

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

# Phase 06 discovery filters. Every filter is a capability/eligibility attribute; price, rate, fee, budget and
# cost are never filterable or sortable, and requests that try are rejected rather than silently ignored.
PUBLIC_SEARCH_PARAMS=frozenset({"role","category","q","limit","offset","country","availability","min_weekly_capacity",
 "verified","max_sla_hours","resolution","fps","format","device","mounting","tool","activity_domain","skill"})
_COMMERCIAL_PARAM=("price","rate","fee","budget","cost","commission","compensation","currency","pay","sort")

def _technical_filter(keys: tuple[str,...], placeholder: str) -> str:
    clauses=[]
    for key in keys:
        clauses.append(f"""exists(select 1 from jsonb_array_elements_text(case jsonb_typeof(l.technical_details->'{key}')
          when 'array' then l.technical_details->'{key}' when 'string' then jsonb_build_array(l.technical_details->'{key}')
          when 'number' then jsonb_build_array(l.technical_details->'{key}') else '[]'::jsonb end) v where lower(v)=lower({placeholder}))""")
    return "("+" or ".join(clauses)+")"

def public_search_guard(params) -> None:
    for key in params.keys():
        lowered=key.lower()
        if lowered not in PUBLIC_SEARCH_PARAMS or any(token in lowered for token in _COMMERCIAL_PARAM):
            raise HTTPException(422,"Unsupported catalog filter. Price, rate, fee and budget are never searchable, filterable or sortable")
    for value in params.values():
        if _contains_commercial_text(value):
            raise HTTPException(422,"Commercial terms are not searchable or filterable in the public catalog")

@router.get("/public/services",response_model=PublicCatalogResponse)
async def public_services(request:Request,role:Role|None=Query(default=None),category:str|None=Query(default=None,max_length=80),q:str|None=Query(default=None,max_length=120),
    country:str|None=Query(default=None,pattern=r"^[A-Za-z]{2}$"),availability:Literal["available","limited"]|None=Query(default=None),
    min_weekly_capacity:int|None=Query(default=None,ge=1,le=100000),verified:bool|None=Query(default=None),
    max_sla_hours:int|None=Query(default=None,ge=1,le=720),resolution:str|None=Query(default=None,max_length=40),
    fps:str|None=Query(default=None,max_length=10,pattern=r"^[0-9]{1,3}$"),format:str|None=Query(default=None,max_length=40),
    device:str|None=Query(default=None,max_length=80),mounting:str|None=Query(default=None,max_length=40),
    tool:str|None=Query(default=None,max_length=80),activity_domain:str|None=Query(default=None,max_length=100),
    skill:str|None=Query(default=None,max_length=120),
    limit:int=Query(default=24,ge=1,le=100),offset:int=Query(default=0,ge=0,le=10000),_rate=Depends(public_rate_limit("freelancer.public_catalog",120,60)),db=Depends(public_db_connection)):
    public_search_guard(request.query_params)
    args:list=[role,category,q]
    where=["l.status='published'","p.profile_status='approved'","($1::text is null or l.role_id=$1)",
      "($2::text is null or $2=any(l.capability_tags))",
      "($3::text is null or l.title ilike '%'||$3||'%' or l.summary ilike '%'||$3||'%' or $3=any(l.capability_tags))"]
    def add(value, clause_template):
        args.append(value)
        where.append(clause_template.replace("$X","$"+str(len(args))))
    if country: add(country.upper(),"(p.country_code=$X or p.coverage ? $X)")
    if availability: add(availability,"l.availability_status=$X")
    if min_weekly_capacity: add(min_weekly_capacity,"(case l.capacity_period when 'day' then l.capacity_units*7.0 when 'month' then l.capacity_units/4.345 else l.capacity_units::numeric end)>=$X")
    if verified is True: where.append("pr.qualification_status='verified'")
    if max_sla_hours: add(max_sla_hours,"l.sla_response_hours<=$X")
    if resolution: add(resolution,_technical_filter(("resolutions",),"$X"))
    if fps: add(fps,_technical_filter(("fps",),"$X"))
    if format: add(format,_technical_filter(("formats",),"$X"))
    if mounting: add(mounting,_technical_filter(("mounting",),"$X"))
    if device: add(device,"("+_technical_filter(("devices","camera"),"$X")+" or exists(select 1 from unnest(l.equipment_tools) t where lower(t)=lower($X)))")
    if tool: add(tool,"("+_technical_filter(("tools",),"$X")+" or exists(select 1 from unnest(l.equipment_tools) t where lower(t)=lower($X)))")
    if activity_domain:
        # A taxonomy slug also matches its English/Indonesian labels (and its sub-activities) on listings.
        terms={activity_domain.lower()}
        for r in await db.fetch("""select n.slug,n.label_en,n.label_id from public.capture_taxonomy_nodes n
            left join public.capture_taxonomy_nodes p on p.id=n.parent_id
            where n.status='active' and (n.slug=$1 or p.slug=$1)""",activity_domain.lower()):
            terms.update(v.lower() for v in (r["slug"],r["label_en"],r["label_id"]) if v)
        args.append(sorted(terms)); ph="$"+str(len(args))
        doms=" or ".join(f"""exists(select 1 from jsonb_array_elements_text(case jsonb_typeof(l.technical_details->'{k}')
          when 'array' then l.technical_details->'{k}' when 'string' then jsonb_build_array(l.technical_details->'{k}') else '[]'::jsonb end) v
          where lower(v)=any({ph}::text[]))""" for k in ("activity_domains","domain_knowledge","specializations"))
        where.append(f"({doms} or exists(select 1 from unnest(l.capability_tags) t where lower(t)=any({ph}::text[])))")
    if skill: add(skill,"exists(select 1 from public.service_listing_skills ls join public.freelancer_skills s on s.id=ls.skill_id where ls.listing_id=l.id and s.verification_status='verified' and (lower(s.skill_code)=lower($X) or lower(s.display_name)=lower($X)))")
    args.extend([limit,offset])
    rows=await db.fetch("""select l.id::text,l.slug,l.role_id,l.title,l.summary,l.description,l.capability_tags,l.equipment_tools,
    l.qualifications,l.technical_details,l.capacity_units,l.capacity_period,l.availability_status,l.sla_response_hours,
    l.service_scope,l.exclusions,l.published_at,p.public_handle,p.headline,p.biography,p.experience_years,p.country_code,p.city,p.coverage,pr.qualification_status
    from public.service_listings l join public.freelancer_profiles p on p.user_id=l.freelancer_user_id
    join public.freelancer_profile_roles pr on pr.user_id=p.user_id and pr.role_id=l.role_id
    where """+" and ".join(where)+f"""
    order by l.published_at desc,l.id limit ${len(args)-1} offset ${len(args)}""",*args)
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
    assets=await db.fetch("""select a.id::text,a.media_kind,a.preview_mime_type from public.portfolio_assets a
    join public.rights_evidence_documents d on d.id=a.rights_evidence_document_id
    where a.listing_id=$1::uuid and a.moderation_status='approved' and a.rights_status='active'
      and a.media_processing_status='ready' and a.ownership_confirmed and a.permission_to_publish_preview
      and a.consent_confirmed and d.document_status='approved' and d.revoked_at is null and d.purged_at is null
      and (d.expires_at is null or d.expires_at>now())
      and (a.consent_expires_at is null or a.consent_expires_at>now())
      and (a.preview_expires_at is null or a.preview_expires_at>now()) and (a.scheduled_takedown_at is null or a.scheduled_takedown_at>now())
    order by a.created_at desc limit 6""",row["id"])
    out=dict(row)
    for key in ("technical_details","coverage"):
        if isinstance(out.get(key),str): out[key]=json.loads(out[key])
    out["technical_details"]=_public_role_details(out["role_id"],out.get("technical_details"))
    out["skills"]=[dict(s) for s in skills]
    out["portfolio_previews"]=[{"id":a["id"],"media_kind":a["media_kind"],"preview_endpoint":f"/api/v1/public/freelancers/portfolio/{a['id']}/preview","thumbnail_endpoint":f"/api/v1/public/freelancers/portfolio/{a['id']}/thumbnail" if a["media_kind"]=="video" else None} for a in assets]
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
