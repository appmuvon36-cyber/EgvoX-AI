"""Capture C11: what a contributor earned, read from the Phase 11 acceptance records. Nothing here pays; an estimate uses the same rules as the release.

A batch is the unit of payment. An amount is never divided between the recordings of one batch.
"""
from __future__ import annotations

from typing import Any

from domains.qa.rules import (
    MILESTONE_CAP, MILESTONE_INCOMPLETE, MILESTONE_RELEASED, NO_ACCEPTED_UNITS, Release, batch_release, unit_basis, units_milli,
)

_TEXTS = {MILESTONE_INCOMPLETE: "batch_incomplete", MILESTONE_RELEASED: "milestone_released", NO_ACCEPTED_UNITS: "nothing_accepted", MILESTONE_CAP: "milestone_limit",
          None: "no_amount_change"}


def reason(payment_status: str, direction: str, text: str | None) -> str | None:
    """The code that the app explains; the texts are in the app."""
    if payment_status in ("released", "reversed"):
        return None
    if payment_status == "release_blocked":
        return "release_waiting"
    return "adjustment_by_finance" if direction == "reversal" else _TEXTS.get(text, "other")


def bucket() -> dict[str, Any]:
    return {"recordings": 0, "net_minor": 0, "recordings_without_amount": 0}


def _add(target: dict[str, Any], recordings: int, net: int | None) -> None:
    target["recordings"] += recordings
    if net is None:
        target["recordings_without_amount"] += recordings
    else:
        target["net_minor"] += net


def estimate(batches: list[dict[str, Any]]) -> dict[str, dict[str, dict[str, Any]]]:
    """Open batches in the order they were submitted -> per currency what is accepted already and what still waits for a decision.

    Each batch has work_order_id, currency, terms, fee_snapshot, milestone_sequence, milestone_minor, milestone_released, released_minor, released_units and
    items (status, duration_ms, capture). The estimate assumes that every open file is accepted.
    """
    out: dict[str, dict[str, dict[str, Any]]] = {}
    orders: dict[str, list[int]] = {}
    milestones: dict[tuple[str, int], int] = {}
    for b in batches:
        totals = out.setdefault(b["currency"], {"pending": bucket(), "approved": bucket()})
        by_status = {s: [i for i in b["items"] if i["status"] == s] for s in ("accepted", "pending", "rework", "rejected")}
        accepted, pending, refused = by_status["accepted"], by_status["pending"], len(by_status["rework"]) + len(by_status["rejected"])
        counts = [sum(1 for i in rows if i["capture"]) for rows in (accepted, pending)]
        key = (b["work_order_id"], b["milestone_sequence"])
        released, units = orders.setdefault(b["work_order_id"], [b["released_minor"], b["released_units"]])
        in_milestone = milestones.setdefault(key, b["milestone_released"])
        price_basis = b["terms"].get("price_basis", "fixed")
        basis = unit_basis(price_basis)

        def price(rows: list[dict[str, Any]]) -> Release:
            return batch_release(price_basis=price_basis, volume=b["terms"].get("volume", 1), gross_total=int(b["terms"]["freelancer_gross_minor"]),
                                 snapshot=b["fee_snapshot"], milestone_amount=b["milestone_minor"], milestone_released=in_milestone, wo_released=released,
                                 wo_units_before=units, batch_units=units_milli(basis, rows), accepted=len(rows), rework=refused, rejected=0)
        try:
            full = price(accepted + pending)
            # A milestone is paid as a whole, so nothing is certain while a file waits.
            sure = 0 if basis == "milestone" and pending else price(accepted).net_minor
        except (KeyError, ValueError):  # terms without a usable price; the recordings still count
            _add(totals["approved"], counts[0], None)
            _add(totals["pending"], counts[1], None)
            continue
        _add(totals["approved"], counts[0], sure)
        _add(totals["pending"], counts[1], max(0, full.net_minor - sure))
        orders[b["work_order_id"]] = [released + full.gross_minor, units + units_milli(basis, accepted + pending)]
        milestones[key] = in_milestone + full.gross_minor
    return out
