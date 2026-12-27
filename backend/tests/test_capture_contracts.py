"""Phase C1: Capture JSON Schemas, canonical JSON and the Ed25519 envelope."""
import copy
import json
from pathlib import Path

import pytest
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from jsonschema import Draft202012Validator
from referencing import Registry, Resource

from domains.capture.catalog import canonical_sha256
from domains.capture.contracts import (
    SIGNED_TYPES, ContractError, build_envelope, canonical_bytes, missing_cooldowns, open_envelope, parse_canonical,
    semantic_issues,
)

ROOT = Path(__file__).resolve().parents[2]
SCHEMAS = ROOT / "packages/json-schemas/capture"
NAMES = ("capture-profile", "prompt-catalog", "qa-policy", "recording-event-log", "task-bundle-manifest")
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
