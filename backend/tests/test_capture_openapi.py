"""Phase C1: the C2-C5 OpenAPI draft is valid, complete and consistent with the existing API."""
import json
from pathlib import Path

import yaml
from jsonschema import Draft202012Validator
from openapi_spec_validator import OpenAPIV31SpecValidator

from domains.contracts.api.router import PriceBasis

DRAFT = Path(__file__).resolve().parents[2] / "packages/api-contracts/capture/openapi-c2-c5.draft.yaml"
SPEC = yaml.safe_load(DRAFT.read_text())
OPERATIONS = {(method.upper(), path): op for path, item in SPEC["paths"].items() for method, op in item.items()}
# CAPTURE_ENGINEERING_SPEC.md section 5, phases C2-C11.
REQUIRED = {
    ("POST", "/capture/devices"): "C2", ("POST", "/capture/devices/{id}/attestation"): "C2", ("DELETE", "/capture/devices/{id}"): "C2",
    ("POST", "/capture/telemetry"): "C2", ("GET", "/admin/capture/devices"): "C2", ("POST", "/admin/capture/devices/{id}/revoke"): "C2",
    ("GET", "/capture/tasks"): "C3", ("GET", "/capture/tasks/{id}"): "C3", ("POST", "/capture/tasks/{id}/reservations"): "C3",
    ("POST", "/capture/reservations/{id}/release"): "C3", ("GET", "/capture/tasks/{id}/bundle"): "C3",
    ("POST", "/admin/capture/profiles"): "C3", ("PUT", "/admin/capture/profiles/{id}"): "C3",
    ("POST", "/admin/capture/profiles/{id}/publish"): "C3", ("POST", "/admin/capture/tasks"): "C3",
    ("POST", "/admin/capture/tasks/{id}/release"): "C3", ("POST", "/admin/capture/tasks/{id}/revoke"): "C3",
    ("POST", "/capture/recordings"): "C4", ("POST", "/capture/recordings/{id}/events"): "C4",
    ("POST", "/capture/recordings/{id}/upload-session"): "C5", ("POST", "/capture/recordings/{id}/complete"): "C5",
    ("POST", "/capture/recordings/{id}/discard"): "C5",
    ("GET", "/capture/recordings"): "C5", ("GET", "/admin/capture/processing"): "C5",
    ("POST", "/admin/capture/processing/jobs/{id}/requeue"): "C5",
    ("GET", "/capture/recordings/{id}"): "C10", ("GET", "/capture/earnings/summary"): "C11",
    ("GET", "/capture/model-files/{sha256}"): "C6", ("GET", "/capture/model-revocations"): "C6",
    ("POST", "/admin/capture/prompt-catalogs"): "C7", ("POST", "/admin/capture/prompt-catalogs/{id}/publish"): "C7",
}
IDEMPOTENT = {"reserveCaptureTask", "createCaptureRecording", "appendCaptureRecordingEvents", "createCaptureUploadSession",
              "completeCaptureUpload"}


def parameters(op):
    return {p["$ref"].rsplit("/", 1)[1] for p in op["parameters"]}


def test_draft_is_valid_openapi():
    OpenAPIV31SpecValidator(SPEC, base_uri=DRAFT.as_uri()).validate()


def test_every_specified_endpoint_is_present_in_its_phase():
    assert {key: OPERATIONS[key]["x-phase"] for key in REQUIRED} == REQUIRED
    assert {key for key, op in OPERATIONS.items() if key not in REQUIRED} == {key for key, op in OPERATIONS.items() if "x-proposed" in op}


def test_security_errors_and_idempotency():
    assert SPEC["security"] == [{"supabaseJwt": []}]
    for (_, path), op in OPERATIONS.items():
        assert "security" not in op and op["x-requirements"]
        assert {"401", "403", "429"} <= set(op["responses"])
        assert ("IdempotencyKey" in parameters(op)) == (op["operationId"] in IDEMPOTENT)
        if op["operationId"] in IDEMPOTENT:
            assert "idempotency_key_conflict" in op["responses"]["409"]["x-error-codes"]
        if path.startswith("/admin/"):
            assert op["x-permission"] and op["x-requires-recent-mfa"]
        elif not path.startswith("/capture/devices"):
            assert "DeviceId" in parameters(op)


def test_specified_error_codes_are_used():
    used = {code for op in OPERATIONS.values() for r in op["responses"].values() for code in r.get("x-error-codes", [])}
    # profile_signature_invalid is raised by the app, not by the API.
    assert {"task_not_eligible", "reservation_expired", "slots_exhausted", "device_revoked", "checksum_mismatch", "upload_incomplete",
            "task_expired", "rights_gate_incomplete"} <= used


def test_consent_comes_before_the_bundle_and_carries_its_text_sources():
    task, summary = (SPEC["components"]["schemas"][name] for name in ("Task", "TaskSummary"))
    assert set(summary["required"]) <= set(task["required"]) and "reservation" in summary["required"]
    assert all(task["properties"][key] == value for key, value in summary["properties"].items()
               if key != "reservation")  # the detail also explains an ended reservation
    assert {"sop", "consent", "ineligible_reasons", "purpose"} <= set(task["required"])
    assert "capture_acknowledgement_required" in OPERATIONS[("GET", "/capture/tasks/{id}/bundle")]["responses"]["409"]["x-error-codes"]
    assert "consent_outdated" in OPERATIONS[("POST", "/capture/tasks/{id}/consent")]["responses"]["409"]["x-error-codes"]


def test_requests_cannot_carry_money_or_location():
    schemas = SPEC["components"]["schemas"]
    for name in ("RecordingInput", "UploadSessionInput", "CompleteInput", "DeviceInput", "TelemetryInput", "AdminTaskInput"):
        text = str(schemas[name].get("properties"))
        assert not any(word in text for word in ("_minor", "currency", "price", "latitude", "longitude")), name
    assert set(schemas["Reward"]["properties"]["price_basis"]["enum"]) == set(PriceBasis.__args__)


def test_only_the_implemented_phases_exist_in_the_api():
    from app.main import app
    existing = {(m.upper(), path.removeprefix("/api/v1")) for path, item in app.openapi()["paths"].items() for m in item}
    assert existing & set(OPERATIONS) == {key for key, op in OPERATIONS.items() if op["x-phase"] in ("C2", "C3", "C4", "C5", "C6", "C7", "C10", "C11")
                                           and "x-not-implemented" not in op}


def test_recording_is_bound_to_its_sidecar_and_the_server_owns_the_session():
    schemas = SPEC["components"]["schemas"]
    recording = schemas["RecordingInput"]
    assert "sidecar" in recording["required"] and "capture_session_id" not in recording["properties"]
    assert {"capture_session_id", "pending_uploads"} <= set(schemas["Recording"]["required"])
    upload = Draft202012Validator(
        schemas["UploadSessionInput"] | {"properties": schemas["UploadSessionInput"]["properties"] | {"sha256": {"type": "string"}}})
    video = {"kind": "video", "mime_type": "video/mp4", "size_bytes": 300_000_000, "sha256": "0" * 64}
    assert upload.is_valid(video) and not upload.is_valid(video | {"mime_type": "application/x-ndjson"})
    assert not upload.is_valid(video | {"kind": "sidecar", "mime_type": "application/x-ndjson"})  # above the sidecar maximum
    assert upload.is_valid({"kind": "sidecar", "mime_type": "application/x-ndjson", "size_bytes": 1000, "sha256": "0" * 64})


def test_recording_can_be_discarded_only_through_a_final_state_and_models_are_never_unrevoked():
    schemas = SPEC["components"]["schemas"]
    assert "DISCARDED_BY_USER" in schemas["Recording"]["properties"]["state"]["enum"]
    assert OPERATIONS[("POST", "/capture/recordings/{id}/discard")]["responses"]["409"]["x-error-codes"] == ["recording_not_discardable"]
    assert set(SPEC["paths"]["/admin/capture/model-revocations"]) == {"get", "post"}
    assert {op["x-permission"] for (_, path), op in OPERATIONS.items() if path.startswith("/admin/capture/model-")} == {"capture.model.manage"}


def test_recording_detail_extends_the_recording_and_hides_the_reviewer():
    schemas = SPEC["components"]["schemas"]
    recording, detail = schemas["Recording"], schemas["RecordingDetail"]
    assert recording["properties"].items() <= detail["properties"].items() and set(recording["required"]) <= set(detail["required"])
    assert not any(word in yaml.safe_dump(detail["properties"]["qa"]) for word in ("reviewer_user_id", "reviewer_type", "policy", "threshold"))
    assert "key_id" not in schemas["AdminQaPolicy"]["properties"]  # server only, so not signed


def test_a_list_item_is_a_recording_with_what_a_list_needs():
    schemas = SPEC["components"]["schemas"]
    recording, item = schemas["Recording"], schemas["RecordingListItem"]
    assert recording["properties"].items() <= item["properties"].items() and set(item["required"]) == set(item["properties"])
    assert set(item["properties"]) - set(recording["properties"]) == {"task_title", "work_order_id", "can_submit"}


def test_earnings_are_read_only_and_integers():
    assert [m for m, path in OPERATIONS if path.startswith("/capture/earnings")] == ["GET", "GET"]
    schemas = SPEC["components"]["schemas"]
    entry, balance = schemas["CaptureEarning"]["properties"], schemas["CaptureEarningsSummary"]["properties"]["balances"]["items"]["properties"]
    assert all(p["type"] == "integer" for props in (entry, balance) for name, p in props.items() if name.endswith("_minor"))


def test_the_phone_list_is_advice_and_never_claims_an_untested_phone():
    schemas = SPEC["components"]["schemas"]
    assert {"recommendation", "verification"} <= set(schemas["PhoneModel"]["required"]) and "identifiers" not in schemas["PhoneModel"]["properties"]
    assert not any("phone" in reason for reason in schemas["IneligibleReason"]["enum"])
    assert "phone_model" not in schemas["Device"]["required"]  # until the server has the list


def test_the_drafted_phone_list_fits_the_contract():
    phones = json.loads((DRAFT.parent / "phone-models.draft.json").read_text())
    check = Draft202012Validator({"$ref": "#/components/schemas/PhoneModelInput", "components": SPEC["components"]})
    codes = [(p["platform"], code.casefold()) for p in phones for code in p["identifiers"]]
    assert {p["platform"] for p in phones} == {"android", "ios"} and len(codes) == len(set(codes))
    for phone in phones:
        check.validate(phone)
        assert phone["status"] == "draft" and phone["test_report"] is None and phone["source_url"]
