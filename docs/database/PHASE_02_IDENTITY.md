# Phase 02 — Identity & Organizations Database

## Migration artifact

- File: `supabase/migrations/20261128000100_identity_organizations.sql`
- Target: existing Supabase PostgreSQL project `chbnaxhkklwudynedhki`
- Status: one component of the four-migration Phase 02 set; local and hosted application status is recorded in the final reconciliation below.
- Transaction: one explicit `BEGIN` / `COMMIT`; no seed users or synthetic customer records.

## Tables

- `profiles`, `user_preferences`
- `roles`, `permissions`, `role_permissions`, `user_role_assignments`
- `organizations`, `organization_members`, `organization_invitations`
- `resource_assignments` (generic resource/project authorization; not a project domain)
- `verification_cases`, `verification_documents`
- `audit_events`

Constraints cover identity foreign keys, unique organization registration, one membership per organization/user, one pending invitation per organization/email, token digest uniqueness, valid role/status values, document MIME/size limits, and resource assignment uniqueness. Indexes cover membership, invitation, verification and resource-assignment lookups.

## Private database role and Data API boundary

The migration provisions a `NOLOGIN` database role named `egvox_api`, grants it to the private `postgres` database connection role, and gives it only the table privileges required by FastAPI. FastAPI transactions use `SET LOCAL ROLE egvox_api` after acquiring a backend-only database connection.

Supabase's public `authenticated` role receives SELECT-only grants on the Phase 02 application tables. It cannot insert/update business rows or execute mutating invitation, verification, audit, or membership RPCs. Read-only permission helpers are callable by `authenticated` for RLS evaluation. Privileged platform/resource provisioning is restricted to `service_role`.

All Phase 02 application tables enable RLS. Policies scope profile, organization, membership, invitation, verification, resource-assignment and audit reads. The custom role is included in the same actor-scoped RLS policies; it is not a BYPASSRLS role. The migration also revokes unnecessary EXECUTE access to the existing `public.rls_auto_enable()` event-trigger helper from client roles.

## Important database functions

- `has_permission()`: role/permission check; platform permission paths require AAL2 and a recent TOTP AMR timestamp.
- `has_resource_permission()`: explicit resource/project assignment authorization.
- `accept_org_invitation()`, `reject_org_invitation()`, `mutate_org_invitation()`: atomic invitation state transitions.
- `submit_verification_case()`, `review_verification_case()`: controlled verification lifecycle; review requires recent MFA.
- `write_audit_event()`: constrained audit event writer, callable only by FastAPI.
- `provision_platform_role()`, `set_profile_status()`, `provision_resource_assignment()`: service-role-only provisioning/lifecycle functions.
- `create_profile_for_auth_user()`: idempotent Auth-user trigger that creates profile and preferences.

Direct authenticated UPDATE on verification decisions is intentionally absent; review decisions can only pass through the MFA-enforcing RPC. Organization verification state and catalog publishing eligibility cannot be self-approved by an organization member.

## Verification document storage

The migration creates or validates a private `verification-private` bucket with a 10 MiB limit and PDF/JPEG/PNG MIME allowlist. It does not add authenticated Storage policies. FastAPI performs content-type, file-signature and size validation, stores metadata under RLS, and returns a five-minute signed download URL after an authorized metadata read.

If a bucket with the same ID already exists but has incompatible privacy/limits, the migration fails rather than silently changing its settings.

## Applying the migration later

Before any production DDL:
1. Re-fetch the current Supabase schema and migration history.
2. Verify the `postgres` database connection can assume `egvox_api`.
3. Back up the database and review the exact migration diff and privilege changes.
4. Validate the migration against a disposable/local Supabase instance and run `supabase/tests/phase02_identity_rls.test.sql`.
5. Confirm Auth trigger compatibility, RLS role membership, storage bucket constraints and rollback plan.
6. Obtain explicit release authorization. This phase did not apply the migration or modify production data.

## Invitation acceptance organization binding

`accept_org_invitation(p_token_hash text, p_expected_organization_id uuid default null)` performs the expected-organization comparison after locking the invitation row and before membership insertion. The organization-path API supplies the path UUID; the generic invitation accept endpoint passes the default null. Only `egvox_api` can execute the mutation function. The pgTAP suite asserts the browser role cannot execute it and the backend role can.

## Durable rate limiting

The migration adds `identity_rate_limits` with per-user/action/fixed-window counters and an indexed expiry timestamp. `consume_identity_rate_limit(text,integer,integer)` performs an atomic upsert and periodically removes counters older than two days. It runs with a fixed search_path and is executable only by `egvox_api`; the table has RLS enabled and no browser grants. FastAPI consumes quotas in a separate transaction before protected mutations.

## RBAC permission resolver

`public.has_permission(permission, organization_id)` now resolves permission through `role_permissions` and the authoritative assignment source:
- `user_role_assignments` for freelancer personas and platform roles.
- `organization_members` for organization-scoped roles.

It requires an active profile, active membership, and matching active organization context for organization access. Platform-scoped roles require AAL2 and a TOTP AMR timestamp within the recent-authentication window. User-editable metadata is not consulted.

## Live session validation

`public.is_auth_session_active(session_id,user_id)` checks `auth.sessions` and `auth.refresh_tokens`, including `not_after` and revocation state. The function is SECURITY DEFINER with a fixed search_path and is executable only by `egvox_api`. FastAPI invokes it during actor resolution, before any protected operation.

The pgTAP suite now declares 28 assertions. Runtime success remains pending the exact-commit disposable local Supabase run.


## Invitation delivery state

Ordered migration `20261129000100_invitation_email_delivery.sql` adds `organization_invitation_deliveries`. RLS is enabled; PUBLIC, anon and authenticated have no table privileges; only `egvox_api` receives SELECT/INSERT/UPDATE. Rows are keyed by invitation and contain status, bounded attempt count, sanitized error code, attempt/sent timestamps. No raw token, invitation URL, recipient message body or provider response is persisted. The route stores the status after a bounded send attempt. A resend rotates the token and attempts delivery again.

Local validation command: `supabase db reset`; then `supabase test db supabase/tests/phase02_identity_rls.test.sql`. The initial disposable-stack evidence on commit `67c9abf92b72ad51a9ee8058c81fff169d823cea` recorded the original migration reset PASS and 28/28 pgTAP PASS; the new ordered delivery migration requires a fresh exact-commit run before final closure. No hosted migration was applied.


## Ordered operational migrations

- `20261129000100_invitation_email_delivery.sql`: backend-only delivery status table with RLS policy for `egvox_api`, no client grants, sanitized status/error metadata only.
- `20261129000200_verification_idempotency.sql`: adds SHA-256 key/request digests and a unique per-submitter idempotency index to verification cases. Raw keys and request payloads are not stored.

CI runs the original 28-assertion identity pgTAP suite plus separate invitation-delivery and verification-idempotency pgTAP suites. The original 28/28 result was observed on an earlier exact commit; all ordered migrations and all three suites must pass again on the final commit before Phase 02 closure.

## Exact-main local validation evidence — 2026-11-29

CI run [46184472243](https://github.com/appmuvon36-cyber/EgvoX-AI/actions/runs/46184472243), commit `b1c6709bbb56a9d1c17d0bc6df2894649bbffd03`, completed successfully. Disposable local Supabase startup and ordered application of all three repository migrations passed.

- `phase02_identity_rls.test.sql`: 28/28 PASS.
- `phase02_invitation_delivery.test.sql`: 10/10 PASS.
- `phase02_verification_idempotency.test.sql`: 4/4 PASS.
- Total: 42/42 pgTAP assertions PASS.
- `backend/scripts/validate_migration.py`: static validation passed for 3 migration files.

This evidence supersedes earlier notes that awaited exact-commit validation. It does not imply the migrations were applied to hosted Supabase. The hosted `public` schema was read-only checked on 2026-11-29 and returned zero application tables; no production DDL or Storage mutation was performed.

Hosted schema/RLS/storage provisioning and production database-role assumption remain release prerequisites requiring a separately authorized migration plan and verification.

## Final local migration evidence and hosted boundary — 2026-11-29

Ordered migration set:
1. 20261128000100_identity_organizations.sql — profiles/preferences, roles/permissions, organizations/memberships/invitations, verification cases/documents, audit, private egvox_api role, RLS/policies/functions, private verification Storage bucket and durable rate-limit primitive.
2. 20261129000100_invitation_email_delivery.sql — backend-only invitation delivery status metadata and grants.
3. 20261129000200_verification_idempotency.sql — hashed idempotency key/request digest and unique partial index for verification submissions.

CI #300 on commit e3f234ff9825a8c7bde909fab49b4e9705371582 started disposable local Supabase and successfully applied the complete migration set. It passed phase02_identity_rls.test.sql, phase02_invitation_delivery.test.sql, phase02_verification_idempotency.test.sql and the static validator for all three migrations. The suites contain 42 assertions (28+10+4); all passed in CI #294 and reran successfully in #300. No hosted schema or production data was touched.

Hosted project chbnaxhkklwudynedhki has NOT been migrated. Hosted role membership, Storage bucket/policies, event-trigger dependencies and Auth configuration must be checked against the live project immediately before a separately authorized release. Follow docs/operations/PHASE_02_HOSTED_MIGRATION_READINESS.md; do not manually execute SQL from this document.


## Final exact-commit migration verification — CI #308 — 2026-11-29

- Exact commit: `1717942756fae47b6ebf09922152f5083147a135`.
- Run: [CI #308](https://github.com/appmuvon36-cyber/EgvoX-AI/actions/runs/46227157772) — SUCCESS.
- Disposable local Supabase startup and all three ordered migrations: PASS.
- pgTAP: identity/RLS 28, invitation delivery 10, verification idempotency 4; **42/42 assertions PASS** across the three completed suites.
- Backend pytest: **41 passed, 1 warning** (test-only short HS256 key warning in the negative-token test).
- Static migration validation: 3/3 files PASS.

### Hosted schema drift snapshot — read-only, 2026-11-29

Connected project `chbnaxhkklwudynedhki` is ACTIVE_HEALTHY (PostgreSQL 17.12, ap-southeast-1), but hosted application schema is not provisioned:
- 0 tables in `public`; 0 application RLS policies.
- Hosted migration list is empty.
- `egvox_api` is absent.
- `verification-private` bucket is absent.
- Phase 02 application RPCs/functions are absent.
- Existing `ensure_rls` event trigger is enabled and owned by postgres. Supabase-managed event triggers remain enabled under supabase_admin.
- Existing `public.rls_auto_enable()` still has SECURITY DEFINER EXECUTE grants for PUBLIC, anon, authenticated, postgres and service_role. Security Advisor flags anon/authenticated exposure. The first migration contains the planned grant hardening; it has not been applied to hosted production.

This confirms the hosted project is still at its pre-Phase-02 application-schema baseline; it is not evidence of a failed local migration. Backup/PITR state is not exposed by the read-only tooling used and remains unverified. Hosted role, schema, grants, functions, Storage and Auth changes remain PENDING RELEASE AUTHORIZATION.


## Final ordered migration and hosted-state reconciliation — 2026-11-29

This section supersedes earlier historical statements in this document that the migration set contained only one, two or three migrations, that hosted migrations were not applied, or that final exact-main verification was pending.

The ordered migration set contains four files:
1. `20261128000100_identity_organizations.sql` — identity, organization, membership, RBAC, verification, audit, RLS, `egvox_api`, private verification bucket and durable rate-limit foundation.
2. `20261129000100_invitation_email_delivery.sql` — backend-only invitation delivery status/outbox metadata.
3. `20261129000200_verification_idempotency.sql` — hashed idempotency/request digests and unique per-submitter submission key.
4. `20261129000300_phase02_membership_rls_recursion_fix.sql` — removes the profile/membership SELECT-policy recursion while preserving active-organization and permission checks.

**Local verification:** CI #316 (`46249280592`) on implementation commit `6f50933346e89587261435c063887caaaf71313e` applied all four migrations to disposable local Supabase and passed pgTAP 29/29 identity/RLS, 10/10 invitation delivery and 4/4 verification idempotency (43/43 total). Static migration validation passed 4/4. Backend pytest passed 41 tests; frontend lint, TypeScript and production build passed; Trivy, Semgrep and Gitleaks passed.

**Hosted state:** As separately documented in `docs/engineering/PHASE_02_AUDIT.md` Section 16, all four migrations were applied to hosted project `chbnaxhkklwudynedhki` under separate owner authorization, and post-migration RLS, role, grants, private Storage and recursion-fix checks were recorded. No hosted mutation was performed in the current documentation reconciliation.

Hosted Supabase Auth site/redirect, SMTP, email templates, password policy, TOTP enforcement, JWT signing/lifetime and session settings remain UNVERIFIED. Backup/PITR availability remains UNVERIFIED under the separately recorded owner waiver; no restore capability is claimed. Production application deployment and Auth activation remain separate RELEASE PENDING operations.
