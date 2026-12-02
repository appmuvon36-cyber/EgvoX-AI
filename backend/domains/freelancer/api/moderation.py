from __future__ import annotations

import json

from typing import Literal
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel, ConfigDict, Field, model_validator

from shared.security import Actor, db_connection, rate_limit, require_actor, require_permission
from .common import (
    ModerationInput, Resource, Role, _assert_moderation_transition, _event,
)

router = APIRouter(tags=["freelancer moderation"])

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
            from public.freelancer_profile_roles r where r.user_id=p.user_id),'[]'::jsonb),
          'onboarding_capabilities',(select jsonb_build_object('activity_slugs',c.activity_slugs,'capture',c.capture,'annotation',c.annotation,
            'qa',c.qa,'languages',c.languages,'weekly_hours',c.weekly_hours,'updated_at',c.updated_at)
            from public.freelancer_onboarding_profiles c where c.user_id=p.user_id)) review_details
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
          'consent_expires_at',a.consent_expires_at,'preview_expires_at',a.preview_expires_at,
          'rights_status',a.rights_status,'storage_purge_pending',a.storage_purge_pending,
          'media_kind',a.media_kind,'media_processing_status',a.media_processing_status,
          'media_error',a.media_error,'media_duration_seconds',a.media_duration_seconds,
          'media_width',a.media_width,'media_height',a.media_height,'legal_hold',a.legal_hold,'retention_until',a.retention_until,
          'permission_to_publish_preview',a.permission_to_publish_preview,
          'permission_to_redistribute',a.permission_to_redistribute,
          'permission_for_commercial_use',a.permission_for_commercial_use,
          'rights_evidence_document_id',a.rights_evidence_document_id) review_details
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
        row=await db.fetchrow("select freelancer_user_id::text owner_id,moderation_status status,media_version,retention_until,legal_hold from public.portfolio_assets where id=$1::uuid for update",resource_id)
        if not row: raise HTTPException(404,"Portfolio not found")
        _assert_moderation_transition("portfolio",row["status"],payload.decision)
        if payload.decision in {"approve","restore"}:
            rights=await db.fetchval("""select a.rights_status='active' and a.ownership_confirmed
              and a.consent_confirmed and a.permission_to_publish_preview and a.media_processing_status='ready'
              and (a.consent_expires_at is null or a.consent_expires_at>now())
              and (a.preview_expires_at is null or a.preview_expires_at>now())
              and (a.scheduled_takedown_at is null or a.scheduled_takedown_at>now())
              and exists(select 1 from public.rights_evidence_documents d
                where d.id=a.rights_evidence_document_id and d.document_status='approved'
                  and d.revoked_at is null and d.purged_at is null
                  and (d.expires_at is null or d.expires_at>now()))
              from public.portfolio_assets a where a.id=$1::uuid""",resource_id)
            if not rights: raise HTTPException(409,"Ready media, explicit preview permission and approved unexpired rights evidence are required")
        targets={"start_review":"under_review","approve":"approved","reject":"rejected","request_revision":"changes_requested","suspend":"suspended","restore":"approved","archive":"archived","takedown":"archived"}
        if payload.decision not in targets: raise HTTPException(422,"Unsupported portfolio decision")
        target=targets[payload.decision]
        if payload.decision=="takedown":
            retention=await db.fetchval("""update public.portfolio_assets set rights_status='takedown',
              moderation_status='archived',storage_purge_pending=true,
              retention_until=greatest(retention_until,now()+interval '30 days'),
              moderation_reason=$2,moderated_by=$3::uuid,moderated_at=now(),updated_at=now()
              where id=$1::uuid returning retention_until""",resource_id,payload.reason,actor.user_id)
            if not row["legal_hold"]:
                await db.execute("""insert into public.portfolio_lifecycle_jobs
                  (job_type,resource_type,resource_id,idempotency_key,available_at)
                  values('storage_purge','portfolio_asset',$1::uuid,$2,$3)
                  on conflict(idempotency_key) do nothing""",
                  resource_id,f"purge-asset:{resource_id}:{row['media_version']}",retention)
            await db.execute("""insert into public.portfolio_lifecycle_events(resource_type,resource_id,event_type,details)
              values('portfolio_asset',$1::uuid,'portfolio.takedown_scheduled',$2::jsonb)""",
              resource_id,json.dumps({"moderator_id":actor.user_id,"legal_hold":row["legal_hold"],
                "purge_after":retention.isoformat()}))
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
    if resource_type=="portfolio" and payload.decision=="takedown": result["storage_purge_pending"]=True
    return result
