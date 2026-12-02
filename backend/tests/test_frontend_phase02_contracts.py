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
    # Organization form keeps the key in a ref; the freelancer form keeps it in state (reset whenever an input changes).
    assert "useRef<string|undefined>(undefined)" in onboarding
    assert onboarding.count("'Idempotency-Key':verificationKey.current") == 1
    assert "const key=verificationKey||crypto.randomUUID();setVerificationKey(key)" in onboarding
    assert "'Idempotency-Key':key" in onboarding
    assert "crypto.randomUUID()" in onboarding
    router = (ROOT / "backend/domains/organizations/api/router.py").read_text()
    assert 'alias="Idempotency-Key"' in router
    assert "request_hash=hashlib.sha256(request_json.encode()).hexdigest()" in router
    assert "Idempotency-Key was already used with a different request" in router


def test_phase02_browser_pages_do_not_access_supabase_or_local_auth_flags():
    paths = [
        "apps/web/marketplace/AuthViews.tsx",
        "apps/web/marketplace/IdentityOnboardingViews.tsx",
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


def test_phase02_typed_contracts_cover_identity_organization_verification_and_mfa():
    contracts = (ROOT / "packages/api-contracts/index.ts").read_text()
    required = [
        "ProfilePatchRequest", "FreelancerOnboardingRequest", "OrganizationOnboardingRequest",
        "MemberListDTO", "MembershipStatusRequest", "InvitationCreateRequest",
        "InvitationTokenRequest", "InvitationListDTO", "InvitationCreateResponseDTO", "InvitationResendResponseDTO", "VerificationCreateRequest",
        "VerificationDecisionRequest", "VerificationStatusDTO", "VerificationDocumentListDTO",
        "VerificationDownloadDTO", "AuthSessionStateDTO", "AuthActionResultDTO", "MfaFactorListDTO",
    ]
    assert all(f"interface {name}" in contracts for name in required)


def test_phase02_api_router_routes_are_covered_by_current_contract_inventory():
    identity = (ROOT / "backend/domains/identity/api/router.py").read_text()
    organizations = (ROOT / "backend/domains/organizations/api/router.py").read_text()
    api_docs = (ROOT / "docs/api/PHASE_02_IDENTITY_ORGANIZATIONS.md").read_text()
    for route in ('"/me"', '"/me/roles"', '"/onboarding/freelancer"', '"/sessions"'):
        assert route in identity
        assert route.strip('"') in api_docs
    for route in (
        '"/onboarding/organizations"', '"/organizations"', '"/organizations/{oid}/context"',
        '"/organizations/{oid}/members"', '"/organizations/{oid}/invitations"',
        '"/verification/drafts"', '"/verification/submissions"', '"/verification/status"',
    ):
        assert route in organizations
    for documented_route in (
        "/onboarding/organizations", "/organizations", "/organizations/{id}/context",
        "/organizations/{id}/members", "/organizations/{id}/invitations",
        "/verification/drafts", "/verification/submissions", "/verification/status",
    ):
        assert documented_route in api_docs


def test_phase02_response_dtos_match_organization_and_invitation_handlers():
    contracts = (ROOT / "packages/api-contracts/index.ts").read_text()
    assert "export interface OrganizationContextDTO { active_organization_id: string }" in contracts
    assert "export type InvitationAcceptDTO = { status: 'accepted'; organization_id: string }" in contracts
    assert "export type InvitationRejectDTO = { status: 'rejected' }" in contracts
    assert "export type InvitationRevokeDTO = { status: 'revoked' }" in contracts
    assert "export interface InvitationCreateResponseDTO" in contracts and "export interface InvitationResendResponseDTO" in contracts
    organizations = (ROOT / "backend/domains/organizations/api/router.py").read_text()
    assert 'return {"active_organization_id":oid}' in organizations
    assert 'return {"status":"accepted","organization_id":str(org_id)}' in organizations
    assert 'return {"status":"rejected"}' in organizations
    assert 'return {"status":"revoked"}' in organizations
