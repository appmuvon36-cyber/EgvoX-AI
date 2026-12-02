"""Phase 13 — Dataset Packaging & Delivery (Master PRD §10.1–10.3, Phase 13).

Contributors declare ownership, consent and rights evidence for their QA-accepted media; an independent platform rights
reviewer verifies or rejects the declaration (rights gate, §10.3). The recruiting Vendor organization builds versioned
dataset packages from QA-accepted media with verified rights and license terms identical to the package license, freezes
them with five immutable manifests (dataset, file inventory, metadata, annotation, rights), delivers them, issues
time-boxed download grants to its members and records package acceptance or a change request (a new version follows).
Raw media is never public: each download is a short-lived signed URL issued per file against an active grant.
"""
from __future__ import annotations

import hashlib
import json
from datetime import datetime, timezone
from typing import Any, Literal
from uuid import UUID

import asyncpg
from fastapi import APIRouter, Depends, Header, HTTPException, Query
from fastapi.responses import JSONResponse, Response
from pydantic import BaseModel, ConfigDict, Field, model_validator

from domains.contracts.api.router import _remember, _replay, _require_key
from domains.delivery.rules import (ACCEPTANCE_CRITERIA, PackageError, acceptance_ok, build_manifests, canonical, inventory_csv,
                                    license_from_terms, normalize_license, same_license, sha256_of)
from domains.discovery.api.router import _loads
from domains.media.storage import MediaStorage, StorageError
from shared.config import settings
from shared.security import Actor, db_connection, rate_limit, require_actor, require_permission

router = APIRouter(tags=["dataset delivery"])
ACCEPTED_MEDIA = ("accepted", "delivered", "retained")
DOWNLOADABLE = ("delivered", "accepted", "changes_requested")
MANIFEST_KINDS = ("dataset", "inventory", "metadata", "annotation", "rights")


# --------------------------------------------------------------------------------------------------- contracts
class EvidenceRef(BaseModel):
    """Phase 17: evidence references a stored, malware-scanned private document; its fingerprint is taken from storage."""
    model_config = ConfigDict(extra="forbid")
    type: Literal["participant_consent_form", "bystander_consent", "site_permission", "license_agreement", "employer_authorization", "other"]
    document_id: UUID
    description: str = Field(default="", max_length=300)


class DeclarationInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    media_version_id: UUID
    ownership_basis: Literal["created_by_contributor", "licensed_from_rights_holder", "employer_or_client_owned"]
    contributor_grant: bool
    participant_consent: Literal["obtained", "no_identifiable_participants"]
    bystander_handling: Literal["none_identifiable", "consent_obtained", "redacted"]
    location_data: Literal["none", "removed", "permitted_by_terms"]
    site_permission: Literal["not_required", "obtained"]
    sensitive_environment: bool = False
    evidence: list[EvidenceRef] = Field(default_factory=list, max_length=20)
    statement: str = Field(min_length=20, max_length=3000)

    @model_validator(mode="after")
    def evidence_needed(self):
        if not self.contributor_grant:
            raise ValueError("The operational processing grant to the platform is required")
        needs = (self.participant_consent == "obtained" or self.bystander_handling == "consent_obtained" or self.site_permission == "obtained"
                 or self.ownership_basis != "created_by_contributor")
        if needs and not self.evidence:
            raise ValueError("Consent, permission or third-party ownership claims need at least one evidence reference")
        return self


class ReviewInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    decision: Literal["verified", "rejected"]
    notes: str = Field(default="", max_length=3000)

    @model_validator(mode="after")
    def reason(self):
        if self.decision == "rejected" and len(self.notes.strip()) < 10:
            raise ValueError("Rejections need notes (at least 10 characters)")
        return self


class RevokeInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    reason: str = Field(min_length=10, max_length=1000)


class PackageCreate(BaseModel):
    model_config = ConfigDict(extra="forbid")
    title: str = Field(min_length=3, max_length=180)
    description: str = Field(default="", max_length=5000)
    license_terms: dict[str, Any]


class FilesInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    media_version_ids: list[UUID] = Field(min_length=1, max_length=500)


class GrantInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    grantee_user_id: UUID
    expires_in_days: int = Field(ge=1, le=30)
    max_downloads: int = Field(ge=1, le=10000)
    # Phase 19: required when an international delivery rule asks for a cross-border transfer basis for the destination country.
    transfer_basis: str | None = Field(default=None, min_length=10, max_length=500)


class CriterionResult(BaseModel):
    model_config = ConfigDict(extra="forbid")
    criterion: Literal["inventory_complete", "metadata_complete", "annotation_complete", "rights_manifest_consistent", "license_matches_work_orders"]
    met: bool
    note: str = Field(default="", max_length=1000)


class AcceptanceInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    decision: Literal["accepted", "changes_requested"]
    criteria_results: list[CriterionResult] = Field(min_length=1, max_length=len(ACCEPTANCE_CRITERIA))
    notes: str = Field(default="", max_length=4000)

    @model_validator(mode="after")
    def notes_needed(self):
        if self.decision == "changes_requested" and len(self.notes.strip()) < 10:
            raise ValueError("Change requests need notes (at least 10 characters)")
        return self


class ReasonInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    reason: str = Field(default="", max_length=500)


# ----------------------------------------------------------------------------------------------------- helpers
def _row(r) -> dict[str, Any]:
    out: dict[str, Any] = {}
    for k, v in dict(r).items():
        if isinstance(v, UUID):
            v = str(v)
        elif k in ("license_terms", "evidence", "content", "criteria_results", "terms", "context") and isinstance(v, str):
            v = _loads(v, {} if k not in ("evidence", "criteria_results") else [])
        out[k] = v
    return out


async def _event(db, actor: Actor, action: str, target_type: str, target_id: str, metadata: dict | None = None) -> None:
    await db.execute("insert into public.delivery_events(actor_user_id,action,target_type,target_id,metadata) values($1::uuid,$2,$3,$4,$5::jsonb)",
                     actor.user_id, action, target_type, target_id, json.dumps(metadata or {}, default=str))


async def _notify(db, actor: Actor, recipient: str | None, event: str, title: str, body: str, resource_type: str, resource_id: str) -> None:
    if recipient and recipient != actor.user_id:
        await db.execute("""insert into public.notifications(recipient_user_id,event_type,title,body,resource_type,resource_id,actor_user_id)
          values($1::uuid,$2,$3,$4,$5,$6::uuid,$7::uuid)""", recipient, event, title, body[:1000], resource_type, resource_id, actor.user_id)


async def _has(db, permission: str, org_id: str | None = None) -> bool:
    return bool(await db.fetchval("select public.has_permission($1,$2::uuid)", permission, org_id))


async def _package(db, package_id, lock: bool = False) -> dict:
    p = await db.fetchrow(f"""select p.*,l.title project_title from public.dataset_packages p left join public.project_listings l on l.id=p.project_id
      where p.id=$1::uuid {'for update of p' if lock else ''}""", package_id)
    if not p:
        raise HTTPException(404, "Dataset package not found")
    return _row(p)


async def _manage(db, actor: Actor, package_id, lock: bool = False) -> dict:
    p = await _package(db, package_id, lock)
    await require_permission(db, actor, "vendor.delivery.manage", p["organization_id"])
    return p


async def _work_order_license(db, work_order_id: str) -> dict[str, str] | None:
    terms = await db.fetchval("""select tv.terms from public.work_orders w join public.work_order_term_versions tv on tv.work_order_id=w.id
      and tv.version_number=w.current_terms_version where w.id=$1::uuid""", work_order_id)
    try:
        return license_from_terms(_loads(terms, {}))
    except PackageError:
        return None


def _db_error(exc: Exception) -> HTTPException:
    msg = str(getattr(exc, "message", "") or exc).split("\n")[0]
    if isinstance(exc, asyncpg.InsufficientPrivilegeError):
        return HTTPException(403, msg or "Not allowed")
    return HTTPException(409, msg or "The request conflicts with the current state")


# ----------------------------------------------------------------------------------------------- contributor rights
@router.get("/freelancer/rights/media")
async def my_rights_media(actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    """QA-accepted media of the contributor with the state of its rights declaration."""
    rows = await db.fetch("""select v.id media_version_id,v.version,v.status media_status,v.duration_ms,f.title,w.code work_order_code,
      d.id declaration_id,d.status declaration_status,d.review_notes,d.reviewed_at,d.created_at declared_at
      from public.media_file_versions v join public.media_files f on f.id=v.media_file_id join public.work_orders w on w.id=f.work_order_id
      left join lateral (select * from public.media_rights_declarations x where x.media_version_id=v.id order by x.created_at desc limit 1) d on true
      where f.freelancer_user_id=$1::uuid and v.status = any($2::text[]) order by v.updated_at desc limit 500""", actor.user_id, list(ACCEPTED_MEDIA))
    return {"items": [_row(r) for r in rows]}


@router.post("/freelancer/rights/declarations", status_code=201)
async def declare_rights(payload: DeclarationInput, _rate=Depends(rate_limit("rights.declare", 300, 3600)),
                         actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "freelancer.rights.declare")
    mv = await db.fetchrow("""select v.id,v.status,f.id media_file_id,f.work_order_id,f.organization_id,f.freelancer_user_id from public.media_file_versions v
      join public.media_files f on f.id=v.media_file_id where v.id=$1::uuid""", payload.media_version_id)
    if not mv or str(mv["freelancer_user_id"]) != actor.user_id:
        raise HTTPException(404, "Media not found")
    if mv["status"] not in ACCEPTED_MEDIA:
        raise HTTPException(409, "Rights are declared after QA acceptance")
    evidence = []
    for e in payload.evidence:
        doc = await db.fetchrow("""select id::text,checksum_sha256,document_status,scan_result,purged_at from public.rights_evidence_documents
          where id=$1::uuid and freelancer_user_id=$2::uuid""", e.document_id, actor.user_id)
        if not doc:
            raise HTTPException(422, "Evidence must be one of your stored private evidence documents")
        if doc["purged_at"] or doc["document_status"] in ("revoked", "expired", "rejected"):
            raise HTTPException(409, "This evidence document is no longer valid")
        if doc["scan_result"] != "clean":
            raise HTTPException(409, "This evidence document has not passed the malware scan yet")
        evidence.append({"type": e.type, "document_id": doc["id"], "sha256": doc["checksum_sha256"], "description": e.description})
    try:
        async with db.transaction():
            did = await db.fetchval("""insert into public.media_rights_declarations(media_version_id,media_file_id,work_order_id,organization_id,contributor_user_id,
              ownership_basis,contributor_grant,participant_consent,bystander_handling,location_data,site_permission,sensitive_environment,evidence,statement)
              values($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid,$6,$7,$8,$9,$10,$11,$12,$13::jsonb,$14) returning id::text""",
              payload.media_version_id, mv["media_file_id"], mv["work_order_id"], mv["organization_id"], actor.user_id, payload.ownership_basis,
              payload.contributor_grant, payload.participant_consent, payload.bystander_handling, payload.location_data, payload.site_permission,
              payload.sensitive_environment, json.dumps(evidence), payload.statement.strip())
    except (asyncpg.CheckViolationError, asyncpg.RaiseError, asyncpg.UniqueViolationError) as exc:
        raise _db_error(exc) from exc
    await _event(db, actor, "delivery.rights.declared", "rights_declaration", did, {"media_version_id": str(payload.media_version_id)})
    return {"id": did, "status": "declared"}


@router.post("/rights/declarations/{declaration_id}/revoke")
async def revoke_rights(declaration_id: UUID, payload: RevokeInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    d = await db.fetchrow("select id,status,contributor_user_id::text from public.media_rights_declarations where id=$1::uuid for update", declaration_id)
    if not d:
        raise HTTPException(404, "Rights declaration not found")
    if d["contributor_user_id"] != actor.user_id and not await _has(db, "rights.review"):
        raise HTTPException(404, "Rights declaration not found")
    if d["status"] != "verified":
        raise HTTPException(409, "Only verified declarations can be revoked")
    await db.execute("""update public.media_rights_declarations set status='revoked',revoked_by=$2::uuid,revoked_at=now(),revocation_reason=$3
      where id=$1::uuid""", declaration_id, actor.user_id, payload.reason.strip())
    impact = _loads(await db.fetchval("select public.rights_revocation_impact($1::uuid)", declaration_id), {}) or {}
    packages = [str(x) for x in impact.get("packages", [])]
    await _event(db, actor, "delivery.rights.revoked", "rights_declaration", str(declaration_id), {"affected_packages": packages})
    if packages:
        for uid in impact.get("recipients", []):
            await _notify(db, actor, str(uid), "rights.revoked", "Rights revoked for packaged media",
                          f"{len(packages)} dataset package(s) contain a file whose rights were revoked; it cannot be delivered or accepted.",
                          "dataset_package", packages[0])
    return {"id": str(declaration_id), "status": "revoked", "affected_packages": packages}


# ----------------------------------------------------------------------------------------------- rights review
@router.get("/rights/review-queue")
async def rights_queue(status: Literal["declared", "verified", "rejected", "revoked"] = "declared", actor: Actor = Depends(require_actor),
                       db=Depends(db_connection)):
    await require_permission(db, actor, "rights.review")
    # Platform reviewers are not Work Order parties: Work Order, organization and media facts come from the definer context.
    rows = await db.fetch("""select d.id,d.status,d.ownership_basis,d.participant_consent,d.bystander_handling,d.location_data,d.site_permission,
      d.sensitive_environment,d.created_at,public.rights_declaration_context(d.id) context,
      exists(select 1 from public.organization_members m where m.organization_id=d.organization_id and m.user_id=$2::uuid and m.status='active') conflict
      from public.media_rights_declarations d where d.status=$1 order by d.created_at limit 300""", status, actor.user_id)
    items = []
    for r in rows:
        ctx = _loads(r["context"], {}) or {}
        items.append({**{k: v for k, v in _row(r).items() if k != "context"}, "work_order_code": ctx.get("work_order_code"),
                      "organization_name": ctx.get("organization_name"), "media_title": ctx.get("media_title"), "conflict": bool(r["conflict"])})
    return {"items": items}


@router.get("/rights/declarations/{declaration_id}")
async def get_declaration(declaration_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    d = await db.fetchrow("select * from public.media_rights_declarations where id=$1::uuid", declaration_id)
    if not d:
        raise HTTPException(404, "Rights declaration not found")
    ctx = _loads(await db.fetchval("select public.rights_declaration_context($1::uuid)", declaration_id), None)
    if ctx is None:
        raise HTTPException(404, "Rights declaration not found")
    out = _row(d)
    out["context"] = ctx
    out["can_review"] = out["status"] == "declared" and out["contributor_user_id"] != actor.user_id and await _has(db, "rights.review")
    return out


@router.get("/rights/declarations/{declaration_id}/evidence/{document_id}")
async def declaration_evidence(declaration_id: UUID, document_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    """Phase 17: the contributor or an independent rights reviewer opens a declaration's stored evidence document (audited)."""
    from domains.freelancer.api.rights_documents import _storage_read
    meta = _loads(await db.fetchval("select public.rights_declaration_evidence_path($1::uuid,$2::uuid)", declaration_id, document_id), None)
    if not meta:
        raise HTTPException(404, "Evidence document not found")
    if meta["purged"]:
        raise HTTPException(410, "Evidence object has been purged under retention policy")
    data = await _storage_read(meta["storage_path"])
    if hashlib.sha256(data).hexdigest() != meta["checksum_sha256"]:
        raise HTTPException(409, "Stored evidence no longer matches its recorded fingerprint")
    await _event(db, actor, "delivery.rights.evidence_accessed", "rights_declaration", str(declaration_id), {"document_id": str(document_id)})
    filename = "".join(ch for ch in meta["original_filename"] if ch.isalnum() or ch in "._- ")[:180] or "evidence-document"
    return Response(content=data, media_type=meta["mime_type"], headers={"Content-Disposition": f'inline; filename="{filename}"',
        "Cache-Control": "private, no-store, max-age=0", "X-Content-Type-Options": "nosniff", "Content-Security-Policy": "default-src 'none'; sandbox"})


@router.post("/rights/declarations/{declaration_id}/review")
async def review_declaration(declaration_id: UUID, payload: ReviewInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "rights.review")
    d = await db.fetchrow("select id,status,contributor_user_id::text,media_version_id::text from public.media_rights_declarations where id=$1::uuid for update",
                          declaration_id)
    if not d:
        raise HTTPException(404, "Rights declaration not found")
    if d["status"] != "declared":
        raise HTTPException(409, "This declaration was already reviewed")
    try:
        async with db.transaction():
            await db.execute("""update public.media_rights_declarations set status=$2,reviewer_user_id=$3::uuid,reviewed_at=now(),review_notes=$4
              where id=$1::uuid""", declaration_id, payload.decision, actor.user_id, payload.notes.strip() or None)
    except (asyncpg.InsufficientPrivilegeError, asyncpg.CheckViolationError, asyncpg.RaiseError) as exc:
        raise _db_error(exc) from exc
    await _event(db, actor, f"delivery.rights.{payload.decision}", "rights_declaration", str(declaration_id))
    await _notify(db, actor, d["contributor_user_id"], f"rights.{payload.decision}",
                  "Rights declaration verified" if payload.decision == "verified" else "Rights declaration rejected",
                  "Your rights and consent declaration was reviewed." if payload.decision == "verified" else f"Reason: {payload.notes.strip()[:400]}",
                  "media_version", d["media_version_id"])
    return {"id": str(declaration_id), "status": payload.decision}


# ----------------------------------------------------------------------------------------------- vendor packaging
@router.get("/vendor/projects/{project_id}/delivery/candidates")
async def candidates(project_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    p = await db.fetchrow("select id::text,organization_id::text from public.project_listings where id=$1::uuid", project_id)
    if not p:
        raise HTTPException(404, "Project not found")
    await require_permission(db, actor, "vendor.delivery.manage", p["organization_id"])
    rows = await db.fetch("""select v.id media_version_id,v.version,v.status media_status,v.size_bytes,v.duration_ms,v.mime_type,f.title,w.id work_order_id,w.code work_order_code,
      d.id declaration_id,d.status rights_status,
      (select count(*) from public.annotation_tasks t where t.media_version_id=v.id and t.status='finalized')::int annotation_tasks
      from public.media_file_versions v join public.media_files f on f.id=v.media_file_id join public.work_orders w on w.id=f.work_order_id
      left join lateral (select id,status from public.media_rights_declarations x where x.media_version_id=v.id and x.status in ('declared','verified','revoked','rejected')
        order by x.created_at desc limit 1) d on true
      where w.project_id=$1::uuid and w.organization_id=$2::uuid and v.status = any($3::text[]) order by w.code,f.title,v.version limit 2000""",
      project_id, p["organization_id"], list(ACCEPTED_MEDIA))
    licenses: dict[str, Any] = {}
    items = []
    for r in rows:
        wo = str(r["work_order_id"])
        if wo not in licenses:
            licenses[wo] = await _work_order_license(db, wo)
        items.append({**_row(r), "license_terms": licenses[wo], "packageable": r["rights_status"] == "verified" and licenses[wo] is not None})
    distinct = []
    for lic in licenses.values():
        if lic and not any(same_license(lic, x) for x in distinct):
            distinct.append(lic)
    return {"items": items, "license_options": distinct}


@router.post("/vendor/projects/{project_id}/packages", status_code=201)
async def create_package(project_id: UUID, payload: PackageCreate, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    p = await db.fetchrow("select id::text,organization_id::text from public.project_listings where id=$1::uuid", project_id)
    if not p:
        raise HTTPException(404, "Project not found")
    await require_permission(db, actor, "vendor.delivery.manage", p["organization_id"])
    try:
        lic = normalize_license(payload.license_terms)
    except PackageError as exc:
        raise HTTPException(422, str(exc)) from exc
    open_draft = await db.fetchval("select id::text from public.dataset_packages where project_id=$1::uuid and status in ('draft','validated')", project_id)
    if open_draft:
        raise HTTPException(409, "Finish or cancel the open package version of this project first")
    version = int(await db.fetchval("select coalesce(max(version),0)+1 from public.dataset_packages where project_id=$1::uuid", project_id))
    parent = await db.fetchval("""select id::text from public.dataset_packages where project_id=$1::uuid and status not in ('canceled')
      order by version desc limit 1""", project_id)
    pid = await db.fetchval("""insert into public.dataset_packages(organization_id,project_id,version,parent_package_id,title,description,license_terms,created_by)
      values($1::uuid,$2::uuid,$3,$4::uuid,$5,$6,$7::jsonb,$8::uuid) returning id::text""", p["organization_id"], project_id, version, parent,
      payload.title.strip(), payload.description.strip(), json.dumps(lic), actor.user_id)
    await _event(db, actor, "delivery.package.created", "dataset_package", pid, {"version": version})
    return {"id": pid, "version": version, "status": "draft"}


@router.get("/vendor/organizations/{organization_id}/packages")
async def org_packages(organization_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    if not (await _has(db, "vendor.delivery.manage", str(organization_id)) or await _has(db, "vendor.delivery.accept", str(organization_id))
            or await _has(db, "vendor.work_order.read", str(organization_id))):
        raise HTTPException(403, "Not allowed")
    rows = await db.fetch("""select p.id,p.project_id,l.title project_title,p.version,p.title,p.status,p.file_count,p.total_bytes,p.manifest_sha256,p.delivered_at,p.created_at,
      (select decision from public.package_acceptances a where a.package_id=p.id) acceptance
      from public.dataset_packages p join public.project_listings l on l.id=p.project_id where p.organization_id=$1::uuid order by p.created_at desc limit 300""",
      organization_id)
    return {"items": [_row(r) for r in rows]}


@router.get("/delivery/packages/{package_id}")
async def get_package(package_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    p = await _package(db, package_id)
    manage = await _has(db, "vendor.delivery.manage", p["organization_id"])
    accept = await _has(db, "vendor.delivery.accept", p["organization_id"])
    if not await db.fetchval("select public.dataset_package_visible($1::uuid)", package_id):
        raise HTTPException(404, "Dataset package not found")
    # Phase 16: one definer-backed inventory for producers and enterprise recipients (Work Order codes stay internal).
    files = _loads(await db.fetchval("select public.dataset_package_files_view($1::uuid)", package_id), []) or []
    manifests = [_row(m) for m in await db.fetch("select kind,sha256,created_at from public.dataset_manifests where package_id=$1::uuid order by kind", package_id)]
    acceptance = await db.fetchrow("select decision,criteria_results,notes,decided_by::text,created_at from public.package_acceptances where package_id=$1::uuid", package_id)
    grants = [_row(g) for g in await db.fetch("""select g.id,g.grantee_user_id,pr.display_name grantee_name,g.expires_at,g.max_downloads,g.downloads_used,g.status,g.created_at
      from public.delivery_grants g left join public.profiles pr on pr.id=g.grantee_user_id where g.package_id=$1::uuid
      and (g.grantee_user_id=$2::uuid or $3::boolean) order by g.created_at desc""", package_id, actor.user_id, manage)]
    my_grant = next((g for g in grants if g["grantee_user_id"] == actor.user_id and g["status"] == "active"
                     and g["expires_at"] > datetime.now(timezone.utc) and g["downloads_used"] < g["max_downloads"]), None)
    return {**p, "files": files, "manifests": manifests, "acceptance": _row(acceptance) if acceptance else None, "grants": grants,
            "can_manage": manage, "can_accept": accept and p["status"] == "delivered", "my_grant_id": my_grant["id"] if my_grant else None,
            "rights_blocked": sum(1 for f in files if f["rights_status"] != "verified"), "criteria": list(ACCEPTANCE_CRITERIA)}


@router.post("/delivery/packages/{package_id}/files")
async def add_files(package_id: UUID, payload: FilesInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    p = await _manage(db, actor, package_id, lock=True)
    if p["status"] != "draft":
        raise HTTPException(409, "Files can be added only to a draft package")
    added, skipped = [], []
    for mvid in dict.fromkeys(str(x) for x in payload.media_version_ids):
        r = await db.fetchrow("""select v.id::text media_version_id,v.status,v.sha256,v.size_bytes,v.mime_type,v.container,v.video_codec,v.audio_codec,v.duration_ms,
          v.width,v.height,v.frame_rate,v.original_filename,f.id::text media_file_id,f.freelancer_user_id::text contributor,w.id::text work_order_id,w.project_id::text,
          w.organization_id::text,(select id::text from public.media_rights_declarations d where d.media_version_id=v.id and d.status='verified') declaration_id,
          (select id::text from public.qa_decisions q where q.media_version_id=v.id and q.decision='accepted' order by q.created_at desc limit 1) qa_decision_id,
          (select count(*) from public.annotation_tasks t where t.media_version_id=v.id and t.status='finalized')::int annotation_tasks
          from public.media_file_versions v join public.media_files f on f.id=v.media_file_id join public.work_orders w on w.id=f.work_order_id where v.id=$1::uuid""", mvid)
        if not r or r["project_id"] != p["project_id"] or r["organization_id"] != p["organization_id"]:
            skipped.append({"media_version_id": mvid, "reason": "not_in_project"})
            continue
        if r["status"] not in ACCEPTED_MEDIA:
            skipped.append({"media_version_id": mvid, "reason": "not_qa_accepted"})
            continue
        if not r["declaration_id"]:
            skipped.append({"media_version_id": mvid, "reason": "rights_not_verified"})
            continue
        lic = await _work_order_license(db, r["work_order_id"])
        if not lic or not same_license(lic, p["license_terms"]):
            skipped.append({"media_version_id": mvid, "reason": "license_mismatch"})
            continue
        if await db.fetchval("select 1 from public.dataset_package_files where package_id=$1::uuid and media_version_id=$2::uuid", package_id, mvid):
            skipped.append({"media_version_id": mvid, "reason": "already_included"})
            continue
        try:
            async with db.transaction():
                fid = await db.fetchval("""insert into public.dataset_package_files(package_id,media_version_id,media_file_id,work_order_id,contributor_user_id,
                  rights_declaration_id,qa_decision_id,sha256,size_bytes,mime_type,container,video_codec,audio_codec,duration_ms,width,height,frame_rate,file_name,
                  license_terms,annotation_task_count) values($1::uuid,$2::uuid,$3::uuid,$4::uuid,$5::uuid,$6::uuid,$7::uuid,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18,
                  $19::jsonb,$20) returning id::text""", package_id, mvid, r["media_file_id"], r["work_order_id"], r["contributor"], r["declaration_id"],
                  r["qa_decision_id"], r["sha256"], r["size_bytes"], r["mime_type"], r["container"], r["video_codec"], r["audio_codec"], r["duration_ms"],
                  r["width"], r["height"], r["frame_rate"], f"{mvid[:8]}-{r['original_filename']}"[:300], json.dumps(lic), r["annotation_tasks"])
            added.append(fid)
        except (asyncpg.CheckViolationError, asyncpg.RaiseError, asyncpg.UniqueViolationError) as exc:
            skipped.append({"media_version_id": mvid, "reason": "rights_gate", "detail": str(exc).split("\n")[0][:200]})
    if added:
        await _event(db, actor, "delivery.package.files_added", "dataset_package", str(package_id), {"added": len(added), "skipped": len(skipped)})
    return {"added": added, "skipped": skipped}


@router.delete("/delivery/packages/{package_id}/files/{file_id}")
async def remove_file(package_id: UUID, file_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    p = await _manage(db, actor, package_id, lock=True)
    if p["status"] != "draft":
        raise HTTPException(409, "Files can be removed only from a draft package")
    n = await db.execute("delete from public.dataset_package_files where id=$1::uuid and package_id=$2::uuid", file_id, package_id)
    if n.endswith(" 0"):
        raise HTTPException(404, "Package file not found")
    await _event(db, actor, "delivery.package.file_removed", "package_file", str(file_id))
    return {"removed": str(file_id)}


async def _annotations_for(db, version_ids: list[str]) -> dict[str, list[dict[str, Any]]]:
    rows = await db.fetch("""select t.media_version_id::text mv,t.id::text task_id,t.start_ms,t.end_ms,p.service_type,sv.version schema_version,
      s.version submission_version,s.data_sha256,s.data from public.annotation_tasks t join public.annotation_projects p on p.id=t.annotation_project_id
      join public.annotation_schema_versions sv on sv.id=t.schema_version_id join public.annotation_acceptances x on x.task_id=t.id
      join public.annotation_submissions s on s.id=x.submission_id where t.media_version_id = any($1::uuid[]) and t.status='finalized' order by t.start_ms""", version_ids)
    out: dict[str, list[dict[str, Any]]] = {}
    for r in rows:
        out.setdefault(r["mv"], []).append({"task_id": r["task_id"], "range_ms": [r["start_ms"], r["end_ms"]], "service_type": r["service_type"],
                                            "schema_version": r["schema_version"], "submission_version": r["submission_version"],
                                            "data_sha256": r["data_sha256"], "data": _loads(r["data"], {})})
    return out


@router.post("/delivery/packages/{package_id}/validate")
async def validate_package(package_id: UUID, idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
                           actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    key = _require_key(idempotency_key)
    replay = await _replay(db, actor, "delivery.package.validate", str(package_id), key, {})
    if replay:
        return replay
    p = await _manage(db, actor, package_id, lock=True)
    if p["status"] != "draft":
        raise HTTPException(409, "Only draft packages can be validated")
    files = [_row(f) for f in await db.fetch("""select f.*,w.code work_order_code,q.spec_version_id from public.dataset_package_files f
      join public.work_orders w on w.id=f.work_order_id left join public.qa_decisions q on q.id=f.qa_decision_id where f.package_id=$1::uuid order by f.file_name""", package_id)]
    if not files:
        raise HTTPException(409, "Add at least one file before validating")
    decl = {str(d["id"]): _row(d) for d in await db.fetch("""select * from public.media_rights_declarations where id = any($1::uuid[])""",
                                                         [f["rights_declaration_id"] for f in files])}
    bad = [f["media_version_id"] for f in files if decl.get(f["rights_declaration_id"], {}).get("status") != "verified"]
    if bad:
        return JSONResponse(status_code=409, content={"error": {"code": "RIGHTS_GATE", "message": "Some files no longer have verified rights; remove them first",
                                                                "details": {"media_version_ids": bad}}})
    try:
        manifests = build_manifests(p, files, await _annotations_for(db, [f["media_version_id"] for f in files]), decl)
    except PackageError as exc:
        raise HTTPException(409, str(exc)) from exc
    manifests = json.loads(canonical(manifests))
    digests = {k: sha256_of(v) for k, v in manifests.items()}
    try:
        async with db.transaction():
            for kind in MANIFEST_KINDS:
                await db.execute("insert into public.dataset_manifests(package_id,kind,content,sha256,created_by) values($1::uuid,$2,$3::jsonb,$4,$5::uuid)",
                                 package_id, kind, json.dumps(manifests[kind]), digests[kind], actor.user_id)
            await db.execute("""update public.dataset_packages set status='validated',manifest_sha256=$2,file_count=$3,total_bytes=$4,validated_by=$5::uuid,
              validated_at=now() where id=$1::uuid""", package_id, digests["dataset"], len(files), sum(int(f["size_bytes"]) for f in files), actor.user_id)
    except (asyncpg.CheckViolationError, asyncpg.RaiseError, asyncpg.UniqueViolationError) as exc:
        raise _db_error(exc) from exc
    await _event(db, actor, "delivery.package.validated", "dataset_package", str(package_id), {"manifest_sha256": digests["dataset"], "files": len(files)})
    response = {"id": str(package_id), "status": "validated", "manifest_sha256": digests["dataset"], "manifests": digests}
    await _remember(db, actor, "delivery.package.validate", str(package_id), key, {}, response)
    return response


@router.post("/delivery/packages/{package_id}/deliver")
async def deliver_package(package_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    p = await _manage(db, actor, package_id, lock=True)
    if p["status"] != "validated":
        raise HTTPException(409, "Only validated packages can be delivered")
    try:
        async with db.transaction():
            await db.execute("update public.dataset_packages set status='delivered',delivered_by=$2::uuid,delivered_at=now() where id=$1::uuid", package_id, actor.user_id)
    except (asyncpg.CheckViolationError, asyncpg.RaiseError) as exc:
        raise _db_error(exc) from exc
    await _event(db, actor, "delivery.package.delivered", "dataset_package", str(package_id), {"manifest_sha256": p["manifest_sha256"]})
    approvers = await db.fetch("""select user_id::text from public.organization_members where organization_id=$1::uuid and status='active'
      and role_id in ('vendor_owner','vendor_admin')""", p["organization_id"])
    for a in approvers:
        await _notify(db, actor, a["user_id"], "delivery.package.delivered", "Dataset package delivered",
                      f"{p['title']} v{p['version']} ({p['file_count']} files) is ready for acceptance.", "dataset_package", str(package_id))
    return {"id": str(package_id), "status": "delivered"}


@router.post("/delivery/packages/{package_id}/cancel")
async def cancel_package(package_id: UUID, payload: ReasonInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    p = await _manage(db, actor, package_id, lock=True)
    if p["status"] not in ("draft", "validated"):
        raise HTTPException(409, "Delivered packages cannot be canceled")
    await db.execute("update public.dataset_packages set status='canceled' where id=$1::uuid", package_id)
    await _event(db, actor, "delivery.package.canceled", "dataset_package", str(package_id), {"reason": payload.reason[:500]})
    return {"id": str(package_id), "status": "canceled"}


@router.post("/delivery/packages/{package_id}/new-version", status_code=201)
async def new_version(package_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    """After a change request: a new draft version carrying over every file that still passes the rights gate."""
    p = await _manage(db, actor, package_id, lock=True)
    if p["status"] != "changes_requested":
        raise HTTPException(409, "A new version follows a change request")
    version = int(await db.fetchval("select coalesce(max(version),0)+1 from public.dataset_packages where project_id=$1::uuid", p["project_id"]))
    nid = await db.fetchval("""insert into public.dataset_packages(organization_id,project_id,version,parent_package_id,title,description,license_terms,created_by)
      values($1::uuid,$2::uuid,$3,$4::uuid,$5,$6,$7::jsonb,$8::uuid) returning id::text""", p["organization_id"], p["project_id"], version, str(package_id),
      p["title"], p["description"], json.dumps(p["license_terms"]), actor.user_id)
    await db.execute("update public.dataset_packages set status='superseded' where id=$1::uuid", package_id)
    previous = [str(r["media_version_id"]) for r in await db.fetch("select media_version_id from public.dataset_package_files where package_id=$1::uuid", package_id)]
    await _event(db, actor, "delivery.package.new_version", "dataset_package", nid, {"parent": str(package_id), "version": version})
    carried = await add_files(UUID(nid), FilesInput(media_version_ids=[UUID(x) for x in previous]), actor, db) if previous else {"added": [], "skipped": []}
    return {"id": nid, "version": version, "status": "draft", "carried_over": len(carried["added"]), "skipped": carried["skipped"]}


@router.get("/delivery/packages/{package_id}/manifests/{kind}")
async def get_manifest(package_id: UUID, kind: Literal["dataset", "inventory", "metadata", "annotation", "rights"],
                       format: Literal["json", "csv"] = Query(default="json"), actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    if not await db.fetchval("select public.dataset_package_visible($1::uuid)", package_id):
        raise HTTPException(404, "Dataset package not found")
    m = await db.fetchrow("select content,sha256 from public.dataset_manifests where package_id=$1::uuid and kind=$2", package_id, kind)
    if not m:
        raise HTTPException(404, "Manifest not available until the package is validated")
    content = _loads(m["content"], {})
    await _event(db, actor, "delivery.manifest.downloaded", "dataset_manifest", str(package_id), {"kind": kind, "format": format})
    if format == "csv":
        if kind != "inventory":
            raise HTTPException(422, "CSV is available for the file inventory")
        body, media_type, ext = inventory_csv(content), "text/csv", "csv"
    else:
        body, media_type, ext = json.dumps(content, sort_keys=True, ensure_ascii=False, indent=1), "application/json", "json"
    return Response(content=body, media_type=media_type, headers={"Content-Disposition": f'attachment; filename="{kind}-{str(package_id)[:8]}.{ext}"',
                                                                  "X-Manifest-SHA256": m["sha256"], "Cache-Control": "no-store"})


# ------------------------------------------------------------------------------------------------- grants / download
@router.post("/delivery/packages/{package_id}/grants", status_code=201)
async def create_grant(package_id: UUID, payload: GrantInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    p = await _manage(db, actor, package_id)
    if p["status"] not in DOWNLOADABLE:
        raise HTTPException(409, "Grants are issued for delivered packages")
    try:
        async with db.transaction():
            gid = await db.fetchval("""insert into public.delivery_grants(package_id,grantee_user_id,granted_by,expires_at,max_downloads,transfer_basis)
              values($1::uuid,$2::uuid,$3::uuid,now()+make_interval(days=>$4),$5,$6) returning id::text""", package_id, payload.grantee_user_id, actor.user_id,
              payload.expires_in_days, payload.max_downloads, payload.transfer_basis.strip() if payload.transfer_basis else None)
    except (asyncpg.InsufficientPrivilegeError, asyncpg.CheckViolationError, asyncpg.RaiseError) as exc:
        raise _db_error(exc) from exc
    await _event(db, actor, "delivery.grant.created", "delivery_grant", gid, {"package_id": str(package_id), "days": payload.expires_in_days,
                                                                               "max_downloads": payload.max_downloads})
    await _notify(db, actor, str(payload.grantee_user_id), "delivery.grant.created", "Dataset download access granted",
                  f"You can download {p['title']} v{p['version']} for {payload.expires_in_days} day(s).", "dataset_package", str(package_id))
    return {"id": gid, "status": "active"}


@router.post("/delivery/grants/{grant_id}/revoke")
async def revoke_grant(grant_id: UUID, payload: ReasonInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    g = await db.fetchrow("select id,package_id::text,status from public.delivery_grants where id=$1::uuid for update", grant_id)
    if not g:
        raise HTTPException(404, "Grant not found")
    await _manage(db, actor, g["package_id"])
    if g["status"] != "active":
        raise HTTPException(409, "This grant is already revoked")
    await db.execute("update public.delivery_grants set status='revoked',revoked_by=$2::uuid,revoked_at=now(),revocation_reason=$3 where id=$1::uuid",
                     grant_id, actor.user_id, payload.reason[:500] or None)
    await _event(db, actor, "delivery.grant.revoked", "delivery_grant", str(grant_id))
    return {"id": str(grant_id), "status": "revoked"}


@router.get("/delivery/grants")
async def my_grants(actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    rows = await db.fetch("""select g.id,g.package_id,p.title,p.version,p.status package_status,g.expires_at,g.max_downloads,g.downloads_used,g.status
      from public.delivery_grants g join public.dataset_packages p on p.id=g.package_id where g.grantee_user_id=$1::uuid order by g.created_at desc limit 200""",
      actor.user_id)
    return {"items": [_row(r) for r in rows]}


@router.post("/delivery/packages/{package_id}/files/{file_id}/download-url")
async def download_url(package_id: UUID, file_id: UUID, _rate=Depends(rate_limit("delivery.download", 600, 3600)),
                       actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    p = await _package(db, package_id)
    f = _loads(await db.fetchval("select public.dataset_package_file_access($1::uuid,$2::uuid)", package_id, file_id), None)
    if not f:
        raise HTTPException(404, "Package file not found")
    g = await db.fetchrow("""select id from public.delivery_grants where package_id=$1::uuid and grantee_user_id=$2::uuid and status='active'
      and expires_at>now() and downloads_used<max_downloads order by expires_at desc limit 1 for update""", package_id, actor.user_id)
    reason = None
    if p["status"] not in DOWNLOADABLE:
        reason = "Package is not delivered"
    elif not g:
        reason = "An active, unexpired download grant with remaining downloads is required"
    elif f["rights_status"] != "verified":
        reason = "Rights for this file were revoked; it cannot be delivered"
    elif f["media_status"] in ("expired", "deleted"):
        reason = "Media is no longer retained"
    if reason:
        await db.execute("""insert into public.media_access_events(version_id,actor_user_id,action,purpose,details) values($1::uuid,$2::uuid,'download_denied',
          'delivery',$3::jsonb)""", f["media_version_id"], actor.user_id, json.dumps({"package_id": str(package_id), "reason": reason}))
        await _event(db, actor, "delivery.download.denied", "package_file", str(file_id), {"reason": reason})
        return JSONResponse(status_code=403, content={"error": {"code": "DELIVERY_ACCESS_DENIED", "message": reason, "details": {}}})
    ttl = max(60, min(settings.media_download_url_ttl_seconds, 900))
    try:
        url = await MediaStorage().signed_download_url(f["object_key"], ttl, f["file_name"])
    except StorageError as exc:
        raise HTTPException(502, "Storage could not authorize the download") from exc
    await db.execute("update public.delivery_grants set downloads_used=downloads_used+1 where id=$1::uuid", g["id"])
    await db.execute("""insert into public.media_access_events(version_id,actor_user_id,action,purpose,details) values($1::uuid,$2::uuid,'download_authorized',
      'delivery',$3::jsonb)""", f["media_version_id"], actor.user_id, json.dumps({"package_id": str(package_id), "grant_id": str(g["id"]), "ttl_seconds": ttl}))
    await _event(db, actor, "delivery.download.authorized", "package_file", str(file_id), {"grant_id": str(g["id"])})
    return {"url": url, "expires_in": ttl}


# ------------------------------------------------------------------------------------------------------ acceptance
@router.post("/delivery/packages/{package_id}/acceptance")
async def decide_package(package_id: UUID, payload: AcceptanceInput, idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
                         actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    key = _require_key(idempotency_key)
    body = payload.model_dump()
    replay = await _replay(db, actor, "delivery.package.acceptance", str(package_id), key, body)
    if replay:
        return replay
    p = await _package(db, package_id, lock=True)
    await require_permission(db, actor, "vendor.delivery.accept", p["organization_id"])
    if p["status"] != "delivered":
        raise HTTPException(409, "Only delivered packages can be accepted or sent back")
    results = [r.model_dump() for r in payload.criteria_results]
    ok, msg = acceptance_ok(payload.decision, results)
    if not ok:
        raise HTTPException(422, msg)
    try:
        async with db.transaction():
            aid = await db.fetchval("""insert into public.package_acceptances(package_id,organization_id,decision,criteria_results,notes,manifest_sha256,decided_by)
              values($1::uuid,$2::uuid,$3,$4::jsonb,$5,$6,$7::uuid) returning id::text""", package_id, p["organization_id"], payload.decision, json.dumps(results),
              payload.notes.strip(), p["manifest_sha256"], actor.user_id)
            await db.execute("update public.dataset_packages set status=$2 where id=$1::uuid", package_id, payload.decision)
    except (asyncpg.CheckViolationError, asyncpg.RaiseError, asyncpg.InsufficientPrivilegeError) as exc:
        raise _db_error(exc) from exc
    await _event(db, actor, f"delivery.package.{payload.decision}", "package_acceptance", aid, {"package_id": str(package_id),
                                                                                                 "manifest_sha256": p["manifest_sha256"]})
    for uid in {p["created_by"], p.get("delivered_by")} - {None}:
        await _notify(db, actor, uid, f"delivery.package.{payload.decision}",
                      "Dataset package accepted" if payload.decision == "accepted" else "Changes requested on a dataset package",
                      f"{p['title']} v{p['version']}" + ("" if payload.decision == "accepted" else f": {payload.notes.strip()[:400]}"),
                      "dataset_package", str(package_id))
    response = {"id": aid, "package_id": str(package_id), "decision": payload.decision, "status": payload.decision, "manifest_sha256": p["manifest_sha256"]}
    await _remember(db, actor, "delivery.package.acceptance", str(package_id), key, body, response)
    return response


@router.get("/admin/delivery/overview")
async def delivery_overview(actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "delivery.operations.manage")
    row = await db.fetchrow("""select (select count(*) from public.media_rights_declarations where status='declared')::int rights_pending,
      (select count(*) from public.media_rights_declarations where status='verified')::int rights_verified,
      (select count(*) from public.media_rights_declarations where status='revoked')::int rights_revoked,
      (select count(*) from public.dataset_packages where status in ('draft','validated'))::int packages_open,
      (select count(*) from public.dataset_packages where status='delivered')::int packages_awaiting_acceptance,
      (select count(*) from public.dataset_packages where status='accepted')::int packages_accepted,
      (select count(*) from public.dataset_packages where status='changes_requested')::int packages_changes_requested,
      (select count(*) from public.delivery_grants where status='active' and expires_at>now())::int active_grants""")
    return dict(row)
