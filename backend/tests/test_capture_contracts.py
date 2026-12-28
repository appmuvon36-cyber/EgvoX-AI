"""Phase C1: Capture JSON Schemas, canonical JSON and the Ed25519 envelope."""
import copy
import json
import re
from pathlib import Path

import pytest
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from jsonschema import Draft202012Validator
from referencing import Registry, Resource

from domains.capture.catalog import canonical_sha256
from domains.capture.contracts import (
    HUMAN_LABELS, SIGNED_TYPES, TEST_PUBLIC_KEY, ContractError, build_envelope, canonical_bytes, missing_cooldowns, missing_model_classes,
    open_envelope, parse_canonical, require_production_key, semantic_issues, specification_conflicts,
)
from domains.capture.schemas import DIRECTORY, document_issues, sidecar_issues

ROOT = Path(__file__).resolve().parents[2]
SCHEMAS = ROOT / "packages/json-schemas/capture"
NAMES = ("annotation-proposal", "capture-profile", "model-bundle-manifest", "prompt-catalog", "qa-policy", "recording-event-log", "task-bundle-manifest")
VECTORS = json.loads((SCHEMAS / "test-vectors/signing.json").read_text())
FILES = {p.name: json.loads(p.read_text()) for p in SCHEMAS.glob("*.schema.json")}
REGISTRY = Registry().with_resources((s["$id"], Resource.from_contents(s)) for s in FILES.values())
TRUSTED = {VECTORS["test_public_key_id"]: bytes.fromhex(VECTORS["test_public_key_hex"])}


def example(name):
    return json.loads((SCHEMAS / f"examples/{name}.json").read_text())


def errors(schema, document):
    return list(Draft202012Validator(FILES[schema], registry=REGISTRY).iter_errors(document))


def patched(document, patch):
    document = copy.deepcopy(document)
    for step in patch:
        *parents, last = [p.replace("~1", "/").replace("~0", "~") for p in step["path"].split("/")[1:]]
        target = document
        for part in parents:
            target = target[int(part)] if isinstance(target, list) else target[part]
        if isinstance(target, list):
            if step["op"] == "add":
                target.insert(len(target) if last == "-" else int(last), step["value"])
                continue
            last = int(last)
        else:
            assert (last in target) == (step["op"] != "add"), step
        if step["op"] == "remove":
            del target[last]
        else:
            target[last] = step["value"]
    return document


CASES = [pytest.param(name, case, id=f"{name}: {case['name']}")
         for name in NAMES for case in json.loads((SCHEMAS / f"cases/{name}.json").read_text())]


@pytest.mark.parametrize("name", sorted(FILES))
def test_schemas_are_valid_and_identified(name):
    Draft202012Validator.check_schema(FILES[name])
    assert FILES[name]["$id"].endswith("/capture/1.0/" + name)


@pytest.mark.parametrize("name", NAMES)
def test_examples_are_valid(name):
    document = example(name)
    assert errors(f"{name}.schema.json", document) == []
    assert semantic_issues(document) == []
    assert parse_canonical(canonical_bytes(document)) == document


@pytest.mark.parametrize("name,case", CASES)
def test_cases(name, case):
    document = patched(example(name), case["patch"])
    found = errors(case.get("schema", f"{name}.schema.json"), document)
    expect = case["expect"]
    if expect is None or "semantic" in expect:
        assert found == []
        assert semantic_issues(document) == ([expect["semantic"]] if expect else [])
        return
    actual = {(e.validator, "".join(f"/{p}" for p in e.absolute_path)) for e in found}
    assert (expect["keyword"], expect["path"]) in actual, actual


def test_example_reason_codes_exist_in_the_qa_domain():
    sql = (ROOT / "supabase/migrations/20261130000800_phase11_data_qa_acceptance.sql").read_text()
    for gate in example("qa-policy")["gates"]:
        for code in gate["reason_codes"]:
            assert f"('{code}'," in sql


def test_upload_chunk_matches_storage():
    from domains.media.storage import TUS_CHUNK_SIZE
    assert example("capture-profile")["upload"]["chunk_bytes"] == TUS_CHUNK_SIZE


def test_missing_cooldowns_are_reported():
    assert missing_cooldowns(example("capture-profile"), example("prompt-catalog")) == ["hands_not_visible", "too_dark"]


# ------------------------------------------------------------------------------------------------- canonical JSON
@pytest.mark.parametrize("vector", VECTORS["canonical_json"], ids=lambda v: v["name"])
def test_canonical_vectors(vector):
    assert canonical_bytes(vector["input"]).decode() == vector["canonical"]
    # Same result as the rule already used for specification hashes.
    assert canonical_sha256(vector["input"]) == vector["sha256"]


@pytest.mark.parametrize("vector", VECTORS["rejected_json"], ids=lambda v: v["name"])
def test_non_canonical_input_is_rejected(vector):
    with pytest.raises(ContractError) as exc:
        parse_canonical(vector["text"].encode())
    assert exc.value.code == "not_canonical"


def test_depth_is_limited():
    value = []
    for _ in range(16):
        value = [value]
    with pytest.raises(ContractError):
        canonical_bytes(value)
    with pytest.raises(ContractError):
        parse_canonical(b"[" * 200000)


# ------------------------------------------------------------------------------------------------------- envelope
@pytest.mark.parametrize("envelope", VECTORS["envelopes"], ids=lambda e: e["artifact_type"])
def test_envelope_vectors(envelope):
    assert errors("signed-artifact.schema.json", envelope) == []
    document = open_envelope(envelope, TRUSTED, envelope["artifact_type"])
    schema = {"capture_profile": "capture-profile.published", "prompt_catalog": "prompt-catalog",
              "task_bundle_manifest": "task-bundle-manifest"}[envelope["artifact_type"]]
    assert errors(f"{schema}.schema.json", document) == []


@pytest.mark.parametrize("vector", VECTORS["rejected_envelopes"], ids=lambda v: v["name"])
def test_rejected_envelope_vectors(vector):
    with pytest.raises(ContractError) as caught:
        open_envelope(vector["envelope"], TRUSTED, vector["expected_type"])
    assert caught.value.code == vector["error"]


def test_signed_types_match_the_schema():
    assert set(FILES["signed-artifact.schema.json"]["properties"]["artifact_type"]["enum"]) == SIGNED_TYPES


def test_tampering_is_rejected():
    profile, catalog, _ = VECTORS["envelopes"]

    def code(envelope, keys=TRUSTED, expected="capture_profile"):
        with pytest.raises(ContractError) as exc:
            open_envelope(envelope, keys, expected)
        return exc.value.code

    assert code({**profile, "payload": catalog["payload"]}) == "signature_invalid"
    assert code({**profile, "signature": catalog["signature"]}) == "signature_invalid"
    assert code({**profile, "sha256": "0" * 64}) == "hash_mismatch"
    assert code(catalog) == "artifact_type_mismatch"
    # Relabelling a signed catalog as a profile breaks the signature, because the type is part of the message.
    assert code({**catalog, "artifact_type": "capture_profile"}) == "signature_invalid"
    assert code(profile, keys={}) == "key_not_trusted"
    assert code({**profile, "alg": "none"}) == "envelope_invalid"
    assert code({**profile, "extra": 1}) == "envelope_invalid"
    assert code({**profile, "payload": profile["payload"] + "="}) == "envelope_invalid"


def test_other_keys_and_unsigned_types_are_rejected():
    other = Ed25519PrivateKey.generate()
    envelope = build_envelope(example("prompt-catalog"), VECTORS["test_public_key_id"], other.sign)
    with pytest.raises(ContractError) as exc:
        open_envelope(envelope, TRUSTED, "prompt_catalog")
    assert exc.value.code == "signature_invalid"
    with pytest.raises(ContractError):
        build_envelope(example("qa-policy"), VECTORS["test_public_key_id"], other.sign)


# ------------------------------------------------------------------------------------------------- C3 preparation
def test_runtime_schema_copies_match_the_package():
    copies = {p.name: p.read_bytes() for p in DIRECTORY.glob("*")}
    assert copies == {p.name: p.read_bytes() for p in SCHEMAS.glob("*.schema.json")}, "run scripts/sync_capture_schemas.py"


def test_runtime_validation_reports_paths_without_values():
    profile = example("capture-profile")
    assert document_issues("capture-profile", profile) == []
    assert document_issues("capture-profile.published", profile) == [{"path": "/video/audio", "rule": "type"}]
    profile["video"]["min_duration_ms"] = 60001
    assert document_issues("capture-profile", profile) == [{"path": "/", "rule": "duration_range"}]
    assert document_issues("capture-profile", "not an object") == [{"path": "/", "rule": "type"}]


def test_pinned_production_keys_are_well_formed_and_never_the_test_key():
    pinned = json.loads((SCHEMAS / "signing-keys.json").read_text())
    assert set(pinned) == {"keys"}
    assert TEST_PUBLIC_KEY.hex() == VECTORS["test_public_key_hex"]
    for key_id, public_hex in pinned["keys"].items():
        assert re.fullmatch(r"cap-[0-9]{6}-[0-9]{2}", key_id) and key_id != VECTORS["test_public_key_id"]
        assert re.fullmatch(r"[0-9a-f]{64}", public_hex)
        require_production_key(bytes.fromhex(public_hex))
    with pytest.raises(ContractError) as caught:
        require_production_key(TEST_PUBLIC_KEY)
    assert caught.value.code == "test_key_refused"


@pytest.mark.parametrize("key,value,conflict", [
    ("resolution", "1080p", False), ("resolution", "2160p", True), ("fps", 29.97, False), ("fps", 60, True),
    ("codec", ["h264", "hevc"], False), ("codec", ["h264"], True), ("container", ["mp4"], True), ("orientation", "landscape", False),
    ("orientation", "portrait", True), ("min_clip_duration_seconds", 1, False), ("min_clip_duration_seconds", 2, True),
    ("max_clip_duration_seconds", 60, False), ("max_clip_duration_seconds", 59.5, True), ("camera_mounting", ["head", "chest"], False),
    ("camera_mounting", ["chest"], True), ("audio", "forbidden", False), ("audio", "optional", False), ("audio", "required", True),
    ("gps_location_policy", "no_location", False), ("gps_location_policy", "precise_with_consent", True), ("lighting_environment", "x", False),
])
def test_profile_must_match_the_specification(key, value, conflict):
    profile = example("capture-profile")
    profile["video"]["audio"] = "off"
    assert specification_conflicts(profile, {key: {"requirement": "required", "value": value}}) == ([key] if conflict else [])
    assert specification_conflicts(profile, {key: {"requirement": "not_applicable", "value": value}}) == []
    assert specification_conflicts(profile, {key: {"requirement": "optional", "value": None}}) == []


# ------------------------------------------------------------------------------------------------- C4 preparation: sidecar
SIDECAR = (SCHEMAS / "examples/recording-sidecar.jsonl").read_bytes().splitlines(keepends=True)


def sidecar(index, **changes):
    """The example with one line changed."""
    line = json.dumps(json.loads(SIDECAR[index]) | changes).encode() + b"\n"
    return [*SIDECAR[:index], line, *SIDECAR[index + 1:]]


def test_sidecar_example_is_valid_whole_cut_off_or_torn():
    assert sidecar_issues(SIDECAR) == []
    assert sidecar_issues(SIDECAR[:-1]) == []
    assert sidecar_issues([*SIDECAR[:4], SIDECAR[4][:10]]) == []


@pytest.mark.parametrize("lines,path,rule", [
    ([], "/1", "header_not_first"),
    (SIDECAR[1:], "/1", "header_not_first"),
    ([SIDECAR[0], *SIDECAR], "/2", "header_not_first"),
    ([*SIDECAR, SIDECAR[5]], "/9", "line_after_end"),
    ([*SIDECAR[:4], *SIDECAR[5:]], "/6", "frame_index_gap"),
    (sidecar(1, t_us=5), "/2", "first_frame_not_zero"),
    (sidecar(4, pts_us=0), "/5", "time_not_increasing"),
    ([*SIDECAR[:3], SIDECAR[2]], "/4", "time_not_increasing"),
    (sidecar(0, imu=False), "/3", "imu_not_declared"),
    (sidecar(7, frames=4), "/8", "frame_count_mismatch"),
    (sidecar(1, exposure_us=0), "/2/exposure_us", "anyOf"),
    (sidecar(5, reason="low_quality"), "/6/reason", "enum"),
    (sidecar(1, latitude=1), "/2/", "additionalProperties"),
    ([SIDECAR[0], b"{\n"], "/2", "json"),
])
def test_sidecar_rules(lines, path, rule):
    assert sidecar_issues(lines) == [{"path": path, "rule": rule}]


# ------------------------------------------------------------------------------------------------- C6 preparation: models
MODELS = json.loads((SCHEMAS / "test-vectors/model-bundle.json").read_text())
COVERAGE = json.loads((SCHEMAS / "test-vectors/object-coverage.json").read_text())["vectors"]
HANDS = json.loads((SCHEMAS / "test-vectors/hand-coverage.json").read_text())


def number(version):
    parts = [int(part) for part in version.split(".")]
    return parts + [0] * (3 - len(parts))


def usable(bundle, device, revoked, role="objects"):
    """Reference for MODEL_BUNDLE.md section 2, rules 2 to 5."""
    for m in bundle["models"]:
        runtime = m["runtime"]
        if (m["platform"], m["role"]) != (device["platform"], role) or {bundle["bundle_version_id"], m["model_version_id"]} & set(revoked):
            continue
        accelerator = next((a for a in runtime["accelerators"] if a in device["accelerators"]), None)
        if (runtime["name"] in device["runtimes"] and number(device["runtimes"][runtime["name"]]) >= number(runtime["min_version"])
                and device["os"] >= runtime["min_os"] and m["decoder"] in device["decoders"] and accelerator):
            return {"model_version_id": m["model_version_id"], "accelerator": accelerator}
    return None


def coverage(thresholds, steps):
    """Reference for MODEL_BUNDLE.md section 6."""
    state, timer, last, frame_at, missing_at = "UNKNOWN", 0, None, None, None  # last = [input, at_ms or None after an outage]
    for step in steps:
        at, kind, event = step["at_ms"], step["input"], None
        if kind == "segment_started":
            state, timer, last, frame_at = "UNKNOWN", 0, None, at
        elif kind == "unavailable":
            last = (last[0], None) if last else None
        elif frame_at is None or at >= frame_at:  # an older frame is dropped
            if last is None or last[0] != kind:
                timer = 0
            elif last[1] is not None and at - last[1] <= thresholds["max_result_gap_ms"]:
                timer += at - last[1]
            last, frame_at = (kind, at), at
            if kind == "detected":
                if state in ("UNKNOWN", "GRACE"):
                    state = "VISIBLE"
                elif state == "MISSING":
                    state = "RECOVERING"
                if state == "RECOVERING" and timer >= thresholds["recovery_ms"]:
                    state, event = "VISIBLE", {"type": "object_recovered", "missing_ms": at - missing_at}
            else:
                if state == "VISIBLE":
                    state = "GRACE"
                elif state == "RECOVERING":
                    state = "MISSING"
                if state in ("UNKNOWN", "GRACE") and timer >= thresholds["missing_threshold_ms"]:
                    event = {"type": "object_missing", "cause": "never_seen" if state == "UNKNOWN" else "lost"}
                    state, missing_at = "MISSING", at
        yield {"state": state, "searching": state == "GRACE" and timer >= thresholds["grace_ms"], "event": event}


def hand_coverage(hands, max_result_gap_ms, steps):
    """Reference for MODEL_BUNDLE.md section 7: two machines of section 6 and one near-edge cue."""
    def clear(hand, margin):
        left, top, right, bottom = hand["box_permille"]
        return min(left, top, 1000 - right, 1000 - bottom) >= margin

    inputs, cues = {"visible": [], "framed": []}, []
    for step in steps:
        found = [h for h in step.get("hands", []) if h["confidence_permille"] >= hands["min_confidence_permille"]]
        framed = [h for h in found if clear(h, hands["edge_margin_permille"])]
        cues.append(any(not clear(h, hands["near_edge_margin_permille"]) for h in framed))
        for name, count in (("visible", len(found)), ("framed", len(framed))):
            kind = step["input"] if step["input"] != "hands" else "detected" if count >= hands["min_hands"] else "absent"
            inputs[name].append({"at_ms": step["at_ms"], "input": kind})
    runs = [coverage({**hands[name], "max_result_gap_ms": max_result_gap_ms}, inputs[name]) for name in ("visible", "framed")]
    for near_edge, *results in zip(cues, *runs):
        events = [{**r["event"], "type": r["event"]["type"].replace("object", "hands"), "requirement": name}
                  for name, r in zip(("visible", "framed"), results) if r["event"]]
        visible, framed = (r["state"] for r in results)
        trigger = "hands_not_visible" if visible == "MISSING" else "framing_off" if framed == "MISSING" else None
        yield {"visible": visible, "framed": framed, "near_edge": near_edge, "trigger": trigger, "events": events}


def test_model_bundle_signature_vectors():
    assert open_envelope(MODELS["envelope"], TRUSTED, "model_bundle_manifest") == example("model-bundle-manifest")
    assert errors("signed-artifact.schema.json", MODELS["envelope"]) == []
    for vector in MODELS["rejected_envelopes"]:
        with pytest.raises(ContractError) as error:
            open_envelope(vector["envelope"], TRUSTED, "model_bundle_manifest")
        assert error.value.code == vector["error"], vector["name"]


@pytest.mark.parametrize("vector", MODELS["usable_models"], ids=lambda v: v["name"])
def test_usable_model_vectors(vector):
    assert usable(example("model-bundle-manifest"), vector["device"], vector["revoked"]) == vector["expect"]


@pytest.mark.parametrize("vector", COVERAGE, ids=lambda v: v["name"])
def test_object_coverage_vectors(vector):
    expected = [{key: step[key] for key in ("state", "searching", "event")} for step in vector["steps"]]
    assert list(coverage(vector["thresholds"], vector["steps"])) == expected


@pytest.mark.parametrize("vector", HANDS["vectors"], ids=lambda v: v["name"])
def test_hand_coverage_vectors(vector):
    expected = [{key: step[key] for key in ("visible", "framed", "near_edge", "trigger", "events")} for step in vector["steps"]]
    assert list(hand_coverage(HANDS["hands"], HANDS["max_result_gap_ms"], vector["steps"])) == expected


def test_every_required_object_needs_a_model_on_both_platforms():
    profile, bundle = example("capture-profile"), example("model-bundle-manifest")
    assert missing_model_classes(profile, bundle) == []
    bundle["models"].pop()
    assert missing_model_classes(profile, bundle) == ["ios target_component"]
    profile["detection"]["hands"] = HANDS["hands"]
    bundle["models"][0]["role"] = "hands"
    assert missing_model_classes(profile, bundle) == ["android target_component", "ios target_component", "ios hands"]


# ------------------------------------------------------------------------------------------------- C7 preparation: prompts
PROMPTS = json.loads((SCHEMAS / "test-vectors/prompt-resolver.json").read_text())


def resolve(catalog, guidance, steps):
    """Reference for PROMPTS.md sections 2 to 4. `needs` is the full list of open needs, in the order of required_objects."""
    ranks = ("critical", "high", "medium", "low")
    prompts = {}
    for index, prompt in enumerate(catalog):
        prompts.setdefault(prompt["trigger"], {**prompt, "rank": ranks.index(prompt["priority"]), "index": index})
    opened, shown_at, last_shown, speaking, waiting = set(), {}, None, None, None
    for step in steps:
        at, events = step["at_ms"], []
        order = [(n["trigger"], n.get("object_key")) for n in step["needs"]]
        active = {need for need, n in zip(order, step["needs"]) if n["active"]}
        new = [need for need in order if need in active and need not in opened and need[0] in prompts]
        opened = (opened & set(order)) | active

        def rank(need):
            return prompts[need[0]]["rank"], prompts[need[0]]["index"], order.index(need)

        def cooling(need):
            prompt = prompts[need[0]]
            own = shown_at.get(prompt["cooldown_key"])
            return (own is not None and at - own < guidance["cooldowns_ms"][prompt["cooldown_key"]]) or (
                prompt["rank"] > 0 and last_shown is not None and at - last_shown < guidance["global_cooldown_ms"])

        def suppress(needs, cause):
            events.extend({"type": "prompt_suppressed", "prompt_key": prompts[need[0]]["key"], "cause": cause} for need in needs)

        if waiting and waiting not in active:
            suppress([waiting], "condition_cleared")
            waiting = None
        if step.get("speech_finished"):
            speaking = None
        requests = sorted((need for need in new if not cooling(need)), key=rank)
        suppress(sorted((need for need in new if cooling(need)), key=rank), "cooldown")
        if waiting and not speaking:
            if cooling(waiting):
                suppress([waiting], "cooldown")
            else:
                requests = sorted([*requests, waiting], key=rank)
            waiting = None
        show, others = None, []
        if requests:
            first, *others = requests
            if not speaking or (prompts[first[0]]["rank"] == 0 and prompts[speaking[0]]["rank"] > 0):
                show = first
            elif waiting is None or rank(first)[0] < rank(waiting)[0]:
                others, waiting = others + ([waiting] if waiting else []), first
            else:
                others = requests
        elif not speaking and not waiting:
            show = min((n for n in active if n[0] in prompts and n[0] != "recording_stopped" and not cooling(n)), key=rank, default=None)
        if show:
            prompt = prompts[show[0]]
            events.append({"type": "prompt_shown", "prompt_key": prompt["key"]})
            shown_at[prompt["cooldown_key"]] = last_shown = at
            speaking = show if guidance["voice"] and prompt["channels"]["voice"] else None
        suppress(sorted(others, key=rank), "higher_priority_active")
        yield {"events": events, "speaking": speaking and prompts[speaking[0]]["key"], "waiting": waiting and prompts[waiting[0]]["key"]}


def channels(case):
    """Reference for PROMPTS.md section 5."""
    voice = (case["prompt"]["voice"] and case["voice_enabled"] and case["user_voice_on"] and case["voice_installed"]
             and (not case["has_audio"] or case["prompts_in_audio_track"]))
    return ["voice"] * voice + ["visual"] + ["haptic"] * case["prompt"]["haptic"]


@pytest.mark.parametrize("vector", PROMPTS["vectors"], ids=lambda v: v["name"])
def test_prompt_resolver_vectors(vector):
    guidance = {**PROMPTS["guidance"], "voice": vector["voice"]}
    expected = [{key: step[key] for key in ("events", "speaking", "waiting")} for step in vector["steps"]]
    assert list(resolve(PROMPTS["catalog"]["prompts"], guidance, vector["steps"])) == expected


@pytest.mark.parametrize("case", PROMPTS["channels"], ids=lambda c: c["name"])
def test_prompt_channel_vectors(case):
    assert channels(case) == case["expect"]


def test_prompt_vectors_use_a_valid_catalog():
    assert errors("prompt-catalog.schema.json", PROMPTS["catalog"]) == [] == semantic_issues(PROMPTS["catalog"])


# ------------------------------------------------------------------------------------------- C7 preparation: image quality
QUALITY = json.loads((SCHEMAS / "test-vectors/image-quality.json").read_text())


def full_range(y):
    return (min(max(y - 16, 0), 219) * 255 + 109) // 219


def luma_bad(case):
    """Reference for IMAGE_QUALITY.md section 2."""
    pixels = [case["plane"][y * case["stride"] + x] for y in range(0, case["height"], 4) for x in range(0, case["width"], 4)]
    if case["range"] == "video":
        pixels = [full_range(y) for y in pixels]
    limit = case["limit"]
    hits = sum(y <= limit["luma_max"] if "luma_max" in limit else y >= limit["luma_min"] for y in pixels)
    return hits * 1000 >= limit["pixels_permille"] * len(pixels)


def unstable(case):
    """Reference for IMAGE_QUALITY.md section 3. None means unavailable."""
    window = case["window_ms"]
    inside = [s for s in case["samples"] if 0 <= case["at_ms"] - s["at_ms"] < window]
    newer = [s for s in inside if 2 * (case["at_ms"] - s["at_ms"]) < window]
    if not newer or len(newer) == len(inside):
        return None
    total = sum(min(abs(axis), 35_000_000) ** 2 for s in inside for axis in s["xyz"])
    return total >= (case["speed_mrad_s"] * 1000) ** 2 * len(inside)


def quality_warnings(limits, steps):
    """Reference for IMAGE_QUALITY.md section 4: the machine of object coverage with other names."""
    thresholds = {"grace_ms": limits["onset_ms"], "missing_threshold_ms": limits["onset_ms"], "recovery_ms": limits["clear_ms"],
                  "max_result_gap_ms": limits["max_result_gap_ms"]}
    names = {"bad": "absent", "good": "detected"}
    for result in coverage(thresholds, [{**step, "input": names.get(step["input"], step["input"])} for step in steps]):
        event = result["event"]
        if event:
            event = ({"type": "quality_warning"} if event["type"] == "object_missing"
                     else {"type": "quality_recovered", "warning_ms": event["missing_ms"]})
        yield {"state": result["state"], "event": event}


def test_video_range_luma_vectors():
    assert [[y, full_range(y)] for y, _ in QUALITY["video_to_full_range"]] == QUALITY["video_to_full_range"]


def test_rgb_luma_vectors():
    for red, green, blue, luma in QUALITY["rgb_to_luma"]:
        assert (54 * red + 183 * green + 19 * blue + 128) // 256 == luma


@pytest.mark.parametrize("case", QUALITY["luma"], ids=lambda c: c["name"])
def test_luma_vectors(case):
    assert luma_bad(case) == case["bad"]


@pytest.mark.parametrize("case", QUALITY["gyroscope"], ids=lambda c: c["name"])
def test_gyroscope_vectors(case):
    assert unstable(case) == case["bad"]


@pytest.mark.parametrize("vector", QUALITY["warnings"], ids=lambda v: v["name"])
def test_quality_warning_vectors(vector):
    expected = [{key: step[key] for key in ("state", "event")} for step in vector["steps"]]
    assert list(quality_warnings(QUALITY["limits"], vector["steps"])) == expected


def test_labels_reserved_for_people_match_the_annotation_domain():
    from domains.annotation.rules import COVERAGE_LABELS
    assert HUMAN_LABELS == set(COVERAGE_LABELS)
