"""Phase 19 — Internationalization & Global Operations API (Master PRD v1.3 §13, roadmap Phase 19).

Public, read-only:  supported locales, country onboarding configuration (address format, registration identifier label,
                    default locale/timezone, billing availability) and the published legal document for a country/locale.
Super Admin (MFA):  manage locales, countries, the payment provider country capability matrix, international delivery rules and
                    versioned legal documents (draft → publish → retire). Every change is audited by the database.
No legal text is generated here: documents are authored and published by the owner's administrators.
"""
from __future__ import annotations

import json
import time
from typing import Any, Literal
from uuid import UUID

import asyncpg
from fastapi import APIRouter, Depends, HTTPException, Query, Response
from pydantic import BaseModel, ConfigDict, Field

from domains.global_ops.rules import ADDRESS_FIELDS, country_config, legal_document
from domains.payments.providers import provider_configured
from shared.i18n import CATALOGUES
from shared.security import Actor, db_connection, public_db_connection, public_rate_limit, rate_limit, require_actor, require_permission

router = APIRouter(tags=["global operations"])
MANAGE = "platform.global.manage"
DOC_KINDS = Literal["organization_terms", "freelancer_terms", "recruiter_terms", "privacy_notice", "referral_terms",
                    "capture_consent", "capture_prohibited_scenes"]
COUNTRY = r"^[A-Za-z]{2}$"
LOCALE = r"^[a-z]{2}(-[A-Z]{2})?$"
DB_ERRORS = (asyncpg.CheckViolationError, asyncpg.RaiseError, asyncpg.InsufficientPrivilegeError, asyncpg.UniqueViolationError,
             asyncpg.ForeignKeyViolationError, asyncpg.ObjectNotInPrerequisiteStateError)


def _db_error(exc: Exception) -> HTTPException:
    if isinstance(exc, asyncpg.UniqueViolationError):
        return HTTPException(409, "A configuration entry with these keys already exists")
    if isinstance(exc, asyncpg.ForeignKeyViolationError):
        return HTTPException(422, "A referenced locale, region or country is not configured")
    msg = str(getattr(exc, "message", "") or exc).split("\n")[0]
    return HTTPException(403 if isinstance(exc, asyncpg.InsufficientPrivilegeError) else 422, msg or "The configuration change was rejected")


def _country_out(d: dict) -> dict:
    fmt = d.get("address_format") or {}
    return {"country_code": d["country_code"], "name_en": d["name_en"], "name_id": d["name_id"], "onboarding_status": d["onboarding_status"],
            "payment_region": d["payment_region"], "billing_available": d["payment_region"] is not None, "default_locale": d["default_locale"],
            "default_timezone": d["default_timezone"], "address_format": {"fields": fmt.get("fields", []), "required": fmt.get("required", []),
            "postal_code_pattern": fmt.get("postal_code_pattern"), "labels": fmt.get("labels", {})},
            "registration_label_en": d["registration_label_en"], "registration_label_id": d["registration_label_id"],
            "registration_pattern": d["registration_pattern"], "capture_minimum_age": d["capture_minimum_age"], "config_version": d["config_version"], "updated_at": d.get("updated_at")}


async def _countries(db) -> list[dict]:
    rows = await db.fetch("select * from public.country_configurations order by (country_code='ZZ') desc, name_en")
    out = []
    for r in rows:
        d = dict(r)
        d["country_code"] = d["country_code"].strip()
        d["address_format"] = json.loads(d["address_format"]) if isinstance(d["address_format"], str) else d["address_format"]
        out.append(_country_out(d))
    return out


# --------------------------------------------------------------------------------------------- public
STATS_TTL_SECONDS = 15
_stats_cache: dict[str, Any] = {"at": 0.0, "data": None}


@router.get("/public/platform-stats")
async def platform_stats(response: Response, _rate=Depends(public_rate_limit("public.platform_stats", 120, 60)),
                         db=Depends(public_db_connection)):
    """Landing-page counters. Registered records only (anything waiting for validation is excluded); aggregates only.
    Cached briefly in-process so landing traffic does not hit the database on every request."""
    now = time.monotonic()
    if _stats_cache["data"] is None or now - _stats_cache["at"] > STATS_TTL_SECONDS:
        raw = await db.fetchval("select public.public_platform_stats()")
        data = json.loads(raw) if isinstance(raw, str) else dict(raw or {})
        _stats_cache.update(at=now, data=data)
    response.headers["Cache-Control"] = f"public, max-age={STATS_TTL_SECONDS}"
    return _stats_cache["data"]


@router.get("/global/locales")
async def locales(db=Depends(public_db_connection)):
    rows = await db.fetch("""select code,english_name,native_name,direction,fallback_locale,translation_status from public.supported_locales
      where status='active' order by code""")
    return {"items": [dict(r) for r in rows]}


@router.get("/global/countries")
async def countries(db=Depends(public_db_connection)):
    """Configured countries; 'ZZ' describes every other country (onboarding remains possible unless the default is closed)."""
    return {"items": await _countries(db)}


@router.get("/global/countries/{country_code}")
async def country(country_code: str, db=Depends(public_db_connection)):
    if not country_code.isalpha() or len(country_code) != 2:
        raise HTTPException(422, "Country code must be two letters (ISO 3166-1 alpha-2)")
    d = await country_config(db, country_code)
    return {**_country_out(d), "requested_country_code": country_code.upper(), "uses_default": not d["configured"]}


@router.get("/global/activity-taxonomy")
async def activity_taxonomy(db=Depends(public_db_connection)):
    """Active activity domains and sub-activities (English and Indonesian labels) for onboarding and intake forms.
    Inactive entries, including sensitive environments awaiting policy review, are never returned."""
    rows = await db.fetch("""select n.slug,n.label_en,n.label_id,n.level,n.sort_order,p.slug parent_slug
      from public.capture_taxonomy_nodes n left join public.capture_taxonomy_nodes p on p.id=n.parent_id
      where n.status='active' and n.level<=2 and (n.parent_id is null or p.status='active')
      order by n.level,n.sort_order,n.label_en""")
    domains: dict[str, dict] = {}
    for r in rows:
        if r["level"] == 1:
            domains[r["slug"]] = {"slug": r["slug"], "label_en": r["label_en"], "label_id": r["label_id"], "children": []}
    for r in rows:
        if r["level"] == 2 and r["parent_slug"] in domains:
            domains[r["parent_slug"]]["children"].append({"slug": r["slug"], "label_en": r["label_en"], "label_id": r["label_id"]})
    return {"items": list(domains.values())}


@router.get("/global/legal/{kind}")
async def published_legal(kind: DOC_KINDS, country: str = Query(default="ZZ", pattern=COUNTRY), locale: str = Query(default="en", pattern=LOCALE),
                          db=Depends(public_db_connection)):
    doc = await legal_document(db, kind, country, locale)
    if not doc:
        raise HTTPException(404, "No legal document of this kind has been published for this country yet")
    return doc


# --------------------------------------------------------------------------------------------- administration
class LocaleInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    english_name: str = Field(min_length=2, max_length=60)
    native_name: str = Field(min_length=2, max_length=60)
    direction: Literal["ltr", "rtl"] = "ltr"
    fallback_locale: str | None = Field(default="en", pattern=LOCALE)
    status: Literal["active", "inactive"] = "inactive"
    translation_status: Literal["complete", "partial", "not_started"] = "not_started"


class AddressFormat(BaseModel):
    model_config = ConfigDict(extra="forbid")
    fields: list[Literal[ADDRESS_FIELDS]] = Field(min_length=1, max_length=6)  # type: ignore[valid-type]
    required: list[Literal[ADDRESS_FIELDS]] = Field(default_factory=list, max_length=6)  # type: ignore[valid-type]
    postal_code_pattern: str | None = Field(default=None, max_length=200)
    labels: dict[str, dict[str, str]] = Field(default_factory=dict)


class CountryInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    name_en: str = Field(min_length=2, max_length=100)
    name_id: str = Field(min_length=2, max_length=100)
    onboarding_status: Literal["open", "closed"] = "open"
    payment_region: Literal["international", "indonesia"] | None = None
    default_locale: str = Field(pattern=LOCALE)
    default_timezone: str = Field(min_length=1, max_length=64)
    address_format: AddressFormat
    registration_label_en: str = Field(min_length=2, max_length=80)
    registration_label_id: str = Field(min_length=2, max_length=80)
    registration_pattern: str | None = Field(default=None, min_length=2, max_length=200)
    capture_minimum_age: int | None = Field(default=None, ge=1, le=120)  # owner decision OD-C5; omitted means unchanged


class CapabilityInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    provider: Literal["stripe", "midtrans"]
    country_code: str = Field(pattern=COUNTRY)
    currency: Literal["USD", "IDR"]
    capability: Literal["collect", "payout"]
    status: Literal["enabled", "disabled"]
    min_minor: int | None = Field(default=None, gt=0)
    max_minor: int | None = Field(default=None, gt=0)
    note: str | None = Field(default=None, max_length=500)


class DeliveryRuleInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    status: Literal["allowed", "basis_required", "blocked"]
    note: str | None = Field(default=None, max_length=1000)


class LegalDraftInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    document_kind: DOC_KINDS
    country_code: str = Field(pattern=COUNTRY)
    locale: str = Field(pattern=LOCALE)
    version: str = Field(pattern=r"^[0-9]{4}-[0-9]{2}-[0-9]{2}(\.[0-9]{1,3})?$")
    title: str = Field(min_length=3, max_length=200)
    body: str = Field(min_length=50, max_length=200000)


class LegalDraftPatch(BaseModel):
    model_config = ConfigDict(extra="forbid")
    title: str | None = Field(default=None, min_length=3, max_length=200)
    body: str | None = Field(default=None, min_length=50, max_length=200000)


async def _manage(db, actor: Actor) -> None:
    await require_permission(db, actor, MANAGE)


async def _write(db, sql: str, *args):
    try:
        async with db.transaction():
            return await db.fetchrow(sql, *args)
    except DB_ERRORS as exc:
        raise _db_error(exc) from exc


@router.get("/admin/global/configuration")
async def configuration(actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _manage(db, actor)
    loc = [dict(r) for r in await db.fetch("select * from public.supported_locales order by code")]
    caps = [{**dict(r), "id": str(r["id"]), "country_code": r["country_code"].strip(), "currency": r["currency"].strip(),
             "provider_configured": provider_configured("indonesia" if r["provider"] == "midtrans" else "international")}
            for r in await db.fetch("select * from public.provider_country_capabilities order by provider,capability,(country_code='ZZ'),country_code")]
    rules = [{**dict(r), "country_code": r["country_code"].strip()}
             for r in await db.fetch("select * from public.international_delivery_rules order by (country_code='ZZ') desc,country_code")]
    docs = [{**dict(r), "country_code": r["country_code"].strip()} for r in await db.fetch("""select id::text,document_kind,country_code,locale,version,title,
      status,length(body) body_length,created_at,updated_at,published_at,retired_at from public.country_legal_documents
      order by document_kind,country_code,locale,created_at desc limit 500""")]
    catalogues = {code: {"messages": len(cat[0]), "templates": len(cat[1])} for code, cat in CATALOGUES.items()}
    for item in loc:
        item["api_catalogue"] = catalogues.get(item["code"], {"messages": 0, "templates": 0}) if item["code"] != "en" else {"source": True}
    return {"locales": loc, "countries": await _countries(db), "provider_capabilities": caps, "delivery_rules": rules, "legal_documents": docs}


@router.put("/admin/global/locales/{code}")
async def put_locale(code: str, payload: LocaleInput, _rate=Depends(rate_limit("global.config", 60, 3600)), actor: Actor = Depends(require_actor),
                     db=Depends(db_connection)):
    await _manage(db, actor)
    if code != "en" and not payload.fallback_locale:
        raise HTTPException(422, "Every locale except English needs a fallback locale")
    row = await _write(db, """insert into public.supported_locales(code,english_name,native_name,direction,fallback_locale,status,translation_status)
      values($1,$2,$3,$4,$5,$6,$7) on conflict(code) do update set english_name=excluded.english_name,native_name=excluded.native_name,
      direction=excluded.direction,fallback_locale=excluded.fallback_locale,status=excluded.status,translation_status=excluded.translation_status
      returning code,status""", code, payload.english_name, payload.native_name, payload.direction, None if code == "en" else payload.fallback_locale,
      payload.status, payload.translation_status)
    return dict(row)


@router.put("/admin/global/countries/{country_code}")
async def put_country(country_code: str, payload: CountryInput, _rate=Depends(rate_limit("global.config", 60, 3600)), actor: Actor = Depends(require_actor),
                      db=Depends(db_connection)):
    await _manage(db, actor)
    cc = country_code.upper()
    if not cc.isalpha() or len(cc) != 2:
        raise HTTPException(422, "Country code must be two letters (ISO 3166-1 alpha-2)")
    row = await _write(db, """insert into public.country_configurations(country_code,name_en,name_id,onboarding_status,payment_region,default_locale,default_timezone,
      address_format,registration_label_en,registration_label_id,registration_pattern,capture_minimum_age) values($1,$2,$3,$4,$5,$6,$7,$8::jsonb,$9,$10,$11,$12)
      on conflict(country_code) do update set name_en=excluded.name_en,name_id=excluded.name_id,onboarding_status=excluded.onboarding_status,
      payment_region=excluded.payment_region,default_locale=excluded.default_locale,default_timezone=excluded.default_timezone,address_format=excluded.address_format,
      registration_label_en=excluded.registration_label_en,registration_label_id=excluded.registration_label_id,registration_pattern=excluded.registration_pattern,
      capture_minimum_age=case when $13 then excluded.capture_minimum_age else country_configurations.capture_minimum_age end
      returning country_code,config_version""", cc, payload.name_en, payload.name_id, payload.onboarding_status, payload.payment_region, payload.default_locale,
      payload.default_timezone, payload.address_format.model_dump_json(), payload.registration_label_en, payload.registration_label_id, payload.registration_pattern,
      payload.capture_minimum_age, "capture_minimum_age" in payload.model_fields_set)
    return {"country_code": row["country_code"].strip(), "config_version": row["config_version"]}


@router.put("/admin/global/provider-capabilities")
async def put_capability(payload: CapabilityInput, _rate=Depends(rate_limit("global.config", 60, 3600)), actor: Actor = Depends(require_actor),
                         db=Depends(db_connection)):
    await _manage(db, actor)
    if payload.min_minor and payload.max_minor and payload.max_minor <= payload.min_minor:
        raise HTTPException(422, "The maximum must be greater than the minimum")
    if payload.currency == "IDR" and any(v and v % 100 for v in (payload.min_minor, payload.max_minor)):
        raise HTTPException(422, "IDR amounts must be whole rupiah")
    row = await _write(db, """insert into public.provider_country_capabilities(provider,country_code,currency,capability,status,min_minor,max_minor,note)
      values($1,$2,$3,$4,$5,$6,$7,$8) on conflict(provider,country_code,currency,capability) do update set status=excluded.status,min_minor=excluded.min_minor,
      max_minor=excluded.max_minor,note=excluded.note returning id::text,status""", payload.provider, payload.country_code.upper(), payload.currency,
      payload.capability, payload.status, payload.min_minor, payload.max_minor, payload.note)
    return dict(row)


@router.put("/admin/global/delivery-rules/{country_code}")
async def put_delivery_rule(country_code: str, payload: DeliveryRuleInput, _rate=Depends(rate_limit("global.config", 60, 3600)),
                            actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _manage(db, actor)
    cc = country_code.upper()
    if not cc.isalpha() or len(cc) != 2:
        raise HTTPException(422, "Country code must be two letters (ISO 3166-1 alpha-2)")
    if cc == "ZZ" and payload.status == "blocked":
        raise HTTPException(422, "The default rule cannot block every destination; block specific countries instead")
    row = await _write(db, """insert into public.international_delivery_rules(country_code,status,note) values($1,$2,$3)
      on conflict(country_code) do update set status=excluded.status,note=excluded.note returning country_code,status""", cc, payload.status, payload.note)
    return {"country_code": row["country_code"].strip(), "status": row["status"]}


@router.post("/admin/global/legal-documents", status_code=201)
async def create_legal_draft(payload: LegalDraftInput, _rate=Depends(rate_limit("global.config", 60, 3600)), actor: Actor = Depends(require_actor),
                             db=Depends(db_connection)):
    await _manage(db, actor)
    row = await _write(db, """insert into public.country_legal_documents(document_kind,country_code,locale,version,title,body,created_by)
      values($1,$2,$3,$4,$5,$6,$7::uuid) returning id::text,status""", payload.document_kind, payload.country_code.upper(), payload.locale, payload.version,
      payload.title.strip(), payload.body, actor.user_id)
    return dict(row)


@router.get("/admin/global/legal-documents/{document_id}")
async def get_legal_document(document_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _manage(db, actor)
    row = await db.fetchrow("select *,id::text id from public.country_legal_documents where id=$1::uuid", document_id)
    if not row:
        raise HTTPException(404, "Legal document not found")
    return {**dict(row), "country_code": row["country_code"].strip()}


@router.patch("/admin/global/legal-documents/{document_id}")
async def patch_legal_draft(document_id: UUID, payload: LegalDraftPatch, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _manage(db, actor)
    data = payload.model_dump(exclude_none=True)
    if not data:
        raise HTTPException(422, "Nothing to update")
    row = await _write(db, """update public.country_legal_documents set title=coalesce($2,title),body=coalesce($3,body)
      where id=$1::uuid and status='draft' returning id::text,status""", document_id, data.get("title"), data.get("body"))
    if not row:
        raise HTTPException(409, "Only draft legal documents can be edited")
    return dict(row)


@router.post("/admin/global/legal-documents/{document_id}/{action}")
async def legal_transition(document_id: UUID, action: Literal["publish", "retire"],
                           _rate=Depends(rate_limit("global.config", 60, 3600)), actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _manage(db, actor)
    expected, target = ("draft", "published") if action == "publish" else ("published", "retired")
    # Capture drafts mark undecided points with [[...]]; the table has the same rule.
    if action == "publish" and await db.fetchval("""select position('[[' in title||body)>0 from public.country_legal_documents
      where id=$1::uuid and status='draft' and document_kind like 'capture%'""", document_id):
        raise HTTPException(409, "This Capture document still contains undecided points marked with [[ ]]")
    row = await _write(db, "update public.country_legal_documents set status=$2 where id=$1::uuid and status=$3 returning id::text,status,version",
                       document_id, target, expected)
    if not row:
        raise HTTPException(409, "This legal document cannot make that transition from its current status")
    return dict(row)
