"""Phase 11 — Data QA & Acceptance (Master PRD §9, §12.3, §21.8, §21.10, Scenario F).

The contributor submits current, technically validated file versions of a funded Work Order as a review batch against a
milestone. Automated technical checks compare probed metadata with the bound capture specification version. A reviewer
with an independent, conflict-checked assignment records one immutable decision per file (accepted / rework / rejected)
with reason codes, criteria results and evidence; rework is bounded by the Work Order revision limit. Finalizing a batch
writes immutable acceptance evidence and releases the payable for accepted units from committed recruiter funds into the
freelancer payable through the append-only ledger (partial acceptance never waits for rework, rejection or disputes).
Disputes follow opened → evidence_requested → under_review → decision_proposed → accepted_by_parties/appealed → resolved,
with one appeal decided by a different reviewer and compensating ledger adjustments.
"""
from __future__ import annotations

import json
from datetime import datetime, timezone
from typing import Any, Literal
from uuid import UUID, uuid4

import asyncpg
from fastapi import APIRouter, Depends, Header, HTTPException, Request
from fastapi.responses import JSONResponse
from pydantic import BaseModel, ConfigDict, Field, model_validator

from domains.contracts.api.router import _remember, _replay, _require_key
from domains.discovery.api.router import _loads
from domains.payments import ledger
from domains.qa.rules import batch_release, evidence_manifest, reversal, technical_checks, unit_basis, units_milli
from shared.security import Actor, db_connection, rate_limit, require_actor, require_permission

router = APIRouter(tags=["data QA and acceptance"])
FUNDED = ("funding_confirmed", "active")
OPEN_REVIEW = ("submitted", "in_review")
ACTIVE_ASSIGNMENT = ("assigned", "reviewing")
DISPUTE_STAFF = ("assigned_to", "decided_by")


# --------------------------------------------------------------------------------------------------- contracts
class ReasonCodeInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    code: str = Field(pattern=r"^[a-z0-9_]{3,60}$")
    layer: Literal["technical", "specification", "content", "privacy", "metadata"]
    label_en: str = Field(min_length=3, max_length=160)
    label_id: str = Field(min_length=3, max_length=160)
    decisions: list[Literal["rework", "rejected"]] = Field(min_length=1, max_length=2)
    sort_order: int = Field(default=0, ge=-10000, le=10000)


class ReasonCodeUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")
    status: Literal["active", "inactive"] | None = None
    label_en: str | None = Field(default=None, min_length=3, max_length=160)
    label_id: str | None = Field(default=None, min_length=3, max_length=160)


class ReviewInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    milestone_id: UUID
    media_file_ids: list[UUID] = Field(min_length=1, max_length=200)


class AssignmentInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    reviewer_type: Literal["vendor_reviewer", "platform_qa", "qa_specialist"]
    reviewer_user_id: UUID | None = None  # platform QA assigned by QA operations
    qa_work_order_id: UUID | None = None  # QA Specialist Work Order (vendor assigns)

    @model_validator(mode="after")
    def specialist(self):
        if (self.reviewer_type == "qa_specialist") != (self.qa_work_order_id is not None):
            raise ValueError("qa_work_order_id is required for (and only for) QA Specialist assignments")
        return self


class ReleaseInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    reason: str = Field(min_length=5, max_length=500)


class CriterionResult(BaseModel):
    model_config = ConfigDict(extra="forbid")
    criterion: str = Field(min_length=1, max_length=500)
    result: Literal["pass", "fail", "not_applicable"]


class EvidenceMark(BaseModel):
    model_config = ConfigDict(extra="forbid")
    at_ms: int | None = Field(default=None, ge=0, le=86_400_000)
    note: str = Field(min_length=3, max_length=500)


class DecisionInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    item_id: UUID
    decision: Literal["accepted", "rework", "rejected"]
    reason_codes: list[str] = Field(default_factory=list, max_length=10)
    notes: str = Field(default="", max_length=4000)
    criteria_results: list[CriterionResult] = Field(max_length=50)
    evidence: list[EvidenceMark] = Field(default_factory=list, max_length=50)
    tolerance_note: str | None = Field(default=None, min_length=10, max_length=2000)

    @model_validator(mode="after")
    def reasons(self):
        if self.decision == "accepted":
            if self.reason_codes:
                raise ValueError("Accepted decisions carry no rejection reason codes")
            if any(c.result == "fail" for c in self.criteria_results) and not self.tolerance_note:
                raise ValueError("Accepting with a failed criterion needs a documented tolerance")
        else:
            if not self.reason_codes:
                raise ValueError("Rework and rejection need at least one reason code")
            if len(self.notes.strip()) < 10:
                raise ValueError("Rework and rejection need evidence notes (at least 10 characters)")
        return self


EvidenceRefType = Literal["media_version", "qa_decision", "document_sha256"]


class EvidenceRef(BaseModel):
    model_config = ConfigDict(extra="forbid")
    type: EvidenceRefType
    value: str = Field(min_length=3, max_length=100)


class DisputeInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    review_id: UUID
    category: Literal["rejection", "rework_request", "acceptance", "review_delay", "other"]
    claim: str = Field(min_length=20, max_length=4000)
    item_ids: list[UUID] = Field(default_factory=list, max_length=200)
    evidence_refs: list[EvidenceRef] = Field(default_factory=list, max_length=20)


class DisputeEvidenceInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    statement: str = Field(min_length=10, max_length=4000)
    evidence_refs: list[EvidenceRef] = Field(default_factory=list, max_length=20)


class DisputeResponseInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    action: Literal["accept", "appeal"]
    statement: str = Field(default="", max_length=4000)

    @model_validator(mode="after")
    def appeal_reason(self):
        if self.action == "appeal" and len(self.statement.strip()) < 20:
            raise ValueError("An appeal needs a statement of at least 20 characters")
        return self


class DisputeAssignInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    assignee_user_id: UUID | None = None


class DisputeRequestEvidence(BaseModel):
    model_config = ConfigDict(extra="forbid")
    statement: str = Field(min_length=10, max_length=4000)


class DisputeDecisionInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    outcome: Literal["upheld", "overturned", "partially_overturned"]
    rationale: str = Field(min_length=20, max_length=4000)
    item_ids: list[UUID] = Field(default_factory=list, max_length=200)

    @model_validator(mode="after")
    def items(self):
        if self.outcome == "upheld" and self.item_ids:
            raise ValueError("An upheld decision changes no items")
        if self.outcome != "upheld" and not self.item_ids:
            raise ValueError("Overturning decisions must name the affected items")
        return self


# ----------------------------------------------------------------------------------------------------- helpers
def _row(r) -> dict[str, Any]:
    out: dict[str, Any] = {}
    for k, v in dict(r).items():
        if isinstance(v, UUID):
            v = str(v)
        elif isinstance(v, list) and v and isinstance(v[0], UUID):
            v = [str(x) for x in v]
        elif k in ("currency",) and isinstance(v, str):
            v = v.strip()
        elif k in ("technical_results", "criteria_results", "evidence", "evidence_refs", "conflict_checks", "fields") and isinstance(v, str):
            v = _loads(v, [])
        out[k] = v
    return out


async def _has(db, permission: str, org_id: str | None = None) -> bool:
    return bool(await db.fetchval("select public.has_permission($1,$2::uuid)", permission, org_id))


async def _audit(db, actor: Actor, action: str, target_type: str, target_id: str, metadata: dict | None = None) -> None:
    await db.execute("insert into public.qa_audit_events(actor_user_id,action,target_type,target_id,metadata) values($1::uuid,$2,$3,$4,$5::jsonb)",
                     actor.user_id, action, target_type, target_id, json.dumps(metadata or {}, default=str))


async def _notify(db, actor: Actor, recipient: str | None, event: str, title: str, body: str, resource_type: str, resource_id: str) -> None:
    if not recipient or recipient == actor.user_id:
        return
    await db.execute("""insert into public.notifications(recipient_user_id,event_type,title,body,resource_type,resource_id,actor_user_id)
      values($1::uuid,$2,$3,$4,$5,$6::uuid,$7::uuid)""", recipient, event, title, body[:1000], resource_type, resource_id, actor.user_id)


async def _work_order(db, work_order_id, review_id=None) -> dict:
    """Work Order context. Parties read their rows directly; independent reviewers (platform QA, QA Specialists, dispute
    reviewers) receive the read-only QA subset through the qa_work_order_context definer function."""
    w = await db.fetchrow("""select w.id::text,w.code,w.status,w.organization_id::text,w.project_id::text,w.freelancer_user_id::text,w.currency,
      w.current_terms_version,o.created_by::text recruiter_user_id,t.terms,t.fee_snapshot,
      (select region from public.billing_profiles where organization_id=w.organization_id) region,
      coalesce((select jsonb_agg(jsonb_build_object('id',m.id,'sequence',m.sequence,'title',m.title,'due_at',m.due_at,'amount_minor',m.amount_minor,
        'currency',m.currency,'status',m.status) order by m.sequence) from public.work_order_milestones m
        where m.work_order_id=w.id and m.terms_version=w.current_terms_version),'[]'::jsonb) milestones
      from public.work_orders w join public.offers o on o.id=w.offer_id
      join public.work_order_term_versions t on t.work_order_id=w.id and t.version_number=w.current_terms_version where w.id=$1::uuid""", work_order_id)
    if w:
        out = dict(w)
    else:
        ctx = _loads(await db.fetchval("select public.qa_work_order_context($1::uuid,$2::uuid)", work_order_id, review_id), None)
        if not ctx:
            raise HTTPException(404, "Work Order not found")
        out = {k: (str(v) if v is not None and k.endswith("_id") else v) for k, v in ctx.items()}
    if w and not out["region"]:  # the contributor cannot read the billing profile that a release needs
        out["region"] = (_loads(await db.fetchval("select public.qa_work_order_context($1::uuid,$2::uuid)", work_order_id, review_id), None) or {}).get("region")
    out["currency"] = out["currency"].strip()
    out["terms"] = _loads(out["terms"], {})
    out["fee_snapshot"] = _loads(out["fee_snapshot"], {})
    out["milestones"] = _loads(out.get("milestones"), [])
    return out


async def _review_spec(db, review: dict) -> dict | None:
    ctx = _loads(await db.fetchval("select public.qa_work_order_context($1::uuid,$2::uuid)", review["work_order_id"], review["id"]), None)
    spec = (ctx or {}).get("specification")
    if spec:
        spec["fields"] = _loads(spec.get("fields"), {})
    return spec


async def _party(db, actor: Actor, wo: dict) -> str | None:
    if wo["freelancer_user_id"] == actor.user_id:
        return "contributor"
    if await _has(db, "vendor.work_order.read", wo["organization_id"]):
        return "organization"
    for perm in ("qa.review", "qa.operations.manage", "dispute.manage", "finance.payments.read"):
        if await _has(db, perm):
            return "platform"
    return None


async def _require_party(db, actor: Actor, wo: dict) -> str:
    party = await _party(db, actor, wo)
    if not party:
        # Privileged roles must also satisfy recent MFA; surface that instead of a bare 404 when it applies.
        if await db.fetchval("""select exists(select 1 from public.user_role_assignments u join public.roles r on r.id=u.role_id
            where u.user_id=$1::uuid and u.status='active' and r.scope='platform')""", actor.user_id):
            await require_permission(db, actor, "qa.review")
        raise HTTPException(404, "Work Order not found")
    return party


async def _review(db, review_id, lock: bool = False) -> dict:
    r = await db.fetchrow(f"select r.* from public.qa_reviews r where r.id=$1::uuid {'for update' if lock else ''}", review_id)
    if not r:
        raise HTTPException(404, "Review batch not found")
    return _row(r)


async def _active_assignment(db, review_id) -> dict | None:
    a = await db.fetchrow("""select id::text,reviewer_user_id::text,reviewer_type,qa_work_order_id::text,status,created_at from public.qa_assignments
      where review_id=$1::uuid and status in ('assigned','reviewing')""", review_id)
    return dict(a) if a else None


def _for_contributor(rows: list[dict] | dict, *staff: str) -> Any:
    """The contributor is a party to the review but does not learn which staff member reviewed or decided."""
    if isinstance(rows, list):
        return [_for_contributor(r, *staff) for r in rows]
    return {k: v for k, v in rows.items() if k not in staff}


def _key_hash_payload(model: BaseModel) -> dict:
    return model.model_dump(mode="json")


async def _lock_releases(db, work_order_id: str) -> None:
    """Amounts depend on what the Work Order already released, so its batches and disputes are priced one after the other."""
    await db.execute("select pg_advisory_xact_lock(hashtextextended('acceptance:'||$1::text,0))", str(work_order_id))


async def _released_totals(db, work_order_id: str) -> dict[str, int]:
    """Gross and units already allocated to this Work Order (released or awaiting release), net of reversals."""
    row = await db.fetchrow("""select
        coalesce(sum(case when direction='release' and payment_status in ('released','release_blocked') then gross_minor
                          when direction='reversal' and payment_status='reversed' then -gross_minor else 0 end),0)::bigint gross,
        coalesce(sum(case when direction<>'reversal' then units_milli when payment_status='reversed' then -units_milli else 0 end),0)::bigint units
      from public.acceptance_records where work_order_id=$1::uuid""", work_order_id)
    return {"gross": int(row["gross"]), "units": int(row["units"])}


async def _milestone_released(db, work_order_id: str, sequence: int) -> int:
    return int(await db.fetchval("""select coalesce(sum(case when direction='release' and payment_status in ('released','release_blocked') then gross_minor
        when direction='reversal' and payment_status='reversed' then -gross_minor else 0 end),0)::bigint
      from public.acceptance_records where work_order_id=$1::uuid and milestone_sequence=$2""", work_order_id, sequence))


def _milestone(wo: dict, sequence: int, fallback_id: str) -> tuple[str, int]:
    m = next((m for m in wo["milestones"] if int(m["sequence"]) == int(sequence)), None)
    return (str(m["id"]), int(m["amount_minor"])) if m else (fallback_id, 0)


async def _post_release(db, record_id: str, wo: dict, rel: dict[str, int], kind: str) -> tuple[str, str | None, str | None]:
    """Post the ledger transaction inside a savepoint. Returns (payment_status, ledger_tx_id, reason)."""
    if rel["gross_minor"] == 0:
        return "not_payable", None, None
    if wo["status"] not in FUNDED:
        return ("release_blocked" if kind == "release" else "not_payable"), None, "Work Order funding is not confirmed"
    region = wo.get("region")
    if not region:
        return ("release_blocked" if kind == "release" else "not_payable"), None, "Organization has no billing region"
    entries = (ledger.acceptance_release if kind == "release" else ledger.acceptance_reversal)(wo["organization_id"], wo["freelancer_user_id"], rel)
    try:
        async with db.transaction():
            tx = await ledger.post(db, region, wo["currency"], "milestone_acceptance" if kind == "release" else "compensation", "acceptance_record",
                                   record_id, f"acceptance:{record_id}", f"QA acceptance {kind} for {wo['code']}", entries)
    except (asyncpg.CheckViolationError, asyncpg.RaiseError, asyncpg.InvalidParameterValueError) as exc:
        reason = ("Committed recruiter funds do not cover this release" if kind == "release"
                  else "Freelancer payable no longer covers this reversal; finance must post a manual adjustment")
        return ("release_blocked" if kind == "release" else "not_payable"), None, f"{reason} ({type(exc).__name__})"
    return ("released" if kind == "release" else "reversed"), tx, None


async def _insert_record(db, actor: Actor, *, record_id: str, kind: str, review: dict, wo: dict, milestone_id: str, dispute_id: str | None,
                         accepted_ids: list[str], reversed_ids: list[str], counts: tuple[int, int, int], units: int, rel, evidence: dict) -> dict:
    manifest, digest = evidence_manifest(**evidence)
    relx = rel.as_dict()
    status, tx, reason = await _post_release(db, record_id, wo, relx, "release" if rel.direction != "reversal" else "reversal")
    reason = reason or rel.reason
    await db.execute("""insert into public.acceptance_records(id,kind,review_id,dispute_id,work_order_id,organization_id,contributor_user_id,milestone_id,
        milestone_sequence,accepted_item_ids,reversed_item_ids,accepted_count,rework_count,rejected_count,price_basis,units_milli,direction,currency,gross_minor,platform_fee_minor,
        platform_fee_payer,processing_fee_minor,admin_fee_minor,transaction_fee_minor,withholding_minor,recruiter_minor,net_minor,capped_minor,payment_status,
        payment_status_reason,ledger_transaction_id,evidence,evidence_sha256,created_by)
      values($1::uuid,$2,$3::uuid,$4::uuid,$5::uuid,$6::uuid,$7::uuid,$8::uuid,$34,$9::uuid[],$10::uuid[],$11,$12,$13,$14,$15,$16,$17,$18,$19,$20,$21,$22,$23,$24,
        $25,$26,$27,$28,$29,$30::uuid,$31::jsonb,$32,$33::uuid)""",
      record_id, kind, review["id"], dispute_id, wo["id"], wo["organization_id"], wo["freelancer_user_id"], milestone_id, accepted_ids, reversed_ids,
      counts[0], counts[1], counts[2], wo["terms"].get("price_basis", "fixed"), units, rel.direction, wo["currency"], rel.gross_minor, rel.platform_fee_minor,
      rel.platform_fee_payer, rel.processing_fee_minor, rel.admin_fee_minor, rel.transaction_fee_minor, rel.withholding_minor, rel.recruiter_minor,
      rel.net_minor, rel.capped_minor, status, (reason or None) and reason[:500], tx, json.dumps(manifest, default=str), digest, actor.user_id,
      int(review["milestone_sequence"]))
    return {"id": record_id, "payment_status": status, "payment_status_reason": reason, "gross_minor": rel.gross_minor, "net_minor": rel.net_minor,
            "direction": rel.direction, "evidence_sha256": digest, "ledger_transaction_id": tx}


def _validate_refs(refs: list[EvidenceRef]) -> list[dict]:
    out = []
    for ref in refs:
        if ref.type in ("media_version", "qa_decision"):
            try:
                UUID(ref.value)
            except ValueError as exc:
                raise HTTPException(422, f"{ref.type} evidence must reference an id") from exc
        elif not all(c in "0123456789abcdef" for c in ref.value) or len(ref.value) != 64:
            raise HTTPException(422, "document evidence must be a lowercase SHA-256 digest")
        out.append(ref.model_dump())
    return out


async def _check_refs_belong(db, refs: list[dict], work_order_id: str) -> None:
    for ref in refs:
        if ref["type"] == "media_version" and not await db.fetchval("""select exists(select 1 from public.media_file_versions v
            join public.media_files f on f.id=v.media_file_id where v.id=$1::uuid and f.work_order_id=$2::uuid)""", ref["value"], work_order_id):
            raise HTTPException(422, "Evidence media must belong to this Work Order")
        if ref["type"] == "qa_decision" and not await db.fetchval("""select exists(select 1 from public.qa_decisions d join public.qa_reviews r
            on r.id=d.review_id where d.id=$1::uuid and r.work_order_id=$2::uuid)""", ref["value"], work_order_id):
            raise HTTPException(422, "Evidence decisions must belong to this Work Order")


# ------------------------------------------------------------------------------------------------- reason codes
@router.get("/qa/reason-codes")
async def list_reason_codes(include_inactive: bool = False, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    rows = await db.fetch(f"""select code,layer,label_en,label_id,
      case when code='dispute_decision' then '{{}}'::text[] else decisions end decisions,status,sort_order from public.qa_reason_codes
      {'' if include_inactive else "where status='active' or code='dispute_decision'"} order by sort_order,code""")
    return {"items": [dict(r) for r in rows]}


@router.post("/admin/qa/reason-codes", status_code=201)
async def create_reason_code(payload: ReasonCodeInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "qa.operations.manage")
    try:
        await db.execute("""insert into public.qa_reason_codes(code,layer,label_en,label_id,decisions,sort_order,created_by)
          values($1,$2,$3,$4,$5::text[],$6,$7::uuid)""", payload.code, payload.layer, payload.label_en.strip(), payload.label_id.strip(),
          sorted(set(payload.decisions)), payload.sort_order, actor.user_id)
    except asyncpg.UniqueViolationError as exc:
        raise HTTPException(409, "Reason code already exists") from exc
    await _audit(db, actor, "qa.reason_code_created", "qa_reason_code", payload.code, payload.model_dump())
    return {"code": payload.code}


@router.patch("/admin/qa/reason-codes/{code}")
async def update_reason_code(code: str, payload: ReasonCodeUpdate, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "qa.operations.manage")
    changes = payload.model_dump(exclude_none=True)
    if not changes:
        raise HTTPException(422, "Nothing to change")
    row = await db.fetchrow("""update public.qa_reason_codes set status=coalesce($2,status),label_en=coalesce($3,label_en),label_id=coalesce($4,label_id),
      updated_at=now() where code=$1 returning code,status""", code, changes.get("status"), changes.get("label_en"), changes.get("label_id"))
    if not row:
        raise HTTPException(404, "Reason code not found")
    await _audit(db, actor, "qa.reason_code_updated", "qa_reason_code", code, changes)
    return dict(row)


# --------------------------------------------------------------------------------------------- Work Order view
async def _reviews_for(db, where: str, *args) -> list[dict]:
    reviews = [_row(r) for r in await db.fetch(f"""select r.id,r.work_order_id,r.work_order_code,r.milestone_id,r.milestone_sequence,r.status,
      r.binding_version,r.spec_version_id,r.revision_limit,r.review_due_at,r.submitted_at,r.finalized_at,
      (r.status in ('submitted','in_review') and r.review_due_at<now()) overdue,
      (select count(*) from public.qa_review_items i where i.review_id=r.id and i.active)::int items,
      (select count(*) from public.qa_review_items i where i.review_id=r.id and i.active and i.status='pending')::int pending,
      (select count(*) from public.qa_review_items i where i.review_id=r.id and i.status='accepted')::int accepted,
      (select count(*) from public.qa_review_items i where i.review_id=r.id and i.status='rework')::int rework,
      (select count(*) from public.qa_review_items i where i.review_id=r.id and i.status='rejected')::int rejected,
      (select a.reviewer_type from public.qa_assignments a where a.review_id=r.id and a.status in ('assigned','reviewing')) reviewer_type,
      (select a.reviewer_user_id=$1::uuid from public.qa_assignments a where a.review_id=r.id and a.status in ('assigned','reviewing')) assigned_to_me
      from public.qa_reviews r where {where} order by r.submitted_at desc limit 200""", *args)]
    return reviews


@router.get("/work-orders/{work_order_id}/qa")
async def work_order_qa(work_order_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    wo = await _work_order(db, work_order_id)
    party = await _require_party(db, actor, wo)
    terms = wo["terms"]
    milestones = [dict(m) for m in wo["milestones"]]
    for m in milestones:
        m["released_minor"] = await _milestone_released(db, wo["id"], m["sequence"])
    reviews = await _reviews_for(db, "r.work_order_id=$2::uuid", actor.user_id, work_order_id)
    records = [_row(r) for r in await db.fetch("""select id,kind,review_id,dispute_id,milestone_id,accepted_count,rework_count,rejected_count,price_basis,
      units_milli,direction,currency,gross_minor,net_minor,recruiter_minor,platform_fee_minor,admin_fee_minor,transaction_fee_minor,processing_fee_minor,
      withholding_minor,capped_minor,payment_status,payment_status_reason,evidence_sha256,created_at from public.acceptance_records
      where work_order_id=$1::uuid order by created_at desc""", work_order_id)]
    disputes = [_row(d) for d in await db.fetch("""select id,review_id,opener_role,category,status,decision_outcome,appeal_count,created_at,resolved_at
      from public.disputes where work_order_id=$1::uuid order by created_at desc""", work_order_id)]
    eligible: list[dict] = []
    if party == "contributor":
        eligible = [_row(r) for r in await db.fetch("""select f.id media_file_id,f.title,v.id version_id,v.version,v.duration_ms,v.width,v.height,v.frame_rate,
          public.qa_reworks_used(f.id) reworks_used
          from public.media_files f join public.media_file_versions v on v.media_file_id=f.id and v.version=f.current_version
          where f.work_order_id=$1::uuid and v.status='human_review'
            and public.capture_review_ready(f.id)
            and not exists(select 1 from public.qa_review_items i where i.version_id=v.id and i.active) order by v.uploaded_at""", work_order_id)]
    totals = await _released_totals(db, wo["id"])
    snapshot = wo["fee_snapshot"]
    return {"work_order": {"id": wo["id"], "code": wo["code"], "status": wo["status"], "currency": wo["currency"]}, "viewer_role": party,
            "terms": {"price_basis": terms.get("price_basis"), "volume": terms.get("volume"), "units": terms.get("units"),
                      "freelancer_gross_minor": terms.get("freelancer_gross_minor"), "revision_limit": terms.get("revision_limit"),
                      "acceptance_criteria": terms.get("acceptance_criteria", []), "review_sla_hours": terms.get("review_sla_hours") or terms.get("sla_response_hours"),
                      "unit_basis": unit_basis(terms.get("price_basis", "fixed"))},
            "fee_snapshot": {k: snapshot.get(k) for k in ("platform_fee_payer", "commission_policy_version")},
            "milestones": milestones, "reviews": reviews, "acceptance_records": records, "disputes": disputes, "eligible_files": eligible,
            "totals": {"allocated_gross_minor": totals["gross"], "accepted_units_milli": totals["units"],
                       "released_net_minor": sum(r["net_minor"] for r in records if r["payment_status"] == "released")
                       - sum(r["net_minor"] for r in records if r["payment_status"] == "reversed")}}


# --------------------------------------------------------------------------------------------------- submission
@router.post("/work-orders/{work_order_id}/qa/reviews", status_code=201)
async def submit_review(work_order_id: UUID, payload: ReviewInput, idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
                        _rate=Depends(rate_limit("qa.submit", 60, 3600)), actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    key = _require_key(idempotency_key)
    replay = await _replay(db, actor, "qa.review.submit", str(work_order_id), key, _key_hash_payload(payload))
    if replay:
        return replay
    wo = await _work_order(db, work_order_id)
    if wo["freelancer_user_id"] != actor.user_id:
        raise HTTPException(404, "Work Order not found")
    await require_permission(db, actor, "freelancer.work_order.read")
    if wo["status"] not in FUNDED:
        raise HTTPException(409, "Submissions open only on funded Work Orders")
    binding = await db.fetchrow("""select b.binding_version,b.spec_version_id::text,v.fields from public.work_order_capture_bindings b
      join public.capture_specification_versions v on v.id=b.spec_version_id where b.work_order_id=$1::uuid order by b.binding_version desc limit 1""", work_order_id)
    if not binding:
        raise HTTPException(409, "No capture specification is bound to this Work Order")
    if not await db.fetchval("""select exists(select 1 from public.capture_acknowledgements where work_order_id=$1::uuid and binding_version=$2
        and contributor_user_id=$3::uuid)""", work_order_id, binding["binding_version"], actor.user_id):
        raise HTTPException(409, "Acknowledge the current capture specification before submitting")
    milestone = await db.fetchrow("""select id::text,sequence,terms_version from public.work_order_milestones where id=$1::uuid and work_order_id=$2::uuid
      and terms_version=$3 and status='pending'""", payload.milestone_id, work_order_id, wo["current_terms_version"])
    if not milestone:
        raise HTTPException(422, "Choose a milestone of the current Work Order terms")
    ids = list(dict.fromkeys(str(i) for i in payload.media_file_ids))
    files = await db.fetch("""select f.id::text media_file_id,v.id::text version_id,v.status,v.mime_type,v.video_codec,v.audio_codec,v.duration_ms,v.width,v.height,
      v.frame_rate::float frame_rate,exists(select 1 from public.qa_review_items i where i.version_id=v.id and i.active)
        or not public.capture_review_ready(f.id) in_review
      from public.media_files f join public.media_file_versions v on v.media_file_id=f.id and v.version=f.current_version
      where f.work_order_id=$1::uuid and f.freelancer_user_id=$2::uuid and f.id=any($3::uuid[])""", work_order_id, actor.user_id, ids)
    if len(files) != len(ids):
        raise HTTPException(422, "Every file must belong to this Work Order")
    bad = [f["media_file_id"] for f in files if f["status"] != "human_review" or f["in_review"]]
    if bad:
        raise HTTPException(409, f"Only technically validated files that are not already in review can be submitted ({len(bad)} not eligible)")
    terms = wo["terms"]
    sla_hours = int(terms.get("review_sla_hours") or terms.get("sla_response_hours") or 72)
    revision_limit = int(terms.get("revision_limit", 0))
    review_id = await db.fetchval("""insert into public.qa_reviews(work_order_id,work_order_code,organization_id,contributor_user_id,milestone_id,milestone_sequence,
        terms_version,binding_version,spec_version_id,revision_limit,review_due_at)
      values($1::uuid,$11,$2::uuid,$3::uuid,$4::uuid,$5,$6,$7,$8::uuid,$9,now()+$10::int*interval '1 hour')
      returning id::text""", work_order_id, wo["organization_id"], actor.user_id, milestone["id"], milestone["sequence"], milestone["terms_version"],
      binding["binding_version"], binding["spec_version_id"], revision_limit, max(1, sla_hours), wo["code"])
    fields = _loads(binding["fields"], {})
    summary = {"pass": 0, "warning": 0, "fail": 0}
    for f in files:
        outcome, results = technical_checks(fields, dict(f))
        summary[outcome] += 1
        await db.execute("""insert into public.qa_review_items(review_id,media_file_id,version_id,technical_outcome,technical_results)
          values($1::uuid,$2::uuid,$3::uuid,$4,$5::jsonb)""", review_id, f["media_file_id"], f["version_id"], outcome, json.dumps(results))
    await _audit(db, actor, "qa.review_submitted", "qa_review", review_id, {"files": len(files), "technical": summary})
    await _notify(db, actor, wo["recruiter_user_id"], "qa.review_submitted", "Submission ready for QA",
                  f"{len(files)} file(s) were submitted for review on {wo['code']}.", "work_order", wo["id"])
    response = {"id": review_id, "status": "submitted", "items": len(files), "technical": summary}
    await _remember(db, actor, "qa.review.submit", str(work_order_id), key, _key_hash_payload(payload), response)
    return response


@router.post("/qa/reviews/{review_id}/withdraw")
async def withdraw_review(review_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    r = await _review(db, review_id, lock=True)
    if r["contributor_user_id"] != actor.user_id:
        raise HTTPException(404, "Review batch not found")
    if r["status"] != "submitted" or await db.fetchval("select exists(select 1 from public.qa_decisions where review_id=$1::uuid)", review_id):
        raise HTTPException(409, "Only batches without decisions can be withdrawn")
    await db.execute("update public.qa_review_items set active=false where review_id=$1::uuid and status='pending'", review_id)
    await db.execute("update public.qa_assignments set status='released',release_reason='Batch withdrawn by the contributor' where review_id=$1::uuid and status in ('assigned','reviewing')", review_id)
    await db.execute("update public.qa_reviews set status='withdrawn' where id=$1::uuid", review_id)
    await _audit(db, actor, "qa.review_withdrawn", "qa_review", str(review_id))
    return {"id": str(review_id), "status": "withdrawn"}


# ------------------------------------------------------------------------------------------------------- queues
@router.get("/qa/queues")
async def qa_queues(scope: Literal["platform", "vendor", "specialist"] = "platform", organization_id: UUID | None = None,
                    status: Literal["open", "finalized", "all"] = "open", actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    state = {"open": "r.status in ('submitted','in_review')", "finalized": "r.status='finalized'", "all": "r.status<>'withdrawn'"}[status]
    if scope == "platform":
        await require_permission(db, actor, "qa.review")
        items = await _reviews_for(db, state, actor.user_id)
    elif scope == "vendor":
        if not organization_id:
            raise HTTPException(422, "organization_id is required for the vendor queue")
        await require_permission(db, actor, "vendor.qa.manage", str(organization_id))
        items = await _reviews_for(db, f"{state} and r.organization_id=$2::uuid", actor.user_id, organization_id)
    else:
        await require_permission(db, actor, "freelancer.qa.review")
        items = await _reviews_for(db, f"{state} and exists(select 1 from public.qa_assignments a where a.review_id=r.id and a.reviewer_user_id=$1::uuid)",
                                   actor.user_id)
    items.sort(key=lambda x: (not x["overdue"], x["review_due_at"]))
    return {"scope": scope, "items": items,
            "summary": {"open": sum(1 for i in items if i["status"] in OPEN_REVIEW), "overdue": sum(1 for i in items if i["overdue"]),
                        "unassigned": sum(1 for i in items if i["status"] in OPEN_REVIEW and not i["reviewer_type"])}}


# -------------------------------------------------------------------------------------------------- assignments
async def _conflict_checks(db, review: dict, reviewer: str, reviewer_type: str, qa_wo: str | None) -> list[dict]:
    checks = [{"check": "not_contributor", "passed": reviewer != review["contributor_user_id"]}]
    member = bool(await db.fetchval("""select exists(select 1 from public.organization_members where user_id=$1::uuid and organization_id=$2::uuid
      and status='active')""", reviewer, review["organization_id"]))
    if reviewer_type == "vendor_reviewer":
        checks.append({"check": "organization_member", "passed": member})
    else:
        checks.append({"check": "independent_of_organization", "passed": not member})
    if reviewer_type == "qa_specialist":
        project = await db.fetchval("select project_id::text from public.work_orders where id=$1::uuid", review["work_order_id"])
        checks.append({"check": "funded_qa_work_order", "passed": bool(await db.fetchval("""select exists(select 1 from public.work_orders w
          join public.offers o on o.id=w.offer_id join public.service_listings l on l.id=o.listing_id where w.id=$1::uuid and w.freelancer_user_id=$2::uuid
          and l.role_id='freelancer_qa_specialist' and w.organization_id=$3::uuid and w.project_id=$4::uuid and w.status in ('funding_confirmed','active'))""",
          qa_wo, reviewer, review["organization_id"], project))})
        checks.append({"check": "no_declared_conflict", "passed": not await db.fetchval("""select exists(select 1 from public.freelancer_conflict_declarations
          where user_id=$1::uuid and status='active' and (organization_id=$2::uuid or project_id=$3::uuid))""", reviewer, review["organization_id"], project)})
        checks.append({"check": "no_contribution_to_project", "passed": not await db.fetchval("""select exists(select 1 from public.media_files f
          join public.work_orders w on w.id=f.work_order_id where f.freelancer_user_id=$1::uuid and w.project_id=$2::uuid)""", reviewer, project)})
    return checks


@router.post("/qa/reviews/{review_id}/assignments", status_code=201)
async def assign_reviewer(review_id: UUID, payload: AssignmentInput, request: Request, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    review = await _review(db, review_id, lock=True)
    if review["status"] not in OPEN_REVIEW:
        raise HTTPException(409, "Only open batches can be assigned")
    if await _active_assignment(db, review_id):
        raise HTTPException(409, "This batch already has an active reviewer; release it first")
    qa_wo = str(payload.qa_work_order_id) if payload.qa_work_order_id else None
    if payload.reviewer_type == "vendor_reviewer":
        await require_permission(db, actor, "vendor.qa.manage", review["organization_id"])
        reviewer = actor.user_id
    elif payload.reviewer_type == "platform_qa":
        if payload.reviewer_user_id and str(payload.reviewer_user_id) != actor.user_id:
            await require_permission(db, actor, "qa.operations.manage")
            reviewer = str(payload.reviewer_user_id)
        else:
            await require_permission(db, actor, "qa.review")
            reviewer = actor.user_id
    else:
        await require_permission(db, actor, "vendor.qa.manage", review["organization_id"])
        reviewer = await db.fetchval("select freelancer_user_id::text from public.work_orders where id=$1::uuid", qa_wo)
        if not reviewer:
            raise HTTPException(422, "QA Specialist Work Order not found")
    checks = await _conflict_checks(db, review, reviewer, payload.reviewer_type, qa_wo)
    try:
        async with db.transaction():
            assignment_id = await db.fetchval("""insert into public.qa_assignments(review_id,reviewer_user_id,reviewer_type,qa_work_order_id,status,conflict_checks,assigned_by)
              values($1::uuid,$2::uuid,$3,$4::uuid,'assigned',$5::jsonb,$6::uuid) returning id::text""", review_id, reviewer, payload.reviewer_type, qa_wo,
              json.dumps(checks), actor.user_id)
    except (asyncpg.InsufficientPrivilegeError, asyncpg.RaiseError) as exc:
        await _audit(db, actor, "qa.assignment_conflict_rejected", "qa_review", str(review_id),
                     {"reviewer_type": payload.reviewer_type, "checks": checks, "reason": str(exc)[:300]})
        return JSONResponse(status_code=409, content={"error": {"code": "QA_CONFLICT_OF_INTEREST",
                            "message": "Assignment rejected by the independence and conflict-of-interest checks.",
                            "details": {"checks": checks, "reason": str(exc).split("\n")[0][:300]}},
                            "request_id": getattr(request.state, "request_id", None)})
    await _audit(db, actor, "qa.reviewer_assigned", "qa_assignment", assignment_id, {"review_id": str(review_id), "reviewer_type": payload.reviewer_type})
    if reviewer != actor.user_id:
        await _notify(db, actor, reviewer, "qa.assignment", "QA review assigned", f"You were assigned a review batch on {review['work_order_code']}.",
                      "qa_review", str(review_id))
    return {"id": assignment_id, "reviewer_type": payload.reviewer_type, "conflict_checks": checks}


@router.post("/qa/assignments/{assignment_id}/release")
async def release_assignment(assignment_id: UUID, payload: ReleaseInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    a = await db.fetchrow("""select a.id::text,a.review_id::text,a.reviewer_user_id::text,a.status,r.organization_id::text from public.qa_assignments a
      join public.qa_reviews r on r.id=a.review_id where a.id=$1::uuid for update of a""", assignment_id)
    if not a:
        raise HTTPException(404, "Assignment not found")
    if a["reviewer_user_id"] != actor.user_id and not (await _has(db, "qa.operations.manage") or await _has(db, "vendor.qa.manage", a["organization_id"])):
        raise HTTPException(403, "Insufficient permission")
    if a["status"] not in ACTIVE_ASSIGNMENT:
        raise HTTPException(409, "Assignment is not active")
    await db.execute("update public.qa_assignments set status='released',release_reason=$2 where id=$1::uuid", assignment_id, payload.reason)
    await db.execute("update public.qa_reviews set status='submitted' where id=$1::uuid and status='in_review'", a["review_id"])
    await _audit(db, actor, "qa.assignment_released", "qa_assignment", str(assignment_id), {"reason": payload.reason})
    return {"id": str(assignment_id), "status": "released"}


# ---------------------------------------------------------------------------------------------- review workspace
async def _finalize_authority(db, actor: Actor, review: dict, assignment: dict | None) -> bool:
    if not assignment:
        return False
    if assignment["reviewer_type"] in ("vendor_reviewer", "platform_qa"):
        return assignment["reviewer_user_id"] == actor.user_id
    # QA Specialist decisions are confirmed by the recruiting organization (final acceptance authority, Scenario F).
    return actor.user_id != review["contributor_user_id"] and await _has(db, "vendor.qa.manage", review["organization_id"])


@router.get("/qa/reviews/{review_id}")
async def get_review(review_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    review = await _review(db, review_id)
    if not await db.fetchval("select public.qa_review_visible($1::uuid)", review_id):
        raise HTTPException(404, "Review batch not found")
    wo = await _work_order(db, review["work_order_id"], review["id"])
    spec = await _review_spec(db, review)
    items = [_row(i) for i in await db.fetch("""select i.id,i.media_file_id,i.version_id,i.status,i.active,i.technical_outcome,i.technical_results,i.duration_ms,i.decided_at,
      f.title,v.version,v.width,v.height,v.frame_rate::float frame_rate,v.video_codec,v.mime_type,
      public.qa_reworks_used(i.media_file_id) reworks_used
      from public.qa_review_items i join public.media_files f on f.id=i.media_file_id join public.media_file_versions v on v.id=i.version_id
      where i.review_id=$1::uuid order by i.created_at""", review_id)]
    decisions = [_row(d) for d in await db.fetch("""select id,item_id,reviewer_user_id,decision,reason_codes,notes,criteria_results,evidence,tolerance_note,
      revision_number,created_at from public.qa_decisions where review_id=$1::uuid order by created_at""", review_id)]
    assignment = await _active_assignment(db, review_id)
    history = [_row(a) for a in await db.fetch("""select id,reviewer_type,status,conflict_checks,release_reason,created_at from public.qa_assignments
      where review_id=$1::uuid order by created_at""", review_id)]
    record = await db.fetchrow("""select id::text,payment_status,payment_status_reason,gross_minor,net_minor,units_milli,evidence_sha256,created_at
      from public.acceptance_records where review_id=$1::uuid and kind='batch_acceptance'""", review_id)
    can_decide = bool(assignment and assignment["reviewer_user_id"] == actor.user_id and review["status"] in OPEN_REVIEW)
    pending = sum(1 for i in items if i["active"] and i["status"] == "pending")
    can_finalize = review["status"] in OPEN_REVIEW and pending == 0 and await _finalize_authority(db, actor, review, assignment)
    # Automated evidence of Capture recordings. The function returns nothing to the contributor.
    evidence = {str(e["item_id"]): _loads(e["evaluation"], None) for e in await db.fetch("select * from public.capture_review_evaluations($1::uuid)", review_id)}
    for i in items:
        if i["id"] in evidence:
            i["capture_evaluation"] = evidence[i["id"]]
    if review["contributor_user_id"] == actor.user_id:
        decisions = _for_contributor(decisions, "reviewer_user_id")
        assignment = _for_contributor(assignment, "reviewer_user_id", "qa_work_order_id") if assignment else None
    return {**review, "work_order": {"id": wo["id"], "code": wo["code"], "currency": wo["currency"]},
            "terms": {"acceptance_criteria": wo["terms"].get("acceptance_criteria", []), "revision_limit": review["revision_limit"],
                      "price_basis": wo["terms"].get("price_basis"), "units": wo["terms"].get("units")},
            "specification": spec,
            "items": items, "decisions": decisions, "assignment": assignment, "assignment_history": history,
            "acceptance_record": dict(record) if record else None, "can_decide": can_decide,
            "can_finalize": can_finalize}


@router.post("/qa/reviews/{review_id}/decisions", status_code=201)
async def record_decision(review_id: UUID, payload: DecisionInput, idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
                          _rate=Depends(rate_limit("qa.decision", 600, 3600)), actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    key = _require_key(idempotency_key)
    replay = await _replay(db, actor, "qa.review.decision", str(review_id), key, _key_hash_payload(payload))
    if replay:
        return replay
    review = await _review(db, review_id, lock=True)
    assignment = await _active_assignment(db, review_id)
    if not assignment or assignment["reviewer_user_id"] != actor.user_id:
        raise HTTPException(403, "Claim or receive an assignment for this batch before deciding")
    if assignment["reviewer_type"] == "qa_specialist":
        await require_permission(db, actor, "freelancer.qa.review")
    elif assignment["reviewer_type"] == "platform_qa":
        await require_permission(db, actor, "qa.review")
    else:
        await require_permission(db, actor, "vendor.qa.manage", review["organization_id"])
    item = await db.fetchrow("select id::text,version_id::text,status,active from public.qa_review_items where id=$1::uuid and review_id=$2::uuid",
                             payload.item_id, review_id)
    if not item or not item["active"]:
        raise HTTPException(404, "Item not found in this batch")
    if item["status"] != "pending":
        raise HTTPException(409, "This file version already has a decision")
    criteria = (await _work_order(db, review["work_order_id"], review["id"]))["terms"].get("acceptance_criteria", [])
    if [c.criterion for c in payload.criteria_results] != list(criteria):
        raise HTTPException(422, "Record a result for every Work Order acceptance criterion, in order")
    try:
        async with db.transaction():
            decision_id = await db.fetchval("""insert into public.qa_decisions(review_id,item_id,assignment_id,reviewer_user_id,decision,reason_codes,notes,
                criteria_results,evidence,tolerance_note,spec_version_id,media_version_id) values($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5,$6::text[],$7,$8::jsonb,
                $9::jsonb,$10,$11::uuid,$12::uuid) returning id::text""", review_id, payload.item_id, assignment["id"], actor.user_id, payload.decision,
              sorted(set(payload.reason_codes)), payload.notes.strip(), json.dumps([c.model_dump() for c in payload.criteria_results]),
              json.dumps([e.model_dump() for e in payload.evidence]), payload.tolerance_note, review["spec_version_id"], item["version_id"])
    except (asyncpg.CheckViolationError, asyncpg.RaiseError) as exc:
        message = str(exc).split("\n")[0]
        raise HTTPException(422, message[:300]) from exc
    response = {"id": decision_id, "item_id": str(payload.item_id), "decision": payload.decision}
    await _audit(db, actor, "qa.decision_recorded", "qa_decision", decision_id, {"review_id": str(review_id), "decision": payload.decision,
                                                                                 "reason_codes": payload.reason_codes})
    await _remember(db, actor, "qa.review.decision", str(review_id), key, _key_hash_payload(payload), response)
    return response


@router.post("/qa/reviews/{review_id}/finalize")
async def finalize_review(review_id: UUID, idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
                          actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    key = _require_key(idempotency_key)
    replay = await _replay(db, actor, "qa.review.finalize", str(review_id), key, {})
    if replay:
        return replay
    review = await _review(db, review_id, lock=True)
    if review["status"] not in OPEN_REVIEW:
        raise HTTPException(409, "Batch is not open")
    assignment = await _active_assignment(db, review_id)
    if not await _finalize_authority(db, actor, review, assignment):
        raise HTTPException(403, "Only the assigned reviewer (or the recruiting organization for QA Specialist reviews) can finalize")
    items = [dict(i) for i in await db.fetch("""select id::text,status,duration_ms,version_id::text,media_file_id::text,technical_outcome
      from public.qa_review_items where review_id=$1::uuid and active""", review_id)]
    if any(i["status"] == "pending" for i in items):
        raise HTTPException(409, "Every file needs a decision before finalizing")
    wo = await _work_order(db, review["work_order_id"], review["id"])
    accepted = [i for i in items if i["status"] == "accepted"]
    counts = (len(accepted), sum(1 for i in items if i["status"] == "rework"), sum(1 for i in items if i["status"] == "rejected"))
    terms = wo["terms"]
    basis = unit_basis(terms.get("price_basis", "fixed"))
    units = units_milli(basis, accepted)
    milestone_id, milestone_amount = _milestone(wo, review["milestone_sequence"], review["milestone_id"])
    await _lock_releases(db, wo["id"])
    totals = await _released_totals(db, wo["id"])
    rel = batch_release(price_basis=terms.get("price_basis", "fixed"), volume=terms.get("volume", 1), gross_total=int(terms["freelancer_gross_minor"]),
                        snapshot=wo["fee_snapshot"], milestone_amount=milestone_amount,
                        milestone_released=await _milestone_released(db, wo["id"], review["milestone_sequence"]),
                        wo_released=totals["gross"], wo_units_before=totals["units"], batch_units=units,
                        accepted=counts[0], rework=counts[1], rejected=counts[2])
    decisions = [_row(d) for d in await db.fetch("""select id,item_id,decision,reason_codes,reviewer_user_id,revision_number,created_at from public.qa_decisions
      where review_id=$1::uuid order by created_at""", review_id)]
    record_id = str(uuid4())
    record = await _insert_record(db, actor, record_id=record_id, kind="batch_acceptance", review=review, wo=wo, milestone_id=milestone_id, dispute_id=None,
                                  accepted_ids=[i["id"] for i in accepted], reversed_ids=[], counts=counts, units=units, rel=rel,
                                  evidence={"work_order": wo["code"], "review_id": review["id"], "spec_version_id": review["spec_version_id"],
                                            "binding_version": review["binding_version"], "terms_version": wo["current_terms_version"],
                                            "milestone_sequence": review["milestone_sequence"], "price_basis": terms.get("price_basis"),
                                            "assignment": assignment, "items": items, "decisions": decisions, "units_milli": units,
                                            "release": rel.as_dict(), "finalized_by": actor.user_id,
                                            "finalized_at": datetime.now(timezone.utc).isoformat()})
    await db.execute("update public.qa_reviews set status='finalized',finalized_at=now(),finalized_by=$2::uuid where id=$1::uuid", review_id, actor.user_id)
    if assignment:
        await db.execute("update public.qa_assignments set status='completed' where id=$1::uuid", assignment["id"])
    await _audit(db, actor, "qa.review_finalized", "acceptance_record", record_id, {"review_id": str(review_id), "accepted": counts[0],
                                                                                    "rework": counts[1], "rejected": counts[2], "payment_status": record["payment_status"]})
    body = f"{counts[0]} accepted, {counts[1]} rework, {counts[2]} rejected on {wo['code']}."
    await _notify(db, actor, wo["freelancer_user_id"], "qa.review_finalized", "QA decisions finalized", body, "work_order", wo["id"])
    await _notify(db, actor, wo["recruiter_user_id"], "qa.review_finalized", "QA decisions finalized", body, "work_order", wo["id"])
    response = {"review_id": str(review_id), "status": "finalized", "acceptance_record": record,
                "counts": {"accepted": counts[0], "rework": counts[1], "rejected": counts[2]}}
    await _remember(db, actor, "qa.review.finalize", str(review_id), key, {}, response)
    return response


@router.post("/qa/acceptance-records/{record_id}/retry-release")
async def retry_release(record_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    rec = await db.fetchrow("select * from public.acceptance_records where id=$1::uuid for update", record_id)
    if not rec:
        raise HTTPException(404, "Acceptance record not found")
    if not (str(rec["contributor_user_id"]) == actor.user_id or await _has(db, "vendor.qa.manage", str(rec["organization_id"]))
            or await _has(db, "finance.payments.manage")):
        raise HTTPException(403, "Insufficient permission")
    if rec["payment_status"] != "release_blocked":
        raise HTTPException(409, "Only blocked releases can be retried")
    wo = await _work_order(db, rec["work_order_id"], rec["review_id"])
    rel = {k: int(rec[k]) for k in ("gross_minor", "net_minor", "recruiter_minor", "platform_fee_minor", "admin_fee_minor", "transaction_fee_minor",
                                    "processing_fee_minor", "withholding_minor")}
    status, tx, reason = await _post_release(db, str(record_id), wo, rel, "release")
    if status != "released":
        return {"id": str(record_id), "payment_status": "release_blocked", "payment_status_reason": reason}
    await db.execute("update public.acceptance_records set payment_status='released',payment_status_reason=null,ledger_transaction_id=$2::uuid where id=$1::uuid",
                     record_id, tx)
    await _audit(db, actor, "qa.release_retried", "acceptance_record", str(record_id), {"ledger_transaction_id": tx})
    return {"id": str(record_id), "payment_status": "released", "ledger_transaction_id": tx}


@router.get("/freelancer/qa")
async def freelancer_qa(actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "freelancer.work_order.read")
    reviews = await _reviews_for(db, "r.contributor_user_id=$1::uuid", actor.user_id)
    records = [_row(r) for r in await db.fetch("""select a.id,a.work_order_id,r.work_order_code,a.kind,a.accepted_count,a.rework_count,a.rejected_count,
      a.direction,a.currency,a.gross_minor,a.net_minor,a.payment_status,a.payment_status_reason,a.created_at from public.acceptance_records a
      join public.qa_reviews r on r.id=a.review_id where a.contributor_user_id=$1::uuid order by a.created_at desc limit 200""", actor.user_id)]
    assignments = []
    if await _has(db, "freelancer.qa.review"):
        assignments = await _reviews_for(db, "exists(select 1 from public.qa_assignments a where a.review_id=r.id and a.reviewer_user_id=$1::uuid)", actor.user_id)
    return {"reviews": reviews, "acceptance_records": records, "qa_assignments": assignments}


# ----------------------------------------------------------------------------------------------------- disputes
async def _dispute_role(db, actor: Actor, d: dict) -> str | None:
    if d["contributor_user_id"] == actor.user_id:
        return "contributor"
    if await _has(db, "vendor.qa.manage", d["organization_id"]) or await _has(db, "vendor.work_order.read", d["organization_id"]):
        return "organization"
    if await _has(db, "dispute.manage"):
        return "platform"
    return None


async def _event(db, actor: Actor, dispute_id: str, role: str, event: str, statement: str = "", refs: list | None = None) -> None:
    await db.execute("""insert into public.dispute_events(dispute_id,actor_user_id,actor_role,event_type,statement,evidence_refs)
      values($1::uuid,$2::uuid,$3,$4,$5,$6::jsonb)""", dispute_id, actor.user_id, role, event, statement, json.dumps(refs or []))


async def _apply_resolution(db, actor: Actor, d: dict) -> dict | None:
    """Apply an overturning outcome to item decisions and post the compensating ledger adjustment."""
    if d["decision_outcome"] not in ("overturned", "partially_overturned"):
        return None
    try:
        changed = await db.fetchval("select public.qa_apply_dispute_outcome($1::uuid)", d["id"])
    except asyncpg.CheckViolationError as exc:  # a Capture video whose bytes were already accepted (SEC-ST-6)
        raise HTTPException(409, str(exc).split("\n")[0][:300]) from exc
    if not changed:
        return None
    review = await _review(db, d["review_id"])
    wo = await _work_order(db, d["work_order_id"], d["review_id"])
    await _lock_releases(db, wo["id"])
    terms = wo["terms"]
    items = [dict(i) for i in await db.fetch("""select id::text,status,duration_ms from public.qa_review_items where id=any($1::uuid[])""",
                                               d["decision_item_ids"])]
    basis = unit_basis(terms.get("price_basis", "fixed"))
    totals = await _released_totals(db, wo["id"])
    milestone_id, milestone_amount = _milestone(wo, review["milestone_sequence"], review["milestone_id"])
    if d["opener_role"] == "contributor":
        newly = [i for i in items if i["status"] == "accepted"]
        units = units_milli(basis, newly)
        all_items = [dict(i) for i in await db.fetch("select status from public.qa_review_items where review_id=$1::uuid and active", review["id"])]
        rel = batch_release(price_basis=terms.get("price_basis", "fixed"), volume=terms.get("volume", 1), gross_total=int(terms["freelancer_gross_minor"]),
                            snapshot=wo["fee_snapshot"], milestone_amount=milestone_amount,
                            milestone_released=await _milestone_released(db, wo["id"], review["milestone_sequence"]),
                            wo_released=totals["gross"], wo_units_before=totals["units"], batch_units=units,
                            accepted=sum(1 for i in all_items if i["status"] == "accepted"),
                            rework=sum(1 for i in all_items if i["status"] == "rework"), rejected=sum(1 for i in all_items if i["status"] == "rejected"))
        accepted_ids, reversed_ids = [i["id"] for i in newly], []
    else:
        reversed_items = [i for i in items if i["status"] == "rejected"]
        units = units_milli(basis, reversed_items)
        review_released = int(await db.fetchval("""select coalesce(sum(case when direction='release' and payment_status='released' then gross_minor
          when direction='reversal' and payment_status='reversed' then -gross_minor else 0 end),0)::bigint from public.acceptance_records where review_id=$1::uuid""",
          review["id"]))
        rel = reversal(price_basis=terms.get("price_basis", "fixed"), volume=terms.get("volume", 1), gross_total=int(terms["freelancer_gross_minor"]),
                       snapshot=wo["fee_snapshot"], wo_released=totals["gross"], wo_units_after=max(0, totals["units"] - units),
                       review_released=review_released)
        accepted_ids, reversed_ids = [], [i["id"] for i in reversed_items]
    record_id = str(uuid4())
    record = await _insert_record(db, actor, record_id=record_id, kind="dispute_adjustment", review=review, wo=wo, milestone_id=milestone_id,
                                  dispute_id=d["id"], accepted_ids=accepted_ids, reversed_ids=reversed_ids,
                                  counts=(len(accepted_ids), 0, len(reversed_ids)), units=units, rel=rel,
                                  evidence={"dispute_id": d["id"], "outcome": d["decision_outcome"], "rationale_sha256": evidence_manifest(r=d["decision_rationale"])[1],
                                            "items": items, "release": rel.as_dict(), "decided_by": d["decided_by"]})
    await db.execute("update public.disputes set adjustment_record_id=$2::uuid where id=$1::uuid", d["id"], record_id)
    return record


async def _resolve(db, actor: Actor, dispute_id: str, resolution: str) -> dict:
    await db.execute("update public.disputes set status='resolved',resolution=$2,resolved_at=now() where id=$1::uuid", dispute_id, resolution)
    d = _row(await db.fetchrow("select * from public.disputes where id=$1::uuid", dispute_id))
    record = await _apply_resolution(db, actor, d)
    await _event(db, actor, dispute_id, await _dispute_role(db, actor, d) or "platform", "resolved", resolution)
    await _audit(db, actor, "qa.dispute_resolved", "dispute", dispute_id, {"resolution": resolution, "outcome": d["decision_outcome"],
                                                                           "adjustment_record_id": record["id"] if record else None})
    for recipient in (d["contributor_user_id"], (await _work_order(db, d["work_order_id"], d["review_id"]))["recruiter_user_id"]):
        await _notify(db, actor, recipient, "qa.dispute_resolved", "Dispute resolved", f"Outcome: {d['decision_outcome']}.", "dispute", dispute_id)
    return {"id": dispute_id, "status": "resolved", "resolution": resolution, "adjustment": record}


@router.post("/qa/disputes", status_code=201)
async def open_dispute(payload: DisputeInput, idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
                       _rate=Depends(rate_limit("qa.dispute", 20, 3600)), actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    key = _require_key(idempotency_key)
    replay = await _replay(db, actor, "qa.dispute.open", str(payload.review_id), key, _key_hash_payload(payload))
    if replay:
        return replay
    review = await _review(db, payload.review_id, lock=True)
    if review["contributor_user_id"] == actor.user_id:
        role = "contributor"
        await require_permission(db, actor, "freelancer.work_order.read")
    else:
        await require_permission(db, actor, "vendor.qa.manage", review["organization_id"])
        role = "organization"
    items = {str(i["id"]): dict(i) for i in await db.fetch("""select i.id,i.status,a.reviewer_type from public.qa_review_items i
      left join public.qa_decisions d on d.item_id=i.id left join public.qa_assignments a on a.id=d.assignment_id
      where i.review_id=$1::uuid and i.active""", payload.review_id)}
    chosen = list(dict.fromkeys(str(i) for i in payload.item_ids))
    if any(i not in items for i in chosen):
        raise HTTPException(422, "Disputed items must belong to this batch")
    if payload.category == "review_delay":
        if role != "contributor" or review["status"] not in OPEN_REVIEW or review["review_due_at"] > datetime.now(timezone.utc):
            raise HTTPException(409, "Review delay disputes open after the review SLA passes on an open batch")
        chosen = [i for i, v in items.items() if v["status"] == "pending"]
    elif payload.category in ("rejection", "rework_request"):
        wanted = "rejected" if payload.category == "rejection" else "rework"
        if role != "contributor" or review["status"] != "finalized" or not chosen or any(items[i]["status"] != wanted for i in chosen):
            raise HTTPException(409, f"Choose finalized items decided as {wanted}")
    elif payload.category == "acceptance":
        if role != "organization" or review["status"] != "finalized" or not chosen or any(
                items[i]["status"] != "accepted" or items[i]["reviewer_type"] == "vendor_reviewer" for i in chosen):
            raise HTTPException(409, "Organizations may dispute finalized acceptances made by independent reviewers")
    elif not chosen:
        raise HTTPException(422, "Name the items this dispute concerns")
    refs = _validate_refs(payload.evidence_refs)
    await _check_refs_belong(db, refs, review["work_order_id"])
    try:
        async with db.transaction():
            dispute_id = await db.fetchval("""insert into public.disputes(work_order_id,review_id,organization_id,contributor_user_id,opened_by,opener_role,category,claim)
              values($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid,$6,$7,$8) returning id::text""", review["work_order_id"], review["id"], review["organization_id"],
              review["contributor_user_id"], actor.user_id, role, payload.category, payload.claim.strip())
    except asyncpg.UniqueViolationError as exc:
        raise HTTPException(409, "An open dispute already exists for this batch") from exc
    for item_id in chosen:
        await db.execute("insert into public.dispute_items(dispute_id,item_id) values($1::uuid,$2::uuid)", dispute_id, item_id)
    await _event(db, actor, dispute_id, role, "opened", payload.claim.strip(), refs)
    await _audit(db, actor, "qa.dispute_opened", "dispute", dispute_id, {"category": payload.category, "items": len(chosen)})
    other = (await _work_order(db, review["work_order_id"], review["id"]))["recruiter_user_id"] if role == "contributor" else review["contributor_user_id"]
    await _notify(db, actor, other, "qa.dispute_opened", "QA dispute opened", f"A {payload.category.replace('_', ' ')} dispute was opened on {review['work_order_code']}.",
                  "dispute", dispute_id)
    response = {"id": dispute_id, "status": "opened", "items": len(chosen)}
    await _remember(db, actor, "qa.dispute.open", str(payload.review_id), key, _key_hash_payload(payload), response)
    return response


async def _dispute_detail(db, d: dict) -> dict:
    items = [_row(i) for i in await db.fetch("""select i.id,i.status,f.title,i.version_id,dc.decision original_decision,dc.reason_codes from public.dispute_items x
      join public.qa_review_items i on i.id=x.item_id join public.media_files f on f.id=i.media_file_id left join public.qa_decisions dc on dc.item_id=i.id
      where x.dispute_id=$1::uuid""", d["id"])]
    events = [_row(e) for e in await db.fetch("""select id,actor_role,event_type,statement,evidence_refs,created_at from public.dispute_events
      where dispute_id=$1::uuid order by created_at""", d["id"])]
    adjustment = await db.fetchrow("""select id::text,direction,gross_minor,net_minor,currency,payment_status,payment_status_reason from public.acceptance_records
      where id=$1::uuid""", d["adjustment_record_id"]) if d.get("adjustment_record_id") else None
    code = await db.fetchval("select work_order_code from public.qa_reviews where id=$1::uuid", d["review_id"])
    return {**d, "work_order_code": code, "items": items, "events": events, "adjustment": dict(adjustment) if adjustment else None}


@router.get("/qa/disputes")
async def list_disputes(work_order_id: UUID | None = None, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    if work_order_id:
        wo = await _work_order(db, work_order_id)
        await _require_party(db, actor, wo)
        rows = await db.fetch("select * from public.disputes where work_order_id=$1::uuid order by created_at desc", work_order_id)
    else:
        rows = await db.fetch("select * from public.disputes where contributor_user_id=$1::uuid or opened_by=$1::uuid order by created_at desc limit 200", actor.user_id)
    return {"items": [_for_contributor(d, *DISPUTE_STAFF) if d["contributor_user_id"] == actor.user_id else d for d in map(_row, rows)]}


@router.get("/qa/disputes/{dispute_id}")
async def get_dispute(dispute_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    d = await db.fetchrow("select * from public.disputes where id=$1::uuid", dispute_id)
    if not d:
        raise HTTPException(404, "Dispute not found")
    d = _row(d)
    role = await _dispute_role(db, actor, d)
    if not role:
        raise HTTPException(404, "Dispute not found")
    detail = await _dispute_detail(db, d)
    return {**(_for_contributor(detail, *DISPUTE_STAFF) if role == "contributor" else detail), "viewer_role": role}


@router.post("/qa/disputes/{dispute_id}/evidence", status_code=201)
async def add_dispute_evidence(dispute_id: UUID, payload: DisputeEvidenceInput, _rate=Depends(rate_limit("qa.dispute_evidence", 60, 3600)),
                               actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    d = _row(await db.fetchrow("select * from public.disputes where id=$1::uuid for update", dispute_id) or {})
    role = await _dispute_role(db, actor, d) if d else None
    if not role:
        raise HTTPException(404, "Dispute not found")
    if d["status"] not in ("opened", "evidence_requested", "under_review", "appealed"):
        raise HTTPException(409, "Evidence is closed for this dispute")
    refs = _validate_refs(payload.evidence_refs)
    await _check_refs_belong(db, refs, d["work_order_id"])
    await _event(db, actor, str(dispute_id), role, "evidence_added", payload.statement.strip(), refs)
    if d["status"] == "evidence_requested" and role != "platform":
        await db.execute("update public.disputes set status='under_review' where id=$1::uuid", dispute_id)
    return {"id": str(dispute_id), "status": "under_review" if d["status"] == "evidence_requested" and role != "platform" else d["status"]}


@router.post("/qa/disputes/{dispute_id}/respond")
async def respond_dispute(dispute_id: UUID, payload: DisputeResponseInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    d = _row(await db.fetchrow("select * from public.disputes where id=$1::uuid for update", dispute_id) or {})
    role = await _dispute_role(db, actor, d) if d else None
    if role not in ("contributor", "organization"):
        raise HTTPException(404, "Dispute not found")
    if role == "organization":
        await require_permission(db, actor, "vendor.qa.manage", d["organization_id"])
    if d["status"] != "decision_proposed":
        raise HTTPException(409, "There is no proposed decision to respond to")
    if payload.action == "appeal":
        if d["appeal_count"] >= 1:
            raise HTTPException(409, "This dispute was already appealed; the appeal decision is final")
        await db.execute("update public.disputes set status='appealed' where id=$1::uuid", dispute_id)
        await _event(db, actor, str(dispute_id), role, "appealed", payload.statement.strip())
        await _audit(db, actor, "qa.dispute_appealed", "dispute", str(dispute_id))
        return {"id": str(dispute_id), "status": "appealed"}
    column = "contributor_accepted_at" if role == "contributor" else "organization_accepted_at"
    await db.execute(f"update public.disputes set {column}=coalesce({column},now()) where id=$1::uuid", dispute_id)
    await _event(db, actor, str(dispute_id), role, "decision_accepted", payload.statement.strip())
    row = await db.fetchrow("select contributor_accepted_at,organization_accepted_at from public.disputes where id=$1::uuid", dispute_id)
    if row["contributor_accepted_at"] and row["organization_accepted_at"]:
        return await _resolve(db, actor, str(dispute_id), "accepted_by_parties")
    return {"id": str(dispute_id), "status": "decision_proposed", "accepted_by": role}


@router.post("/qa/disputes/{dispute_id}/withdraw")
async def withdraw_dispute(dispute_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    d = await db.fetchrow("select * from public.disputes where id=$1::uuid for update", dispute_id)
    if not d or str(d["opened_by"]) != actor.user_id:
        raise HTTPException(404, "Dispute not found")
    if d["status"] not in ("opened", "evidence_requested"):
        raise HTTPException(409, "Disputes can be withdrawn only before review starts")
    await db.execute("update public.disputes set status='withdrawn',resolution='withdrawn',resolved_at=now() where id=$1::uuid", dispute_id)
    await _event(db, actor, str(dispute_id), d["opener_role"], "withdrawn")
    return {"id": str(dispute_id), "status": "withdrawn"}


# ------------------------------------------------------------------------------------------- dispute administration
@router.get("/admin/disputes")
async def admin_disputes(status: Literal["open", "resolved", "all"] = "open", actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "dispute.manage")
    where = {"open": "d.status not in ('resolved','withdrawn')", "resolved": "d.status in ('resolved','withdrawn')", "all": "true"}[status]
    rows = await db.fetch(f"""select d.id,d.work_order_id,r.work_order_code,d.review_id,d.opener_role,d.category,d.status,d.assigned_to,
      d.assigned_to=$1::uuid assigned_to_me,d.decision_outcome,d.appeal_count,d.created_at,d.resolved_at,
      (select count(*) from public.dispute_items x where x.dispute_id=d.id)::int items
      from public.disputes d join public.qa_reviews r on r.id=d.review_id where {where} order by d.created_at limit 200""", actor.user_id)
    return {"items": [_row(r) for r in rows]}


async def _admin_dispute(db, actor: Actor, dispute_id: UUID) -> dict:
    await require_permission(db, actor, "dispute.manage")
    d = await db.fetchrow("select * from public.disputes where id=$1::uuid for update", dispute_id)
    if not d:
        raise HTTPException(404, "Dispute not found")
    return _row(d)


@router.get("/admin/disputes/{dispute_id}")
async def admin_dispute_detail(dispute_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "dispute.manage")
    d = await db.fetchrow("select * from public.disputes where id=$1::uuid", dispute_id)
    if not d:
        raise HTTPException(404, "Dispute not found")
    detail = await _dispute_detail(db, _row(d))
    review = await db.fetchrow("select spec_version_id::text,milestone_sequence,status from public.qa_reviews where id=$1::uuid", d["review_id"])
    return {**detail, "review": dict(review), "viewer_role": "platform"}


@router.post("/admin/disputes/{dispute_id}/assign")
async def assign_dispute(dispute_id: UUID, payload: DisputeAssignInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    d = await _admin_dispute(db, actor, dispute_id)
    assignee = str(payload.assignee_user_id) if payload.assignee_user_id else actor.user_id
    if d["status"] not in ("opened", "appealed", "evidence_requested", "under_review"):
        raise HTTPException(409, "This dispute cannot be (re)assigned now")
    if not await db.fetchval("""select exists(select 1 from public.user_role_assignments u join public.role_permissions rp on rp.role_id=u.role_id
        where u.user_id=$1::uuid and u.organization_id is null and u.status='active' and rp.permission_id='dispute.manage')""", assignee):
        raise HTTPException(422, "The assignee needs the dispute review role")
    if assignee == d["contributor_user_id"] or await db.fetchval("""select exists(select 1 from public.organization_members where user_id=$1::uuid
        and organization_id=$2::uuid and status='active')""", assignee, d["organization_id"]):
        raise HTTPException(409, "Conflict of interest: dispute reviewers must be independent of both parties")
    if d["appeal_count"] >= 1 and d["decided_by"] == assignee:
        raise HTTPException(409, "An appeal must be reviewed by someone other than the original decision maker")
    target = "under_review" if d["status"] in ("opened", "appealed") else d["status"]
    await db.execute("update public.disputes set assigned_to=$2::uuid,status=$3 where id=$1::uuid", dispute_id, assignee, target)
    await _event(db, actor, str(dispute_id), "platform", "assigned")
    await _audit(db, actor, "qa.dispute_assigned", "dispute", str(dispute_id), {"assignee": assignee})
    return {"id": str(dispute_id), "status": target, "assigned_to": assignee}


@router.post("/admin/disputes/{dispute_id}/request-evidence")
async def request_dispute_evidence(dispute_id: UUID, payload: DisputeRequestEvidence, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    d = await _admin_dispute(db, actor, dispute_id)
    if d["status"] != "under_review" or d["assigned_to"] != actor.user_id:
        raise HTTPException(409, "Only the assigned reviewer of a dispute under review can request evidence")
    await db.execute("update public.disputes set status='evidence_requested' where id=$1::uuid", dispute_id)
    await _event(db, actor, str(dispute_id), "platform", "evidence_requested", payload.statement.strip())
    other = (await _work_order(db, d["work_order_id"], d["review_id"]))["recruiter_user_id"]
    for recipient in (d["contributor_user_id"], other):
        await _notify(db, actor, recipient, "qa.dispute_evidence_requested", "Evidence requested", payload.statement[:300], "dispute", str(dispute_id))
    return {"id": str(dispute_id), "status": "evidence_requested"}


@router.post("/admin/disputes/{dispute_id}/decision")
async def decide_dispute(dispute_id: UUID, payload: DisputeDecisionInput, idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
                         actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    key = _require_key(idempotency_key)
    replay = await _replay(db, actor, "qa.dispute.decide", str(dispute_id), key, _key_hash_payload(payload))
    if replay:
        return replay
    d = await _admin_dispute(db, actor, dispute_id)
    if d["status"] != "under_review" or d["assigned_to"] != actor.user_id:
        raise HTTPException(409, "Only the assigned reviewer of a dispute under review can decide")
    disputed = {str(r["item_id"]) for r in await db.fetch("select item_id from public.dispute_items where dispute_id=$1::uuid", dispute_id)}
    chosen = list(dict.fromkeys(str(i) for i in payload.item_ids))
    if any(i not in disputed for i in chosen):
        raise HTTPException(422, "Decision items must be part of the dispute")
    if payload.outcome == "overturned" and set(chosen) != disputed:
        raise HTTPException(422, "A full overturn covers every disputed item; use partially_overturned otherwise")
    await db.execute("""update public.disputes set status='decision_proposed',decision_outcome=$2,decision_rationale=$3,decision_item_ids=$4::uuid[],
      decided_by=$5::uuid,decided_at=now(),contributor_accepted_at=null,organization_accepted_at=null where id=$1::uuid""",
      dispute_id, payload.outcome, payload.rationale.strip(), chosen, actor.user_id)
    await _event(db, actor, str(dispute_id), "platform", "decision_proposed", payload.rationale.strip())
    await _audit(db, actor, "qa.dispute_decision_proposed", "dispute", str(dispute_id), {"outcome": payload.outcome, "items": len(chosen)})
    if d["appeal_count"] >= 1:
        response = await _resolve(db, actor, str(dispute_id), "appeal_decided")
    else:
        other = (await _work_order(db, d["work_order_id"], d["review_id"]))["recruiter_user_id"]
        for recipient in (d["contributor_user_id"], other):
            await _notify(db, actor, recipient, "qa.dispute_decision", "Dispute decision proposed",
                          f"Proposed outcome: {payload.outcome}. Accept or appeal once.", "dispute", str(dispute_id))
        response = {"id": str(dispute_id), "status": "decision_proposed", "outcome": payload.outcome}
    await _remember(db, actor, "qa.dispute.decide", str(dispute_id), key, _key_hash_payload(payload), response)
    return response


@router.get("/admin/qa/overview")
async def qa_overview(actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    if not (await _has(db, "qa.operations.manage") or await _has(db, "dispute.manage")):
        await require_permission(db, actor, "qa.operations.manage")
    counts = await db.fetchrow("""select
      (select count(*) from public.qa_reviews where status='submitted')::int submitted,
      (select count(*) from public.qa_reviews where status='in_review')::int in_review,
      (select count(*) from public.qa_reviews where status in ('submitted','in_review') and review_due_at<now())::int overdue,
      (select count(*) from public.qa_reviews r where r.status in ('submitted','in_review') and not exists(select 1 from public.qa_assignments a
         where a.review_id=r.id and a.status in ('assigned','reviewing')))::int unassigned,
      (select count(*) from public.qa_decisions where decision='accepted' and created_at>now()-interval '30 days')::int accepted_30d,
      (select count(*) from public.qa_decisions where decision='rework' and created_at>now()-interval '30 days')::int rework_30d,
      (select count(*) from public.qa_decisions where decision='rejected' and created_at>now()-interval '30 days')::int rejected_30d,
      (select count(*) from public.disputes where status not in ('resolved','withdrawn'))::int open_disputes,
      (select count(*) from public.acceptance_records where payment_status='release_blocked')::int blocked_releases,
      (select count(*) from public.qa_audit_events where action='qa.assignment_conflict_rejected' and created_at>now()-interval '30 days')::int conflicts_rejected_30d""")
    reasons = await db.fetch("""select unnest(reason_codes) code,count(*)::int n from public.qa_decisions where created_at>now()-interval '30 days'
      group by 1 order by 2 desc limit 10""")
    released = await db.fetch("""select currency,sum(case when payment_status='released' then gross_minor when payment_status='reversed' then -gross_minor else 0 end)::bigint gross
      from public.acceptance_records group by currency""")
    return {**dict(counts), "top_reason_codes": [dict(r) for r in reasons],
            "released_gross": [{"currency": r["currency"].strip(), "gross_minor": int(r["gross"] or 0)} for r in released]}
