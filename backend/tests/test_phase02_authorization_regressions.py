from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
ORG_ROUTER = (ROOT / "backend/domains/organizations/api/router.py").read_text()
MIGRATION = (ROOT / "supabase/migrations/20261128000100_identity_organizations.sql").read_text()


def test_path_scoped_invitation_checks_organization_before_membership_insert():
    function = MIGRATION.split(
        "create or replace function public.accept_org_invitation(", 1
    )[1].split("create or replace function public.reject_org_invitation", 1)[0]
    assert "p_expected_organization_id uuid" in function
    assert "v_inv.organization_id<>p_expected_organization_id" in function
    assert function.index("v_inv.organization_id<>p_expected_organization_id") < function.index(
        "insert into public.organization_members"
    )
    assert 'select public.accept_org_invitation($1,$2::uuid)' in ORG_ROUTER
    assert "if str(org_id)!=str(oid)" not in ORG_ROUTER


def test_verification_document_list_is_owner_or_reviewer_scoped():
    route = ORG_ROUTER.split("async def list_verification_documents", 1)[1].split(
        "@router.get(\"/verification/{case_id}/documents/{document_id}/download\")", 1
    )[0]
    assert "c.submitted_by=$2::uuid" in route
    assert "c.subject_id=$2::uuid" in route
    assert "public.has_permission('verification.read',c.subject_id)" in route
    assert "public.has_permission('verification.review',null)" in route
    assert "case_id,a.user_id" in route


def test_verification_document_download_is_owner_or_reviewer_scoped():
    route = ORG_ROUTER.split("async def download_document", 1)[1].split(
        "@router.patch(\"/verification/{case_id}/decision\")", 1
    )[0]
    assert "c.submitted_by=$3::uuid" in route
    assert "c.subject_id=$3::uuid" in route
    assert "public.has_permission('verification.read',c.subject_id)" in route
    assert "public.has_permission('verification.review',null)" in route
    assert "document_id,case_id,a.user_id" in route

def test_durable_rate_limit_is_backend_only_and_applied_to_sensitive_mutations():
    function = MIGRATION.split(
        "create or replace function public.consume_identity_rate_limit(", 1
    )[1].split("create or replace function public.has_permission", 1)[0]
    assert "on conflict(user_id,action,window_started_at)" in function
    assert "return v_hits <= p_limit" in function
    assert "alter table public.identity_rate_limits enable row level security" in MIGRATION
    assert "public.consume_identity_rate_limit(text,integer,integer) to egvox_api" in MIGRATION
    assert "public.consume_identity_rate_limit(text,integer,integer) to authenticated" not in MIGRATION
    security = (ROOT / "backend/shared/security.py").read_text()
    assert "public.consume_identity_rate_limit($1,$2,$3)" in security
    for action in (
        "organization.onboard", "organization.invite", "organization.invitation_resend",
        "verification.submit", "verification.draft", "verification.document_upload",
    ):
        assert action in ORG_ROUTER

def test_rbac_resolver_checks_role_permissions_membership_context_and_mfa():
    resolver = MIGRATION.split(
        "create or replace function public.has_permission(", 1
    )[1].split("create or replace function public.has_resource_permission", 1)[0]
    assert "join public.role_permissions rp on rp.role_id=r.id" in resolver
    assert "from public.organization_members m" in resolver
    assert "active_organization_id=p_organization_id" in resolver
    assert "coalesce(auth.jwt()->>'aal','aal1')='aal2'" in resolver
    assert "amr.value->>'method'='totp'" in resolver
    assert "interval '10 minutes'" in resolver

def test_fastapi_checks_live_supabase_session_revocation():
    function = MIGRATION.split(
        "create or replace function public.is_auth_session_active(", 1
    )[1].split("create or replace function public.consume_identity_rate_limit", 1)[0]
    assert "auth.sessions s" in function
    assert "auth.refresh_tokens rt" in function
    assert "s.not_after is null or s.not_after>now()" in function
    assert "rt.session_id=s.id" in function
    assert "coalesce(rt.revoked,false)=false" in function
    security = (ROOT / "backend/shared/security.py").read_text()
    assert 'claims["session_id"]' in security
    assert "public.is_auth_session_active($1::uuid,$2::uuid)" in security
    assert "Session has expired or been revoked" in security


def test_invitation_role_is_scoped_to_organization_kind():
    assert 'select kind from public.organizations where id=$1::uuid' in ORG_ROUTER
    assert '"vendor": {"vendor_admin", "vendor_project_manager"}' in ORG_ROUTER
    assert '"enterprise": {"enterprise_member"}' in ORG_ROUTER
    assert "Invitation role is not assignable for this organization type" in ORG_ROUTER


def test_sensitive_identity_mutations_have_durable_rate_limits():
    expected = {
        "organization.context_switch",
        "organization.invitation_accept",
        "organization.invitation_reject",
        "organization.invitation_revoke",
        "organization.membership_update",
        "verification.draft_submit",
        "verification.decision",
    }
    assert all(f'rate_limit("{action}"' in ORG_ROUTER for action in expected)


IDENTITY_ROUTER = (ROOT / "backend/domains/identity/api/router.py").read_text()
AUTH_BFF = (ROOT / "app/api/auth/[action]/route.ts").read_text()


def test_identity_profile_and_freelancer_mutations_have_durable_rate_limits():
    assert 'rate_limit("identity.profile_update",30,3600)' in IDENTITY_ROUTER
    assert 'rate_limit("identity.freelancer_onboard",5,3600)' in IDENTITY_ROUTER
    assert "public.consume_identity_rate_limit($1,$2,$3)" in (
        ROOT / "backend/shared/security.py"
    ).read_text()


def test_mfa_factor_mutations_are_same_origin_and_csrf_protected():
    protected = [
        "mfa-enroll", "mfa-challenge", "mfa-verify", "mfa-unenroll",
    ]
    guard = AUTH_BFF.split("if (['signout'", 1)[1].split(") && !validCsrf", 1)[0]
    assert all(f"'{action}'" in guard for action in protected)
    assert "if (!sameOrigin(request))" in AUTH_BFF
    assert "case 'mfa-enroll':" in AUTH_BFF
    assert "case 'mfa-verify':" in AUTH_BFF
    assert "case 'mfa-unenroll':" in AUTH_BFF


def test_identity_profile_preferences_and_live_session_contracts_are_server_resolved():
    assert '@router.get("/me"' in IDENTITY_ROUTER
    assert '@router.patch("/me"' in IDENTITY_ROUTER
    assert "public.user_preferences" in IDENTITY_ROUTER
    assert '@router.get("/sessions"' in IDENTITY_ROUTER
    security = (ROOT / "backend/shared/security.py").read_text()
    assert "public.is_auth_session_active($1::uuid,$2::uuid)" in security


def test_all_invitation_accept_paths_are_rate_limited():
    assert 'async def accept(p:TokenInput,_rate=Depends(rate_limit("organization.invitation_accept",10,3600))' in ORG_ROUTER
    assert 'async def accept_org_member(oid:UUID,p:TokenInput,_rate=Depends(rate_limit("organization.invitation_accept",10,3600))' in ORG_ROUTER


def test_optional_organization_website_is_normalized_before_fastapi_validation():
    onboarding = (ROOT / "apps/web/marketplace/IdentityOnboardingViews.tsx").read_text()
    assert "website:v.website.trim()||null" in onboarding
    assert "trading_name:plainText(v.trading_name)||null" in onboarding
