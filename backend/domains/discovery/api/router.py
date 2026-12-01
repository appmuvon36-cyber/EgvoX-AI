"""Phase 06 — Discovery, Matching & Screening API.

Scope: deterministic candidate discovery for a Vendor's own published project, QA conflict checks, shortlist,
non-binding screening invitations, freelancer conflict declarations and draft recruitment requests.
Out of scope (Phase 07+): offers, counteroffers, funds checks/reservations, agreements, Work Orders, payments.
"""
from __future__ import annotations

import json
from datetime import datetime, timezone
from decimal import Decimal
from typing import Any, Literal
from uuid import UUID

import asyncpg
from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel, ConfigDict, Field, model_validator

from domains.discovery.matching import RankingPolicy, evaluate, rank
from domains.freelancer.api.common import _contains_commercial_text
from shared.security import Actor, db_connection, rate_limit, require_actor, require_permission

router = APIRouter(tags=["discovery, matching and screening"])

Role = Literal["freelancer_contributor", "freelancer_annotator", "freelancer_qa_specialist"]
SCREENING_DISCLAIMER = (
    "This is a non-binding screening invitation. It is not a job offer, does not guarantee work or payment, "
    "and does not create an agreement or Work Order. Do not include prices or rates in your answers."
)
DRAFT_NOTICE = ("Recruitment request. Private offers are prepared from this request; an offer is sent only when the "
                "organization's provider-settled Recruitment Balance covers it, and the amount is then reserved.")
SHORTLIST_ACTIVE = ("shortlisted", "screening_invited", "screening_responded", "screening_declined", "qualified")
REQUEST_CANDIDATE_STATES = {"shortlisted", "screening_responded", "qualified"}
_DECISIONS: dict[tuple[str, str], str] = {
    ("shortlisted", "remove"): "removed", ("shortlisted", "qualify"): "qualified", ("shortlisted", "not_qualify"): "not_qualified",
    ("screening_invited", "remove"): "removed",
    ("screening_responded", "qualify"): "qualified", ("screening_responded", "not_qualify"): "not_qualified",
    ("screening_responded", "remove"): "removed",
    ("screening_declined", "remove"): "removed",
    ("qualified", "remove"): "removed", ("not_qualified", "remove"): "removed",
}


def shortlist_transition(current: str, decision: str) -> str | None:
    return _DECISIONS.get((current, decision))


def _no_commercial(*values: Any) -> None:
    if _contains_commercial_text(list(values)):
        raise ValueError("Commercial terms such as price, rate, budget or fee are not permitted in discovery and screening")


class ShortlistInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    listing_id: UUID
    source: Literal["discovery", "application", "invitation", "catalog"] = "discovery"
    application_id: UUID | None = None
    note: str = Field(default="", max_length=2000)

    @model_validator(mode="after")
    def validate_source(self):
        if self.source == "application" and self.application_id is None:
            raise ValueError("application_id is required when shortlisting from an application")
        _no_commercial(self.note)
        return self


class ShortlistDecision(BaseModel):
    model_config = ConfigDict(extra="forbid")
    decision: Literal["remove", "qualify", "not_qualify"]
    reason: str | None = Field(default=None, max_length=2000)

    @model_validator(mode="after")
    def reason_required(self):
        if self.decision in {"remove", "not_qualify"} and not (self.reason or "").strip():
            raise ValueError("A reason is required for this shortlist decision")
        _no_commercial(self.reason or "")
        return self


class ScreeningInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    questions: list[str] = Field(min_length=1, max_length=10)
    note: str = Field(default="", max_length=2000)
    expires_in_days: int = Field(default=7, ge=1, le=30)

    @model_validator(mode="after")
    def validate_questions(self):
        cleaned = [q.strip() for q in self.questions]
        if any(len(q) < 5 or len(q) > 500 for q in cleaned):
            raise ValueError("Each screening question must be 5 to 500 characters")
        if len(set(cleaned)) != len(cleaned):
            raise ValueError("Screening questions must be unique")
        _no_commercial(cleaned, self.note)
        self.questions = cleaned
        return self


class ScreeningResponse(BaseModel):
    model_config = ConfigDict(extra="forbid")
    decision: Literal["respond", "decline"]
    answers: dict[str, str] = Field(default_factory=dict)

    @model_validator(mode="after")
    def validate_answers(self):
        if self.decision == "decline" and self.answers:
            raise ValueError("A declined screening invitation cannot include answers")
        if self.decision == "respond" and not self.answers:
            raise ValueError("Answers are required to respond")
        for key, value in self.answers.items():
            if not key.isdigit() or int(key) > 9:
                raise ValueError("Answer keys must be question indexes 0-9")
            if not value.strip() or len(value) > 2000:
                raise ValueError("Each answer must be 1 to 2000 characters")
        _no_commercial(list(self.answers.values()))
        return self


class ConflictDeclarationInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    subject_type: Literal["organization", "project"]
    project_slug: str = Field(min_length=3, max_length=160, pattern=r"^[a-z0-9]+(?:-[a-z0-9]+)*$")
    relationship: Literal["employment", "ownership", "family", "prior_contribution", "financial_interest", "other"]
    description: str = Field(default="", max_length=2000)


class RecruitmentRequestInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    project_id: UUID
    role_id: Role
    title: str = Field(min_length=5, max_length=180)
    scope_summary: str = Field(min_length=20, max_length=3000)
    quantity: Decimal | None = Field(default=None, gt=0, le=1000000000)
    quantity_unit: str = Field(default="clips", min_length=1, max_length=40)
    shortlist_entry_ids: list[UUID] = Field(min_length=1, max_length=50)

    @model_validator(mode="after")
    def validate_request(self):
        if len(set(self.shortlist_entry_ids)) != len(self.shortlist_entry_ids):
            raise ValueError("Shortlist entries must be unique")
        _no_commercial(self.title, self.scope_summary, self.quantity_unit)
        return self


class CancelInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    reason: str = Field(min_length=3, max_length=2000)


class ComponentDTO(BaseModel):
    weight: float
    value: float | None
    status: Literal["scored", "not_applicable", "insufficient_sample"]


class DiscoveryCandidateDTO(BaseModel):
    freelancer_user_id: str
    listing_id: str
    listing_slug: str
    listing_title: str
    role_id: Role
    public_handle: str
    headline: str
    country_code: str
    city: str
    availability_status: Literal["available", "limited"]
    capacity_units: int
    capacity_period: Literal["day", "week", "month"]
    sla_response_hours: int
    qualification_status: Literal["unverified", "pending", "verified", "rejected"]
    verified_skill_count: int
    score: float
    components: dict[str, ComponentDTO]
    specification: list[dict[str, str]]
    shortlisted: bool


class DiscoveryResultDTO(BaseModel):
    project_id: str
    policy_version: int
    evaluated: int
    eligible: int
    excluded_reasons: dict[str, int]
    items: list[DiscoveryCandidateDTO]
    ranking_notice: str


def _loads(value: Any, default: Any) -> Any:
    if isinstance(value, str):
        try:
            return json.loads(value)
        except ValueError:
            return default
    return default if value is None else value


async def _active_policy(db) -> RankingPolicy:
    row = await db.fetchrow("select version,weights,fairness from public.discovery_ranking_policies order by version desc limit 1")
    if not row:
        raise HTTPException(503, "No discovery ranking policy is configured")
    return RankingPolicy(int(row["version"]), _loads(row["weights"], {}), _loads(row["fairness"], {}))


async def _project_for_discovery(db, actor: Actor, project_id: UUID, permission: str) -> dict:
    row = await db.fetchrow("""select p.id::text,p.organization_id::text,p.title,p.status,p.published_version,p.activity_category,
      p.activity_subcategory,p.target_quantity,p.quantity_unit,p.target_duration_days,p.geography,p.capture_specification,
      p.device_requirements,p.deadline,p.application_closes_at,o.verification_status,o.catalog_publishing_enabled,o.verification_expires_at,
      p.official_project_id::text official_project_id
      from public.project_listings p join public.organizations o on o.id=p.organization_id where p.id=$1::uuid""", project_id)
    if not row:
        raise HTTPException(404, "Project not found")
    await require_permission(db, actor, permission, row["organization_id"])
    project = dict(row)
    for key in ("geography", "capture_specification", "device_requirements"):
        project[key] = _loads(project.get(key), {})
    return project


def _require_open_project(project: dict) -> None:
    now = datetime.now(timezone.utc)
    if project["status"] not in {"published", "active"} or project["published_version"] is None:
        raise HTTPException(409, "Discovery is available only for published projects")
    if project["verification_status"] != "approved" or not project["catalog_publishing_enabled"] or (
            project["verification_expires_at"] and project["verification_expires_at"] <= now):
        raise HTTPException(403, "Valid approved Vendor KYB is required for discovery and recruitment")
    if project["deadline"] and project["deadline"] <= now:
        raise HTTPException(409, "Project deadline has passed")


_CANDIDATE_SQL = """select l.id::text listing_id,l.slug listing_slug,l.title listing_title,l.role_id,l.capability_tags,l.equipment_tools,
  l.technical_details,l.capacity_units,l.capacity_period,l.availability_status,l.sla_response_hours,l.published_at,l.status listing_status,
  p.user_id::text freelancer_user_id,p.public_handle,p.headline,p.experience_years,p.country_code,p.city,p.coverage,p.profile_status,
  pr.qualification_status,
  (select count(*) from public.service_listing_skills ls where ls.listing_id=l.id)::int skill_count,
  (select count(*) from public.service_listing_skills ls join public.freelancer_skills s on s.id=ls.skill_id
     where ls.listing_id=l.id and s.verification_status='verified')::int verified_skill_count,
  (select count(*) from public.portfolio_assets a where a.listing_id=l.id and a.moderation_status='approved' and a.rights_status='active')::int portfolio_count
  from public.service_listings l join public.freelancer_profiles p on p.user_id=l.freelancer_user_id
  join public.freelancer_profile_roles pr on pr.user_id=l.freelancer_user_id and pr.role_id=l.role_id
  where l.status='published' and p.profile_status='approved'"""


def _candidate(row: Any) -> dict:
    item = dict(row)
    item["technical_details"] = _loads(item.get("technical_details"), {})
    item["coverage"] = _loads(item.get("coverage"), [])
    # Accepted-work performance becomes available after Phase 11 acceptance records exist; no value is fabricated.
    item["accepted_work_sample"] = 0
    return item


async def _signals(db, project_id: str, user_ids: list[str]) -> dict[str, dict]:
    if not user_ids:
        return {}
    try:
        rows = await db.fetch("select * from public.discovery_candidate_signals($1::uuid,$2::uuid[])", project_id, user_ids)
    except asyncpg.PostgresError as exc:
        if exc.sqlstate == "42501":
            raise HTTPException(403, "Insufficient permission") from exc
        raise
    return {str(r["freelancer_user_id"]): {"persona_roles": list(r["persona_roles"] or []), "conflict_reasons": list(r["conflict_reasons"] or []),
            "active_qa_entry": r["active_qa_entry"], "active_non_qa_entry": r["active_non_qa_entry"], "exposure_count": r["exposure_count"]}
            for r in rows}


async def _evaluate_one(db, project: dict, listing_id: UUID, policy: RankingPolicy):
    row = await db.fetchrow(_CANDIDATE_SQL.replace("where l.status='published'", "where l.id=$1::uuid and l.status='published'"), listing_id)
    if not row:
        raise HTTPException(404, "Published capability listing not found")
    candidate = _candidate(row)
    signals = await _signals(db, project["id"], [candidate["freelancer_user_id"]])
    return candidate, evaluate(project, candidate, signals.get(candidate["freelancer_user_id"], {}), policy, datetime.now(timezone.utc))


async def _official_listings(db, project_id) -> list:
    return list(await db.fetchval("select public.official_allocated_listing_ids($1::uuid)", project_id) or [])


async def _notify(db, recipient: str, event_type: str, title: str, body: str, resource_type: str, resource_id: str, actor_id: str):
    await db.execute("""insert into public.notifications(recipient_user_id,event_type,title,body,resource_type,resource_id,actor_user_id)
      values($1::uuid,$2,$3,$4,$5,$6::uuid,$7::uuid)""", recipient, event_type, title, body, resource_type, resource_id, actor_id)


async def _audit(db, action: str, target_type: str, target_id: str, metadata: dict) -> None:
    await db.execute("select public.write_discovery_audit_event($1,$2,$3::uuid,$4::jsonb)", action, target_type, target_id,
                     json.dumps(metadata, default=str))


@router.get("/vendor/projects/{project_id}/discovery", response_model=DiscoveryResultDTO)
async def discover_candidates(project_id: UUID, role: Role = Query(...), limit: int = Query(default=25, ge=1, le=100),
                              _rate=Depends(rate_limit("vendor.discovery", 120, 3600)), actor: Actor = Depends(require_actor),
                              db=Depends(db_connection)):
    project = await _project_for_discovery(db, actor, project_id, "vendor.discovery.read")
    _require_open_project(project)
    policy = await _active_policy(db)
    rows = await db.fetch(_CANDIDATE_SQL + " and l.role_id=$1 order by l.id limit 500", role)
    candidates = [_candidate(r) for r in rows]
    if project.get("official_project_id"):
        # Phase 16: production listings of an Official Project recruit only freelancers who accepted its allocation.
        allowed = {str(x) for x in await _official_listings(db, project_id)}
        candidates = [c for c in candidates if str(c["listing_id"]) in allowed]
    signals = await _signals(db, project["id"], sorted({c["freelancer_user_id"] for c in candidates}))
    eligible, excluded = rank(project, candidates, signals, policy, datetime.now(timezone.utc))
    shortlisted = {r["freelancer_user_id"] for r in await db.fetch(
        "select freelancer_user_id::text from public.project_shortlist_entries where project_id=$1::uuid and status<>'removed'", project_id)}
    items = []
    for candidate, result in eligible[:limit]:
        items.append({**{k: candidate[k] for k in ("freelancer_user_id", "listing_id", "listing_slug", "listing_title", "role_id", "public_handle",
                        "headline", "country_code", "city", "availability_status", "capacity_units", "capacity_period",
                        "sla_response_hours", "qualification_status", "verified_skill_count")},
                      "score": result.score, "components": result.components, "specification": result.specification,
                      "shortlisted": candidate["freelancer_user_id"] in shortlisted})
    await _audit(db, "discovery.candidates_viewed", "project", project["id"],
                 {"role": role, "policy_version": policy.version, "evaluated": len(candidates), "eligible": len(eligible)})
    return {"project_id": project["id"], "policy_version": policy.version, "evaluated": len(candidates), "eligible": len(eligible),
            "excluded_reasons": excluded, "items": items,
            "ranking_notice": "Deterministic ranking without price. Hard eligibility, then documented weighted capability signals."}


@router.get("/discovery/ranking-policy")
async def ranking_policy(actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    row = await db.fetchrow("select version,weights,fairness,excluded_signals,description,created_at from public.discovery_ranking_policies order by version desc limit 1")
    if not row:
        raise HTTPException(503, "No discovery ranking policy is configured")
    out = dict(row)
    out["weights"] = _loads(out["weights"], {})
    out["fairness"] = _loads(out["fairness"], {})
    return out


@router.post("/vendor/projects/{project_id}/shortlist", status_code=201)
async def add_to_shortlist(project_id: UUID, payload: ShortlistInput, _rate=Depends(rate_limit("vendor.shortlist_write", 120, 3600)),
                           actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    project = await _project_for_discovery(db, actor, project_id, "vendor.shortlist.manage")
    _require_open_project(project)
    policy = await _active_policy(db)
    candidate, result = await _evaluate_one(db, project, payload.listing_id, policy)
    if not result.eligible:
        raise HTTPException(422, {"message": "Candidate does not meet mandatory eligibility", "reasons": result.reasons})
    if project.get("official_project_id") and str(payload.listing_id) not in {str(x) for x in await _official_listings(db, project_id)}:
        raise HTTPException(403, "Only freelancers who accepted an allocation on this Official Project can be recruited for its production")
    async with db.transaction():
        application_id = None
        if payload.application_id:
            app = await db.fetchrow("""select id::text,status from public.project_applications where id=$1::uuid and project_id=$2::uuid
              and freelancer_user_id=$3::uuid for update""", payload.application_id, project_id, candidate["freelancer_user_id"])
            if not app:
                raise HTTPException(404, "Application not found for this project and freelancer")
            if app["status"] not in {"submitted", "viewed"}:
                raise HTTPException(409, "Application cannot be shortlisted in its current state")
            application_id = app["id"]
        row = await db.fetchrow("""insert into public.project_shortlist_entries(project_id,organization_id,freelancer_user_id,listing_id,role_id,source,
            application_id,match_score,match_snapshot,policy_version,vendor_note,created_by)
          values($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5,$6,$7::uuid,$8,$9::jsonb,$10,$11,$12::uuid)
          on conflict(project_id,freelancer_user_id) do nothing returning id::text,status,match_score,policy_version""",
          project_id, project["organization_id"], candidate["freelancer_user_id"], payload.listing_id, candidate["role_id"], payload.source,
          application_id, Decimal(str(result.score)), json.dumps(result.snapshot(policy)), policy.version, payload.note, actor.user_id)
        if not row:
            raise HTTPException(409, "This freelancer is already on the project shortlist")
        if application_id:
            await db.execute("update public.project_applications set status='shortlisted',updated_at=now() where id=$1::uuid", application_id)
            await _notify(db, candidate["freelancer_user_id"], "project.application_status", "Application shortlisted",
                          f"Your application to {project['title']} was shortlisted. This is not an offer.", "project_application", application_id, actor.user_id)
        await _audit(db, "discovery.shortlist_added", "project_shortlist_entry", row["id"],
                     {"project_id": str(project_id), "score": float(result.score), "policy_version": policy.version, "source": payload.source})
    return {**dict(row), "match_score": float(row["match_score"])}


@router.get("/vendor/projects/{project_id}/shortlist")
async def list_shortlist(project_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _project_for_discovery(db, actor, project_id, "vendor.shortlist.manage")
    rows = await db.fetch("""select e.id::text,e.freelancer_user_id::text,e.listing_id::text,e.role_id,e.source,e.application_id::text,e.status,
      e.match_score,e.match_snapshot,e.policy_version,e.vendor_note,e.decision_reason,e.created_at,e.updated_at,
      fp.public_handle,fp.headline,fp.country_code,l.slug listing_slug,l.title listing_title,
      (select jsonb_build_object('id',s.id,'status',case when s.status='pending' and s.expires_at<=now() then 'expired' else s.status end,
         'questions',s.questions,'answers',s.answers,'expires_at',s.expires_at,'responded_at',s.responded_at)
       from public.screening_invitations s where s.shortlist_entry_id=e.id order by s.created_at desc limit 1) latest_screening
      from public.project_shortlist_entries e join public.freelancer_profiles fp on fp.user_id=e.freelancer_user_id
      join public.service_listings l on l.id=e.listing_id
      where e.project_id=$1::uuid order by (e.status='removed'),e.match_score desc,e.created_at""", project_id)
    items = []
    for r in rows:
        item = dict(r)
        item["match_score"] = float(item["match_score"])
        item["match_snapshot"] = _loads(item["match_snapshot"], {})
        item["latest_screening"] = _loads(item["latest_screening"], None)
        items.append(item)
    return {"items": items}


async def _entry_for_update(db, actor: Actor, entry_id: UUID) -> dict:
    row = await db.fetchrow("""select e.id::text,e.project_id::text,e.organization_id::text,e.freelancer_user_id::text,e.listing_id::text,e.role_id,
      e.status,e.application_id::text,p.title from public.project_shortlist_entries e join public.project_listings p on p.id=e.project_id
      where e.id=$1::uuid for update of e""", entry_id)
    if not row:
        raise HTTPException(404, "Shortlist entry not found")
    await require_permission(db, actor, "vendor.shortlist.manage", row["organization_id"])
    return dict(row)


@router.post("/vendor/shortlist/{entry_id}/decision")
async def decide_shortlist(entry_id: UUID, payload: ShortlistDecision, _rate=Depends(rate_limit("vendor.shortlist_write", 120, 3600)),
                           actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    async with db.transaction():
        entry = await _entry_for_update(db, actor, entry_id)
        target = shortlist_transition(entry["status"], payload.decision)
        if not target:
            raise HTTPException(409, "Shortlist decision is not valid for the current state")
        await db.execute("""update public.project_shortlist_entries set status=$2,decision_reason=$3,decided_by=$4::uuid,updated_at=now()
          where id=$1::uuid""", entry_id, target, payload.reason, actor.user_id)
        if entry["status"] == "screening_invited":
            await db.execute("update public.screening_invitations set status='revoked' where shortlist_entry_id=$1::uuid and status='pending'", entry_id)
        if entry["application_id"] and target in {"qualified", "not_qualified"}:
            await db.execute("""update public.project_applications set status=$2,vendor_reason=$3,updated_at=now()
              where id=$1::uuid and status in ('shortlisted','screening_invited')""", entry["application_id"], target, payload.reason)
        if target in {"qualified", "not_qualified"}:
            body = (f"You were marked {target.replace('_', ' ')} for {entry['title']}. This is a screening outcome, not an offer or agreement.")
            await _notify(db, entry["freelancer_user_id"], "discovery.screening_outcome", "Screening outcome", body, "project_shortlist_entry", entry["id"], actor.user_id)
        await _audit(db, "discovery.shortlist_decision", "project_shortlist_entry", entry["id"],
                     {"decision": payload.decision, "status": target, "reason": payload.reason})
    return {"id": entry["id"], "status": target}


@router.post("/vendor/shortlist/{entry_id}/screening-invitations", status_code=201)
async def invite_to_screening(entry_id: UUID, payload: ScreeningInput, _rate=Depends(rate_limit("vendor.screening_invite", 60, 3600)),
                              actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    async with db.transaction():
        entry = await _entry_for_update(db, actor, entry_id)
        if entry["status"] != "shortlisted":
            raise HTTPException(409, "Only shortlisted candidates can be invited to screening")
        project = await _project_for_discovery(db, actor, UUID(entry["project_id"]), "vendor.shortlist.manage")
        _require_open_project(project)
        _, result = await _evaluate_one(db, project, UUID(entry["listing_id"]), await _active_policy(db))
        if not result.eligible:
            raise HTTPException(422, {"message": "Candidate no longer meets mandatory eligibility", "reasons": result.reasons})
        row = await db.fetchrow("""insert into public.screening_invitations(shortlist_entry_id,project_id,freelancer_user_id,invited_by,questions,
            invitation_note,disclaimer,expires_at) values($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::jsonb,$6,$7,now()+make_interval(days => $8))
          returning id::text,status,expires_at,non_binding,disclaimer""", entry_id, entry["project_id"], entry["freelancer_user_id"], actor.user_id,
          json.dumps(payload.questions), payload.note, SCREENING_DISCLAIMER, payload.expires_in_days)
        await db.execute("update public.project_shortlist_entries set status='screening_invited',updated_at=now() where id=$1::uuid", entry_id)
        if entry["application_id"]:
            await db.execute("update public.project_applications set status='screening_invited',updated_at=now() where id=$1::uuid and status='shortlisted'", entry["application_id"])
        await _notify(db, entry["freelancer_user_id"], "discovery.screening_invitation", "Non-binding screening invitation",
                      f"You are invited to answer screening questions for {entry['title']}. This is not a job offer.", "screening_invitation", row["id"], actor.user_id)
        await _audit(db, "discovery.screening_invited", "screening_invitation", row["id"], {"shortlist_entry_id": entry["id"], "questions": len(payload.questions)})
    return dict(row)


@router.get("/freelancer/screening-invitations")
async def freelancer_screening_invitations(actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "freelancer.screening.respond")
    rows = await db.fetch("""select s.id::text,s.project_id::text,s.questions,s.invitation_note,s.non_binding,s.disclaimer,s.answers,
      case when s.status='pending' and s.expires_at<=now() then 'expired' else s.status end status,s.expires_at,s.responded_at,s.created_at,
      p.title project_title,p.slug project_slug,o.legal_name vendor_name
      from public.screening_invitations s join public.project_listings p on p.id=s.project_id join public.organizations o on o.id=p.organization_id
      where s.freelancer_user_id=$1::uuid order by s.created_at desc limit 100""", actor.user_id)
    items = []
    for r in rows:
        item = dict(r)
        item["questions"] = _loads(item["questions"], [])
        item["answers"] = _loads(item["answers"], {})
        items.append(item)
    return {"items": items}


@router.post("/freelancer/screening-invitations/{invitation_id}/respond")
async def respond_screening(invitation_id: UUID, payload: ScreeningResponse, _rate=Depends(rate_limit("freelancer.screening_respond", 30, 3600)),
                            actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "freelancer.screening.respond")
    async with db.transaction():
        row = await db.fetchrow("""select id::text,invited_by::text,questions,status,expires_at from public.screening_invitations
          where id=$1::uuid and freelancer_user_id=$2::uuid for update""", invitation_id, actor.user_id)
        if not row:
            raise HTTPException(404, "Screening invitation not found")
        if row["status"] != "pending" or row["expires_at"] <= datetime.now(timezone.utc):
            raise HTTPException(409, "Screening invitation is no longer open")
        questions = _loads(row["questions"], [])
        if payload.decision == "respond":
            expected = {str(i) for i in range(len(questions))}
            if set(payload.answers) != expected:
                raise HTTPException(422, "Provide exactly one answer for every screening question")
        target = "responded" if payload.decision == "respond" else "declined"
        await db.execute("update public.screening_invitations set status=$2,answers=$3::jsonb,responded_at=now() where id=$1::uuid",
                         invitation_id, target, json.dumps(payload.answers))
        await _notify(db, row["invited_by"], "discovery.screening_response", "Screening response received",
                      f"A shortlisted freelancer {target} the screening invitation.", "screening_invitation", row["id"], actor.user_id)
        await _audit(db, "discovery.screening_responded", "screening_invitation", row["id"], {"status": target})
    return {"id": str(invitation_id), "status": target}


@router.get("/freelancer/conflict-declarations")
async def list_conflicts(actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "freelancer.conflict.manage")
    rows = await db.fetch("""select d.id::text,d.subject_type,d.relationship,d.description,d.status,d.created_at,d.withdrawn_at,
      coalesce(o.legal_name,po.legal_name) vendor_name,p.title project_title,p.slug project_slug
      from public.freelancer_conflict_declarations d left join public.organizations o on o.id=d.organization_id
      left join public.project_listings p on p.id=d.project_id left join public.organizations po on po.id=p.organization_id
      where d.user_id=$1::uuid order by d.created_at desc""", actor.user_id)
    return {"items": [dict(r) for r in rows]}


@router.post("/freelancer/conflict-declarations", status_code=201)
async def declare_conflict(payload: ConflictDeclarationInput, _rate=Depends(rate_limit("freelancer.conflict_write", 30, 3600)),
                           actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "freelancer.conflict.manage")
    if not await db.fetchval("select exists(select 1 from public.freelancer_profiles where user_id=$1::uuid)", actor.user_id):
        raise HTTPException(409, "Create a freelancer profile before declaring conflicts")
    project = await db.fetchrow("""select p.id::text,p.organization_id::text from public.project_listings p join public.organizations o on o.id=p.organization_id
      where p.slug=$1 and p.status in ('published','active') and o.kind='vendor' and o.verification_status='approved'""", payload.project_slug)
    if not project:
        raise HTTPException(404, "Published project not found")
    org_id = project["organization_id"] if payload.subject_type == "organization" else None
    project_id = project["id"] if payload.subject_type == "project" else None
    try:
        row = await db.fetchrow("""insert into public.freelancer_conflict_declarations(user_id,subject_type,organization_id,project_id,relationship,description)
          values($1::uuid,$2,$3::uuid,$4::uuid,$5,$6) returning id::text,subject_type,relationship,status,created_at""",
          actor.user_id, payload.subject_type, org_id, project_id, payload.relationship, payload.description)
    except asyncpg.UniqueViolationError as exc:
        raise HTTPException(409, "An active conflict declaration already exists for this subject") from exc
    await _audit(db, "freelancer.conflict_declared", "freelancer_conflict_declaration", row["id"],
                 {"subject_type": payload.subject_type, "relationship": payload.relationship})
    return dict(row)


@router.post("/freelancer/conflict-declarations/{declaration_id}/withdraw")
async def withdraw_conflict(declaration_id: UUID, _rate=Depends(rate_limit("freelancer.conflict_write", 30, 3600)),
                            actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "freelancer.conflict.manage")
    result = await db.execute("""update public.freelancer_conflict_declarations set status='withdrawn',withdrawn_at=now()
      where id=$1::uuid and user_id=$2::uuid and status='active'""", declaration_id, actor.user_id)
    if result.endswith(" 0"):
        raise HTTPException(404, "Active conflict declaration not found")
    await _audit(db, "freelancer.conflict_withdrawn", "freelancer_conflict_declaration", str(declaration_id), {})
    return {"id": str(declaration_id), "status": "withdrawn"}


@router.post("/recruitment/requests", status_code=201)
async def create_recruitment_request(payload: RecruitmentRequestInput, _rate=Depends(rate_limit("vendor.recruitment_request_write", 30, 3600)),
                                     actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    project = await _project_for_discovery(db, actor, payload.project_id, "vendor.recruitment_request.write")
    _require_open_project(project)
    policy = await _active_policy(db)
    async with db.transaction():
        entries = await db.fetch("""select id::text,freelancer_user_id::text,listing_id::text,role_id,status from public.project_shortlist_entries
          where project_id=$1::uuid and id=any($2::uuid[]) for update""", payload.project_id, payload.shortlist_entry_ids)
        if len(entries) != len(payload.shortlist_entry_ids):
            raise HTTPException(404, "One or more shortlist entries were not found for this project")
        evaluated = []
        for entry in entries:
            if entry["role_id"] != payload.role_id:
                raise HTTPException(422, "All candidates must match the recruitment request role")
            if entry["status"] not in REQUEST_CANDIDATE_STATES:
                raise HTTPException(409, f"Shortlist entry {entry['id']} is not in a recruitable state")
            _, result = await _evaluate_one(db, project, UUID(entry["listing_id"]), policy)
            if not result.eligible:
                raise HTTPException(409, {"message": "A candidate no longer meets mandatory eligibility", "shortlist_entry_id": entry["id"], "reasons": result.reasons})
            evaluated.append((entry, result))
        row = await db.fetchrow("""insert into public.recruitment_requests(organization_id,project_id,project_version,role_id,title,scope_summary,
            quantity,quantity_unit,location,deadline,created_by)
          values($1::uuid,$2::uuid,$3,$4,$5,$6,$7,$8,$9::jsonb,$10,$11::uuid) returning id::text,status,project_version,created_at""",
          project["organization_id"], payload.project_id, project["published_version"], payload.role_id, payload.title, payload.scope_summary,
          payload.quantity, payload.quantity_unit, json.dumps(project["geography"]), project["deadline"], actor.user_id)
        for entry, result in evaluated:
            await db.execute("""insert into public.recruitment_request_candidates(request_id,shortlist_entry_id,freelancer_user_id,listing_id,
                match_score,match_snapshot,policy_version) values($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5,$6::jsonb,$7)""",
              row["id"], entry["id"], entry["freelancer_user_id"], entry["listing_id"], Decimal(str(result.score)), json.dumps(result.snapshot(policy)), policy.version)
        await _audit(db, "discovery.recruitment_request_created", "recruitment_request", row["id"],
                     {"project_id": str(payload.project_id), "candidates": len(evaluated), "policy_version": policy.version})
    return {**dict(row), "candidate_count": len(evaluated), "notice": DRAFT_NOTICE}


@router.get("/recruitment/requests")
async def list_recruitment_requests(organization_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "vendor.recruitment_request.read", str(organization_id))
    rows = await db.fetch("""select r.id::text,r.project_id::text,r.project_version,r.role_id,r.title,r.status,r.created_at,p.title project_title,
      (select count(*) from public.recruitment_request_candidates c where c.request_id=r.id)::int candidate_count
      from public.recruitment_requests r join public.project_listings p on p.id=r.project_id
      where r.organization_id=$1::uuid order by r.created_at desc limit 100""", organization_id)
    return {"items": [dict(r) for r in rows], "notice": DRAFT_NOTICE}


@router.get("/recruitment/requests/{request_id}")
async def get_recruitment_request(request_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    row = await db.fetchrow("""select id::text,organization_id::text,project_id::text,project_version,role_id,title,scope_summary,quantity,quantity_unit,
      location,deadline,status,cancel_reason,created_at,updated_at from public.recruitment_requests where id=$1::uuid""", request_id)
    if not row:
        raise HTTPException(404, "Recruitment request not found")
    await require_permission(db, actor, "vendor.recruitment_request.read", row["organization_id"])
    candidates = await db.fetch("""select c.freelancer_user_id::text,c.listing_id::text,c.shortlist_entry_id::text,c.match_score,c.policy_version,
      fp.public_handle,fp.headline,l.title listing_title,l.slug listing_slug from public.recruitment_request_candidates c
      join public.freelancer_profiles fp on fp.user_id=c.freelancer_user_id join public.service_listings l on l.id=c.listing_id
      where c.request_id=$1::uuid order by c.match_score desc""", request_id)
    out = dict(row)
    out["location"] = _loads(out["location"], {})
    out["quantity"] = float(out["quantity"]) if out["quantity"] is not None else None
    out["candidates"] = [{**dict(c), "match_score": float(c["match_score"])} for c in candidates]
    out["notice"] = DRAFT_NOTICE
    return out


@router.post("/recruitment/requests/{request_id}/cancel")
async def cancel_recruitment_request(request_id: UUID, payload: CancelInput, _rate=Depends(rate_limit("vendor.recruitment_request_write", 30, 3600)),
                                     actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    async with db.transaction():
        row = await db.fetchrow("select id::text,organization_id::text,status from public.recruitment_requests where id=$1::uuid for update", request_id)
        if not row:
            raise HTTPException(404, "Recruitment request not found")
        await require_permission(db, actor, "vendor.recruitment_request.write", row["organization_id"])
        if row["status"] != "draft":
            raise HTTPException(409, "Only draft recruitment requests can be canceled")
        await db.execute("update public.recruitment_requests set status='canceled',cancel_reason=$2,updated_at=now() where id=$1::uuid", request_id, payload.reason)
        await _audit(db, "discovery.recruitment_request_canceled", "recruitment_request", row["id"], {"reason": payload.reason})
    return {"id": row["id"], "status": "canceled"}

