from __future__ import annotations

import re
from datetime import datetime, timezone
from typing import Literal
from uuid import UUID

from fastapi import HTTPException
from pydantic import BaseModel, ConfigDict, Field, model_validator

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
    evidence_document_id: UUID
    ownership_basis: Literal["created_by_uploader","licensed","authorized_agent"]
    ownership_confirmed: Literal[True]
    consent_confirmed: Literal[True]
    permission_to_publish_preview: Literal[True]
    permission_to_redistribute: bool=False
    permission_for_commercial_use: bool=False
    license_identifier: str=Field(min_length=2,max_length=160)
    permitted_purpose: list[Literal["public_portfolio_preview"]]=Field(min_length=1,max_length=1)
    restriction_notes: str=Field(default="",max_length=2000)
    rights_evidence_reference: str=Field(min_length=3,max_length=500)
    anonymized: bool=False
    consent_expires_at: datetime|None=None
    preview_expires_at: datetime|None=None
    @model_validator(mode="after")
    def valid_expiry(self):
        for expiry in (self.consent_expires_at,self.preview_expires_at):
            if expiry and (expiry.tzinfo is None or expiry<=datetime.now(timezone.utc)):
                raise ValueError("Rights expiry must be a future timezone-aware timestamp")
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
