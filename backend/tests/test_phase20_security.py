"""Phase 20 security hardening: API security headers, body limits, client address derivation, strict input models,
webhook capture rule and the web open-redirect / CSP configuration."""
import os
from pathlib import Path
from types import SimpleNamespace

os.environ.setdefault("DATABASE_URL", "postgresql://localhost/egvox_unused")
os.environ.setdefault("SUPABASE_URL", "http://local.test")

import pytest  # noqa: E402
from fastapi.testclient import TestClient  # noqa: E402
from pydantic import ValidationError  # noqa: E402

from app.main import app  # noqa: E402
from shared.security import client_address  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
client = TestClient(app, raise_server_exceptions=False)  # no lifespan: requests below never reach the database


def test_api_responses_carry_security_headers():
    r = client.get("/api/v1/me")
    assert r.status_code == 401
    for name in ("X-Content-Type-Options", "X-Frame-Options", "Referrer-Policy", "Strict-Transport-Security", "Content-Security-Policy"):
        assert name in r.headers, name
    assert r.headers["X-Frame-Options"] == "DENY" and "default-src 'none'" in r.headers["Content-Security-Policy"]
    assert r.headers["Cache-Control"] == "no-store"
    assert "server" not in {k.lower() for k in r.headers}


def test_oversized_and_unbounded_bodies_are_rejected_before_routing():
    r = client.post("/api/v1/onboarding/freelancer", content=b"{}", headers={"content-length": str(27 * 1024 * 1024), "content-type": "application/json"})
    assert r.status_code == 413 and r.json()["error"]["code"] == "PAYLOAD_TOO_LARGE"
    def chunks():
        yield b"{}"
    r = client.post("/api/v1/onboarding/freelancer", content=chunks(), headers={"content-type": "application/json"})
    assert r.status_code == 411


def test_client_address_ignores_forged_left_most_forwarded_entries():
    req = SimpleNamespace(headers={"x-forwarded-for": "6.6.6.6, 203.0.113.9"}, client=SimpleNamespace(host="10.0.0.1"))
    assert client_address(req) == "203.0.113.9"
    assert client_address(SimpleNamespace(headers={}, client=SimpleNamespace(host="10.0.0.1"))) == "10.0.0.1"
    serve = (ROOT / "backend/app/serve.py").read_text()
    assert "proxy_headers=False" in serve and "forwarded_allow_ips" not in serve


def test_request_models_reject_unknown_fields():
    from domains.identity.api.router import FreelancerOnboarding, ProfilePatch
    from domains.organizations.api.router import InviteInput, OrgInput
    with pytest.raises(ValidationError):
        ProfilePatch(display_name="A", is_admin=True)
    with pytest.raises(ValidationError):
        FreelancerOnboarding(persona_roles=["freelancer_contributor"], country_code="ID", city="Jakarta", bio="x", role="super_admin")
    with pytest.raises(ValidationError):
        InviteInput(email="a@example.com", role_id="vendor_admin", granted_by="me")
    assert OrgInput.model_config.get("extra") == "forbid"


def test_every_request_model_forbids_unknown_fields():
    """All Pydantic request bodies used by routes reject unexpected fields (mass-assignment protection)."""
    from fastapi.routing import APIRoute
    loose = set()
    for route in app.routes:
        if isinstance(route, APIRoute) and route.body_field is not None:
            model = route.body_field.type_
            if hasattr(model, "model_config") and model.model_config.get("extra") != "forbid":
                loose.add(f"{model.__module__}.{model.__name__}")
    assert not loose, sorted(loose)


def test_midtrans_capture_requires_explicit_fraud_accept():
    router = (ROOT / "backend/domains/payments/api/router.py").read_text()
    assert 'status == "capture" and payload.get("fraud_status") == "accept"' in router


def test_web_security_configuration():
    cfg = (ROOT / "next.config.ts").read_text()
    for token in ("Content-Security-Policy", "frame-ancestors 'none'", "object-src 'none'", "Strict-Transport-Security", "X-Frame-Options",
                  "poweredByHeader: false"):
        assert token in cfg, token
    bff = (ROOT / "app/api/v1/[...path]/route.ts").read_text()
    assert "SAFE_SEGMENT" in bff and "PAYLOAD_TOO_LARGE" in bff and "clientAddress(request)" in bff and "split(',')[0]" not in bff
    redirect = (ROOT / "lib/safe-redirect.ts").read_text()
    assert "safeInternalPath" in redirect
    assert "safeInternalPath(" in (ROOT / "apps/web/marketplace/AuthViews.tsx").read_text()
