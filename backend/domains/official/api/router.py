"""Phase 15 — Official Project & Workforce Operations (Master PRD §11.3-11.4, Phase 15).

A platform project manager generates an Official Project from a dual-signed enterprise contract: the specification is
frozen at the contract's confirmed requirement version, the budget equals the contract total, milestone gates follow the
contract payment schedule, and the PM maintains an internal cost plan, work packages and a data operations lead. Workforce
comes from the marketplace through restricted capacity invitations to eligible freelancers (never a public listing).
Invitations are non-binding capacity confirmations; binding, funded engagements are Phase 16 production offers of the
operating organization (domains/production), funded only from settled enterprise invoice payments (AGENTS.md §2). Enterprises see status, milestones and capacity aggregates — never freelancer identities.
"""
from __future__ import annotations

import json
from datetime import date, datetime, timedelta, timezone
from typing import Any, Literal
from uuid import UUID

import asyncpg
from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator

from domains.crm.rules import new_code
from domains.discovery.api.router import _loads
from domains.official.recruitment_email import notify_allocation
from shared.security import Actor, db_connection, rate_limit, require_actor, require_permission

from domains.global_ops.rules import check_timezone  # noqa: E402
router = APIRouter(tags=["official projects"])
ROLES = Literal["freelancer_contributor", "freelancer_annotator", "freelancer_qa_specialist"]
UNITS = Literal["video_hours", "clips", "sessions", "tasks", "frames"]
JSON_KEYS = ("specification", "cost_plan", "acceptance_criteria", "target_locations", "acceptance_gate", "metadata", "terms")
OPEN_ALLOCATION = ("invited", "accepted", "active")


# --------------------------------------------------------------------------------------------------- contracts
class GenerateInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    contract_id: UUID
    title: str | None = Field(default=None, min_length=3, max_length=200)
    data_operations_user_id: UUID | None = None
    start_date: date | None = None
    end_date: date | None = None


class CostLine(BaseModel):
    model_config = ConfigDict(extra="forbid")
    label: str = Field(min_length=2, max_length=200)
    role_id: ROLES | None = None
    amount_minor: int = Field(ge=0, le=10**15)


class PlanInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    title: str | None = Field(default=None, min_length=3, max_length=200)
    cost_plan: list[CostLine] | None = Field(default=None, max_length=50)
    data_operations_user_id: UUID | None = None
    start_date: date | None = None
    end_date: date | None = None
    timezone: str | None = Field(default=None, max_length=64)  # Phase 19: IANA project timezone

    @field_validator("timezone")
    @classmethod
    def _timezone(cls, value):
        return check_timezone(value)


class StatusInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    status: str = Field(min_length=3, max_length=40)
    reason: str = Field(default="", max_length=1000)


class WorkPackageInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    title: str = Field(min_length=3, max_length=200)
    scope: str = Field(min_length=10, max_length=5000)
    role_id: ROLES
    target_quantity: float = Field(gt=0, le=10**9)
    quantity_unit: UNITS
    required_capacity: int = Field(ge=1, le=100000)
    capacity_period: Literal["day", "week", "month"] = "week"
    acceptance_criteria: list[str] = Field(default_factory=list, max_length=30)
    target_locations: list[str] = Field(default_factory=list, max_length=30)
    milestone_sequence: int | None = Field(default=None, ge=1, le=24)
    due_date: date | None = None

    @model_validator(mode="after")
    def iso(self):
        if any(len(c) != 2 or not c.isupper() for c in self.target_locations):
            raise ValueError("Target locations are ISO country codes")
        return self


class AllocationInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    freelancer_user_id: UUID
    listing_id: UUID
    capacity_units: int = Field(ge=1, le=100000)
    capacity_period: Literal["day", "week", "month"] = "week"
    message: str = Field(default="", max_length=1000)
    expires_in_days: int = Field(default=7, ge=1, le=30)
    replaces_allocation_id: UUID | None = None


class RespondInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    decision: Literal["accepted", "declined"]
    reason: str = Field(default="", max_length=1000)

    @model_validator(mode="after")
    def reason_needed(self):
        if self.decision == "declined" and len(self.reason.strip()) < 3:
            raise ValueError("Declining needs a reason")
        return self


# ----------------------------------------------------------------------------------------------------- helpers
def _row(r) -> dict[str, Any]:
    out: dict[str, Any] = {}
    for k, v in dict(r).items():
        if isinstance(v, UUID):
            v = str(v)
        elif k in JSON_KEYS and isinstance(v, str):
            v = _loads(v, [] if k in ("cost_plan", "acceptance_criteria", "target_locations", "acceptance_gate") else {})
        elif k == "currency" and isinstance(v, str):
            v = v.strip()
        out[k] = v
    return out


def _db_error(exc: Exception) -> HTTPException:
    msg = str(getattr(exc, "message", "") or exc).split("\n")[0]
    return HTTPException(403 if isinstance(exc, asyncpg.InsufficientPrivilegeError) else 409, msg or "The request conflicts with the current state")


async def _has(db, permission: str, org_id: str | None = None) -> bool:
    return bool(await db.fetchval("select public.has_permission($1,$2::uuid)", permission, org_id))


async def _manage(db, actor: Actor) -> None:
    await require_permission(db, actor, "official_project.manage")


async def _event(db, actor: Actor, project_id: str, action: str, target_type: str, target_id: str, metadata: dict | None = None) -> None:
    await db.execute("""insert into public.official_project_events(project_id,actor_user_id,action,target_type,target_id,metadata)
      values($1::uuid,$2::uuid,$3,$4,$5,$6::jsonb)""", project_id, actor.user_id, action, target_type, target_id, json.dumps(metadata or {}, default=str))


async def _notify(db, actor: Actor, recipients, event: str, title: str, body: str, resource_type: str, resource_id: str) -> None:
    for uid in {str(u) for u in recipients if u} - {actor.user_id}:
        await db.execute("""insert into public.notifications(recipient_user_id,event_type,title,body,resource_type,resource_id,actor_user_id)
          values($1::uuid,$2,$3,$4,$5,$6::uuid,$7::uuid)""", uid, event, title, body[:1000], resource_type, resource_id, actor.user_id)


async def _enterprise_owners(db, request_id: str) -> list[str]:
    data = _loads(await db.fetchval("select public.crm_notification_recipients($1::uuid)", request_id), {}) or {}
    return [str(x) for x in data.get("enterprise_owners", [])]


async def _project(db, project_id, lock: bool = False) -> dict:
    p = await db.fetchrow(f"select * from public.official_projects where id=$1::uuid {'for update' if lock else ''}", project_id)
    if not p:
        raise HTTPException(404, "Official Project not found")
    return _row(p)


async def _capacity(db, project_id: str) -> list[dict]:
    summary = _loads(await db.fetchval("select public.official_capacity_summary($1::uuid)", project_id), {}) or {}
    rows = await db.fetch("select * from public.official_project_work_packages where project_id=$1::uuid order by code", project_id)
    out = []
    for r in rows:
        d = _row(r)
        c = summary.get(d["id"], {})
        d["confirmed_capacity"], d["pending_capacity"], d["active_allocations"] = int(c.get("confirmed", 0)), int(c.get("pending", 0)), int(c.get("active_allocations", 0))
        d["capacity_gap"] = max(0, d["required_capacity"] - d["confirmed_capacity"]) if d["status"] not in ("completed", "canceled") else 0
        out.append(d)
    return out


async def _update(db, sql: str, *args) -> None:
    try:
        async with db.transaction():
            await db.execute(sql, *args)
    except (asyncpg.CheckViolationError, asyncpg.RaiseError, asyncpg.InsufficientPrivilegeError, asyncpg.UniqueViolationError) as exc:
        raise _db_error(exc) from exc


# --------------------------------------------------------------------------------------------- project manager
@router.get("/official/contracts/ready")
async def ready_contracts(actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    """Signed enterprise contracts that do not have an Official Project yet."""
    await _manage(db, actor)
    rows = await db.fetch("""select c.id,c.contract_number,c.currency,c.total_minor,c.effective_date,c.end_date,r.code request_code,r.company_legal_name
      from public.enterprise_contracts c join public.enterprise_requests r on r.id=c.request_id
      where c.status='signed' and not exists(select 1 from public.official_projects p where p.contract_id=c.id) order by c.updated_at desc limit 100""")
    return {"items": [_row(r) for r in rows]}


@router.post("/official/projects", status_code=201)
async def generate_project(payload: GenerateInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _manage(db, actor)
    c = await db.fetchrow("""select c.*,r.company_legal_name,r.code request_code,v.specification,v.specification_sha256,v.version requirement_version
      from public.enterprise_contracts c join public.enterprise_requests r on r.id=c.request_id
      join public.enterprise_requirement_versions v on v.id=c.requirement_version_id where c.id=$1::uuid""", payload.contract_id)
    if not c:
        raise HTTPException(404, "Contract not found")
    c = _row(c)
    if c["status"] != "signed":
        raise HTTPException(409, "Official Projects are generated from contracts signed by both parties")
    schedule = (c["terms"] or {}).get("payment_schedule") or []
    title = payload.title or (c["terms"] or {}).get("title") or f"{c['company_legal_name']} Official Project"
    code = new_code("OP")
    try:
        async with db.transaction():
            pid = await db.fetchval("""insert into public.official_projects(code,contract_id,request_id,organization_id,requirement_version_id,specification,specification_sha256,
              title,currency,budget_minor,project_manager_user_id,data_operations_user_id,start_date,end_date,created_by) values($1,$2::uuid,$3::uuid,$4::uuid,$5::uuid,$6::jsonb,$7,
              $8,$9,$10,$11::uuid,$12::uuid,$13,$14,$11::uuid) returning id::text""", code, c["id"], c["request_id"], c["organization_id"], c["requirement_version_id"],
              json.dumps(c["specification"]), c["specification_sha256"], title[:200], c["currency"], c["total_minor"], actor.user_id, payload.data_operations_user_id,
              payload.start_date or c["effective_date"], payload.end_date or c["end_date"])
            for i, s in enumerate(schedule, start=1):
                await db.execute("""insert into public.official_project_milestones(project_id,sequence,title,amount_minor,acceptance_gate)
                  values($1::uuid,$2,$3,$4,$5::jsonb)""", pid, i, str(s.get("title") or f"Milestone {i}")[:200], int(s["amount_minor"]),
                  json.dumps((c["terms"] or {}).get("deliverables", []) if i == len(schedule) else []))
    except (asyncpg.CheckViolationError, asyncpg.RaiseError, asyncpg.InsufficientPrivilegeError, asyncpg.UniqueViolationError) as exc:
        raise _db_error(exc) from exc
    await _event(db, actor, pid, "official.project.generated", "official_project", pid, {"contract": c["contract_number"], "milestones": len(schedule)})
    await _notify(db, actor, await _enterprise_owners(db, c["request_id"]), "official.project.generated", "Official Project created",
                  f"{code} was created from contract {c['contract_number']}.", "official_project", pid)
    return {"id": pid, "code": code, "status": "planning", "milestones": len(schedule)}


@router.get("/official/projects")
async def list_projects(status: str | None = None, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    if not (await _has(db, "official_project.manage") or await _has(db, "official_project.read")):
        raise HTTPException(403, "Not allowed")
    if await _has(db, "official_project.manage"):
        await _manage(db, actor)
    rows = await db.fetch("""select p.id,p.code,p.title,p.status,p.currency,p.budget_minor,p.planned_cost_minor,p.start_date,p.end_date,p.updated_at,r.company_legal_name,
      pm.display_name project_manager,
      (select count(*) from public.official_project_work_packages w where w.project_id=p.id and w.status<>'canceled')::int work_packages,
      (select count(*) from public.workforce_allocations a where a.project_id=p.id and a.status in ('accepted','active'))::int confirmed_allocations,
      (select count(*) from public.official_project_milestones m where m.project_id=p.id and m.status='blocked')::int blocked_milestones
      from public.official_projects p join public.enterprise_requests r on r.id=p.request_id left join public.profiles pm on pm.id=p.project_manager_user_id
      where ($1::text is null or p.status=$1) order by p.updated_at desc limit 200""", status)
    return {"items": [_row(r) for r in rows]}


@router.get("/official/projects/{project_id}")
async def get_project(project_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    if not await db.fetchval("select public.official_project_visible($1::uuid)", project_id):
        raise HTTPException(404, "Official Project not found")
    p = await _project(db, project_id)
    manage = await _has(db, "official_project.manage")
    ops = manage or await _has(db, "official_project.read")
    milestones = [_row(m) for m in await db.fetch("select * from public.official_project_milestones where project_id=$1::uuid order by sequence", project_id)]
    packages = await _capacity(db, str(project_id))
    if ops:
        allocations = [_row(a) for a in await db.fetch("""select a.*,fp.public_handle,w.code work_package_code,
          (select e.status from public.official_recruitment_emails e where e.allocation_id=a.id and e.recipient_user_id=a.freelancer_user_id
             order by e.created_at desc limit 1) email_status,
          (select e.error_code from public.official_recruitment_emails e where e.allocation_id=a.id and e.recipient_user_id=a.freelancer_user_id
             order by e.created_at desc limit 1) email_error_code
          from public.workforce_allocations a
          join public.freelancer_profiles fp on fp.user_id=a.freelancer_user_id join public.official_project_work_packages w on w.id=a.work_package_id
          where a.project_id=$1::uuid order by a.created_at desc""", project_id)]
        events = [_row(e) for e in await db.fetch("""select action,target_type,target_id,metadata,created_at from public.official_project_events where project_id=$1::uuid
          order by created_at desc limit 200""", project_id)]
        company = await db.fetchval("select company_legal_name from public.enterprise_requests where id=$1::uuid", p["request_id"])
        return {**p, "company_legal_name": company, "milestones": milestones, "work_packages": packages, "allocations": allocations, "events": events,
                "viewer": {"manage": manage, "ops": True}}
    # Enterprise and allocated freelancers: status and aggregates only (no cost plan, no identities).
    safe = {k: p[k] for k in ("id", "code", "title", "status", "start_date", "end_date", "currency", "timezone")}
    if await _has(db, "enterprise.project.read", p["organization_id"]):
        safe["budget_minor"] = p["budget_minor"]
        safe["milestones"] = [{k: m[k] for k in ("sequence", "title", "amount_minor", "due_date", "status")} for m in milestones]
    safe["work_packages"] = [{k: w[k] for k in ("code", "title", "role_id", "target_quantity", "quantity_unit", "required_capacity", "confirmed_capacity", "status", "due_date")}
                             for w in packages]
    safe["viewer"] = {"manage": False, "ops": False}
    return safe


@router.patch("/official/projects/{project_id}")
async def plan_project(project_id: UUID, payload: PlanInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _manage(db, actor)
    p = await _project(db, project_id, lock=True)
    data = payload.model_dump(exclude_unset=True)
    sets, args = [], []
    if "cost_plan" in data and data["cost_plan"] is not None:
        lines = [c.model_dump() for c in payload.cost_plan or []]
        sets += ["cost_plan=$%d::jsonb", "planned_cost_minor=$%d"]
        args += [json.dumps(lines), sum(int(c["amount_minor"]) for c in lines)]
    for k in ("title", "data_operations_user_id", "start_date", "end_date", "timezone"):
        if k in data:
            sets.append(f"{k}=$%d")
            args.append(data[k])
    if not sets:
        raise HTTPException(422, "Nothing to update")
    sql = "update public.official_projects set " + ", ".join(s % (i + 2) for i, s in enumerate(sets)) + " where id=$1::uuid"
    await _update(db, sql, project_id, *args)
    await _event(db, actor, p["id"], "official.project.planned", "official_project", p["id"], {"fields": sorted(data)})
    return {"id": str(project_id), "updated": sorted(data)}


@router.post("/official/projects/{project_id}/status")
async def project_status(project_id: UUID, payload: StatusInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _manage(db, actor)
    p = await _project(db, project_id, lock=True)
    if payload.status not in ("active", "paused", "completed", "canceled"):
        raise HTTPException(422, "Unknown project status")
    await _update(db, "update public.official_projects set status=$2,status_reason=$3 where id=$1::uuid", project_id, payload.status, payload.reason.strip() or None)
    if payload.status == "active":
        await db.execute("update public.workforce_allocations set status='active' where project_id=$1::uuid and status='accepted'", project_id)
    await _event(db, actor, p["id"], f"official.project.{payload.status}", "official_project", p["id"], {"reason": payload.reason[:500]})
    await _notify(db, actor, await _enterprise_owners(db, p["request_id"]), "official.project.status", "Official Project updated",
                  f"{p['code']} is now {payload.status}.", "official_project", p["id"])
    return {"id": str(project_id), "status": payload.status}


@router.post("/official/projects/{project_id}/work-packages", status_code=201)
async def add_work_package(project_id: UUID, payload: WorkPackageInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _manage(db, actor)
    p = await _project(db, project_id, lock=True)
    if payload.milestone_sequence and not await db.fetchval("select 1 from public.official_project_milestones where project_id=$1::uuid and sequence=$2",
                                                            project_id, payload.milestone_sequence):
        raise HTTPException(422, "Link the work package to an existing milestone gate")
    n = int(await db.fetchval("select count(*) from public.official_project_work_packages where project_id=$1::uuid", project_id)) + 1
    code = f"WP-{n:02d}"
    try:
        async with db.transaction():
            wid = await db.fetchval("""insert into public.official_project_work_packages(project_id,code,title,scope,role_id,target_quantity,quantity_unit,required_capacity,
              capacity_period,acceptance_criteria,target_locations,milestone_sequence,due_date,created_by) values($1::uuid,$2,$3,$4,$5,$6,$7,$8,$9,$10::jsonb,$11::jsonb,$12,$13,$14::uuid)
              returning id::text""", project_id, code, payload.title.strip(), payload.scope.strip(), payload.role_id, payload.target_quantity, payload.quantity_unit,
              payload.required_capacity, payload.capacity_period, json.dumps(payload.acceptance_criteria), json.dumps(payload.target_locations),
              payload.milestone_sequence, payload.due_date, actor.user_id)
    except (asyncpg.CheckViolationError, asyncpg.RaiseError, asyncpg.UniqueViolationError) as exc:
        raise _db_error(exc) from exc
    await _event(db, actor, p["id"], "official.work_package.created", "work_package", wid, {"code": code, "role": payload.role_id})
    return {"id": wid, "code": code, "status": "draft"}


async def _work_package(db, wp_id, lock: bool = False) -> dict:
    w = await db.fetchrow(f"select * from public.official_project_work_packages where id=$1::uuid {'for update' if lock else ''}", wp_id)
    if not w:
        raise HTTPException(404, "Work package not found")
    return _row(w)


@router.post("/official/work-packages/{wp_id}/status")
async def work_package_status(wp_id: UUID, payload: StatusInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _manage(db, actor)
    w = await _work_package(db, wp_id, lock=True)
    if payload.status not in ("open", "in_progress", "completed", "canceled"):
        raise HTTPException(422, "Unknown work package status")
    await _update(db, "update public.official_project_work_packages set status=$2 where id=$1::uuid", wp_id, payload.status)
    if payload.status in ("completed", "canceled"):
        await db.execute("""update public.workforce_allocations set status=case when status='invited' then 'withdrawn' when status='accepted' then 'withdrawn' else 'released' end
          where work_package_id=$1::uuid and status in ('invited','accepted','active')""", wp_id)
    await _event(db, actor, w["project_id"], f"official.work_package.{payload.status}", "work_package", str(wp_id), {"reason": payload.reason[:500]})
    return {"id": str(wp_id), "status": payload.status}


@router.get("/official/work-packages/{wp_id}/eligible")
async def eligible(wp_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _manage(db, actor)
    data = _loads(await db.fetchval("select public.official_eligible_freelancers($1::uuid)", wp_id), None)
    if data is None:
        raise HTTPException(404, "Work package not found")
    return {"items": data}


@router.post("/official/work-packages/{wp_id}/allocations", status_code=201)
async def invite(wp_id: UUID, payload: AllocationInput, _rate=Depends(rate_limit("official.allocation", 300, 3600)),
                 actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _manage(db, actor)
    w = await _work_package(db, wp_id)
    p = await _project(db, w["project_id"])
    expires = datetime.now(timezone.utc) + timedelta(days=payload.expires_in_days) - timedelta(seconds=5)
    try:
        async with db.transaction():
            aid = await db.fetchval("""insert into public.workforce_allocations(project_id,work_package_id,freelancer_user_id,listing_id,role_id,capacity_units,capacity_period,
              message,replaces_allocation_id,invited_by,expires_at) values($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5,$6,$7,$8,$9::uuid,$10::uuid,$11) returning id::text""",
              p["id"], wp_id, payload.freelancer_user_id, payload.listing_id, w["role_id"], payload.capacity_units, payload.capacity_period, payload.message.strip(),
              payload.replaces_allocation_id, actor.user_id, expires)
            if payload.replaces_allocation_id:
                await db.execute("update public.workforce_allocations set status='replaced' where id=$1::uuid and status='active'", payload.replaces_allocation_id)
    except (asyncpg.CheckViolationError, asyncpg.RaiseError, asyncpg.InsufficientPrivilegeError, asyncpg.UniqueViolationError) as exc:
        raise _db_error(exc) from exc
    await _event(db, actor, p["id"], "official.allocation.invited", "allocation", aid, {"work_package": w["code"], "capacity": payload.capacity_units})
    # Official EgvoX: localized in-app notification plus an email to the freelancer; the outcome is recorded, never assumed.
    delivery = await notify_allocation(db, actor, aid, "invited")
    return {"id": aid, "status": "invited", "expires_at": expires, **delivery}


@router.post("/official/allocations/{allocation_id}/status")
async def allocation_status(allocation_id: UUID, payload: StatusInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _manage(db, actor)
    a = await db.fetchrow("select id::text,project_id::text,freelancer_user_id::text,status from public.workforce_allocations where id=$1::uuid for update", allocation_id)
    if not a:
        raise HTTPException(404, "Allocation not found")
    if payload.status not in ("active", "released", "withdrawn", "expired"):
        raise HTTPException(422, "Unknown allocation status")
    await _update(db, "update public.workforce_allocations set status=$2,response_reason=coalesce(response_reason,$3) where id=$1::uuid", allocation_id, payload.status,
                  payload.reason.strip() or None)
    await _event(db, actor, a["project_id"], f"official.allocation.{payload.status}", "allocation", str(allocation_id), {"reason": payload.reason[:500]})
    delivery = {"email": []}
    if payload.status in ("released", "withdrawn"):
        delivery = await notify_allocation(db, actor, str(allocation_id), payload.status, payload.reason.strip())
    return {"id": str(allocation_id), "status": payload.status, **delivery}


@router.post("/official/milestones/{milestone_id}/status")
async def milestone_status(milestone_id: UUID, payload: StatusInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _manage(db, actor)
    m = await db.fetchrow("select id::text,project_id::text,sequence,title,status from public.official_project_milestones where id=$1::uuid for update", milestone_id)
    if not m:
        raise HTTPException(404, "Milestone not found")
    if payload.status not in ("in_progress", "ready_for_review", "blocked"):
        raise HTTPException(422, "Unknown milestone status")
    await _update(db, "update public.official_project_milestones set status=$2,status_reason=$3 where id=$1::uuid", milestone_id, payload.status, payload.reason.strip() or None)
    await _event(db, actor, m["project_id"], f"official.milestone.{payload.status}", "milestone", str(milestone_id), {"sequence": m["sequence"]})
    if payload.status == "ready_for_review":
        p = await _project(db, m["project_id"])
        await _notify(db, actor, await _enterprise_owners(db, p["request_id"]), "official.milestone.ready", "Milestone ready for review",
                      f"{p['code']}: milestone {m['sequence']} ({m['title']}) is ready for review.", "official_project", p["id"])
    return {"id": str(milestone_id), "status": payload.status}


@router.get("/official/dashboard")
async def pm_dashboard(actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    """Project manager dashboard: portfolio status, capacity gaps, pending invitations, overdue work and blocked gates."""
    if not (await _has(db, "official_project.manage") or await _has(db, "official_project.read")):
        raise HTTPException(403, "Not allowed")
    if await _has(db, "official_project.manage"):
        await _manage(db, actor)
    counts = {r["status"]: r["n"] for r in await db.fetch("select status,count(*)::int n from public.official_projects group by status")}
    gaps = [_row(r) for r in await db.fetch("""select p.code project_code,p.id project_id,w.id,w.code,w.title,w.role_id,w.required_capacity,w.capacity_period,w.status,w.due_date,
      coalesce((select sum(a.capacity_units) from public.workforce_allocations a where a.work_package_id=w.id and a.status in ('accepted','active')),0)::int confirmed_capacity
      from public.official_project_work_packages w join public.official_projects p on p.id=w.project_id
      where p.status in ('planning','active') and w.status in ('draft','open','in_progress') order by w.due_date nulls last limit 200""")]
    gaps = [g for g in gaps if g["confirmed_capacity"] < g["required_capacity"]]
    row = await db.fetchrow("""select (select count(*) from public.workforce_allocations where status='invited' and expires_at>now())::int pending_invitations,
      (select count(*) from public.workforce_allocations where status='invited' and expires_at<=now())::int lapsed_invitations,
      (select count(*) from public.official_project_work_packages w join public.official_projects p on p.id=w.project_id
         where p.status='active' and w.status not in ('completed','canceled') and w.due_date<current_date)::int overdue_work_packages,
      (select count(*) from public.official_project_milestones m join public.official_projects p on p.id=m.project_id where p.status in ('planning','active') and m.status='blocked')::int blocked_milestones,
      (select count(*) from public.enterprise_contracts c where c.status='signed' and not exists(select 1 from public.official_projects p where p.contract_id=c.id))::int contracts_ready""")
    return {"projects": counts, "capacity_gaps": gaps, **dict(row)}


# ------------------------------------------------------------------------------------------------- freelancer
@router.get("/freelancer/allocations")
async def my_allocations(actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    rows = await db.fetch("""select a.id,a.status,a.capacity_units,a.capacity_period,a.message,a.expires_at,a.created_at,a.role_id,p.code project_code,p.title project_title,
      p.status project_status,w.code work_package_code,w.title work_package_title,w.scope,w.due_date,w.target_locations,w.acceptance_criteria
      from public.workforce_allocations a join public.official_projects p on p.id=a.project_id join public.official_project_work_packages w on w.id=a.work_package_id
      where a.freelancer_user_id=$1::uuid order by a.created_at desc limit 200""", actor.user_id)
    return {"items": [_row(r) for r in rows],
            "notice": "Official EgvoX invitations are non-binding capacity confirmations; a funded engagement follows separately."}


@router.post("/freelancer/allocations/{allocation_id}/respond")
async def respond(allocation_id: UUID, payload: RespondInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "freelancer.allocation.respond")
    a = await db.fetchrow("""select a.id::text,a.project_id::text,a.status,a.freelancer_user_id::text,a.invited_by::text,p.code,p.project_manager_user_id::text pm
      from public.workforce_allocations a join public.official_projects p on p.id=a.project_id where a.id=$1::uuid for update of a""", allocation_id)
    if not a or a["freelancer_user_id"] != actor.user_id:
        raise HTTPException(404, "Allocation not found")
    if a["status"] != "invited":
        raise HTTPException(409, "This invitation was already answered")
    await _update(db, "update public.workforce_allocations set status=$2,response_reason=$3 where id=$1::uuid", allocation_id, payload.decision, payload.reason.strip() or None)
    await _event(db, actor, a["project_id"], f"official.allocation.{payload.decision}", "allocation", str(allocation_id))
    delivery = await notify_allocation(db, actor, str(allocation_id), payload.decision, payload.reason.strip())
    return {"id": str(allocation_id), "status": payload.decision, **delivery}


# ------------------------------------------------------------------------------------------------- enterprise
@router.get("/enterprise/organizations/{organization_id}/projects")
async def enterprise_projects(organization_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "enterprise.project.read", str(organization_id))
    rows = await db.fetch("""select p.id,p.code,p.title,p.status,p.currency,p.budget_minor,p.start_date,p.end_date,
      (select count(*) from public.official_project_milestones m where m.project_id=p.id)::int milestones,
      (select count(*) from public.official_project_milestones m where m.project_id=p.id and m.status in ('ready_for_review','accepted'))::int milestones_ready,
      coalesce((select sum(w.required_capacity) from public.official_project_work_packages w where w.project_id=p.id and w.status<>'canceled'),0)::int required_capacity,
      public.official_capacity_summary(p.id) capacity
      from public.official_projects p where p.organization_id=$1::uuid order by p.created_at desc""", organization_id)
    items = []
    for r in rows:
        d = _row(r)
        cap = _loads(d.pop("capacity"), {}) or {}
        d["confirmed_capacity"] = sum(int(v.get("confirmed", 0)) for v in cap.values())
        items.append(d)
    return {"items": items}
