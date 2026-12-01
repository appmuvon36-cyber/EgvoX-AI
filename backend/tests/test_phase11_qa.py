"""Phase 11 Data QA & Acceptance: technical validation, accepted units, payable calculation, fee proration and ledger balance."""
from pathlib import Path

import pytest

from domains.payments import ledger
from domains.qa.rules import (
    batch_release, evidence_manifest, reversal, split, technical_checks, unit_basis, units_milli, volume_milli,
)

ROOT = Path(__file__).resolve().parents[1]
SPEC = {"resolution": {"requirement": "required", "value": "1080p"}, "fps": {"requirement": "required", "value": 30},
        "codec": {"requirement": "optional", "value": ["h264", "hevc"]}, "container": {"requirement": "required", "value": ["mp4"]},
        "min_clip_duration_seconds": {"requirement": "required", "value": 60}, "audio": {"requirement": "optional", "value": "forbidden"},
        "orientation": {"requirement": "not_applicable", "value": "landscape"}, "activity_sequence": {"requirement": "required", "value": "restock"}}
GOOD = {"width": 1920, "height": 1080, "frame_rate": 29.97, "video_codec": "h264", "mime_type": "video/mp4", "duration_ms": 75000, "audio_codec": None}
V2 = {"freelancer_gross_minor": 100000, "platform_fee_minor": 10000, "platform_fee_payer": "freelancer", "processing_fee_minor": 0,
      "withholding_minor": 2500, "admin_fee_minor": 1000, "transaction_fee_minor": 333, "recruiter_total_minor": 100000, "freelancer_net_minor": 86167}
LEGACY = {"freelancer_gross_minor": 100000, "platform_fee_minor": 10000, "platform_fee_payer": "recruiter", "processing_fee_minor": 2900,
          "withholding_minor": 0, "admin_fee_minor": 0, "transaction_fee_minor": 0, "recruiter_total_minor": 112900, "freelancer_net_minor": 100000}


def test_technical_checks_pass_and_skip_human_fields():
    outcome, results = technical_checks(SPEC, GOOD)
    assert outcome == "pass"
    assert {r["field"] for r in results} == {"resolution", "fps", "codec", "container", "min_clip_duration_seconds", "audio"}


def test_required_mismatch_fails_optional_mismatch_warns():
    outcome, results = technical_checks(SPEC, {**GOOD, "height": 720, "width": 1280})
    assert outcome == "fail" and next(r for r in results if r["field"] == "resolution")["outcome"] == "fail"
    outcome, results = technical_checks(SPEC, {**GOOD, "video_codec": "vp9", "audio_codec": "aac"})
    assert outcome == "warning"
    assert {r["field"] for r in results if r["outcome"] == "warning"} == {"codec", "audio"}


def test_missing_metadata_fails_required_fields():
    outcome, results = technical_checks(SPEC, {**GOOD, "frame_rate": None, "duration_ms": None})
    assert outcome == "fail"
    assert all(r["detail"] == "metadata_unavailable" for r in results if r["field"] in ("fps", "min_clip_duration_seconds"))


def test_portrait_short_side_counts_for_resolution():
    assert technical_checks({"resolution": SPEC["resolution"]}, {**GOOD, "width": 1080, "height": 1920})[0] == "pass"


def test_unit_bases():
    assert unit_basis("clip") == "count" and unit_basis("accepted_video_hour") == "duration" and unit_basis("fixed") == "milestone"
    assert units_milli("count", [{}, {}]) == 2000
    assert units_milli("duration", [{"duration_ms": 1_800_000}, {"duration_ms": 1_800_000}]) == 1000
    assert volume_milli(10.5) == 10500
    with pytest.raises(ValueError):
        volume_milli(0)


def test_partial_acceptance_releases_accepted_units_only():
    # 10 clips for 100000; one milestone of 100000. 3 accepted, 1 rework, 1 rejected in this batch.
    rel = batch_release(price_basis="clip", volume=10, gross_total=100000, snapshot=V2, milestone_amount=100000, milestone_released=0,
                        wo_released=0, wo_units_before=0, batch_units=3000, accepted=3, rework=1, rejected=1)
    assert rel.direction == "release" and rel.gross_minor == 30000 and rel.capped_minor == 0
    assert rel.net_minor == 30000 - 3000 - 750 - 300 - 99


def test_milestone_cap_limits_release():
    rel = batch_release(price_basis="clip", volume=10, gross_total=100000, snapshot=V2, milestone_amount=20000, milestone_released=0,
                        wo_released=0, wo_units_before=0, batch_units=3000, accepted=3, rework=0, rejected=0)
    assert rel.gross_minor == 20000 and rel.capped_minor == 10000


def test_milestone_basis_needs_full_batch_acceptance():
    partial = batch_release(price_basis="fixed", volume=1, gross_total=100000, snapshot=V2, milestone_amount=60000, milestone_released=0,
                            wo_released=0, wo_units_before=0, batch_units=0, accepted=2, rework=1, rejected=0)
    assert partial.direction == "none" and partial.reason
    full = batch_release(price_basis="fixed", volume=1, gross_total=100000, snapshot=V2, milestone_amount=60000, milestone_released=0,
                         wo_released=0, wo_units_before=0, batch_units=0, accepted=3, rework=0, rejected=0)
    assert full.gross_minor == 60000


def test_cumulative_proration_has_no_rounding_drift():
    released, units, totals = 0, 0, {"gross": 0, "net": 0, "fees": 0}
    for batch in (3000, 3000, 4000):  # 3 + 3 + 4 clips of 10 at 100000
        rel = batch_release(price_basis="clip", volume=10, gross_total=100000, snapshot=V2, milestone_amount=100000, milestone_released=released,
                            wo_released=released, wo_units_before=units, batch_units=batch, accepted=1, rework=0, rejected=0)
        released += rel.gross_minor
        units += batch
        totals["net"] += rel.net_minor
        totals["fees"] += rel.platform_fee_minor + rel.admin_fee_minor + rel.transaction_fee_minor + rel.withholding_minor
    assert released == 100000 and totals["net"] == V2["freelancer_net_minor"]
    assert totals["fees"] == 10000 + 1000 + 333 + 2500


def test_split_balances_ledger_for_both_fee_models():
    for snap in (V2, LEGACY):
        rel = split(snap, 0, 33333).as_dict()
        assert rel["recruiter_minor"] == rel["gross_minor"] + rel["processing_fee_minor"] + (rel["platform_fee_minor"] if snap["platform_fee_payer"] == "recruiter" else 0)
        assert ledger.is_balanced(ledger.acceptance_release("o", "f", rel))
        assert ledger.is_balanced(ledger.acceptance_reversal("o", "f", rel))
    full = split(LEGACY, 0, 100000)
    assert full.recruiter_minor == LEGACY["recruiter_total_minor"] and full.net_minor == LEGACY["freelancer_net_minor"]


def test_reversal_never_exceeds_batch_release():
    rel = reversal(price_basis="clip", volume=10, gross_total=100000, snapshot=V2, wo_released=50000, wo_units_after=2000, review_released=10000)
    assert rel.direction == "reversal" and rel.gross_minor == 10000
    rel = reversal(price_basis="clip", volume=10, gross_total=100000, snapshot=V2, wo_released=50000, wo_units_after=4000, review_released=30000)
    assert rel.gross_minor == 10000


def test_evidence_hash_is_deterministic():
    a, ha = evidence_manifest(b=1, a=[1, 2])
    b, hb = evidence_manifest(a=[1, 2], b=1)
    assert ha == hb and a["schema"] == "egvox.acceptance_evidence.v1"


def test_router_contracts():
    src = (ROOT / "domains/qa/api/router.py").read_text()
    for route in ('"/work-orders/{work_order_id}/qa/reviews"', '"/qa/reviews/{review_id}/decisions"', '"/qa/queues"', '"/qa/reviews/{review_id}/finalize"',
                  '"/admin/disputes"', '"/admin/disputes/{dispute_id}/decision"', '"/qa/disputes/{dispute_id}/respond"'):
        assert route in src
    # Idempotent commands (AGENTS.md §7) and no free-form chat: dispute communication is a structured event log.
    for command in ("qa.review.submit", "qa.review.decision", "qa.review.finalize", "qa.dispute.open", "qa.dispute.decide"):
        assert command in src
    assert "messages" not in src.lower().replace("message=", "").replace('"message"', "")


def test_reviewer_media_access_requires_active_assignment():
    src = (ROOT / "domains/media/api/router.py").read_text()
    assert "qa_assignments a on a.review_id=i.review_id" in src and "a.status in ('assigned','reviewing')" in src


def test_migration_enforces_independence_and_revision_limits():
    sql = (ROOT.parent / "supabase/migrations/20261130000800_phase11_data_qa_acceptance.sql").read_text().lower()
    for invariant in ("reviewers cannot review their own submissions", "independent reviewers cannot be members of the recruiting organization",
                      "the reviewer contributed media to this project", "revision limit reached", "no discretionary rejection without a reason code",
                      "a dispute can be appealed once", "acceptance records are immutable", "every item needs a decision before the batch is finalized"):
        assert invariant in sql
    assert "from public,anon,authenticated" in sql and "grant select,insert,update" in sql
