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

- The UI supports enrolling a second TOTP factor as a backup. Native recovery-code storage/verification and automated self-service factor-loss recovery are not implemented. A documented manual dual-control recovery procedure is available in `docs/security/PHASE_02_MFA_RECOVERY_RUNBOOK.md`; it is an operational process, not an automated product workflow.
- Invitation creation/resend now invokes the provider-neutral backend email adapter. SMTP is configurable with server-only environment variables; without SMTP_HOST and SMTP_FROM the invitation remains pending with delivery status failed/provider_not_configured and no raw token is returned. Delivery status is stored without token/URL/body, and bounded retry plus authorized resend are supported.
- Global sign-out invalidates refresh sessions. An already-issued access JWT remains cryptographically valid until its expiry; the local config is 15 minutes, but production Auth JWT expiry/session settings have not been changed or verified.
- Production database role membership (`postgres` assuming `egvox_api`), Auth email templates, SMTP, redirect allowlist, password policy, TOTP settings and JWT expiry must be verified/configured in the hosted Supabase project before release.
- Durable fixed-window rate limits protect organization onboarding, invitation create/resend, verification draft/submission and document upload. Invitation uniqueness and acceptance are transaction/constraint protected. A universal client idempotency-key store for every mutation is not implemented; verification submission deduplicates via existing case-state constraints only where defined, so full arbitrary replay protection remains an open gap.
- No live Auth, user, storage, or production database tests were run. Hosted database application and verification are recorded separately in the engineering audit; hosted Auth settings remain unverified.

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


## Invitation delivery implementation — 2026-11-29

- `backend/shared/email_delivery.py` defines the provider-neutral `EmailProvider` protocol, SMTP transport, escaped invitation template, fragment-based secure acceptance link, and bounded three-attempt retry.
- Invitation create/resend routes send through the adapter and return delivery status only. Raw tokens are never returned in API JSON, logged, or persisted to the delivery table. The existing accept page reads the fragment token and submits it to FastAPI after sign-in.
- `organization_invitation_deliveries` is an RLS-enabled backend-only status table introduced by ordered migration `20261129000100_invitation_email_delivery.sql`.
- Without SMTP configuration, API response is explicit `failed/provider_not_configured`; no false success is reported. Release configuration variables are in `backend/.env.example`.
- Automated tests cover retry bounds, provider-not-configured behavior, escaping, URL fragment handling and token non-disclosure.

Hosted SMTP and hosted Auth configuration remain UNVERIFIED and require separate release authorization.


## Invitation delivery and idempotency controls — 2026-11-29

- SMTP adapter is behind an `EmailProvider` protocol, defaults to TLS, validates transport configuration, uses a bounded three-attempt retry, and persists only sanitized error codes.
- One-time invitation token is placed in the URL fragment on the existing accept-invitation route. Raw token is not returned by API, persisted in the outbox, or logged.
- Delivery outbox table RLS grants access only to `egvox_api`; pgTAP suite asserts no authenticated table privileges and no sensitive token/URL/body columns.
- Verification submission requires an idempotency key; raw key and payload are not persisted. The database keeps only digests and enforces unique key per submitter.
- Invitation create is unique per pending organization/email; resend rotates the one-time token; accept is row-locked and single-use. Onboarding registration identifier uniqueness is enforced by DB constraints.

## Exact-main security validation and remaining operational gates — 2026-11-29

CI run [46184472243](https://github.com/appmuvon36-cyber/EgvoX-AI/actions/runs/46184472243) on commit `b1c6709bbb56a9d1c17d0bc6df2894649bbffd03` completed successfully. Evidence: 42/42 pgTAP assertions across the three suites; 31 backend pytest tests passed; Ruff/compileall and static migration validation passed; ESLint, TypeScript and Next.js build passed; Trivy, Semgrep and Gitleaks passed.

Verification submission now requires an idempotency key. The backend stores SHA-256 digests of the key and canonical payload, replays the original submission for a matching retry, and rejects reuse with a different payload. The BFF forwards the header and the frontend retains the key for the same retry attempt. This guarantee is endpoint-scoped; it is not a universal idempotency layer for every mutation.

Invitation delivery implementation is present, but real delivery is not asserted: when SMTP configuration is absent, the API reports `failed/provider_not_configured`. SMTP credentials and hosted Auth settings remain UNVERIFIED. The hosted project `public` schema was checked read-only on 2026-11-29 and contains zero application tables; no production migration, bucket creation or Auth setting mutation was performed.

The dual-control factor-loss runbook is a manual operational procedure, not an automated recovery workflow. It requires independent identity verification, two distinct privileged reviewers, supported Auth Admin operations, session revocation, re-enrollment and audit evidence. AAL2 is not bypassed.

**Phase 02 remains IN PROGRESS.** Engineering CI is green, but hosted Auth/SMTP configuration, production schema/role/storage provisioning and the release prerequisites remain unverified. No production or staging tests were run.

## Final security closure evidence — 2026-11-29

CI #300 validates commit e3f234ff9825a8c7bde909fab49b4e9705371582 with all five jobs successful: frontend lint/typecheck/build; Trivy; Semgrep; isolated Supabase migration/pgTAP/backend/static migration tests; Gitleaks. Backend pytest: 38 passed, one warning from a deliberately short test-only HS256 key in the negative-token test.

Controls confirmed in repository and local DB tests:
- JWT algorithm allowlist, JWKS or explicitly configured legacy HS256, issuer/audience/exp/iat/sub, authenticated-role requirement and anonymous-token rejection.
- Live session check for JWT session_id and subject against auth.sessions plus unrevoked refresh-token state on protected FastAPI requests.
- Same-origin BFF with HttpOnly access/refresh cookies, CSRF, refresh flow, global signout, email verification/recovery and TOTP factor lifecycle.
- Privileged platform RBAC and reviewer RPC enforce AAL2 and recent TOTP AMR. Factor loss follows the dual-control runbook; no MFA bypass or direct Auth-table SQL.
- RLS, restricted grants, private egvox_api NOLOGIN role, fixed-search-path SECURITY DEFINER functions, audit trail and durable mutation quotas.
- Invitation digest-only token storage, confirmed-email and organization binding, role-kind constraints, expiry, row lock and audited lifecycle.
- Verification document ownership and reviewer checks, private bucket and short-lived signed downloads.

Residual boundaries, not CI failures:
1. Hosted Supabase has not been migrated or mutated. Production role assumptions, Storage bucket and RLS behavior must be verified during release.
2. Hosted Auth templates, SMTP, redirects, password policy, TOTP enforcement, JWT lifetime and session settings remain unverified. SMTP activation is deferred operational configuration, not a backend foundation blocker.
3. Factor-loss recovery is a documented manual dual-control procedure, not automated self-service.
4. No live-user, staging, browser E2E or production smoke test is claimed.
5. Submission idempotency applies to POST /verification/submissions; draft submit is a locked one-time transition, not a generic replay cache.

No hosted migration, Auth mutation, email send, Storage write, staging/deployment or production smoke test was performed.


## Final exact-commit security evidence — CI #308 — 2026-11-29

Commit `1717942756fae47b6ebf09922152f5083147a135`, [CI #308](https://github.com/appmuvon36-cyber/EgvoX-AI/actions/runs/46227157772), completed SUCCESS with all 5 jobs successful:
- Semgrep source scan: PASS.
- Gitleaks secret scan: PASS.
- Trivy dependency scan: PASS.
- FastAPI/local Supabase/three migrations/three pgTAP suites/static migration validation: PASS.
- Frontend ESLint, TypeScript and production build: PASS.
- Backend pytest: 41 passed, 1 test-only PyJWT short-key warning.
- pgTAP: 42/42 assertions (28 + 10 + 4) completed successfully.

### Hosted security findings — read-only snapshot 2026-11-29

The hosted Supabase project is still unprovisioned for Phase 02: no public application tables or RLS policies, no `egvox_api` role, no `verification-private` bucket, and no Phase 02 application functions. The migration list is empty. These are expected pre-release state, not proof of the local migration failing.

**Open hosted security finding:** Supabase Security Advisor reports `public.rls_auto_enable()` as a SECURITY DEFINER function executable by anon and authenticated. Read-only catalog inspection confirms EXECUTE ACL for PUBLIC, postgres, anon, authenticated and service_role. The `ensure_rls` event trigger is enabled and owned by postgres. The repository's first migration contains the intended grant revocation, but it is not yet applied. Treat closure of this hosted finding as a mandatory pre/post-migration release verification; do not claim it has been remediated in production.

Performance and health advisor result sets were empty at the time of inspection. Backup/PITR status and retention were not accessible through this read-only review and remain unverified. No hosted Auth, JWT, SMTP, redirect, MFA, Storage, role, grant, RLS or database mutation occurred.

Engineering security controls are verified in source plus isolated CI/local PostgreSQL tests; hosted production enforcement remains pending the authorized release. The manual dual-control MFA factor-loss procedure remains a known operational limitation, and no automated self-service recovery is claimed.


## Superseding final Phase 02 security disposition — 2026-11-29

This section supersedes earlier historical statements in this file that the hosted database migrations were not applied, that the Phase 02 migration was not applied, or that Phase 02 remained IN PROGRESS due to code gaps.

**Repository/local security controls:** JWT/JWKS and claim validation, live session validation, same-origin BFF HttpOnly cookies and CSRF, explicit organization context, server-issued roles, RBAC/AAL2/recent TOTP checks, durable backend-only rate limits, invitation token digest-only storage and email delivery adapter, endpoint-scoped verification idempotency, private verification storage, reviewer authorization, audit events and RLS boundaries are implemented. The RLS recursion correction is migration 4. CI #316 validates four local migrations, 43/43 pgTAP assertions, 41 backend pytest tests, frontend lint/typecheck/build and Trivy/Semgrep/Gitleaks.

**Hosted database:** Four migrations and the post-migration schema/RLS/role/private bucket checks are recorded as APPLIED/VERIFIED in `docs/engineering/PHASE_02_AUDIT.md` Section 16. The current task did not mutate hosted Supabase.

**MFA factor-loss:** The manual dual-control recovery runbook at `docs/security/PHASE_02_MFA_RECOVERY_RUNBOOK.md` is implemented as an operational procedure. It requires independent identity verification, two distinct privileged AAL2 reviewers, supported Auth Admin factor deletion, session revocation, re-enrollment and audit evidence. Native recovery codes and automated self-service/approval workflow are not implemented; no MFA bypass or direct Auth-table mutation is permitted. This is a documented operational limitation, not an unresolved repository security bypass.

**Residual RELEASE PENDING configuration:** Hosted Auth site URL/redirect allowlist, SMTP sender/credentials/templates, password policy, TOTP enforcement, JWT signing/lifetime, refresh/session settings and production runtime secrets are UNVERIFIED. SMTP adapter correctly reports `failed/provider_not_configured` until configured. Backup/PITR availability remains UNVERIFIED under the owner-authorized waiver. No production email, Auth setting mutation, deployment, staging, real-user test or production smoke test is claimed.

**Phase 02 engineering disposition:** COMPLETE based on implemented repository deliverables and exact-main automated evidence. Hosted Auth activation and application deployment remain separate release operations.
