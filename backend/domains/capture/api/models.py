"""Capture C6: the registry of on-device models, its revocations, and the files a phone may download (FR-C-41, 45, 94, 98).

Contract: packages/json-schemas/capture/MODEL_BUNDLE.md. Publishing a bundle only signs it; no profile can enable detection yet (OD-C1).
"""
from __future__ import annotations

import hashlib
import json
from datetime import datetime, timedelta, timezone
from typing import Annotated, Any, Literal
from uuid import UUID

import asyncpg
import httpx
from fastapi import APIRouter, Depends, HTTPException, Path, Query
from pydantic import Field, StringConstraints

from domains.capture.api.devices import Strict, _utc, page_cursor, parse_cursor, require_capture_device
from domains.capture.api.tasks import WORK, _json
from domains.capture.api.uploads import Hash, _storage, _storage_failed
from domains.capture.contracts import ContractError, canonical_bytes
from domains.capture.errors import CaptureError
from domains.capture.schemas import document_issues
from domains.capture.signing import sign_document
from domains.media.storage import StorageError, public_upload_contract
from shared.security import Actor, db_connection, rate_limit, require_actor, require_permission

router = APIRouter(tags=["capture models"])
MODELS = "capture.model.manage"
BUCKET, MIME = "capture-models-private", "application/octet-stream"
DOWNLOAD_SECONDS = 600
FILE_COLUMNS = "id,sha256,size_bytes,format,verified_at,created_at"
BUNDLES = """select b.id,b.status,b.sha256,b.key_id,b.manifest,b.provenance,b.published_at,b.created_at,r.revoked_at
  from public.capture_model_bundles b left join public.capture_model_revocations r on r.version_id=b.id"""
Sha256 = Annotated[str, Path(pattern=r"^[0-9a-f]{64}$")]


def _line(longest: int):
    return Annotated[str, StringConstraints(min_length=1, max_length=longest, pattern=r"^[^\x00]*[^\x00\s][^\x00]*$")]


class ModelFileInput(Strict):
    sha256: Hash
    size_bytes: int = Field(ge=1, le=268_435_456, strict=True)
    format: Literal["tflite", "task", "mlmodel", "mlpackage_aar"]


class Provenance(Strict):
    model_version_id: UUID
    source: _line(500)
    license: _line(200)
    rights_reference: _line(500)


class ModelBundleInput(Strict):
    manifest: dict[str, Any]
    provenance: list[Provenance] = Field(max_length=8)


class RevocationInput(Strict):
    version_id: UUID
    reason: _line(500) = Field(min_length=3)


def _page(rows, limit: int, item, at: str = "created_at", ident: str = "id") -> dict[str, Any]:
    return {"items": [item(r) for r in rows[:limit]],
            "next_cursor": page_cursor(rows[limit - 1][at], rows[limit - 1][ident]) if len(rows) > limit else None}


# -------------------------------------------------------------------------------------------------------------- files
def _object(sha256: str) -> str:
    return f"models/{sha256}"


def _file(row, upload: dict[str, Any] | None = None) -> dict[str, Any]:
    return {"sha256": row["sha256"], "size_bytes": row["size_bytes"], "format": row["format"], "status": "verified" if row["verified_at"] else "pending",
            "verified_at": _utc(row["verified_at"]), "created_at": _utc(row["created_at"]), "upload": upload}


async def _get_file(db, sha256: str):
    row = await db.fetchrow(f"select {FILE_COLUMNS} from public.capture_model_files where sha256=$1", sha256)
    if not row:
        raise HTTPException(404, "Model file not found")
    return row


async def _check_object(db, storage, row) -> str:
    """Read the stored object once: missing, mismatch (the object is deleted) or verified."""
    # Two checks at a time could delete an object that the other one has just accepted.
    if not await db.fetchval("select pg_try_advisory_xact_lock(hashtextextended('capture_model_file:'||$1,0))", row["sha256"]):
        raise CaptureError(409, "upload_incomplete", "This file is being checked now; try again in a moment")
    if (await _get_file(db, row["sha256"]))["verified_at"]:
        return "verified"
    key = _object(row["sha256"])
    try:
        info = await storage.info(key)
        if info is None:
            return "missing"
        digest, size = hashlib.sha256(), 0
        if info.size == row["size_bytes"]:
            async for chunk in storage.stream(key):
                digest.update(chunk)
                size += len(chunk)
        if size != row["size_bytes"] or digest.hexdigest() != row["sha256"]:
            await storage.delete([key])
            return "mismatch"
    except (StorageError, httpx.HTTPError) as exc:
        raise _storage_failed(exc) from exc
    if await db.fetchval("select public.verify_capture_model_file($1,$2)", row["sha256"], size) != "ok":
        raise RuntimeError("the model file changed during its check")
    return "verified"


@router.get("/admin/capture/model-files")
async def list_model_files(cursor: str | None = Query(None, min_length=1, max_length=400), limit: int = Query(20, ge=1, le=100),
                           _rate=Depends(rate_limit("capture.admin.read", 120, 60)), actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, MODELS)
    at, last_id = parse_cursor(cursor)
    return _page(await db.fetch(f"""select {FILE_COLUMNS} from public.capture_model_files
      where $1::timestamptz is null or (created_at,id)<($1::timestamptz,$2::uuid) order by created_at desc,id desc limit $3""", at, last_id, limit + 1),
      limit, _file)


@router.post("/admin/capture/model-files")
async def register_model_file(payload: ModelFileInput, _rate=Depends(rate_limit("capture.admin.write", 120, 3600)),
                              actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, MODELS)
    if await db.fetchval("select public.register_capture_model_file($1,$2,$3)", payload.sha256, payload.size_bytes, payload.format) != "ok":
        raise CaptureError(409, "model_file_conflict", "This hash is already registered with another size or format")
    row = await _get_file(db, payload.sha256)
    if row["verified_at"]:
        return _file(row)
    storage = _storage(BUCKET)
    # An earlier upload may have finished without its check. Storage refuses a second upload to the same key.
    if await _check_object(db, storage, row) == "verified":
        return _file(await _get_file(db, payload.sha256))
    try:
        token = await storage.create_signed_upload(_object(payload.sha256))
    except (StorageError, httpx.HTTPError) as exc:
        raise _storage_failed(exc) from exc
    upload = public_upload_contract(token, _object(payload.sha256), MIME, BUCKET)
    upload["metadata"]["cacheControl"] = "private, max-age=0"
    return _file(row, upload)


@router.post("/admin/capture/model-files/{sha256}/complete")
async def complete_model_file(sha256: Sha256, _rate=Depends(rate_limit("capture.admin.write", 120, 3600)),
                              actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, MODELS)
    row = await _get_file(db, sha256)
    if not row["verified_at"]:
        result = await _check_object(db, _storage(BUCKET), row)
        if result == "missing":
            raise CaptureError(409, "upload_incomplete", "Storage has not received the whole file yet")
        if result == "mismatch":
            raise CaptureError(422, "checksum_mismatch", "The uploaded file differs from the declared file; upload it again")
    return _file(await _get_file(db, sha256))


# ------------------------------------------------------------------------------------------------------------ bundles
def _bundle(row) -> dict[str, Any]:
    return {"id": str(row["id"]), "status": row["status"], "revoked_at": _utc(row["revoked_at"]), "sha256": row["sha256"], "key_id": row["key_id"],
            "manifest": _json(row["manifest"]), "provenance": _json(row["provenance"]), "published_at": _utc(row["published_at"])}


async def _get_bundle(db, bundle_id: UUID):
    row = await db.fetchrow(f"{BUNDLES} where b.id=$1::uuid", bundle_id)
    if not row:
        raise HTTPException(404, "Model bundle not found")
    return row


def _immutable() -> CaptureError:
    return CaptureError(409, "model_bundle_immutable", "A published model bundle cannot be changed; create a new version")


def _refused(issues: list[dict[str, str]]) -> CaptureError:
    return CaptureError(422, "model_bundle_invalid", "The model bundle cannot be published", {"issues": issues})


def _manifest_issues(manifest: dict[str, Any]) -> list[dict[str, str]]:
    issues = document_issues("model-bundle-manifest", manifest)
    if not issues:
        try:
            canonical_bytes(manifest)  # also refuses 1.0 where the schema accepts an integer
        except ContractError as exc:
            issues = [{"path": "/", "rule": exc.code}]
    return issues


async def _save_bundle(db, payload: ModelBundleInput, bundle_id: UUID | None) -> dict[str, Any]:
    def invalid(message: str, details: dict[str, Any] | None = None):
        return CaptureError(422, "VALIDATION_ERROR", message, details)
    manifest = payload.manifest
    issues = _manifest_issues(manifest)
    if issues:
        raise invalid("The model bundle is not valid", {"issues": issues})
    own_id = UUID(manifest["bundle_version_id"])
    if bundle_id not in (None, own_id):
        raise invalid("The manifest carries another bundle_version_id")
    versions = [str(p.model_version_id) for p in payload.provenance]
    if len(set(versions)) != len(versions) or not set(versions) <= {m["model_version_id"] for m in manifest["models"]}:
        raise invalid("Provenance needs one entry per model of this bundle")
    outcome = await db.fetchval("select public.save_capture_model_bundle($1::uuid,$2::jsonb,$3::jsonb,$4)", own_id, json.dumps(manifest),
                                json.dumps([p.model_dump(mode="json") for p in payload.provenance]), bundle_id is None)
    if outcome == "not_found":
        raise HTTPException(404, "Model bundle not found")
    if outcome == "immutable":
        raise _immutable()
    if outcome != "ok":
        raise invalid("This model bundle id or version already exists")
    return _bundle(await _get_bundle(db, own_id))


@router.get("/admin/capture/model-bundles")
async def list_model_bundles(cursor: str | None = Query(None, min_length=1, max_length=400), limit: int = Query(20, ge=1, le=100),
                             _rate=Depends(rate_limit("capture.admin.read", 120, 60)), actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, MODELS)
    at, last_id = parse_cursor(cursor)
    return _page(await db.fetch(f"""{BUNDLES} where $1::timestamptz is null or (b.created_at,b.id)<($1::timestamptz,$2::uuid)
      order by b.created_at desc,b.id desc limit $3""", at, last_id, limit + 1), limit, _bundle)


@router.post("/admin/capture/model-bundles", status_code=201)
async def create_model_bundle(payload: ModelBundleInput, _rate=Depends(rate_limit("capture.admin.write", 120, 3600)),
                              actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, MODELS)
    return await _save_bundle(db, payload, None)


@router.put("/admin/capture/model-bundles/{id}")
async def update_model_bundle(id: UUID, payload: ModelBundleInput, _rate=Depends(rate_limit("capture.admin.write", 120, 3600)),
                              actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, MODELS)
    return await _save_bundle(db, payload, id)


@router.post("/admin/capture/model-bundles/{id}/publish")
async def publish_model_bundle(id: UUID, _rate=Depends(rate_limit("capture.admin.write", 120, 3600)), actor: Actor = Depends(require_actor),
                               db=Depends(db_connection)):
    await require_permission(db, actor, MODELS)
    row = await _get_bundle(db, id)
    if row["status"] == "published":
        raise _immutable()
    manifest = _json(row["manifest"])

    async def registry_issues():
        return _json(await db.fetchval("select public.capture_model_bundle_issues($1::uuid)", id))
    issues = _manifest_issues(manifest) or await registry_issues()
    if issues:
        raise _refused(issues)
    try:
        outcome = await db.fetchval("select public.publish_capture_model_bundle($1::uuid,$2::jsonb)", id, json.dumps(sign_document(manifest)))
    except asyncpg.InvalidParameterValueError as exc:
        # The draft was edited between the read above and the lock.
        raise _refused([{"path": "/", "rule": "draft_changed"}]) from exc
    if outcome == "invalid":  # for example revoked a moment ago
        raise _refused(await registry_issues())
    if outcome != "ok":
        raise _immutable()
    return _bundle(await _get_bundle(db, id))


# -------------------------------------------------------------------------------------------------------- revocations
def _revocation(row) -> dict[str, Any]:
    return {"version_id": str(row["version_id"]), "kind": row["kind"], "reason": row["reason"], "revoked_at": _utc(row["revoked_at"])}


@router.get("/admin/capture/model-revocations")
async def list_model_revocations(cursor: str | None = Query(None, min_length=1, max_length=400), limit: int = Query(20, ge=1, le=100),
                                 _rate=Depends(rate_limit("capture.admin.read", 120, 60)), actor: Actor = Depends(require_actor),
                                 db=Depends(db_connection)):
    await require_permission(db, actor, MODELS)
    at, last_id = parse_cursor(cursor)
    return _page(await db.fetch("""select version_id,kind,reason,revoked_at from public.capture_model_revocations
      where $1::timestamptz is null or (revoked_at,version_id)<($1::timestamptz,$2::uuid) order by revoked_at desc,version_id desc limit $3""",
      at, last_id, limit + 1), limit, _revocation, "revoked_at", "version_id")


@router.post("/admin/capture/model-revocations")
async def revoke_model(payload: RevocationInput, _rate=Depends(rate_limit("capture.admin.write", 120, 3600)), actor: Actor = Depends(require_actor),
                       db=Depends(db_connection)):
    await require_permission(db, actor, MODELS)
    if await db.fetchval("select public.revoke_capture_model($1::uuid,$2)", payload.version_id, payload.reason) != "ok":
        raise HTTPException(404, "Model version not found")
    return _revocation(await db.fetchrow("select version_id,kind,reason,revoked_at from public.capture_model_revocations where version_id=$1::uuid",
                                         payload.version_id))


# -------------------------------------------------------------------------------------------------------- contributor
@router.get("/capture/model-files/{sha256}")
async def model_file(sha256: Sha256, _rate=Depends(rate_limit("capture.model.file", 240, 3600)), actor: Actor = Depends(require_actor),
                     device: UUID = Depends(require_capture_device), db=Depends(db_connection)):
    await require_permission(db, actor, WORK)
    access = await db.fetchrow("select outcome,size_bytes from public.capture_model_file_access($1::uuid,$2)", device, sha256)
    if access["outcome"] == "revoked":
        raise CaptureError(410, "model_revoked", "This model has been revoked")
    if access["outcome"] != "ok":
        raise HTTPException(404, "Model file not found")
    expires_at = datetime.now(timezone.utc) + timedelta(seconds=DOWNLOAD_SECONDS)
    try:
        url = await _storage(BUCKET).signed_download_url(_object(sha256), DOWNLOAD_SECONDS, sha256)
    except (StorageError, httpx.HTTPError) as exc:
        raise _storage_failed(exc) from exc
    return {"sha256": sha256, "size_bytes": access["size_bytes"], "url": url, "expires_at": _utc(expires_at)}


@router.get("/capture/model-revocations")
async def model_revocations(_rate=Depends(rate_limit("capture.model.revocations", 240, 3600)), actor: Actor = Depends(require_actor),
                            _device: UUID = Depends(require_capture_device), db=Depends(db_connection)):
    await require_permission(db, actor, WORK)
    checked_at = datetime.now(timezone.utc)
    return {"checked_at": _utc(checked_at), "revoked": [str(v) for v in await db.fetchval("select public.capture_revoked_model_versions()")]}
