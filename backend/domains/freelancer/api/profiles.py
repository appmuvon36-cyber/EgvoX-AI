from __future__ import annotations

import json

from fastapi import APIRouter, Depends, HTTPException

from shared.security import Actor, db_connection, rate_limit, require_actor, require_permission
from .common import ROLE_KEYS, ProfileInput, SkillInput, _event, _freelancer_roles

router = APIRouter(tags=["freelancer profiles"])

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
