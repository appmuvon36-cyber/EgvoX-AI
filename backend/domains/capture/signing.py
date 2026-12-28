"""Server signing key for Capture artefacts (SEC-OPS-2). The seed exists only in the server secret store.

Rotation and trust are described in packages/json-schemas/capture/CANONICAL_JSON_AND_SIGNING.md section 4.
"""
from __future__ import annotations

import logging
from functools import lru_cache
from typing import Any, Mapping

from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

from domains.capture.contracts import ContractError, build_envelope, require_production_key, signing_input
from domains.capture.errors import CaptureError
from shared.config import settings

logger = logging.getLogger("egvox.capture")


def _unavailable() -> CaptureError:
    return CaptureError(503, "signing_unavailable", "Capture signing is not available yet")


def key_revoked(key_id: str) -> bool:
    return key_id in {k.strip() for k in settings.capture_revoked_key_ids.split(",")}


@lru_cache(maxsize=2)
def _load(key_id: str, seed: str) -> Ed25519PrivateKey:
    try:
        key = Ed25519PrivateKey.from_private_bytes(bytes.fromhex(seed))
    except ValueError:
        raise ContractError("key_invalid", "the signing key must be 32 bytes in hex") from None
    public = key.public_key().public_bytes_raw()
    require_production_key(public)
    signing_input("capture_profile", key_id, b"")  # checks the key id format
    # The public half is what signing-keys.json needs; the seed is never logged.
    logger.info("capture_signing_key_loaded key_id=%s public_key=%s", key_id, public.hex())
    return key


def announce_signing_key() -> None:
    """At startup: log the public half that the apps pin, or that the configured key is unusable. Capture stays optional, so nothing stops."""
    key_id, seed = settings.capture_signing_key_id, settings.capture_signing_private_key
    if not key_id and not seed:
        logger.info("capture_signing_key_absent")
        return
    try:
        _load(key_id or "", seed or "")
    except ContractError as exc:
        logger.error("capture_signing_key_refused code=%s", exc.code)


def sign_document(document: Mapping[str, Any]) -> dict[str, str]:
    """Signed envelope with the current key, or 503 signing_unavailable while no usable key is configured."""
    key_id, seed = settings.capture_signing_key_id, settings.capture_signing_private_key
    if not key_id or not seed or key_revoked(key_id):
        raise _unavailable()
    try:
        key = _load(key_id, seed)
    except ContractError as exc:
        logger.error("capture_signing_key_refused code=%s", exc.code)
        raise _unavailable() from None
    return build_envelope(document, key_id, key.sign)
