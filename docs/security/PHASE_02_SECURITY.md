# Phase 02 security controls and remaining configuration

## Enforced in code and migration artifact

- **JWT:** FastAPI verifies Supabase JWKS signature (or explicitly configured legacy HS256), issuer, audience, expiry, issued-at, UUID subject, authenticated role and rejects anonymous Supabase identities. The actor is built only from verified claims.
- **Database boundary:** private `egvox_api` NOLOGIN role is assumed only by the backend database connection. Supabase's public `authenticated` role has SELECT-only privileges on Phase 02 application tables; mutating RPCs/DML are restricted to `egvox_api`. Platform/resource provisioning is service-role only.
- **RLS:** profile, organization, membership, invitation, resource assignment, verification, document and audit policies use actor/role/context ownership. Resource/project assignments are explicit, not inferred from frontend role state.
- **RBAC:** platform roles cannot be self-assigned. Freelancer persona self-assignment is allowlisted. Vendor/Enterprise owner roles are derived from organization creation. Invitations cannot assign owner or platform roles.
- **Organization context:** organization-scoped backend operations require an explicit active organization. Users can switch only to an active membership or a resource-assigned organization.
- **Invitations:** high-entropy one-time token, SHA-256 digest-only persistence, confirmed-email binding, expiry, row lock, atomic membership creation, duplicate-member prevention and audit trail.
- **Verification:** private bucket, backend-only service role, 10 MiB cap, MIME plus file-signature validation, RLS-protected metadata, five-minute signed URL. Direct authenticated UPDATE grants/policies are removed; decisions use a recent-MFA reviewer RPC and require evidence documents before approval.
- **MFA:** Supabase TOTP enrollment/challenge/verify/unenroll; privileged operations require AAL2 and a TOTP AMR timestamp within ten minutes. Super Admin and Operations UI gates also check recent assurance.
- **Sessions:** HttpOnly access/refresh cookies, host-only scope, SameSite=Lax, Secure in production, separate CSRF cookie, same-origin and double-submit CSRF validation for mutations, refresh rotation and global sign-out. Local Supabase JWT lifetime is set to 900 seconds.
- **Audit:** request ID is sanitized, propagated into the database transaction and stored with supported identity/organization events. Mutating audit writer is backend-only.
- **Service-role key:** only backend environment; never in public web variables.

## Recovery and operational limitations

- The UI supports enrolling a second TOTP factor as a backup. No recovery-code storage/verification or self-service factor-loss recovery workflow has been implemented. If all factors are lost, account recovery requires a separately verified support procedure and privileged manual identity review; this operational procedure is not yet automated or evidenced. This remains a Phase 02 gap.
- Invitation creation/resend returns a one-time link to the authorized administrator. SMTP/email delivery is not configured; no invitation email is sent by this implementation.
- Global sign-out invalidates refresh sessions. An already-issued access JWT remains cryptographically valid until its expiry; the local config is 15 minutes, but production Auth JWT expiry/session settings have not been changed or verified.
- Production database role membership (`postgres` assuming `egvox_api`), Auth email templates, SMTP, redirect allowlist, password policy, TOTP settings and JWT expiry must be verified/configured in the hosted Supabase project before release.
- Rate limiting and durable idempotency keys for every mutation are not yet implemented. Organization onboarding and invitation uniqueness are protected by constraints/transactions, but verification submission has no client idempotency key.
- No live Auth, user, storage, or production database tests were run. The migration has not been applied.

## Release boundary

No production migration, Auth configuration mutation, Storage write, staging deployment, production deployment, production smoke test or real-user test was performed. The reviewed migration must pass local Supabase/RLS tests and a separate security review before an explicitly authorized release.

## 2026-11-29 authorization regression fixes

- Invitation acceptance through the organization-path endpoint now passes the expected organization ID into the row-locked database transition. The SQL function rejects a mismatch before inserting a membership; the previous accept-then-compare ordering has been removed.
- Verification document listing and signed-download lookup now require case ownership, active organization context plus `verification.read`, or privileged reviewer permission. Privileged reviewer access remains subject to the existing recent TOTP/AAL2 permission enforcement.
- Added source-level regression tests and a pgTAP assertion for the private invitation function grant.

These code fixes are committed but must pass the new exact-commit CI and isolated PostgreSQL/pgTAP execution before being called runtime-verified. No hosted migration was applied.

## Durable mutation rate limits

A backend-only `identity_rate_limits` table and atomic fixed-window counter function now enforce per-actor quotas for organization onboarding, invitation creation/resend, verification drafts/submissions and document uploads. The counter function is SECURITY DEFINER with a fixed search_path, but EXECUTE is revoked from PUBLIC/anon/authenticated and granted only to `egvox_api`. The table has RLS enabled and no client grants. FastAPI consumes quota in a separate committed database transaction so a later business-operation rollback cannot erase the rate-limit hit. Current policy windows are defined at the endpoint dependency and return HTTP 429 with Retry-After.

The migration and policy require isolated local Supabase execution; no production change was made.

## Live session invalidation

FastAPI now checks the signed JWT's `sub` and `session_id` against Supabase Auth on every protected request. The private `public.is_auth_session_active(session_id,user_id)` SECURITY DEFINER function verifies:
- The session belongs to the authenticated subject.
- `auth.sessions.not_after` is null or still in the future.
- At least one refresh token for that session remains unrevoked.

The function uses a fixed search_path, binds the subject to `auth.uid()`, and is executable only by `egvox_api`. A missing, expired or revoked session is rejected with HTTP 401 before the actor context is created. This supplements JWT signature, issuer, audience and expiry validation.

## Privileged MFA factor-loss recovery

See `docs/security/PHASE_02_MFA_RECOVERY_RUNBOOK.md`. Supabase Auth does not issue native recovery codes. Users should enroll a second independent TOTP factor while they still have AAL2. If all factors are lost, recovery is a manual dual-control support process; no MFA bypass or direct table mutation is permitted. This procedure is documented but is not an automated self-service workflow.
