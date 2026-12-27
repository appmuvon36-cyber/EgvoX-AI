"""Server-side checks of Play Integrity and App Attest results (Capture C2, FR-C-03).

A result is a risk signal, never an authorization. Tokens are not stored or logged. References:
https://developer.android.com/google/play/integrity/verdicts and
https://developer.apple.com/documentation/devicecheck/validating-apps-that-connect-to-your-server
"""
from __future__ import annotations

import base64
import binascii
import hashlib
import json
import time
from dataclasses import dataclass, field
from datetime import datetime, timezone
from typing import Any
from urllib.parse import quote

import httpx
import jwt
from cryptography import x509
from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.hazmat.primitives.serialization import Encoding, PublicFormat

from shared.config import settings

_TRANSPORT: httpx.AsyncBaseTransport | None = None  # tests only
_TIMEOUT = httpx.Timeout(10.0)
GOOGLE_TOKEN_URL = "https://oauth2.googleapis.com/token"
PLAY_INTEGRITY_SCOPE = "https://www.googleapis.com/auth/playintegrity"
# A challenge lives for 5 minutes; the rest allows for clock differences.
MAX_TOKEN_AGE_MS = 10 * 60 * 1000

# https://www.apple.com/certificateauthority/Apple_App_Attestation_Root_CA.pem (public, valid until 2045-03-15)
APPLE_APP_ATTEST_ROOT = x509.load_pem_x509_certificate(b"""-----BEGIN CERTIFICATE-----
MIICITCCAaegAwIBAgIQC/O+DvHN0uD7jG5yH2IXmDAKBggqhkjOPQQDAzBSMSYw
JAYDVQQDDB1BcHBsZSBBcHAgQXR0ZXN0YXRpb24gUm9vdCBDQTETMBEGA1UECgwK
QXBwbGUgSW5jLjETMBEGA1UECAwKQ2FsaWZvcm5pYTAeFw0yMDAzMTgxODMyNTNa
Fw00NTAzMTUwMDAwMDBaMFIxJjAkBgNVBAMMHUFwcGxlIEFwcCBBdHRlc3RhdGlv
biBSb290IENBMRMwEQYDVQQKDApBcHBsZSBJbmMuMRMwEQYDVQQIDApDYWxpZm9y
bmlhMHYwEAYHKoZIzj0CAQYFK4EEACIDYgAERTHhmLW07ATaFQIEVwTtT4dyctdh
NbJhFs/Ii2FdCgAHGbpphY3+d8qjuDngIN3WVhQUBHAoMeQ/cLiP1sOUtgjqK9au
Yen1mMEvRq9Sk3Jm5X8U62H+xTD3FE9TgS41o0IwQDAPBgNVHRMBAf8EBTADAQH/
MB0GA1UdDgQWBBSskRBTM72+aEH/pwyp5frq5eWKoTAOBgNVHQ8BAf8EBAMCAQYw
CgYIKoZIzj0EAwMDaAAwZQIwQgFGnByvsiVbpTKwSga0kP0e8EeDS4+sQmTvb7vn
53O5+FRXgeLhpJ06ysC5PrOyAjEAp5U4xDgEgllF7En3VcE3iexZZtKeYnpqtijV
oyFraWVIyd/dganmrduC1bmTBGwD
-----END CERTIFICATE-----
""")
_NONCE_OID = x509.ObjectIdentifier("1.2.840.113635.100.8.2")
_AAGUID = {"production": b"appattest" + bytes(7), "development": b"appattestdevelop"}
# apple_validation_category_01: 2 TestFlight, 4 App Store. Development builds add 3 (development signing) and 5 (ad hoc).
_CATEGORIES = {"production": frozenset({2, 4}), "development": frozenset({2, 3, 4, 5})}


class ProviderUnavailable(Exception):
    """The provider could not be reached or refused our credentials; the device's result is unknown."""


class AttestationRejected(Exception):
    def __init__(self, reason: str, verdict: dict[str, Any] | None = None):
        super().__init__(reason)
        self.reason = reason
        self.verdict = verdict or {}


@dataclass(frozen=True)
class Attested:
    status: str  # passed | failed | unavailable
    reason: str | None = None
    verdict: dict[str, Any] = field(default_factory=dict)
    key_id: str | None = None
    public_key: bytes | None = None


# ------------------------------------------------------------------------------------------------- Play Integrity
async def _google_access_token(client: httpx.AsyncClient) -> str:
    try:
        account = json.loads(settings.play_integrity_service_account_json or "")
        now = int(time.time())
        assertion = jwt.encode({"iss": account["client_email"], "scope": PLAY_INTEGRITY_SCOPE, "aud": GOOGLE_TOKEN_URL,
                                "iat": now, "exp": now + 600}, account["private_key"], algorithm="RS256",
                               headers={"kid": account["private_key_id"]} if account.get("private_key_id") else None)
    except (ValueError, KeyError, TypeError, jwt.PyJWTError):
        # "from None": the original error may quote the credential.
        raise ProviderUnavailable("Play Integrity credentials are invalid") from None
    response = await client.post(GOOGLE_TOKEN_URL, data={
        "grant_type": "urn:ietf:params:oauth:grant-type:jwt-bearer", "assertion": assertion})
    token = response.json().get("access_token") if response.status_code == 200 else None
    if not token:
        raise ProviderUnavailable(f"Google token endpoint returned {response.status_code}")
    return token


async def decode_play_integrity(token: str) -> dict[str, Any]:
    package = settings.capture_android_package_name or ""
    try:
        async with httpx.AsyncClient(timeout=_TIMEOUT, transport=_TRANSPORT) as client:
            access = await _google_access_token(client)
            response = await client.post(
                f"https://playintegrity.googleapis.com/v1/{quote(package, safe='')}:decodeIntegrityToken",
                headers={"Authorization": f"Bearer {access}"}, json={"integrity_token": token})
            if response.status_code == 400:
                raise AttestationRejected("token_rejected")
            if response.status_code != 200:
                raise ProviderUnavailable(f"Play Integrity returned {response.status_code}")
            payload = response.json()["tokenPayloadExternal"]
    except (httpx.HTTPError, ValueError, KeyError, TypeError, AttributeError) as exc:
        raise ProviderUnavailable(type(exc).__name__) from exc
    if not isinstance(payload, dict):
        raise ProviderUnavailable("unexpected Play Integrity payload")
    return payload


def _part(payload: dict[str, Any], name: str) -> dict[str, Any]:
    value = payload.get(name)
    return value if isinstance(value, dict) else {}


def check_play_integrity(payload: dict[str, Any], challenge: str, package: str, now_ms: int) -> dict[str, Any]:
    """The app passes the challenge string itself as requestHash (standard request) or nonce (classic request)."""
    request, app = _part(payload, "requestDetails"), _part(payload, "appIntegrity")
    labels = _part(payload, "deviceIntegrity").get("deviceRecognitionVerdict")
    labels = [str(x)[:64] for x in labels[:10]] if isinstance(labels, list) else []
    verdict = {"app_recognition": str(app.get("appRecognitionVerdict", ""))[:64], "device_recognition": labels,
               "app_licensing": str(_part(payload, "accountDetails").get("appLicensingVerdict", ""))[:64]}
    if request.get("requestPackageName") != package or app.get("packageName", package) != package:
        raise AttestationRejected("package_mismatch", verdict)
    if challenge not in (request.get("requestHash"), request.get("nonce")):
        raise AttestationRejected("challenge_mismatch", verdict)
    try:
        age = now_ms - int(request.get("timestampMillis"))
    except (TypeError, ValueError):
        raise AttestationRejected("token_expired", verdict) from None
    if abs(age) > MAX_TOKEN_AGE_MS:
        raise AttestationRejected("token_expired", verdict)
    if verdict["app_recognition"] != "PLAY_RECOGNIZED":
        raise AttestationRejected("app_not_recognized", verdict)
    if "MEETS_DEVICE_INTEGRITY" not in labels:
        raise AttestationRejected("device_integrity_not_met", verdict)
    return verdict


# ----------------------------------------------------------------------------------------------------- App Attest
def _cbor(data: bytes, pos: int = 0, depth: int = 0) -> tuple[Any, int]:
    """Strict reader for the CBOR subset App Attest uses: integers, byte and text strings, arrays and maps."""
    if depth > 6:
        raise ValueError("CBOR nesting is too deep")
    head = data[pos]
    major, info, pos = head >> 5, head & 31, pos + 1
    if info >= 24:
        if info > 27:
            raise ValueError("unsupported CBOR length")
        size = 1 << (info - 24)
        if pos + size > len(data):
            raise ValueError("truncated CBOR")
        info, pos = int.from_bytes(data[pos:pos + size], "big"), pos + size
    if major in (0, 1):
        return (info if major == 0 else -1 - info), pos
    if major in (2, 3):
        if pos + info > len(data):
            raise ValueError("truncated CBOR")
        raw = data[pos:pos + info]
        return (raw if major == 2 else raw.decode("utf-8")), pos + info
    if major == 4:
        items = []
        for _ in range(info):
            value, pos = _cbor(data, pos, depth + 1)
            items.append(value)
        return items, pos
    if major == 5:
        out: dict[Any, Any] = {}
        for _ in range(info):
            key, pos = _cbor(data, pos, depth + 1)
            if not isinstance(key, (int, str)) or key in out:
                raise ValueError("invalid CBOR map key")
            out[key], pos = _cbor(data, pos, depth + 1)
        return out, pos
    raise ValueError("unsupported CBOR type")


def _parse_auth_data(auth: bytes) -> tuple[bytes, dict[Any, Any], dict[Any, Any]]:
    """(credential id, COSE key, extensions) after the 37-byte header and the 16-byte AAGUID."""
    length = int.from_bytes(auth[53:55], "big")
    credential_id, pos = auth[55:55 + length], 55 + length
    if len(credential_id) != length:
        raise ValueError("truncated credential id")
    cose, pos = _cbor(auth, pos)
    extensions, pos = _cbor(auth, pos) if pos < len(auth) else ({}, pos)
    if pos != len(auth) or not isinstance(cose, dict) or not isinstance(extensions, dict):
        raise ValueError("unexpected authenticator data")
    return credential_id, cose, extensions


def verify_app_attest(token: str, key_id: str, client_data_hash: bytes, *, app_id: str, environment: str, now: datetime,
                      root: x509.Certificate = APPLE_APP_ATTEST_ROOT, categories: frozenset[int] | None = None) -> Attested:
    try:
        raw = base64.b64decode(token, validate=True)
        key_hash = base64.b64decode(key_id, validate=True)
        statement, end = _cbor(raw)
        if end != len(raw) or statement["fmt"] != "apple-appattest":
            raise ValueError("unexpected attestation format")
        chain, auth = statement["attStmt"]["x5c"], statement["authData"]
        if not isinstance(auth, bytes) or len(auth) < 55 or len(chain) != 2:
            raise ValueError("unexpected attestation content")
        leaf, intermediate = (x509.load_der_x509_certificate(c) for c in chain)
        credential_id, cose, extensions = _parse_auth_data(auth)
    except (ValueError, KeyError, TypeError, IndexError, AttributeError, binascii.Error) as exc:
        raise AttestationRejected("malformed_token") from exc

    # 1. Certificate chain up to Apple's root.
    try:
        if not intermediate.extensions.get_extension_for_class(x509.BasicConstraints).value.ca:
            raise ValueError("the issuer is not a CA")
        intermediate.verify_directly_issued_by(root)
        leaf.verify_directly_issued_by(intermediate)
        if not all(c.not_valid_before_utc <= now <= c.not_valid_after_utc for c in (root, intermediate, leaf)):
            raise ValueError("outside the validity period")
        public = leaf.public_key()
        if not isinstance(public, ec.EllipticCurvePublicKey) or not isinstance(public.curve, ec.SECP256R1):
            raise ValueError("unexpected key type")
        nonce_ext = leaf.extensions.get_extension_for_oid(_NONCE_OID).value.value
    except (ValueError, TypeError, InvalidSignature, x509.ExtensionNotFound) as exc:
        raise AttestationRejected("certificate_invalid") from exc

    # 2-4. The nonce binds our challenge. The extension is SEQUENCE { [1] { OCTET STRING (32 bytes) } }.
    if nonce_ext != b"\x30\x24\xa1\x22\x04\x20" + hashlib.sha256(auth + client_data_hash).digest():
        raise AttestationRejected("challenge_mismatch")
    # 5, 9. The key identifier is the hash of the certified key and the credential id.
    point = public.public_bytes(Encoding.X962, PublicFormat.UncompressedPoint)
    if hashlib.sha256(point).digest() != key_hash or credential_id != key_hash \
            or (cose.get(-2), cose.get(-3)) != (point[1:33], point[33:]):
        raise AttestationRejected("key_mismatch")
    # 6-8. App id, counter and environment.
    if auth[:32] != hashlib.sha256(app_id.encode()).digest():
        raise AttestationRejected("app_mismatch")
    if auth[33:37] != bytes(4):
        raise AttestationRejected("counter_invalid")
    if auth[37:53] != _AAGUID[environment]:
        raise AttestationRejected("environment_mismatch")
    # 10-11. Distribution. Apple's fields are recorded when present; an unexpected category fails.
    category, version = extensions.get("apple_validation_category_01"), extensions.get("apple_bundle_version_01")
    verdict: dict[str, Any] = {"environment": environment}
    if isinstance(version, str):
        verdict["bundle_version"] = version[:64]
    if category is not None:
        number = int.from_bytes(category, "little") if isinstance(category, bytes) and len(category) == 4 else -1
        verdict["validation_category"] = number
        if number not in (_CATEGORIES[environment] if categories is None else categories):
            raise AttestationRejected("distribution_not_allowed", verdict)
    return Attested("passed", None, verdict, base64.b64encode(key_hash).decode(), point)


# ------------------------------------------------------------------------------------------------------- entry point
async def verify(provider: str, token: str, challenge: str, key_id: str | None) -> Attested:
    """Raises ProviderUnavailable for a temporary provider failure. Missing configuration gives 'unavailable'."""
    try:
        if provider == "play_integrity":
            package = settings.capture_android_package_name
            if not package or not settings.play_integrity_service_account_json:
                return Attested("unavailable", "not_configured")
            payload = await decode_play_integrity(token)
            return Attested("passed", None, check_play_integrity(payload, challenge, package, int(time.time() * 1000)))
        if not settings.app_attest_app_id:
            return Attested("unavailable", "not_configured")
        return verify_app_attest(token, key_id or "", hashlib.sha256(challenge.encode()).digest(),
                                 app_id=settings.app_attest_app_id, environment=settings.app_attest_environment,
                                 now=datetime.now(timezone.utc))
    except AttestationRejected as exc:
        return Attested("failed", exc.reason, exc.verdict)
