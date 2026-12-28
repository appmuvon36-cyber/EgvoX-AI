"""Phase 11 pure rules: technical validation against the bound capture specification, accepted-unit measurement,
payable calculation under the Work Order terms, fee proration from the immutable fee snapshot and evidence hashing.

All money is integer minor units. Cumulative proration (floor of total * cumulative / base) guarantees that the sum of
all partial releases equals the agreed totals exactly once everything is accepted, with no rounding drift.
"""
from __future__ import annotations

import json
from dataclasses import dataclass, asdict
from typing import Any

from domains.capture.catalog import canonical_sha256

RESOLUTION_SHORT_SIDE = {"720p": 720, "1080p": 1080, "1440p": 1440, "2160p": 2160}
MIME_CONTAINER = {"video/mp4": "mp4", "video/quicktime": "mov", "video/x-matroska": "mkv", "video/webm": "webm"}
COUNT_BASES = {"clip", "session", "task", "frame", "annotation_unit", "qa_unit"}
DURATION_BASES = {"accepted_video_hour"}
# Why a batch released nothing. The earnings of the Capture app map these texts to codes.
MILESTONE_INCOMPLETE = "Milestone-priced Work Orders release the milestone when every file of the batch is accepted."
MILESTONE_RELEASED = "Milestone already fully released."
NO_ACCEPTED_UNITS = "No accepted units in this batch."
MILESTONE_CAP = "Milestone cap reached; accepted units are recorded but not payable beyond the milestone amount."
FEE_COMPONENTS = ("platform_fee_minor", "processing_fee_minor", "withholding_minor", "admin_fee_minor", "transaction_fee_minor")


# ------------------------------------------------------------------------------------------- technical validation
def _check(field: str, requirement: str, ok: bool | None, expected: Any, actual: Any) -> dict[str, Any]:
    if ok is None:  # metadata unavailable
        outcome = "fail" if requirement == "required" else "warning"
        return {"field": field, "requirement": requirement, "outcome": outcome, "expected": expected, "actual": None,
                "detail": "metadata_unavailable"}
    outcome = "pass" if ok else ("fail" if requirement == "required" else "warning")
    return {"field": field, "requirement": requirement, "outcome": outcome, "expected": expected, "actual": actual}


def technical_checks(fields: dict[str, Any], media: dict[str, Any]) -> tuple[str, list[dict[str, Any]]]:
    """Compare probed media metadata with the bound specification version. Returns (outcome, per-field results).
    Fields that need human judgement (activity, privacy, lighting, ...) are left to the reviewer checklist."""
    results: list[dict[str, Any]] = []

    def spec(key: str):
        entry = fields.get(key) or {}
        req = entry.get("requirement", "optional")
        return (None, req) if req == "not_applicable" or entry.get("value") in (None, "", []) else (entry.get("value"), req)

    width, height = media.get("width"), media.get("height")
    value, req = spec("resolution")
    if value:
        target = RESOLUTION_SHORT_SIDE.get(value)
        short = min(width, height) if width and height else None
        results.append(_check("resolution", req, None if short is None else short >= target, value, f"{width}x{height}" if short else None))
    value, req = spec("fps")
    if value:
        fps = media.get("frame_rate")
        fps = float(fps) if fps is not None else None
        results.append(_check("fps", req, None if fps is None else abs(fps - float(value)) <= max(0.5, float(value) * 0.01), value, fps))
    value, req = spec("codec")
    if value:
        codec = (media.get("video_codec") or "").lower() or None
        allowed = value if isinstance(value, list) else [value]
        results.append(_check("codec", req, None if codec is None else codec in allowed, allowed, codec))
    value, req = spec("container")
    if value:
        container = MIME_CONTAINER.get(media.get("mime_type") or "")
        allowed = value if isinstance(value, list) else [value]
        results.append(_check("container", req, None if container is None else container in allowed, allowed, container))
    duration_s = (media.get("duration_ms") or 0) / 1000 if media.get("duration_ms") is not None else None
    for key, cmp in (("min_clip_duration_seconds", lambda d, v: d >= v), ("max_clip_duration_seconds", lambda d, v: d <= v)):
        value, req = spec(key)
        if value:
            results.append(_check(key, req, None if duration_s is None else cmp(duration_s, float(value)), value, duration_s))
    value, req = spec("audio")
    if value in ("required", "forbidden"):
        has_audio = bool(media.get("audio_codec"))
        results.append(_check("audio", req, has_audio if value == "required" else not has_audio, value, "present" if has_audio else "absent"))
    value, req = spec("orientation")
    if value:
        actual = None if not (width and height) else ("landscape" if width >= height else "portrait")
        results.append(_check("orientation", req, None if actual is None else actual == value, value, actual))
    outcome = "fail" if any(r["outcome"] == "fail" for r in results) else "warning" if any(r["outcome"] == "warning" for r in results) else "pass"
    return outcome, results


# ------------------------------------------------------------------------------------------------- accepted units
def unit_basis(price_basis: str) -> str:
    if price_basis in COUNT_BASES:
        return "count"
    if price_basis in DURATION_BASES:
        return "duration"
    return "milestone"  # fixed / hourly / project / milestone: the milestone amount is released when its batch is fully accepted


def units_milli(basis: str, accepted_items: list[dict[str, Any]]) -> int:
    """Accepted units in thousandths: files for count bases, hours of accepted duration for accepted_video_hour."""
    if basis == "count":
        return 1000 * len(accepted_items)
    if basis == "duration":
        return sum(int(i.get("duration_ms") or 0) for i in accepted_items) // 3600
    return 0


def volume_milli(volume: Any) -> int:
    value = round(float(volume) * 1000)
    if value <= 0:
        raise ValueError("Work Order volume must be positive")
    return value


@dataclass(frozen=True)
class Release:
    direction: str  # release | reversal | none
    gross_minor: int
    platform_fee_minor: int
    processing_fee_minor: int
    withholding_minor: int
    admin_fee_minor: int
    transaction_fee_minor: int
    recruiter_minor: int
    net_minor: int
    platform_fee_payer: str
    capped_minor: int = 0
    reason: str | None = None

    def as_dict(self) -> dict[str, Any]:
        return asdict(self)


def target_cumulative_gross(gross_total: int, volume_m: int, cumulative_units_m: int) -> int:
    return min(gross_total, (gross_total * cumulative_units_m) // volume_m)


def split(snapshot: dict[str, Any], prev_cum_gross: int, new_cum_gross: int, capped: int = 0, reason: str | None = None) -> Release:
    """Prorate the fee snapshot between two cumulative released-gross positions. Works in both directions."""
    base = int(snapshot["freelancer_gross_minor"])
    payer = snapshot.get("platform_fee_payer", "freelancer")
    if base <= 0:
        raise ValueError("fee snapshot gross must be positive")
    lo, hi = sorted((prev_cum_gross, new_cum_gross))
    delta_gross = hi - lo
    parts = {c: (int(snapshot.get(c) or 0) * hi) // base - (int(snapshot.get(c) or 0) * lo) // base for c in FEE_COMPONENTS}
    platform_on_freelancer = parts["platform_fee_minor"] if payer == "freelancer" else 0
    platform_on_recruiter = parts["platform_fee_minor"] if payer == "recruiter" else 0
    net = delta_gross - parts["withholding_minor"] - parts["admin_fee_minor"] - parts["transaction_fee_minor"] - platform_on_freelancer
    if net < 0:
        raise ValueError("prorated fees exceed the released gross")
    recruiter = delta_gross + parts["processing_fee_minor"] + platform_on_recruiter
    direction = "none" if delta_gross == 0 else ("release" if new_cum_gross > prev_cum_gross else "reversal")
    return Release(direction, delta_gross, parts["platform_fee_minor"], parts["processing_fee_minor"], parts["withholding_minor"],
                   parts["admin_fee_minor"], parts["transaction_fee_minor"], recruiter, net, payer, capped, reason)


def batch_release(*, price_basis: str, volume: Any, gross_total: int, snapshot: dict[str, Any], milestone_amount: int,
                  milestone_released: int, wo_released: int, wo_units_before: int, batch_units: int,
                  accepted: int, rework: int, rejected: int) -> Release:
    """Payable for one finalized batch (PRD §9.3, §12.3). Accepted units are released even when other files of the batch
    need rework, are rejected or are disputed; milestones act as payment caps (tranches)."""
    basis = unit_basis(price_basis)
    remaining = max(0, milestone_amount - milestone_released)
    if basis == "milestone":
        if accepted == 0 or rework or rejected:
            return split(snapshot, wo_released, wo_released, reason=MILESTONE_INCOMPLETE)
        return split(snapshot, wo_released, wo_released + remaining, reason=None if remaining else MILESTONE_RELEASED)
    if batch_units == 0:
        return split(snapshot, wo_released, wo_released, reason=NO_ACCEPTED_UNITS)
    target = target_cumulative_gross(gross_total, volume_milli(volume), wo_units_before + batch_units)
    raw = max(0, target - wo_released)
    delta = min(raw, remaining)
    reason = None if delta else MILESTONE_CAP
    return split(snapshot, wo_released, wo_released + delta, capped=raw - delta, reason=reason)


def reversal(*, price_basis: str, volume: Any, gross_total: int, snapshot: dict[str, Any], wo_released: int, wo_units_after: int,
             review_released: int) -> Release:
    """Compensating reversal when a dispute overturns an acceptance. Never reverses more than this batch released."""
    basis = unit_basis(price_basis)
    if basis == "milestone":
        target = wo_released - review_released
    else:
        target = max(wo_released - review_released, target_cumulative_gross(gross_total, volume_milli(volume), wo_units_after))
    return split(snapshot, wo_released, min(wo_released, target))


def evidence_manifest(**parts: Any) -> tuple[dict[str, Any], str]:
    # Normalize (timestamps, UUIDs) to plain JSON first so the stored manifest and its hash are identical.
    manifest = json.loads(json.dumps({"schema": "egvox.acceptance_evidence.v1", **parts}, default=str))
    return manifest, canonical_sha256(manifest)
