"""Capture C10: QA policies and automated evidence. The thresholds here are synthetic and mean nothing."""
import copy
import json
from uuid import uuid4

import asyncpg
import pytest

import workers.media_pipeline as mp
from domains.capture.contracts import canonical_bytes
from domains.capture.evaluation import METRICS, evaluate, evaluate_bytes
from test_capture_devices import PACKAGES, code, conforms, needs_db, world  # noqa: F401
from test_capture_qa import Bench, bench  # noqa: F401
from test_capture_tasks import lab  # noqa: F401
from test_capture_uploads import desk, make_video, needs_ffmpeg  # noqa: F401

EXAMPLE = json.loads((PACKAGES / "json-schemas/capture/examples/qa-policy.json").read_text())
POLICIES = "/admin/capture/qa-policies"
SUMMARY = {"frames": 100, "frame_interval_us": {"max": 40_001}, "repeated_frames": 5, "luma_median": [1, 90, 120, 130], "sharpness": [1, 200, 300, 400],
           "sidecar": {"frames_match": True, "drops": 2}}


def gate(metric, on_fail="REVIEW_REQUIRED", operator="is_true", threshold=None, reasons=("metadata_incomplete",), **over):
    hard = on_fail in ("POLICY_BLOCKED", "PROCESSING_FAILED")
    return {"key": f"{metric}_{on_fail.lower()}", "stage": "technical", "severity": "hard" if hard else "soft", "enabled": True,
            "condition": {"metric": metric, "operator": operator, **({"threshold": threshold} if threshold else {})}, "on_fail": on_fail,
            "reason_codes": list(reasons), **over}


def item(*gates, analysis=None, **facts):
    return {"policy": {"gates": list(gates), "routing": {}}, "policy_version_id": "p", "policy_sha256": "0" * 64, "analysis_id": "a" if analysis else None,
            "analysis": analysis, "fields": {}, "media": {"sha256": "1" * 64, "duration_ms": 1000},
            "facts": {"checksum_matches": True, "rights_gate_passed": True, "content_unique": True, "device_active": True, "recorded_in_task_window": True, **facts}}


DONE = {"status": "succeeded", "version": 1, "summary": SUMMARY}


@pytest.mark.parametrize("expected,reasons,row", [
    ("ACCEPTED", [], item(gate("checksum_matches", "PROCESSING_FAILED"))),
    ("POLICY_BLOCKED", ["b"], item(gate("rights_gate_passed", "POLICY_BLOCKED", reasons=["b"]), gate("checksum_matches", "PROCESSING_FAILED", reasons=["a"]),
                                   rights_gate_passed=False, checksum_matches=False)),
    ("PROCESSING_FAILED", ["a"], item(gate("content_unique", "REJECTED"), gate("checksum_matches", "PROCESSING_FAILED", reasons=["a"]), checksum_matches=False, content_unique=False)),
    ("REJECTED", ["r"], item(gate("content_unique", "REJECTED", reasons=["r"]), gate("device_active", "REVISION_REQUIRED"), content_unique=False, device_active=False)),
    ("REVISION_REQUIRED", ["v"], item(gate("device_active", "REVISION_REQUIRED", reasons=["v"]), gate("analysis_succeeded"), device_active=False)),
    ("REVIEW_REQUIRED", ["evidence_unavailable"], item(gate("checksum_matches", "PROCESSING_FAILED"), gate("analysis_succeeded"))),
    ("REVIEW_REQUIRED", ["w"], item(gate("recorded_in_task_window", reasons=["w"]), recorded_in_task_window=False)),
    ("ACCEPTED", [], item(gate("longest_frame_gap_ms", operator="lte", threshold=41), gate("sharpness_median", operator="gte", threshold=200),
                          gate("repeated_frames_permille", operator="lte", threshold=50), gate("dropped_frames", operator="lte", threshold=2), analysis=DONE)),
    ("REVIEW_REQUIRED", ["metadata_incomplete"], item(gate("longest_frame_gap_ms", operator="lte", threshold=40), analysis=DONE)),
    ("REVIEW_REQUIRED", ["evidence_unavailable"], item(gate("luma_median", operator="gte", threshold=1), analysis={**DONE, "status": "failed", "summary": None})),
    ("ACCEPTED", [], item(gate("device_active", "REJECTED", enabled=False), device_active=False)),
])
def test_the_first_matching_class_wins(expected, reasons, row):
    result = evaluate(row)
    assert (result["class"], result["reason_codes"]) == (expected, reasons)
    assert evaluate_bytes(row) == evaluate_bytes(copy.deepcopy(row)) == (expected, canonical_bytes(result))


def document(*gates, minutes=30, **over):
    doc = {**copy.deepcopy(EXAMPLE), "policy_version_id": str(uuid4()), **over}
    if gates:
        doc["gates"] = [gate("checksum_matches", "PROCESSING_FAILED", reasons=["file_corrupt"]), *gates]
    if minutes:
        doc["routing"]["evidence_deadline_minutes"] = minutes
    return doc


async def draft(lab, *gates, **over):  # noqa: F811
    over.setdefault("version", await lab.pool.fetchval("select coalesce(max(version),0)+1 from public.capture_qa_policies"))
    doc = document(*gates, **over)
    r = await lab.staff.call("POST", POLICIES, {"policy": doc})
    assert r.status_code == 201, r.text
    return doc, f"{POLICIES}/{doc['policy_version_id']}"


async def published(lab, *gates, **over):  # noqa: F811
    doc, path = await draft(lab, *gates, **over)
    r = await lab.staff.call("POST", f"{path}/publish")
    assert r.status_code == 200, r.text
    return conforms("AdminQaPolicy", r.json())["id"]


@needs_db
async def test_a_policy_is_a_draft_until_it_is_published_and_frozen(lab):  # noqa: F811
    doc, path = await draft(lab, minutes=None)
    assert code(await lab.staff.call("POST", POLICIES, {"policy": doc})) == (422, "VALIDATION_ERROR")
    for bad in ({**doc, "extra": 1}, {**doc, "version": 1.0}, document(), {**doc, "gates": doc["gates"] * 2}):
        assert code(await lab.staff.call("PUT", path, {"policy": bad})) == (422, "VALIDATION_ERROR")
    r = await lab.staff.call("POST", f"{path}/publish")
    assert code(r) == (422, "owner_decision_unset") and r.json()["error"]["details"]["issues"][0]["path"] == "/routing/evidence_deadline_minutes"
    doc["routing"]["evidence_deadline_minutes"] = 30
    for bad, rule in ((gate("object_coverage_permille", operator="gte", threshold=1), "metric_unknown"), (gate("luma_median"), "metric_unknown"),
                      (gate("device_active", reasons=["no_such_code"]), "reason_code_unknown"), (gate("device_active", reasons=["dispute_decision"]), "reason_code_unknown")):
        assert (await lab.staff.call("PUT", path, {"policy": {**doc, "gates": [*doc["gates"], bad]}})).status_code == 200
        r = await lab.staff.call("POST", f"{path}/publish")
        assert code(r) == (422, "qa_policy_invalid") and [i["rule"] for i in r.json()["error"]["details"]["issues"]] == [rule]
    assert (await lab.staff.call("PUT", path, {"policy": doc})).status_code == 200
    done = conforms("AdminQaPolicy", (await lab.staff.call("POST", f"{path}/publish")).json())
    assert done["status"] == "published" and done["policy"] == doc
    for call in (("PUT", path, {"policy": doc}), ("POST", f"{path}/publish", None)):
        assert code(await lab.staff.call(*call)) == (409, "qa_policy_immutable")
    assert conforms("AdminQaPolicyPage", (await lab.staff.call("GET", f"{POLICIES}?limit=1")).json())["items"] == [done]
    actions = await lab.pool.fetch("select action from public.audit_events where target_id=$1::uuid order by created_at", doc["policy_version_id"])
    assert [a["action"] for a in actions][-1] == "capture.qa_policy_published"
    person, no_mfa = await lab.contributor(), await lab.world.session(staff="data_operations", mfa=False)
    for who in (person, no_mfa):
        assert (await who.call("GET", POLICIES)).status_code == 403 and (await who.call("POST", POLICIES, {"policy": document()})).status_code == 403


@needs_db
async def test_a_task_names_a_published_policy_only(lab):  # noqa: F811
    person = await lab.contributor()
    source = {"kind": "work_order_binding", "work_order_id": await lab.work_order(person), "binding_version": 1}
    doc, _ = await draft(lab)
    for wrong in (doc["policy_version_id"], str(uuid4())):
        assert code(await lab.staff.call("POST", "/admin/capture/tasks", await lab.task_input(source, qa_policy_version_id=wrong))) == (422, "VALIDATION_ERROR")
    policy = await published(lab)
    task = await lab.task(source, qa_policy_version_id=policy)
    row = next(t for t in (await lab.staff.call("GET", "/admin/capture/tasks")).json()["items"] if t["id"] == task)
    assert row["input"]["qa_policy_version_id"] == policy
    with pytest.raises(asyncpg.PostgresError):
        await lab.pool.execute("update public.capture_tasks set qa_policy_version_id=null where id=$1::uuid", task)


async def with_policy(b, video, *gates, **over):
    """A recorded clip of a task whose policy is set as the owner, because the desk makes its own task."""
    policy = await published(b.lab, *gates, **over)
    make = b.lab.ready
    b.lab.ready = lambda **kw: make(**{**kw, "qa_policy_version_id": policy})
    await b.begin(video)
    return policy


async def evaluations(b):
    return await b.lab.pool.fetch("select e.* from public.capture_qa_evaluations e where e.recording_id=$1::uuid order by created_at", b.id)


@needs_db
@needs_ffmpeg
async def test_submission_waits_for_the_evidence_or_its_deadline(bench, tmp_path):  # noqa: F811
    b = bench
    await with_policy(b, make_video(tmp_path / "v.mp4"), gate("analysis_succeeded"))
    await mp.evaluate_recordings(b.workers)
    assert await evaluations(b) == [] and not (await b.detail())["qa"]["can_submit"]
    assert (await b.recording())["can_submit"] is False and (await b.submit()).status_code == 409
    assert (await b.person.call("GET", f"/work-orders/{b.wo}/qa")).json()["eligible_files"] == []
    await b.lab.raw("update public.capture_recordings set video_verified_at=now()-interval '31 minutes',sidecar_verified_at=now()-interval '31 minutes' where id=$1::uuid", b.id)
    assert (await b.detail())["qa"]["can_submit"]
    await b.review()
    # Submitted before the worker came by: the reviewer is told that the evidence is missing, and the contributor sees nothing.
    policy = str(await b.lab.pool.fetchval("select qa_policy_version_id from public.capture_tasks where id=$1::uuid", b.task))
    seen, own = [(await p.call("GET", f"/qa/reviews/{b.batch}")).json()["items"][0].get("capture_evaluation") for p in (b.lab.staff, b.person)]
    assert own is None and seen == {"id": None, "created_at": None, "full_review": True, "hidden": False, "class": "REVIEW_REQUIRED",
                                    "reason_codes": ["evidence_unavailable"], "gates": [], "policy_version_id": policy}
    await mp.evaluate_recordings(b.workers)
    await mp.evaluate_recordings(b.workers)
    first = await evaluations(b)
    assert [(e["class"], e["analysis_id"]) for e in first] == [("REVIEW_REQUIRED", None)]
    seen = (await b.lab.staff.call("GET", f"/qa/reviews/{b.batch}")).json()["items"][0]["capture_evaluation"]
    assert seen["id"] == str(first[0]["id"]) and seen["hidden"]
    # A later analysis adds evidence and changes nothing that exists.
    version = await b.version()
    await b.lab.raw("""insert into public.capture_analyses(recording_id,version_id,analysis_version,job_id,status,summary,completed_at)
      values($1::uuid,$2::uuid,1,$1::uuid,'succeeded',$3::jsonb,now())""", b.id, version["id"], json.dumps(SUMMARY))
    await mp.evaluate_recordings(b.workers)
    both = await evaluations(b)
    assert [e["class"] for e in both] == ["REVIEW_REQUIRED", "ACCEPTED"] and both[0] == first[0] and (await b.detail())["state"] == "QA_PENDING"
    with pytest.raises(asyncpg.PostgresError):
        await b.lab.pool.execute("delete from public.capture_qa_evaluations where recording_id=$1::uuid", b.id)


@needs_db
@needs_ffmpeg
async def test_the_reviewer_sees_the_evidence_after_deciding_and_the_contributor_never(bench, tmp_path):  # noqa: F811
    b = bench
    await with_policy(b, make_video(tmp_path / "v.mp4"), gate("device_active"))
    await mp.evaluate_recordings(b.workers)
    await b.review()

    async def shown(who):
        return (await who.call("GET", f"/qa/reviews/{b.batch}")).json()["items"][0].get("capture_evaluation")
    assert {k: v for k, v in (await shown(b.lab.staff)).items() if k != "id"} == {"full_review": True, "hidden": True}
    assert (await b.decide("accepted")).status_code == 201
    seen = await shown(b.lab.staff)
    assert (seen["class"], seen["hidden"], [g["result"] for g in seen["gates"]]) == ("ACCEPTED", False, ["pass", "pass"])
    assert await shown(b.person) is None and "evaluation" not in json.dumps(await b.detail())
    # Not even with a QA role of their own.
    await b.lab.pool.execute("insert into public.user_role_assignments(user_id,role_id,status) values($1::uuid,'qa_reviewer','active')", b.person.user)
    assert await shown(b.person) is None


@needs_db
@needs_ffmpeg
async def test_a_failed_hard_gate_is_shown_and_still_decided_by_a_person(bench, tmp_path):  # noqa: F811
    b = bench
    await with_policy(b, make_video(tmp_path / "v.mp4"), gate("device_active", "POLICY_BLOCKED"))
    await b.lab.raw("update public.capture_devices set revoked_at=now(),revoked_source='user' where id=$1::uuid", b.person.device)
    await mp.evaluate_recordings(b.workers)
    await b.lab.raw("update public.capture_devices set revoked_at=null,revoked_source=null where id=$1::uuid", b.person.device)
    d = await b.detail()
    assert (d["state"], d["qa"]["can_submit"]) == ("SERVER_REGISTERED", True)
    await b.review()
    assert (await b.lab.staff.call("GET", f"/qa/reviews/{b.batch}")).json()["items"][0]["capture_evaluation"]["class"] == "POLICY_BLOCKED"
    await b.lab.raw("update public.qa_review_items set technical_outcome='pass' where review_id=$1::uuid", b.batch)
    r = await b.decide("accepted")
    assert r.status_code == 422 and "hard gate" in r.text
    assert (await b.decide("rejected", "consent_evidence_missing")).status_code == 201


def test_every_metric_is_a_check_or_a_number():
    assert {kind for kind, _ in METRICS.values()} == {bool, int}
