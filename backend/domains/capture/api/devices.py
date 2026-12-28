"""Capture C2: device registration, attestation, telemetry and revocation (FR-C-03, FR-C-04, FR-C-95, FR-C-98).

Contract: packages/api-contracts/capture/openapi-c2-c5.draft.yaml. The database functions bind a device to the session of the
verified token, so X-Egvox-Device-Id selects a device but never proves identity.
"""
from __future__ import annotations

import base64
import hashlib
import json
import logging
import secrets
from contextlib import asynccontextmanager
from datetime import datetime, timezone
from typing import Annotated, Any, Literal
from uuid import UUID

from fastapi import APIRouter, Depends, Header, HTTPException, Query, Request, Response
from pydantic import BaseModel, ConfigDict, Field, StringConstraints, model_validator

from domains.capture import attestation
from domains.capture.errors import CaptureError, device_revoked
from shared.security import Actor, db_connection, rate_limit, require_actor, require_permission

router = APIRouter(tags=["capture devices"])
logger = logging.getLogger("egvox.capture")
PERMISSION = "capture.device.manage"
CHALLENGE = r"^[A-Za-z0-9_-]{43,86}$"
UTC_MS = r"^[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])T([01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9]\.[0-9]{3}Z$"
COLUMNS = """id,install_id,platform,model,os_version,app_version,integrity_status,integrity_checked_at,registered_at,last_seen_at,
  revoked_at,public.capture_phone_model(platform,model) phone_model"""


class Strict(BaseModel):
    model_config = ConfigDict(extra="forbid")


Label = Annotated[str, StringConstraints(min_length=1, max_length=40, pattern=r"^[^\x00-\x1f\x7f]+$")]


class VideoMode(Strict):
    width: int = Field(ge=1, le=100_000, strict=True)
    height: int = Field(ge=1, le=100_000, strict=True)
    fps: int = Field(ge=1, le=240, strict=True)
    codec: Literal["hevc", "h264"]


class Capabilities(Strict):
    video_modes: list[VideoMode] = Field(max_length=100)
    imu: bool = Field(strict=True)
    accelerators: list[Literal["gpu", "npu", "neural_engine"]] = Field(max_length=3)

    @model_validator(mode="after")
    def unique_accelerators(self):
        if len(set(self.accelerators)) != len(self.accelerators):
            raise ValueError("accelerators must be unique")
        return self


class DeviceInput(Strict):
    install_id: UUID
    platform: Literal["android", "ios"]
    model: str = Field(min_length=1, max_length=120, pattern=r"^[^\x00-\x1f\x7f]+$")
    os_version: Label
    app_version: Label
    capabilities: Capabilities


class AttestationInput(Strict):
    provider: Literal["play_integrity", "app_attest"]
    challenge: str = Field(pattern=CHALLENGE)
    token: str = Field(min_length=1, max_length=20_000)
    key_id: str | None = Field(default=None, min_length=1, max_length=200)

    @model_validator(mode="after")
    def key_id_belongs_to_app_attest(self):
        if (self.key_id is None) == (self.provider == "app_attest"):
            raise ValueError("key_id is required for app_attest and not allowed otherwise")
        return self


class Metric(Strict):
    name: Literal["camera_start_ms", "frames_dropped", "inference_latency_ms", "upload_recovery_count", "thermal_state_level"]
    value: int = Field(ge=0, le=2**53 - 1, strict=True)
    at: str = Field(pattern=UTC_MS)


class TelemetryInput(Strict):
    metrics: list[Metric] = Field(min_length=1, max_length=200)


class RevokeInput(Strict):
    reason: str = Field(min_length=5, max_length=500, pattern=r"^[^\x00]+$")

    @model_validator(mode="after")
    def meaningful_reason(self):
        if len(self.reason.strip()) < 5:
            raise ValueError("reason must have at least 5 characters")
        return self


# ---------------------------------------------------------------------------------------------------------- helpers
def _utc(value: datetime | None) -> str | None:
    return value.astimezone(timezone.utc).isoformat(timespec="milliseconds").replace("+00:00", "Z") if value else None


def _device(row) -> dict[str, Any]:
    return {"id": str(row["id"]), "install_id": str(row["install_id"]), "platform": row["platform"], "model": row["model"],
            "phone_model": json.loads(row["phone_model"]) if row["phone_model"] else None,
            "os_version": row["os_version"], "app_version": row["app_version"],
            "integrity": {"status": row["integrity_status"], "checked_at": _utc(row["integrity_checked_at"])},
            "registered_at": _utc(row["registered_at"]), "last_seen_at": _utc(row["last_seen_at"]), "revoked_at": _utc(row["revoked_at"])}


def _admin_device(row) -> dict[str, Any]:
    return {**_device(row), "user_id": str(row["user_id"]), "review_required": row["review_required"], "revoke_reason": row["revoke_reason"]}


def page_cursor(at: datetime, row_id: UUID) -> str:
    return base64.urlsafe_b64encode(f"{at.isoformat()}|{row_id}".encode()).decode().rstrip("=")


def parse_cursor(value: str | None) -> tuple[datetime | None, UUID | None]:
    if value is None:
        return None, None
    try:
        at, device_id = base64.b64decode(value + "=" * (-len(value) % 4), altchars=b"-_", validate=True).decode().split("|")
        moment = datetime.fromisoformat(at)
        if moment.tzinfo is None:
            raise ValueError("cursor time has no zone")
        return moment, UUID(device_id)
    except ValueError as exc:
        raise HTTPException(422, "The page cursor is invalid") from exc


async def _page(db, columns: str, user_id: str | None, cursor: str | None, limit: int, shape) -> dict[str, Any]:
    at, last_id = parse_cursor(cursor)
    rows = await db.fetch(f"""select {columns} from public.capture_devices
      where ($1::uuid is null or user_id=$1::uuid) and ($2::timestamptz is null or (registered_at,id)<($2::timestamptz,$3::uuid))
      order by registered_at desc,id desc limit $4""", user_id, at, last_id, limit + 1)
    return {"items": [shape(r) for r in rows[:limit]], "next_cursor": page_cursor(rows[limit - 1]["registered_at"], rows[limit - 1]["id"]) if len(rows) > limit else None}


async def check_device(db, device_id: UUID) -> None:
    state = await db.fetchval("select public.check_capture_device($1::uuid)", device_id)
    if state == "revoked":
        raise device_revoked()
    if state != "ok":
        raise HTTPException(403, "Register this device for the current session first")


async def require_capture_device(x_egvox_device_id: Annotated[UUID, Header()], db=Depends(db_connection)) -> UUID:
    """Dependency for every Capture command that is not device management."""
    await check_device(db, x_egvox_device_id)
    return x_egvox_device_id


def _same_device(device_id: UUID, header: UUID) -> None:
    if device_id != header:
        raise HTTPException(404, "Capture device not found")


# ------------------------------------------------------------------------------------------------------ contributor
@router.post("/capture/devices")
async def register_device(payload: DeviceInput, _rate=Depends(rate_limit("capture.device.register", 30, 3600)),
                          actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    result = await db.fetchrow("select device_id,outcome from public.register_capture_device($1::uuid,$2,$3,$4,$5,$6::jsonb)",
        payload.install_id, payload.platform, payload.model, payload.os_version, payload.app_version,
        json.dumps(payload.capabilities.model_dump()))
    if result["outcome"] != "ok":
        raise device_revoked(409)
    return _device(await db.fetchrow(f"select {COLUMNS} from public.capture_devices where id=$1", result["device_id"]))


@router.get("/capture/devices")
async def my_devices(cursor: str | None = Query(None, min_length=1, max_length=400), limit: int = Query(20, ge=1, le=100),
                     _rate=Depends(rate_limit("capture.device.list", 120, 60)), actor: Actor = Depends(require_actor),
                     db=Depends(db_connection)):
    return await _page(db, COLUMNS, actor.user_id, cursor, limit, _device)


@router.delete("/capture/devices/{id}", status_code=204)
async def revoke_my_device(id: UUID, _rate=Depends(rate_limit("capture.device.revoke", 30, 3600)),
                           actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    outcome = await db.fetchval("select public.revoke_own_capture_device($1::uuid)", id)
    if outcome == "not_found":
        raise HTTPException(404, "Capture device not found")
    if outcome != "ok":
        raise device_revoked()
    return Response(status_code=204)


@router.post("/capture/devices/{id}/attestation-challenge", status_code=201)
async def attestation_challenge(id: UUID, _rate=Depends(rate_limit("capture.device.attest", 30, 3600)),
                                device: UUID = Depends(require_capture_device), db=Depends(db_connection)):
    _same_device(id, device)
    challenge = secrets.token_urlsafe(32)
    expires = await db.fetchval("select public.set_capture_attestation_challenge($1::uuid,$2)", id, _hash(challenge))
    return {"challenge": challenge, "expires_at": _utc(expires)}


def _hash(value: str) -> str:
    return hashlib.sha256(value.encode()).hexdigest()


@router.post("/capture/devices/{id}/attestation")
async def submit_attestation(id: UUID, payload: AttestationInput, request: Request, x_egvox_device_id: Annotated[UUID, Header()],
                             _rate=Depends(rate_limit("capture.device.attest", 30, 3600)), actor: Actor = Depends(require_actor)):
    """The provider call runs between two transactions: the challenge stays used whatever happens, and a slow provider does
    not hold a database connection."""
    transaction = asynccontextmanager(db_connection)
    async with transaction(request, actor) as db:
        await check_device(db, x_egvox_device_id)
        _same_device(id, x_egvox_device_id)
        platform = await db.fetchval("select platform from public.capture_devices where id=$1::uuid", id)
        if (platform == "ios") != (payload.provider == "app_attest"):
            raise HTTPException(422, "The attestation provider does not match this device's platform")
        usable = await db.fetchval("select public.consume_capture_attestation_challenge($1::uuid,$2)", id, _hash(payload.challenge))
    if not usable:
        raise CaptureError(409, "attestation_challenge_invalid", "The attestation challenge is invalid, expired or already used")
    outage = False
    try:
        result = await attestation.verify(payload.provider, payload.token, payload.challenge, payload.key_id)
    except attestation.ProviderUnavailable as exc:
        logger.warning("capture_attestation_provider_unavailable provider=%s cause=%s", payload.provider, exc)
        result, outage = attestation.Attested("unavailable", "provider_unavailable"), True
    async with transaction(request, actor) as db:
        await check_device(db, id)  # it may have been revoked meanwhile
        await db.execute("select public.record_capture_attestation($1::uuid,$2,$3,$4,$5::jsonb,$6,$7)", id, payload.provider,
            result.status, result.reason, json.dumps(result.verdict), result.key_id, result.public_key)
        row = await db.fetchrow("select integrity_status,integrity_checked_at from public.capture_devices where id=$1::uuid", id)
    if outage:
        raise HTTPException(503, "The attestation provider is temporarily unavailable")
    return {"status": row["integrity_status"], "checked_at": _utc(row["integrity_checked_at"])}


@router.post("/capture/telemetry", status_code=202)
async def telemetry(payload: TelemetryInput, request: Request, _rate=Depends(rate_limit("capture.telemetry", 60, 3600)),
                    device: UUID = Depends(require_capture_device), db=Depends(db_connection)):
    """Written to the service log as one summary per batch: device type and numbers, without account or device ids."""
    row = await db.fetchrow("select platform,model,os_version,app_version from public.capture_devices where id=$1::uuid", device)
    values: dict[str, list[int]] = {}
    for metric in payload.metrics:
        values.setdefault(metric.name, []).append(metric.value)
    summary = {name: {"count": len(v), "min": min(v), "max": max(v), "sum": sum(v)} for name, v in values.items()}
    logger.info("capture_telemetry %s", json.dumps({**dict(row), "metrics": summary,
        "request_id": getattr(request.state, "request_id", None)}, separators=(",", ":")))
    return Response(status_code=202)


# ------------------------------------------------------------------------------------------------------- operations
@router.get("/admin/capture/devices")
async def admin_devices(cursor: str | None = Query(None, min_length=1, max_length=400), limit: int = Query(20, ge=1, le=100),
                        _rate=Depends(rate_limit("capture.admin.devices", 120, 60)), actor: Actor = Depends(require_actor),
                        db=Depends(db_connection)):
    await require_permission(db, actor, PERMISSION)
    return await _page(db, COLUMNS + ",user_id,review_required,revoke_reason", None, cursor, limit, _admin_device)


@router.post("/admin/capture/devices/{id}/revoke")
async def admin_revoke_device(id: UUID, payload: RevokeInput, _rate=Depends(rate_limit("capture.admin.device_revoke", 60, 3600)),
                              actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, PERMISSION)
    if not await db.fetchval("select public.admin_revoke_capture_device($1::uuid,$2)", id, payload.reason):
        raise HTTPException(404, "Capture device not found")
    return _admin_device(await db.fetchrow(
        f"select {COLUMNS},user_id,review_required,revoke_reason from public.capture_devices where id=$1::uuid", id))
