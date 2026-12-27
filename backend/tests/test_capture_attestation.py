"""Capture C2 attestation checks with Apple's published sample and synthetic Play Integrity payloads. No network."""
import asyncio
import base64
import json
import os
from datetime import datetime, timedelta
from pathlib import Path

import httpx
import pytest
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import rsa

os.environ.setdefault("DATABASE_URL", "postgresql://localhost/egvox_unused")
os.environ.setdefault("SUPABASE_URL", "http://local.test")

from domains.capture import attestation as att  # noqa: E402
from shared.config import settings  # noqa: E402

SAMPLE = json.loads((Path(__file__).parent / "fixtures_app_attest_apple_sample.json").read_text())
NOW = datetime.fromisoformat(SAMPLE["valid_at"])


def apple(**over):
    args = {"token": SAMPLE["attestation_object"], "key_id": SAMPLE["key_id"], "client_data_hash": SAMPLE["client_data_hash_utf8"].encode(),
            "app_id": SAMPLE["app_id"], "environment": "production", "now": NOW, "categories": frozenset({1}), **over}
    return att.verify_app_attest(args.pop("token"), args.pop("key_id"), args.pop("client_data_hash"), **args)


def reason(**over):
    with pytest.raises(att.AttestationRejected) as exc:
        apple(**over)
    return exc.value.reason


def test_apple_sample_passes_every_step():
    result = apple()
    assert result.status == "passed" and result.key_id == SAMPLE["key_id"] and len(result.public_key) == 65
    assert result.verdict == {"environment": "production", "bundle_version": "1", "validation_category": 1}


def test_each_app_attest_rule_rejects():
    raw = base64.b64decode(SAMPLE["attestation_object"])
    assert reason(client_data_hash=b"another challenge") == "challenge_mismatch"
    assert reason(app_id="1234567890.com.example.other") == "app_mismatch"
    assert reason(key_id=base64.b64encode(bytes(32)).decode()) == "key_mismatch"
    assert reason(environment="development") == "environment_mismatch"
    assert reason(now=NOW + timedelta(days=30)) == "certificate_invalid"
    assert reason(root=att.x509.load_der_x509_certificate(att._cbor(raw)[0]["attStmt"]["x5c"][1])) == "certificate_invalid"
    assert reason(categories=None) == "distribution_not_allowed"  # the sample is an OS executable, not a store build


@pytest.mark.parametrize("token", ["", "%%%", "oA==", base64.b64encode(b"\x81" * 50).decode(), base64.b64encode(b"\x5b" + b"\xff" * 8).decode(),
                                   base64.b64encode(base64.b64decode(SAMPLE["attestation_object"])[:-1]).decode(),
                                   base64.b64encode(base64.b64decode(SAMPLE["attestation_object"]) + b"\x00").decode()])
def test_malformed_app_attest_tokens(token):
    assert reason(token=token) == "malformed_token"


def test_every_single_byte_change_in_auth_data_is_rejected():
    raw = base64.b64decode(SAMPLE["attestation_object"])
    start = raw.index(att._cbor(raw)[0]["authData"])
    for i in range(start, len(raw), 7):
        with pytest.raises(att.AttestationRejected):
            apple(token=base64.b64encode(raw[:i] + bytes([raw[i] ^ 1]) + raw[i + 1:]).decode())


PACKAGE, CHALLENGE, NOW_MS = "com.example.app", "c" * 43, 1_800_000_000_000


def google(**over):
    payload = {"requestDetails": {"requestPackageName": PACKAGE, "requestHash": CHALLENGE, "timestampMillis": str(NOW_MS - 5000)},
               "appIntegrity": {"appRecognitionVerdict": "PLAY_RECOGNIZED", "packageName": PACKAGE},
               "deviceIntegrity": {"deviceRecognitionVerdict": ["MEETS_DEVICE_INTEGRITY"]}, "accountDetails": {"appLicensingVerdict": "LICENSED"}}
    for key, value in over.items():
        payload[key] = {**payload[key], **value}
    return payload


def test_play_integrity_rules():
    ok = att.check_play_integrity(google(), CHALLENGE, PACKAGE, NOW_MS)
    assert ok == {"app_recognition": "PLAY_RECOGNIZED", "device_recognition": ["MEETS_DEVICE_INTEGRITY"], "app_licensing": "LICENSED"}
    assert att.check_play_integrity(google(requestDetails={"requestHash": None, "nonce": CHALLENGE}), CHALLENGE, PACKAGE, NOW_MS)
    for over, expected in (({"requestDetails": {"requestPackageName": "com.evil"}}, "package_mismatch"),
                           ({"appIntegrity": {"packageName": "com.evil"}}, "package_mismatch"),
                           ({"requestDetails": {"requestHash": "other"}}, "challenge_mismatch"),
                           ({"requestDetails": {"timestampMillis": str(NOW_MS - 3_600_000)}}, "token_expired"),
                           ({"requestDetails": {"timestampMillis": None}}, "token_expired"),
                           ({"appIntegrity": {"appRecognitionVerdict": "UNRECOGNIZED_VERSION"}}, "app_not_recognized"),
                           ({"deviceIntegrity": {"deviceRecognitionVerdict": []}}, "device_integrity_not_met")):
        with pytest.raises(att.AttestationRejected) as exc:
            att.check_play_integrity(google(**over), CHALLENGE, PACKAGE, NOW_MS)
        assert exc.value.reason == expected
    with pytest.raises(att.AttestationRejected):
        att.check_play_integrity({}, CHALLENGE, PACKAGE, NOW_MS)


def test_play_integrity_exchange(monkeypatch):
    key = rsa.generate_private_key(public_exponent=65537, key_size=2048).private_bytes(
        serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()).decode()
    monkeypatch.setattr(settings, "capture_android_package_name", PACKAGE)
    monkeypatch.setattr(settings, "play_integrity_service_account_json", json.dumps({"client_email": "svc@example.test", "private_key": key}))
    monkeypatch.setattr(att.time, "time", lambda: NOW_MS / 1000)
    decode = {"response": httpx.Response(200, json={"tokenPayloadExternal": google()})}
    seen = []

    def handler(request):
        seen.append(request)
        return httpx.Response(200, json={"access_token": "access"}) if request.url.host == "oauth2.googleapis.com" else decode["response"]
    monkeypatch.setattr(att, "_TRANSPORT", httpx.MockTransport(handler))

    def run():
        return asyncio.run(att.verify("play_integrity", "the-token", CHALLENGE, None))
    assert run().status == "passed"
    assert str(seen[1].url) == f"https://playintegrity.googleapis.com/v1/{PACKAGE}:decodeIntegrityToken"
    assert seen[1].headers["authorization"] == "Bearer access" and json.loads(seen[1].content) == {"integrity_token": "the-token"}
    decode["response"] = httpx.Response(400, json={})
    assert (run().status, run().reason) == ("failed", "token_rejected")
    for response in (httpx.Response(403), httpx.Response(503), httpx.Response(200, json={}), httpx.Response(200, json=[]), httpx.Response(200, text="x")):
        decode["response"] = response
        with pytest.raises(att.ProviderUnavailable):
            run()
    monkeypatch.setattr(settings, "play_integrity_service_account_json", '{"private_key":"PRIVATE"}')
    with pytest.raises(att.ProviderUnavailable) as exc:
        run()
    assert "PRIVATE" not in str(exc.value)


def test_missing_configuration_is_unavailable(monkeypatch):
    monkeypatch.setattr(settings, "capture_android_package_name", None)
    monkeypatch.setattr(settings, "app_attest_app_id", None)
    for provider in ("play_integrity", "app_attest"):
        result = asyncio.run(att.verify(provider, "t", CHALLENGE, "k"))
        assert (result.status, result.reason) == ("unavailable", "not_configured")
