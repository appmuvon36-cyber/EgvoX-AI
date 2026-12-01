"""Double-entry posting builders (pure) + the single DB write path (post_ledger_transaction definer function)."""
from __future__ import annotations

import json
from typing import Any


def _e(owner_type: str, owner_id: str | None, account_type: str, direction: str, amount: int) -> dict[str, Any]:
    if amount <= 0:
        raise ValueError("ledger amounts must be positive")
    return {"owner_type": owner_type, "owner_id": owner_id or "", "account_type": account_type, "direction": direction, "amount_minor": amount}


def topup_settled(org_id: str, amount: int) -> list[dict[str, Any]]:
    return [_e("platform", None, "provider_clearing", "debit", amount), _e("organization", org_id, "recruiter_available", "credit", amount)]


def reservation(org_id: str, amount: int) -> list[dict[str, Any]]:
    return [_e("organization", org_id, "recruiter_available", "debit", amount), _e("organization", org_id, "recruiter_reserved", "credit", amount)]


def refund_requested(org_id: str, amount: int) -> list[dict[str, Any]]:
    return [_e("organization", org_id, "recruiter_available", "debit", amount), _e("organization", org_id, "refund_pending", "credit", amount)]


def refund_succeeded(org_id: str, amount: int) -> list[dict[str, Any]]:
    return [_e("organization", org_id, "refund_pending", "debit", amount), _e("platform", None, "provider_clearing", "credit", amount)]


def refund_failed_reversal(org_id: str, amount: int) -> list[dict[str, Any]]:
    return [_e("organization", org_id, "refund_pending", "debit", amount), _e("organization", org_id, "recruiter_available", "credit", amount)]


def payout_requested(freelancer_id: str, amount: int) -> list[dict[str, Any]]:
    return [_e("freelancer", freelancer_id, "freelancer_payable", "debit", amount), _e("freelancer", freelancer_id, "payout_pending", "credit", amount)]


def payout_paid(freelancer_id: str, amount: int) -> list[dict[str, Any]]:
    return [_e("freelancer", freelancer_id, "payout_pending", "debit", amount), _e("platform", None, "provider_clearing", "credit", amount)]


def payout_failed_reversal(freelancer_id: str, amount: int) -> list[dict[str, Any]]:
    return [_e("freelancer", freelancer_id, "payout_pending", "debit", amount), _e("freelancer", freelancer_id, "freelancer_payable", "credit", amount)]


def milestone_acceptance(org_id: str, freelancer_id: str, fees: dict[str, int]) -> list[dict[str, Any]]:
    """Phase 11 hook: release committed gross into freelancer net + freelancer-borne fees. Not invoked before acceptance exists."""
    gross = fees["freelancer_gross_minor"]
    parts = [("freelancer", freelancer_id, "freelancer_payable", fees["freelancer_net_minor"]),
             ("platform", None, "platform_service_fee", fees.get("platform_fee_minor", 0)),
             ("platform", None, "platform_admin_fee", fees.get("admin_fee_minor", 0)),
             ("platform", None, "platform_transaction_fee", fees.get("transaction_fee_minor", 0)),
             ("platform", None, "tax_withholding_payable", fees.get("withholding_minor", 0))]
    if sum(p[3] for p in parts) != gross:
        raise ValueError("fee split does not equal the committed gross amount")
    return [_e("organization", org_id, "recruiter_committed", "debit", gross)] + [_e(o, i, a, "credit", amt) for o, i, a, amt in parts if amt > 0]


def _acceptance_parts(freelancer_id: str, r: dict[str, int]) -> list[tuple[str, str | None, str, int]]:
    return [("freelancer", freelancer_id, "freelancer_payable", r["net_minor"]),
            ("platform", None, "platform_service_fee", r["platform_fee_minor"]),
            ("platform", None, "platform_admin_fee", r["admin_fee_minor"]),
            ("platform", None, "platform_transaction_fee", r["transaction_fee_minor"] + r["processing_fee_minor"]),
            ("platform", None, "tax_withholding_payable", r["withholding_minor"])]


def acceptance_release(org_id: str, freelancer_id: str, r: dict[str, int]) -> list[dict[str, Any]]:
    """Phase 11: accepted units move committed recruiter funds into freelancer payable (net) and fee/withholding accounts."""
    parts = _acceptance_parts(freelancer_id, r)
    if sum(p[3] for p in parts) != r["recruiter_minor"]:
        raise ValueError("acceptance split does not equal the committed recruiter amount")
    return [_e("organization", org_id, "recruiter_committed", "debit", r["recruiter_minor"])] + [_e(o, i, a, "credit", amt) for o, i, a, amt in parts if amt > 0]


def acceptance_reversal(org_id: str, freelancer_id: str, r: dict[str, int]) -> list[dict[str, Any]]:
    """Compensating entries for a dispute that overturns an acceptance (never edits earlier postings)."""
    parts = _acceptance_parts(freelancer_id, r)
    if sum(p[3] for p in parts) != r["recruiter_minor"]:
        raise ValueError("reversal split does not equal the committed recruiter amount")
    return [_e(o, i, a, "debit", amt) for o, i, a, amt in parts if amt > 0] + [_e("organization", org_id, "recruiter_committed", "credit", r["recruiter_minor"])]


def is_balanced(entries: list[dict[str, Any]]) -> bool:
    debit = sum(e["amount_minor"] for e in entries if e["direction"] == "debit")
    credit = sum(e["amount_minor"] for e in entries if e["direction"] == "credit")
    return debit == credit and debit > 0


async def post(db, region: str, currency: str, kind: str, reference_type: str, reference_id: str, idempotency_key: str,
               memo: str, entries: list[dict[str, Any]]) -> str:
    if not is_balanced(entries):
        raise ValueError("unbalanced ledger posting")
    return str(await db.fetchval("select public.post_ledger_transaction($1,$2,$3,$4,$5::uuid,$6,$7,$8::jsonb)", region, currency, kind,
                                 reference_type, reference_id, idempotency_key, memo, json.dumps(entries)))


async def balances(db, region: str, owner_type: str, owner_id: str) -> dict[str, int]:
    rows = await db.fetch("""select account_type,balance_minor from public.ledger_account_balances
      where region=$1 and owner_type=$2 and owner_id=$3::uuid""", region, owner_type, owner_id)
    return {r["account_type"]: int(r["balance_minor"]) for r in rows}
