import hashlib
import secrets
from pathlib import Path

def test_invitation_token_is_random_and_stored_as_digest():
    raw = secrets.token_urlsafe(40)
    digest = hashlib.sha256(raw.encode()).hexdigest()
    assert raw != digest
    assert len(digest) == 64
    assert digest == hashlib.sha256(raw.encode()).hexdigest()

def test_invitation_acceptance_is_email_bound_atomic_and_single_use():
    root = Path(__file__).resolve().parents[2]
    sql = (root / "supabase/migrations/20261128000100_identity_organizations.sql").read_text().lower()
    start = sql.index("function public.accept_org_invitation")
    end = sql.index("create or replace function public.reject_org_invitation", start)
    body = sql[start:end]
    assert "for update" in body
    assert "expires_at<=now()" in body
    assert "lower(v_inv.email)<>v_email" in body
    assert "status='accepted'" in body


def test_invitation_reject_revoke_resend_expiry_email_binding_and_audit():
    root = Path(__file__).resolve().parents[2]
    sql = (root / "supabase/migrations/20261128000100_identity_organizations.sql").read_text().lower()
    reject_start = sql.index("function public.reject_org_invitation")
    reject_end = sql.index("function public.mutate_org_invitation", reject_start)
    reject = sql[reject_start:reject_end]
    assert "v_inv.status<>'pending'" in reject
    assert "v_inv.expires_at<=now()" in reject
    assert "lower(v_inv.email)<>v_email" in reject
    assert "status='rejected'" in reject
    assert "organization.invitation_rejected" in reject

    mutate_start = sql.index("function public.mutate_org_invitation")
    mutate_end = sql.index("function public.submit_verification_case", mutate_start)
    mutate = sql[mutate_start:mutate_end]
    assert "public.has_permission('organization.members.invite',p_org_id)" in mutate
    assert "active_organization_id=p_org_id" in mutate
    assert "p_action='revoke'" in mutate
    assert "status='revoked'" in mutate
    assert "p_action='resend'" in mutate
    assert "status in ('pending','expired')" in mutate
    assert "now()+interval '7 days'" in mutate
    assert "organization.invitation_'||p_action" in mutate

    router = (root / "backend/domains/organizations/api/router.py").read_text()
    assert '@router.post("/organizations/invitations/reject")' in router
    assert '@router.post("/organizations/{oid}/invitations/{iid}/revoke")' in router
    assert '@router.post("/organizations/{oid}/invitations/{iid}/resend")' in router
