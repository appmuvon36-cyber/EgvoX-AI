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
