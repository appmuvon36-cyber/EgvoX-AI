from pathlib import Path
import re

root = Path(__file__).resolve().parents[2]
files = sorted((root / "supabase/migrations").glob("*.sql"))
if not files:
    raise SystemExit("No Supabase migration files found")

for path in files:
    sql = path.read_text()
    lowered = sql.lower()
    if sql.count("$$") % 2:
        raise SystemExit(f"Unbalanced dollar-quoted function delimiters: {path}")
    if re.search(r"\bas\s+\$(?=\s|;|$)", sql):
        raise SystemExit(f"Invalid single-dollar function delimiter: {path}")
    if len(re.findall(r"(?im)^begin;", sql)) != 1 or len(re.findall(r"(?im)^commit;", sql)) != 1:
        raise SystemExit(f"Migration must have exactly one transaction boundary: {path}")
    if "revoke all on all tables in schema public" in lowered:
        raise SystemExit(f"Migration must not alter grants on unrelated public tables: {path}")
    if "grant update(status,review_reason,reviewed_by,reviewed_at)" in lowered:
        raise SystemExit(f"Verification decisions must not bypass the audited MFA RPC: {path}")
    if "create policy verification_review" in lowered:
        raise SystemExit(f"Verification decisions must not have a direct update policy: {path}")
    if path.name == "20261128000100_identity_organizations.sql":
        if "create role egvox_api nologin" not in lowered or "grant egvox_api to postgres" not in lowered:
            raise SystemExit(f"Private FastAPI database role is missing: {path}")
        if "grant select,insert on public.organizations to authenticated" in lowered:
            raise SystemExit(f"Browser authenticated role must not mutate organizations: {path}")
        if "grant select,insert on public.verification_cases to authenticated" in lowered:
            raise SystemExit(f"Browser authenticated role must not mutate verification cases: {path}")
        for table in (
            "profiles", "user_preferences", "organizations", "organization_members",
            "organization_invitations", "roles", "permissions", "role_permissions",
            "user_role_assignments", "resource_assignments", "verification_cases",
            "verification_documents", "audit_events", "identity_rate_limits",
        ):
            if f"alter table public.{table} enable row level security" not in lowered:
                raise SystemExit(f"RLS is not enabled for {table}: {path}")
        invariants = (
        "create or replace function public.has_resource_permission",
        "create or replace function public.provision_resource_assignment",
        "email_confirmed_at is not null",
        "recent mfa re-authentication required",
        "r.scope<>'platform'",
        "join public.role_permissions rp on rp.role_id=r.id",
        "from public.organization_members m",
        "active_organization_id=p_organization_id",
        "now()+interval '30 seconds'",
        "verification-private bucket security mismatch",
        "p_expected_organization_id uuid",
        "v_inv.organization_id<>p_expected_organization_id",
        "public.accept_org_invitation(text,uuid)",
        "create or replace function public.consume_identity_rate_limit",
        "public.consume_identity_rate_limit(text,integer,integer)",
        "alter table public.identity_rate_limits enable row level security",
        "create or replace function public.is_auth_session_active",
        "auth.sessions s",
        "auth.refresh_tokens rt",
        "s.not_after is null or s.not_after>now()",
        )
        for invariant in invariants:
            if invariant not in lowered:
                raise SystemExit(f"Missing required security invariant '{invariant}': {path}")
    elif path.name == "20261129000100_invitation_email_delivery.sql":
        for invariant in (
            "references public.organization_invitations(id) on delete cascade",
            "enable row level security",
            "create policy invitation_delivery_backend_all on public.organization_invitation_deliveries",
            "for all to egvox_api using (true) with check (true)",
            "revoke all on public.organization_invitation_deliveries from public, anon, authenticated",
            "grant select, insert, update on public.organization_invitation_deliveries to egvox_api",
            "last_error_code",
        ):
            if invariant not in lowered:
                raise SystemExit(f"Missing invitation delivery security invariant '{invariant}': {path}")
    elif path.name == "20261129000200_verification_idempotency.sql":
        for invariant in (
            "add column if not exists idempotency_key_hash text",
            "add column if not exists request_hash text",
            "create unique index if not exists verification_cases_idempotency_actor_key_uidx",
            "verification_cases_idempotency_hash_check",
        ):
            if invariant not in lowered:
                raise SystemExit(f"Missing verification idempotency invariant '{invariant}': {path}")

print(f"Static migration checks passed for {len(files)} file(s).")
