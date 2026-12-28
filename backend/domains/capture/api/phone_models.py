"""Capture FR-C-07: the phones that staff list for Capture. Advice only: a phone that is not on the list is never refused because of it."""
from __future__ import annotations

import json
from typing import Annotated, Any, Literal
from uuid import UUID, uuid4

from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import Field, StringConstraints, model_validator

from domains.capture.api.admin_tasks import LocalizedText
from domains.capture.api.devices import PERMISSION, Strict, _utc, page_cursor, parse_cursor, require_capture_device
from domains.capture.api.tasks import _json
from domains.capture.errors import CaptureError
from shared.security import Actor, db_connection, rate_limit, require_actor, require_permission

router = APIRouter(tags=["capture phones"])
COLUMNS = "id,platform,brand,name,recommendation,camera_note,identifiers,source_url,test_report,status,created_at,updated_at"
_LINE = r"^[^\x00-\x1f\x7f]+$"


def _line(low: int, high: int, pattern: str = _LINE):
    return Annotated[str, StringConstraints(min_length=low, max_length=high, strip_whitespace=True, pattern=pattern)]


class PhoneModelInput(Strict):
    platform: Literal["android", "ios"]
    brand: _line(1, 60)
    name: _line(1, 120)
    recommendation: Literal["recommended", "known"]
    camera_note: LocalizedText | None
    identifiers: list[_line(3, 120)] = Field(min_length=1, max_length=100)
    source_url: _line(12, 500, r"^https://[^\s\x00-\x1f\x7f]+$") | None
    test_report: _line(3, 200) | None
    status: Literal["draft", "active", "retired"]

    @model_validator(mode="after")
    def consistent(self):
        if len({i.lower() for i in self.identifiers}) != len(self.identifiers):
            raise ValueError("identifiers must be unique")
        if self.recommendation == "recommended" and not self.source_url:
            raise ValueError("a recommended phone needs the source of its specification")
        return self


def _admin(row) -> dict[str, Any]:
    return {**{k: row[k] for k in ("platform", "brand", "name", "recommendation", "identifiers", "source_url", "test_report", "status")},
            "id": str(row["id"]), "camera_note": _json(row["camera_note"]), "updated_at": _utc(row["updated_at"])}


async def _save(db, payload: PhoneModelInput, phone_id: UUID, create: bool) -> dict[str, Any]:
    result = await db.fetchrow("select outcome,taken from public.save_capture_phone_model($1::uuid,$2::jsonb,$3)", phone_id, json.dumps(payload.model_dump()), create)
    if result["outcome"] == "not_found":
        raise HTTPException(404, "Phone not found")
    if result["outcome"] == "platform_fixed":
        raise CaptureError(422, "VALIDATION_ERROR", "The platform of a phone cannot be changed")
    if result["outcome"] == "taken":
        raise CaptureError(409, "phone_model_taken", "Another active phone already has this model code", {"identifiers": result["taken"]})
    return _admin(await db.fetchrow(f"select {COLUMNS} from public.capture_phone_models where id=$1::uuid", phone_id))


@router.get("/capture/phone-models")
async def recommended_phones(_rate=Depends(rate_limit("capture.phone_models", 60, 60)), device: UUID = Depends(require_capture_device), db=Depends(db_connection)):
    rows = await db.fetch("""select public.capture_phone_model_json(m) phone from public.capture_phone_models m
      where m.status='active' and m.recommendation='recommended' order by m.platform,lower(m.brand),lower(m.name),m.id limit 500""")
    return {"items": [_json(r["phone"]) for r in rows]}


@router.get("/admin/capture/phone-models")
async def list_phones(cursor: str | None = Query(None, min_length=1, max_length=400), limit: int = Query(20, ge=1, le=100),
                      _rate=Depends(rate_limit("capture.admin.read", 120, 60)), actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, PERMISSION)
    at, last_id = parse_cursor(cursor)
    rows = await db.fetch(f"""select {COLUMNS} from public.capture_phone_models
      where $1::timestamptz is null or (created_at,id)<($1::timestamptz,$2::uuid) order by created_at desc,id desc limit $3""", at, last_id, limit + 1)
    return {"items": [_admin(r) for r in rows[:limit]],
            "next_cursor": page_cursor(rows[limit - 1]["created_at"], rows[limit - 1]["id"]) if len(rows) > limit else None}


@router.post("/admin/capture/phone-models", status_code=201)
async def add_phone(payload: PhoneModelInput, _rate=Depends(rate_limit("capture.admin.write", 120, 3600)), actor: Actor = Depends(require_actor),
                    db=Depends(db_connection)):
    await require_permission(db, actor, PERMISSION)
    return await _save(db, payload, uuid4(), True)


@router.put("/admin/capture/phone-models/{id}")
async def change_phone(id: UUID, payload: PhoneModelInput, _rate=Depends(rate_limit("capture.admin.write", 120, 3600)), actor: Actor = Depends(require_actor),
                       db=Depends(db_connection)):
    await require_permission(db, actor, PERMISSION)
    return await _save(db, payload, id, False)
