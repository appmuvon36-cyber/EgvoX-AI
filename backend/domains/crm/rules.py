"""Phase 14 enterprise CRM rules (Master PRD §11.1-11.2, Phase 14). Pure functions: proposal money in integer minor units,
lead lifecycle helpers and canonical contract terms with a SHA-256 digest."""
from __future__ import annotations

import hashlib
import json
import secrets
from datetime import datetime, timezone
from decimal import ROUND_HALF_UP, Decimal
from typing import Any

MANUAL_TRANSITIONS = {  # status changes the platform sets by hand; the rest follow requirement/proposal/contract events
    "lead_submitted": {"qualification", "disqualified"},
    "qualification": {"discovery", "disqualified"},
    "discovery": {"disqualified"},
    "requirements_defined": {"discovery"},
    "proposal_sent": {"disqualified"},
    "negotiation": {"requirements_defined", "disqualified"},
}
CLOSED = ("contract_signed", "disqualified", "withdrawn")


class QuoteError(ValueError):
    pass


def new_code(prefix: str) -> str:
    return f"{prefix}-{datetime.now(timezone.utc).strftime('%Y%m%d')}-{secrets.token_hex(4)}"


def canonical(obj: Any) -> str:
    return json.dumps(obj, sort_keys=True, separators=(",", ":"), ensure_ascii=False, default=str)


def sha256_of(obj: Any) -> str:
    return hashlib.sha256(canonical(obj).encode()).hexdigest()


def price_lines(lines: list[dict[str, Any]]) -> tuple[list[dict[str, Any]], int]:
    """Quantity is a decimal (stored as thousandths); amount = round_half_up(quantity x unit price) in minor units."""
    out, subtotal = [], 0
    for li in lines:
        qty = Decimal(str(li["quantity"]))
        price = int(li["unit_price_minor"])
        if qty <= 0 or price < 0:
            raise QuoteError("Line items need a positive quantity and a non-negative unit price")
        milli = int((qty * 1000).to_integral_value(rounding=ROUND_HALF_UP))
        if Decimal(milli) != qty * 1000:
            raise QuoteError("Quantities support at most three decimals")
        amount = int((Decimal(milli) * price / 1000).to_integral_value(rounding=ROUND_HALF_UP))
        out.append({"description": li["description"].strip(), "unit": li.get("unit", "unit"), "quantity_milli": milli, "unit_price_minor": price,
                    "amount_minor": amount})
        subtotal += amount
    if subtotal <= 0:
        raise QuoteError("A proposal needs a positive subtotal")
    return out, subtotal


def contract_terms(request: dict[str, Any], requirement: dict[str, Any], proposal: dict[str, Any], extra: dict[str, Any]) -> dict[str, Any]:
    """The binding snapshot both parties sign: scope and money from the accepted proposal, the confirmed requirement
    version digest and the legal/commercial additions of the contract draft."""
    return {"format": "egvox.enterprise_contract.v1", "request_code": request["code"], "company_legal_name": request["company_legal_name"],
            "requirement_version": requirement["version"], "requirement_sha256": requirement["specification_sha256"],
            "proposal_version": proposal["version"], "title": proposal["title"], "scope": proposal["scope"], "deliverables": proposal["deliverables"],
            "currency": proposal["currency"], "line_items": proposal["line_items"], "subtotal_minor": proposal["subtotal_minor"],
            "tax_minor": proposal["tax_minor"], "total_minor": proposal["total_minor"], "payment_schedule": proposal["payment_schedule"],
            "clauses": extra.get("clauses", []), "governing_law": extra.get("governing_law", ""),
            "workforce_model": "EgvoX Official Project; the enterprise does not recruit marketplace freelancers directly"}


def signing_digest(contract: dict[str, Any]) -> str:
    keys = ("contract_number", "terms", "sla_terms", "commercial_terms", "effective_date", "end_date", "po_required", "billing_entity",
            "billing_address", "tax_id", "procurement_contact_name", "procurement_contact_email", "supplier_registration_ref", "payment_terms_days",
            "currency", "total_minor")
    return sha256_of({k: contract.get(k) for k in keys})
