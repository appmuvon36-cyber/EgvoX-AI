"""Phase 06 deterministic capability matching.

Pure functions only: no database, network, randomness, clock reads (the caller passes ``now``) or AI.
Hard eligibility is evaluated first; only eligible candidates receive a score. Price, rate, budget and fee
are never inputs. The weights come from an immutable, versioned ``discovery_ranking_policies`` row.
"""
from __future__ import annotations

import hashlib
import re
from dataclasses import dataclass, field
from datetime import datetime
from typing import Any, Iterable, Mapping

ROLE_QA = "freelancer_qa_specialist"
ROLE_CONTRIBUTOR = "freelancer_contributor"
FREELANCER_ROLES = frozenset({ROLE_CONTRIBUTOR, "freelancer_annotator", ROLE_QA})

COMPONENTS = (
    "capability_match", "specification_compatibility", "verified_skills", "availability_capacity",
    "sla_fit", "profile_completeness", "performance_quality", "fairness_exposure",
)
FORBIDDEN_SIGNALS = frozenset({"price", "price_fit", "rate", "budget", "fee", "cost", "commission", "low_price"})

# Project capture-specification key -> listing technical_details keys that declare the same capability.
SPEC_FIELD_MAP: dict[str, tuple[str, ...]] = {
    "perspective": ("capture_perspective",),
    "camera_mounting": ("mounting",),
    "mounting": ("mounting",),
    "resolution": ("resolutions",),
    "fps": ("fps",),
    "codec": ("formats",),
    "container": ("formats",),
    "stabilization": ("stabilization",),
    "field_of_view": ("field_of_view",),
}
DEVICE_FIELD_MAP: dict[str, tuple[str, ...]] = {
    "camera": ("devices", "camera"),
    "mounting": ("mounting",),
}
_STOPWORDS = frozenset({"and", "the", "other", "approved", "domains", "tasks", "for", "with", "of"})
_WEEKLY_FACTOR = {"day": 7.0, "week": 1.0, "month": 1.0 / 4.345}


@dataclass(frozen=True)
class RankingPolicy:
    version: int
    weights: Mapping[str, float]
    fairness: Mapping[str, Any]

    def __post_init__(self):
        unknown = set(self.weights) - set(COMPONENTS)
        if unknown:
            raise ValueError("Unknown ranking components: " + ", ".join(sorted(unknown)))
        if set(self.weights) & FORBIDDEN_SIGNALS:
            raise ValueError("Price-based ranking signals are prohibited")
        if any(float(v) < 0 for v in self.weights.values()) or sum(float(v) for v in self.weights.values()) <= 0:
            raise ValueError("Ranking weights must be non-negative with a positive total")


@dataclass
class Evaluation:
    eligible: bool
    reasons: list[str]
    score: float
    components: dict[str, dict[str, Any]] = field(default_factory=dict)
    specification: list[dict[str, str]] = field(default_factory=list)
    tiebreak: str = ""

    def snapshot(self, policy: RankingPolicy) -> dict[str, Any]:
        return {"policy_version": policy.version, "eligible": self.eligible, "reasons": list(self.reasons),
                "score": self.score, "components": self.components, "specification": self.specification}


def _norm(value: Any) -> str:
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, float) and value.is_integer():
        value = int(value)
    return re.sub(r"\s+", " ", str(value)).strip().lower()


def _as_values(value: Any) -> set[str]:
    if value is None:
        return set()
    if isinstance(value, (list, tuple, set)):
        return {_norm(v) for v in value if v is not None and not isinstance(v, (dict, list))}
    if isinstance(value, dict):
        return set()
    return {_norm(value)}


def _tokens(values: Iterable[Any]) -> set[str]:
    out: set[str] = set()
    for value in values:
        for token in re.split(r"[^a-z0-9]+", _norm(value)):
            if len(token) >= 3 and token not in _STOPWORDS:
                out.add(token)
    return out


def _listing_declared(details: Mapping[str, Any], keys: tuple[str, ...], extra: Iterable[str] = ()) -> set[str] | None:
    declared: set[str] = set()
    found = False
    for key in keys:
        if key in details and details[key] not in (None, "", []):
            found = True
            declared |= _as_values(details[key])
    extra_values = {_norm(v) for v in extra if v}
    if extra_values:
        found = True
        declared |= extra_values
    return declared if found else None


def _evaluate_requirements(spec: Mapping[str, Any], field_map: Mapping[str, tuple[str, ...]], details: Mapping[str, Any],
                           extra_by_key: Mapping[str, Iterable[str]], prefix: str) -> list[dict[str, str]]:
    results: list[dict[str, str]] = []
    for key in sorted(spec):
        item = spec[key]
        if key not in field_map or not isinstance(item, dict):
            continue
        requirement = item.get("requirement")
        if requirement not in {"required", "optional"} or "value" not in item:
            continue
        wanted = _as_values(item.get("value"))
        if not wanted:
            continue
        declared = _listing_declared(details, field_map[key], extra_by_key.get(key, ()))
        if declared is None:
            status = "undeclared"
        elif wanted & declared:
            status = "match"
        else:
            status = "mismatch"
        results.append({"field": f"{prefix}.{key}", "requirement": requirement, "status": status})
    return results


def specification_results(project: Mapping[str, Any], candidate: Mapping[str, Any]) -> list[dict[str, str]]:
    """Compare project capture/device requirements with what the capability listing declares."""
    if candidate.get("role_id") != ROLE_CONTRIBUTOR:
        return []
    details = candidate.get("technical_details") or {}
    equipment = [str(v) for v in (candidate.get("equipment_tools") or [])]
    results = _evaluate_requirements(project.get("capture_specification") or {}, SPEC_FIELD_MAP, details, {}, "capture")
    results += _evaluate_requirements(project.get("device_requirements") or {}, DEVICE_FIELD_MAP, details,
                                      {"camera": equipment}, "device")
    audio = (project.get("capture_specification") or {}).get("audio")
    if isinstance(audio, dict) and audio.get("requirement") == "required" and _norm(audio.get("value")) == "required":
        declared = details.get("audio_capability")
        status = "undeclared" if declared is None else ("match" if declared in (True, "true", "yes") else "mismatch")
        results.append({"field": "capture.audio", "requirement": "required", "status": status})
    return results


def _project_countries(project: Mapping[str, Any]) -> set[str]:
    geography = project.get("geography") or {}
    countries = geography.get("countries") if isinstance(geography, dict) else None
    if not isinstance(countries, list):
        return set()
    return {str(c).strip().upper() for c in countries if isinstance(c, str) and re.fullmatch(r"[A-Za-z]{2}", c.strip())}


def hard_eligibility(project: Mapping[str, Any], candidate: Mapping[str, Any], signals: Mapping[str, Any],
                     spec: list[dict[str, str]]) -> list[str]:
    reasons: list[str] = []
    role = candidate.get("role_id")
    if role not in FREELANCER_ROLES:
        reasons.append("unsupported_role")
    if role not in set(signals.get("persona_roles") or []):
        reasons.append("persona_role_inactive")
    if candidate.get("profile_status") != "approved" or candidate.get("listing_status") != "published":
        reasons.append("listing_not_published")
    if candidate.get("availability_status") == "unavailable":
        reasons.append("availability_unavailable")
    reasons.extend(sorted(set(signals.get("conflict_reasons") or [])))
    if role == ROLE_QA:
        if candidate.get("qualification_status") != "verified":
            reasons.append("qa_qualification_not_verified")
        if signals.get("active_non_qa_entry"):
            reasons.append("qa_contributes_to_same_project")
    elif signals.get("active_qa_entry"):
        reasons.append("qa_reviewer_on_same_project")
    countries = _project_countries(project)
    if countries:
        candidate_areas = {str(candidate.get("country_code") or "").upper()} | {
            str(c).strip().upper() for c in (candidate.get("coverage") or []) if isinstance(c, str)}
        if not countries & candidate_areas:
            reasons.append("location_outside_project_geography")
    for item in spec:
        if item["requirement"] == "required" and item["status"] != "match":
            reasons.append(f"spec_{item['status']}:{item['field']}")
    return reasons


def _capability_match(project: Mapping[str, Any], candidate: Mapping[str, Any]) -> float:
    details = candidate.get("technical_details") or {}
    listing_values = list(candidate.get("capability_tags") or [])
    for key in ("activity_domains", "specializations", "domain_knowledge", "qa_capabilities"):
        value = details.get(key)
        listing_values.extend(value if isinstance(value, list) else [value] if isinstance(value, str) else [])
    exact = {_norm(v) for v in listing_values if v}
    category = _norm(project.get("activity_category") or "")
    subcategory = _norm(project.get("activity_subcategory") or "")
    if category and (category in exact or (subcategory and subcategory in exact)):
        return 1.0
    wanted = _tokens([category, subcategory])
    if not wanted:
        return 0.0
    return round(len(wanted & _tokens(listing_values)) / len(wanted), 4)


def _weekly_capacity(units: Any, period: Any) -> float:
    try:
        return float(units) * _WEEKLY_FACTOR.get(str(period), 1.0)
    except (TypeError, ValueError):
        return 0.0


def _availability_capacity(project: Mapping[str, Any], candidate: Mapping[str, Any]) -> float:
    availability = {"available": 1.0, "limited": 0.5}.get(candidate.get("availability_status"), 0.0)
    quantity, days = project.get("target_quantity"), project.get("target_duration_days")
    capacity_factor = 1.0
    try:
        if quantity and days:
            weekly_need = float(quantity) / max(float(days) / 7.0, 1.0 / 7.0)
            if weekly_need > 0:
                capacity_factor = min(1.0, _weekly_capacity(candidate.get("capacity_units"), candidate.get("capacity_period")) / weekly_need)
    except (TypeError, ValueError):
        capacity_factor = 1.0
    return round(0.6 * availability + 0.4 * capacity_factor, 4)


def _sla_fit(hours: Any) -> float:
    try:
        value = int(hours)
    except (TypeError, ValueError):
        return 0.0
    if value <= 24:
        return 1.0
    if value <= 48:
        return 0.75
    if value <= 72:
        return 0.5
    return 0.25


def _verified_skills(candidate: Mapping[str, Any]) -> float:
    base = 0.5 if candidate.get("qualification_status") == "verified" else 0.0
    total = int(candidate.get("skill_count") or 0)
    verified = int(candidate.get("verified_skill_count") or 0)
    return round(base + (0.5 * min(verified, total) / total if total else 0.0), 4)


def _profile_completeness(candidate: Mapping[str, Any]) -> float:
    checks = (
        float(candidate.get("experience_years") or 0) > 0,
        bool(candidate.get("coverage")),
        int(candidate.get("skill_count") or 0) > 0,
        int(candidate.get("portfolio_count") or 0) > 0,
    )
    return sum(checks) / len(checks)


def _fairness(candidate: Mapping[str, Any], signals: Mapping[str, Any], policy: RankingPolicy, now: datetime) -> float:
    published_at = candidate.get("published_at")
    new_days = int(policy.fairness.get("new_listing_days", 30))
    low_exposure = int(policy.fairness.get("low_exposure_shortlists", 3))
    is_new = isinstance(published_at, datetime) and (now - published_at).days <= new_days
    is_low = int(signals.get("exposure_count") or 0) < low_exposure
    return 1.0 if (is_new and is_low) else 0.5 if (is_new or is_low) else 0.0


def tiebreak_key(project_id: str, candidate: Mapping[str, Any]) -> str:
    """Stable per-project ordering for equal scores; avoids systematically favouring recency or IDs."""
    raw = f"{project_id}:{candidate.get('freelancer_user_id')}:{candidate.get('listing_id')}"
    return hashlib.sha256(raw.encode()).hexdigest()


def evaluate(project: Mapping[str, Any], candidate: Mapping[str, Any], signals: Mapping[str, Any],
             policy: RankingPolicy, now: datetime) -> Evaluation:
    spec = specification_results(project, candidate)
    reasons = hard_eligibility(project, candidate, signals, spec)
    tiebreak = tiebreak_key(str(project.get("id")), candidate)
    if reasons:
        return Evaluation(False, reasons, 0.0, {}, spec, tiebreak)
    optional = [s for s in spec if s["requirement"] == "optional"]
    spec_value: float | None
    if candidate.get("role_id") != ROLE_CONTRIBUTOR:
        spec_value = None
    elif optional:
        spec_value = round(sum(1 for s in optional if s["status"] == "match") / len(optional), 4)
    else:
        spec_value = 1.0
    sample = int(candidate.get("accepted_work_sample") or 0)
    min_sample = int(policy.fairness.get("min_performance_sample", 5))
    performance = None if sample < min_sample else float(candidate.get("accepted_work_quality") or 0.0)
    values: dict[str, float | None] = {
        "capability_match": _capability_match(project, candidate),
        "specification_compatibility": spec_value,
        "verified_skills": _verified_skills(candidate),
        "availability_capacity": _availability_capacity(project, candidate),
        "sla_fit": _sla_fit(candidate.get("sla_response_hours")),
        "profile_completeness": _profile_completeness(candidate),
        "performance_quality": performance,
        "fairness_exposure": _fairness(candidate, signals, policy, now),
    }
    components: dict[str, dict[str, Any]] = {}
    weighted = total = 0.0
    for name in COMPONENTS:
        weight = float(policy.weights.get(name, 0))
        value = values[name]
        status = "scored" if value is not None else (
            "insufficient_sample" if name == "performance_quality" else "not_applicable")
        components[name] = {"weight": weight, "value": value, "status": status}
        if value is not None and weight > 0:
            weighted += weight * value
            total += weight
    score = round(100.0 * weighted / total, 3) if total else 0.0
    return Evaluation(True, [], score, components, spec, tiebreak)


def rank(project: Mapping[str, Any], candidates: Iterable[Mapping[str, Any]], signals_by_user: Mapping[str, Mapping[str, Any]],
         policy: RankingPolicy, now: datetime) -> tuple[list[tuple[Mapping[str, Any], Evaluation]], dict[str, int]]:
    """Return eligible candidates ordered by score then tiebreak, and a count of exclusion reasons."""
    eligible: list[tuple[Mapping[str, Any], Evaluation]] = []
    excluded: dict[str, int] = {}
    for candidate in candidates:
        result = evaluate(project, candidate, signals_by_user.get(str(candidate.get("freelancer_user_id")), {}), policy, now)
        if result.eligible:
            eligible.append((candidate, result))
        else:
            for reason in result.reasons:
                key = reason.split(":", 1)[0]
                excluded[key] = excluded.get(key, 0) + 1
    eligible.sort(key=lambda pair: (-pair[1].score, pair[1].tiebreak))
    return eligible, excluded
