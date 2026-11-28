from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def test_phase02_auth_surfaces_use_same_origin_bff_and_typed_api():
    auth = (ROOT / "apps/web/marketplace/AuthViews.tsx").read_text()
    api = (ROOT / "packages/api-client-ts/index.ts").read_text()
    assert "egvoxAuth('signup'" in auth
    assert "egvoxAuth('signin'" in auth
    assert "egvoxAuth('recover'" in auth
    assert "egvoxApi('/me')" in auth
    assert "fetch('/api/auth/'" in api
    assert "fetch('/api/v1/'" in api
    assert "credentials: 'same-origin'" in api
    bff = (ROOT / "app/api/v1/[...path]/route.ts").read_text()
    assert "headers.set('idempotency-key', idempotencyKey)" in bff
    organizations = (ROOT / "app/account/organizations/page.tsx").read_text()
    assert "delivery_status" in organizations
    assert "r.token" not in organizations
    assert "inviteUrl" not in organizations


def test_onboarding_verification_submissions_send_stable_idempotency_keys():
    onboarding = (ROOT / "apps/web/marketplace/IdentityOnboardingViews.tsx").read_text()
    assert "useRef<string|undefined>(undefined)" in onboarding
    assert onboarding.count("'Idempotency-Key':verificationKey.current") == 2
    assert "crypto.randomUUID()" in onboarding
    router = (ROOT / "backend/domains/organizations/api/router.py").read_text()
    assert 'alias="Idempotency-Key"' in router
    assert "request_hash=hashlib.sha256(request_json.encode()).hexdigest()" in router
    assert "Idempotency-Key was already used with a different request" in router


def test_phase02_browser_pages_do_not_access_supabase_or_local_auth_flags():
    paths = [
        "apps/web/marketplace/AuthViews.tsx",
        "apps/web/marketplace/IdentityOnboardingViews.tsx",
        "apps/web/marketplace/ProfileViews.tsx",
        "app/account/organizations/page.tsx",
        "app/account/profile/page.tsx",
        "app/account/security/page.tsx",
        "app/account/verification/page.tsx",
        "app/admin/login/page.tsx",
        "app/ops/login/page.tsx",
    ]
    for relative in paths:
        source = (ROOT / relative).read_text().lower()
        assert "localstorage" not in source, relative
        assert "sessionstorage" not in source, relative
        assert "supabase.from(" not in source, relative
        assert "demo password" not in source, relative
