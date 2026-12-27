"""Phase 19 — country, locale, legal and provider-capability rules read from configuration (Master PRD v1.3 §13).

Other domains call these helpers instead of hard-coding country behavior, so adding or changing a supported country, locale,
legal document or provider limit is a configuration change, not a code change. The database enforces the same rules.
"""
from __future__ import annotations

import json
import re
from typing import Any

# Organization terms version accepted before any terms were published in country_legal_documents (pre-Phase 19 baseline).
LEGACY_ORGANIZATION_TERMS_VERSION = "2026-11-26"
ADDRESS_FIELDS = ("line1", "line2", "district", "city", "region", "postal_code")


def _jsonb(value: Any) -> Any:
    return json.loads(value) if isinstance(value, str) else value


def _country(row: Any) -> dict[str, Any]:
    d = dict(row)
    d["country_code"] = d["country_code"].strip()
    d["address_format"] = _jsonb(d.get("address_format")) or {}
    return d


async def country_config(db, country_code: str | None) -> dict[str, Any]:
    """Effective configuration for a country: its own row, else the 'ZZ' default. 'configured' tells which one applied."""
    row = await db.fetchrow("select (public.country_configuration($1)).*", (country_code or "").strip().upper())
    if row is None or row["country_code"] is None:
        raise RuntimeError("country configuration default (ZZ) is missing")
    d = _country(row)
    d["configured"] = d["country_code"] == (country_code or "").strip().upper()
    return d


async def payment_region_for(db, country_code: str | None) -> str | None:
    return (await country_config(db, country_code))["payment_region"]


async def provider_capability(db, provider: str, country_code: str | None, currency: str, capability: str) -> dict[str, Any] | None:
    row = await db.fetchrow("select (public.provider_capability($1,$2,$3,$4)).*", provider, (country_code or "").strip().upper(), currency, capability)
    if row is None or row["id"] is None:
        return None
    d = dict(row)
    d["country_code"], d["currency"] = d["country_code"].strip(), d["currency"].strip()
    return d


def capability_problem(cap: dict[str, Any] | None, amount_minor: int | None = None) -> str | None:
    if not cap or cap["status"] != "enabled":
        return "This payment provider is not available for the organization country"
    if amount_minor is not None:
        if cap["min_minor"] is not None and amount_minor < cap["min_minor"]:
            return f"Amount must be at least {cap['min_minor']} minor units"
        if cap["max_minor"] is not None and amount_minor > cap["max_minor"]:
            return f"Amount must be at most {cap['max_minor']} minor units"
    return None


def address_problem(cfg: dict[str, Any], address: dict[str, Any]) -> str | None:
    fmt = cfg.get("address_format") or {}
    fields = [f for f in fmt.get("fields", []) if f in ADDRESS_FIELDS]
    unknown = sorted(k for k in address if k not in fields)
    if unknown:
        return f"Address fields not used in this country: {', '.join(unknown)}"
    for f in fmt.get("required", []):
        if not str(address.get(f) or "").strip():
            return f"Address field is required: {f}"
    for f in fields:
        if len(str(address.get(f) or "")) > 200:
            return f"Address field is too long: {f}"
    pattern = fmt.get("postal_code_pattern")
    postal = str(address.get("postal_code") or "").strip()
    if pattern and postal and not re.fullmatch(pattern, postal):
        return "Postal code format is not valid for this country"
    return None


def registration_problem(cfg: dict[str, Any], identifier: str) -> str | None:
    pattern = cfg.get("registration_pattern")
    if pattern and not re.fullmatch(pattern, identifier.strip()):
        return f"Registration identifier format is not valid for this country ({cfg['registration_label_en']})"
    return None


async def legal_document(db, kind: str, country_code: str | None, locale: str) -> dict[str, Any] | None:
    row = await db.fetchrow("""select d.id::text,d.document_kind,d.country_code,d.locale,d.version,d.title,d.body,d.published_at
      from public.resolve_legal_document($1,$2,$3) d where d.id is not null""", kind, (country_code or "").strip().upper(), locale)
    if not row:
        return None
    d = dict(row)
    d["country_code"] = d["country_code"].strip()
    # Capture consent and scene rules are country-specific: the ZZ default never stands in for a country (OD-C5).
    if kind.startswith("capture_") and d["country_code"] != (country_code or "").strip().upper():
        return None
    return d


async def required_terms_version(db, kind: str, country_code: str | None, locale: str) -> tuple[str, dict[str, Any] | None]:
    doc = await legal_document(db, kind, country_code, locale)
    if doc:
        return doc["version"], doc
    return (LEGACY_ORGANIZATION_TERMS_VERSION if kind == "organization_terms" else ""), None


def check_timezone(value: str | None) -> str | None:
    """Pydantic validator body: accept only IANA timezone names (the database enforces the same rule)."""
    if value is None:
        return None
    from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

    try:
        ZoneInfo(value)
    except (ZoneInfoNotFoundError, ValueError) as exc:
        raise ValueError("Unknown IANA timezone") from exc
    return value
