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


def test_oversized_bodies_are_rejected_even_without_content_length():
    r = client.post("/api/v1/onboarding/freelancer", content=b"{}", headers={"content-length": str(27 * 1024 * 1024), "content-type": "application/json"})
    assert r.status_code == 413 and r.json()["error"]["code"] == "PAYLOAD_TOO_LARGE"
    def chunks():  # streamed without Content-Length, as proxies may forward it
        for _ in range(30):
            yield b"x" * (1024 * 1024)
    # A body-reading endpoint behind the same middleware: the streaming counter stops oversized bodies with no length.
    from fastapi import FastAPI, Request
    from app.main import MAX_BODY_BYTES, BodyLimitMiddleware
    mini = FastAPI()

    @mini.post("/echo")
    async def echo(request: Request):
        return {"size": len(await request.body())}
    mini.add_middleware(BodyLimitMiddleware, limit=MAX_BODY_BYTES)
    mc = TestClient(mini)
    assert mc.post("/echo", content=chunks()).status_code == 413
    assert mc.post("/echo", content=iter([b"{}"])).json() == {"size": 2}


async def test_a_moderate_oversized_body_is_read_before_the_413():
    from app.main import BodyLimitMiddleware
    left, sent = [b"x" * 40_000] * 3, []

    async def receive():
        return {"type": "http.request", "body": left.pop(), "more_body": bool(left)}

    async def send(message):
        assert not left  # answering while the client still sends makes the proxy report 502
        sent.append(message)
    scope = {"type": "http", "path": "/api/v1/capture/telemetry", "headers": [(b"content-length", b"120000")]}
    await BodyLimitMiddleware(None, limit=1_000_000)(scope, receive, send)
    assert sent[0]["status"] == 413


def test_client_address_ignores_forged_values_and_trusts_cloudflare_only_from_cloudflare():
    req = SimpleNamespace(headers={"x-forwarded-for": "6.6.6.6, 203.0.113.9"}, client=SimpleNamespace(host="10.0.0.1"))
    assert client_address(req) == "203.0.113.9"
    # Via Cloudflare: right-most peer is a Cloudflare edge address, the visitor comes from CF-Connecting-IP.
    via_cf = SimpleNamespace(headers={"x-forwarded-for": "6.6.6.6, 198.51.100.7, 172.70.1.2", "cf-connecting-ip": "198.51.100.7"}, client=None)
    assert client_address(via_cf) == "198.51.100.7"
    via_cf6 = SimpleNamespace(headers={"x-forwarded-for": "2606:4700:10::1", "cf-connecting-ip": "2001:db8::5"}, client=None)
    assert client_address(via_cf6) == "2001:db8::5"
    # Forged CF-Connecting-IP from a non-Cloudflare peer is ignored.
    forged = SimpleNamespace(headers={"x-forwarded-for": "203.0.113.50", "cf-connecting-ip": "1.1.1.1"}, client=None)
    assert client_address(forged) == "203.0.113.50"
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
    assert "SAFE_SEGMENT" in bff and "readLimited(request)" in bff and "resolveClientAddress" in bff and "split(',')[0]" not in bff
    assert "global/locales" in bff
    assert "host.startsWith('www.')" in (ROOT / "middleware.ts").read_text()
    redirect = (ROOT / "lib/safe-redirect.ts").read_text()
    assert "safeInternalPath" in redirect
    assert "safeInternalPath(" in (ROOT / "apps/web/marketplace/AuthViews.tsx").read_text()


def test_jsonb_build_object_parameters_are_typed():
    """asyncpg cannot infer types of bare parameters inside jsonb_build_object (IndeterminateDatatypeError at runtime);
    every placeholder there must carry an explicit cast (release-gate finding on onboarding and audit writes)."""
    import re
    bad = []
    for p in (ROOT / "backend/domains").rglob("*.py"):
        s = p.read_text()
        for m in re.finditer(r"jsonb_build_object\(([^()]*(?:\([^()]*\)[^()]*)*)\)", s):
            if any(not ph.group(2) for ph in re.finditer(r"\$(\d+)(?!\d)(::\w+)?", m.group(1))):
                bad.append(f"{p.name}:{s[:m.start()].count(chr(10)) + 1}")
    assert not bad, bad
