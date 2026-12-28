"""Capture C10: compares server facts with a published QA policy (FR-C-63, 64; CAPTURE_ENGINE_DESIGN.md section 7.3).

The result is advice for the reviewer. Nothing here reads or writes a database, and the same input always gives the same bytes.
"""
from __future__ import annotations

from typing import Any, Mapping

from domains.capture.contracts import canonical_bytes
from domains.qa.rules import technical_checks

EVALUATOR_VERSION = 1
# Metric: (type, needs the video analysis of C8). Metrics of detection and movement are not here, so a policy cannot enable them yet.
METRICS: dict[str, tuple[type, bool]] = {
    "checksum_matches": (bool, False), "rights_gate_passed": (bool, False), "content_unique": (bool, False), "device_active": (bool, False),
    "recorded_in_task_window": (bool, False), "specification_checks_passed": (bool, False),
    "analysis_succeeded": (bool, True), "frames_match_sidecar": (bool, True),
    "longest_frame_gap_ms": (int, True), "repeated_frames_permille": (int, True), "dropped_frames": (int, True),
    "luma_median": (int, True), "sharpness_median": (int, True),
}
# The first class with a failed gate wins; nothing is averaged.
ORDER = ("POLICY_BLOCKED", "PROCESSING_FAILED", "REJECTED", "REVISION_REQUIRED", "REVIEW_REQUIRED")


def enabled_gates(policy: Mapping[str, Any]) -> list[tuple[int, dict[str, Any]]]:
    return [(i, g) for i, g in enumerate(policy["gates"]) if g["enabled"]]


def metric_known(condition: Mapping[str, Any]) -> bool:
    kind = METRICS.get(condition["metric"], (None,))[0]
    return kind is (bool if condition["operator"] == "is_true" else int)


def needs_analysis(policy: Mapping[str, Any]) -> bool:
    return any(METRICS[g["condition"]["metric"]][1] for _, g in enabled_gates(policy))


def measure(item: Mapping[str, Any]) -> dict[str, bool | int | None]:
    """The metrics of one recording. None: this could not be measured."""
    values: dict[str, bool | int | None] = dict.fromkeys(METRICS)
    values.update(item["facts"])
    values["specification_checks_passed"] = technical_checks(item["fields"] or {}, item["media"])[0] != "fail"
    analysis = item["analysis"]
    if analysis:
        values["analysis_succeeded"] = analysis["status"] == "succeeded"
        summary = analysis["summary"] or {}
        frames, gap, sidecar = summary.get("frames"), (summary.get("frame_interval_us") or {}).get("max"), summary.get("sidecar")
        if values["analysis_succeeded"] and frames:
            values["longest_frame_gap_ms"] = None if gap is None else -(-gap // 1000)
            values["repeated_frames_permille"] = summary["repeated_frames"] * 1000 // frames
            for name in ("luma_median", "sharpness"):
                spread = summary.get(name)  # 5th, 50th, 95th percentile and maximum over the frames
                values["sharpness_median" if name == "sharpness" else name] = spread[1] if spread else None
            if sidecar:
                values["frames_match_sidecar"], values["dropped_frames"] = sidecar["frames_match"], sidecar["drops"]
    return values


def _check(condition: Mapping[str, Any], value: bool | int | None) -> str:
    if value is None or not metric_known(condition):
        return "not_evaluated"
    limit = condition.get("threshold")
    passed = value if condition["operator"] == "is_true" else value >= limit if condition["operator"] == "gte" else value <= limit
    return "pass" if passed else "fail"


def evaluate(item: Mapping[str, Any]) -> dict[str, Any]:
    """The evidence for one row of capture_qa_evaluations_due()."""
    policy, values = item["policy"], measure(item)
    gates = []
    for _, gate in enabled_gates(policy):
        condition = gate["condition"]
        value = values.get(condition["metric"])
        gates.append({"key": gate["key"], "stage": gate["stage"], "severity": gate["severity"], "metric": condition["metric"], "operator": condition["operator"],
                      "threshold": condition.get("threshold"), "value": value, "result": _check(condition, value), "on_fail": gate["on_fail"],
                      "reason_codes": gate["reason_codes"]})
    failed = {g["on_fail"] for g in gates if g["result"] == "fail"}
    missing = any(g["result"] == "not_evaluated" for g in gates)
    decision = next((c for c in ORDER if c in failed), "REVIEW_REQUIRED" if missing else "ACCEPTED")
    reasons = {code for g in gates if g["result"] == "fail" and g["on_fail"] == decision for code in g["reason_codes"]}
    if missing and decision == "REVIEW_REQUIRED":
        reasons.add("evidence_unavailable")
    analysis = item["analysis"]
    return {"evaluator_version": EVALUATOR_VERSION, "policy_version_id": item["policy_version_id"], "policy_sha256": item["policy_sha256"],
            "video_sha256": item["media"]["sha256"], "analysis_id": item["analysis_id"], "analysis_version": analysis["version"] if analysis else None,
            "class": decision, "reason_codes": sorted(reasons), "gates": gates}


def evaluate_bytes(item: Mapping[str, Any]) -> tuple[str, bytes]:
    result = evaluate(item)
    return result["class"], canonical_bytes(result)
