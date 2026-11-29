# EgvoX Phase 02 — Hosted Supabase Migration Readiness

Project: chbnaxhkklwudynedhki  
Repository: appmuvon36-cyber/EgvoX-AI  
Branch: main  
Engineering migration set: 4 ordered SQL migrations  
Status: HOSTED DATABASE MIGRATIONS APPLIED; POST-MIGRATION AUDIT COMPLETE; AUTH/SMTP OPERATIONS DEFERRED  
Authorization: This document is a plan only. It does not authorize or perform hosted mutation.

## 1. Exact migration sequence

Use the repository's pinned Supabase CLI and migration history, not ad-hoc SQL editor copy/paste:

1. 20261128000100_identity_organizations.sql — identity, organizations, memberships, RBAC, verification, audit, RLS, private role, private Storage bucket and rate limits.
2. 20261129000100_invitation_email_delivery.sql — backend-only invitation delivery status metadata.
3. 20261129000200_verification_idempotency.sql — verification submission idempotency digest and uniqueness.
4. 20261129000300_phase02_membership_rls_recursion_fix.sql — remove recursive dependency between profile and organization-membership RLS policies.

Before release, compare supabase migration list --linked with repository history. Verify no timestamp collision, drift or untracked hosted migration. Do not run db push until the full diff is reviewed against the exact hosted schema.

## 2. Preflight and release gate

- Confirm target project ref exactly chbnaxhkklwudynedhki; confirm project name, region, PostgreSQL version, health and maintenance window.
- Confirm release commit is reviewed main SHA and CI is green; record SHA in change ticket.
- Record the project owner's explicit backup/PITR waiver and accepted recovery risk. Backup/PITR availability remains UNVERIFIED; do not represent the waiver as backup evidence.
- Capture current migration history, schema-only snapshot, role/grant inventory, RLS policies, event triggers, Storage buckets/policies and Auth configuration (read-only).
- Confirm no long-running transaction, lock-sensitive migration or concurrent deploy. Estimate DDL lock impact and maintenance window.
- Require operator and independent reviewer approval of migration diff and rollback/forward-fix plan; record the owner's backup waiver and accepted recovery risk.

## 3. Hosted compatibility checks before DDL

- Check existing public.rls_auto_enable() event-trigger owner and execution privileges before revoking grants; verify event trigger can still execute.
- Check whether egvox_api exists; compare attributes, membership and grants rather than blind recreation. It must remain NOLOGIN, non-superuser and not BYPASSRLS.
- Verify production database connection role used by FastAPI can assume egvox_api with least privilege; do not widen anon/authenticated grants.
- Check existing public objects, Auth triggers, role names and migration ledger for collisions.
- Check Storage API compatibility; verification-private must remain non-public. Review policies and service-role-only upload/signed-read paths.
- Confirm current Supabase Auth supports read-only access to auth.sessions and auth.refresh_tokens for the live-session function. Never modify Auth internal tables.
- Confirm FastAPI environment has expected Supabase URL, backend-only service-role key, database DSN and JWT/JWKS settings. Never expose secrets in logs or tickets.

## 4. Apply and verify — only after explicit release authorization

1. Freeze schema-changing deploys and announce the approved window.
2. Reconfirm exact target project ref and owner-approved backup/PITR waiver; availability remains UNVERIFIED.
3. Review migration diff; abort on unexpected DROP, privilege widening, data rewrite or drift.
4. Apply all four migrations in timestamp order through the approved Supabase migration mechanism. Verify the hosted ledger matches repository timestamps exactly after application.
5. Run read-only post-migration checks for tables, indexes, functions, grants, RLS, policies, egvox_api membership, event-trigger health and private Storage bucket.
6. Execute authorized low-risk validation for JWT/session lookup, organization-context authorization, invitation digest lifecycle, private document access and audit writes. Do not use real customer PII or send email unless separately approved.
7. Record evidence, timestamps, operator/reviewer, commit SHA and migration versions.

## 5. Rollback and recovery

- Prefer a forward-fix migration for application/schema defects when data is valid. Do not run guessed reverse SQL.
- For corruption or unrecoverable schema state, stop writes, disable affected routes at release layer and preserve evidence. Because backup/PITR availability is UNVERIFIED and has been explicitly waived by the owner, recovery may be limited or impossible; do not claim a verified restore path. Escalate through the provider's available recovery options and document data-loss exposure.
- Storage objects and database metadata must be reconciled separately; restoring PostgreSQL does not guarantee Storage object rollback. Inventory verification documents and do not delete objects without matching restored metadata.
- Auth settings and email-provider changes are separate operational changes with separate rollback steps. Never use direct SQL against Auth internal tables.
- After rollback, verify application compatibility and migration ledger state.

## 6. Release checklist

- [x] Project owner explicitly authorized Phase 02 hosted database release for `chbnaxhkklwudynedhki`.
- [x] Backup/PITR requirement explicitly waived by project owner; availability remains UNVERIFIED and recovery risk accepted (not backup evidence).
- [x] Migration artifacts and pre-existing hosted schema/role/trigger state reviewed before application.
- [x] `ensure_rls` event trigger remains enabled; `egvox_api` is NOLOGIN/non-superuser/non-BYPASSRLS and assumable by postgres.
- [x] `verification-private` is private, MIME/size restricted; no Storage object policy is present because uploads/downloads are backend-only through service role.
- [x] All 4 migrations applied in order; hosted ledger versions match repository timestamps.
- [x] Post-migration table/RLS/policy/function grants/trigger/bucket checks passed; see execution evidence below.
- [x] FastAPI `SET LOCAL ROLE egvox_api` path and database role assumption verified in code and isolated role-context SQL; live production smoke tests intentionally not performed under AGENTS.md.
- [x] Forward-fix approach documented; backup/PITR waiver and accepted recovery risk recorded. No verified restore path is claimed.

## 7. Deferred Auth/email configuration

SMTP credentials, sender-domain setup, email templates and hosted redirect allowlist are not prerequisites for backend engineering foundation and are not implementation blockers. They remain release operations to activate invitation delivery and hosted Auth email flows after the foundation is ready.

## 8. Current factual status

The complete migration set passed disposable local Supabase execution and pgTAP in CI #300 on commit e3f234ff9825a8c7bde909fab49b4e9705371582. Hosted production has not been changed. No production migration, Auth mutation, Storage write, email send or deployment was performed.


## 9. Read-only hosted preflight evidence — 2026-11-29

Target project `chbnaxhkklwudynedhki` was inspected through read-only project, schema, migration, extension, catalog and advisor queries. No DDL, DML, Storage write, Auth mutation or deployment was executed.

Observed:
- Project status ACTIVE_HEALTHY; PostgreSQL 17.12; region ap-southeast-1.
- Hosted `public` schema: 0 application tables and 0 application RLS policies.
- Hosted migration list: empty.
- `egvox_api`: MISSING.
- `verification-private` Storage bucket: MISSING; no bucket rows observed.
- Phase 02 application RPCs/functions are absent.
- `ensure_rls` event trigger: enabled, owner postgres. Supabase-managed event triggers: enabled, owner supabase_admin.
- Existing `public.rls_auto_enable()` is SECURITY DEFINER and has EXECUTE granted to PUBLIC, postgres, anon, authenticated and service_role. Security Advisor flags anon/authenticated access. The migration's revocation is not active in hosted production.
- Installed extension versions observed: pgcrypto 1.3, uuid-ossp 1.1, pg_stat_statements 1.11, pgtap 1.3.3. Confirm the exact migration prerequisites and extension schema before applying.

### Owner-authorized backup waiver

The project owner explicitly waived the mandatory backup/PITR gate and accepted the associated recovery risk. The available connected read-only tooling did not expose backup inventory, retention configuration, PITR restore-point completion or a restore drill; availability and recovery readiness therefore remain **UNVERIFIED**. This waiver is not evidence that a backup exists, that PITR is enabled, or that restoration is possible. Preserve the remaining approved-plan, security-review, migration-diff, and explicit-release-authorization requirements.

### Schema drift and release consequence

The hosted project remains at its pre-Phase-02 application schema baseline. The three repository migrations have not been applied. Do not infer that an empty migration list means there is no platform-managed schema or that all extension prerequisites are satisfied. Compare the full hosted migration ledger and schema-only diff with the exact release commit immediately before authorization.

The existing SECURITY DEFINER exposure on `public.rls_auto_enable()` is a known hosted security blocker. The release operator must verify the migration's revocation against the actual function ACL and ensure the `ensure_rls` event trigger continues to function after revocation. Do not mutate the function/grants or event trigger outside the approved migration.

## 10. Current release gate state — 2026-11-29

- Engineering candidate CI #308: SUCCESS on `1717942756fae47b6ebf09922152f5083147a135`; see [run evidence](https://github.com/appmuvon36-cyber/EgvoX-AI/actions/runs/46227157772).
- Local migration/pgTAP/backend/frontend/security evidence: PASS as recorded in the engineering audit.
- Hosted migration and post-migration validation: PENDING RELEASE AUTHORIZATION.
- Backup/PITR: EXPLICITLY WAIVED BY PROJECT OWNER; availability UNVERIFIED; recovery risk accepted.
- Hosted schema/role/Storage/Auth prerequisites: NOT PROVISIONED / NOT VERIFIED.
- Existing hosted `rls_auto_enable()` SECURITY DEFINER grant exposure: OPEN RELEASE BLOCKER.
- SMTP, sender domain, Auth templates and redirect allowlist: deferred operational setup; not a backend engineering blocker.

No hosted change is authorized by this document. Phase 02 Engineering Completion and Hosted Production Release are separate statuses. Phase 03 must not begin until the engineering evidence documentation commit has its own exact-commit CI success. Hosted release remains a separate, explicitly authorized operation.


## 11. Hosted Phase 02 execution evidence — 2026-11-29

This section supersedes the historical preflight-only and PENDING statements above.

### Repository and CI
- Repository: `appmuvon36-cyber/EgvoX-AI`, branch `main`.
- Phase 02 RLS recursion fix migration: `20261129000300_phase02_membership_rls_recursion_fix.sql`.
- Regression test added to `supabase/tests/phase02_identity_rls.test.sql`; the suite now plans 29 assertions.
- Exact implementation/test commit: `8664d4e4fa1b7b923de499bd406fb891cd15a265`.
- CI #313: [SUCCESS](https://github.com/appmuvon36-cyber/EgvoX-AI/actions/runs/46248895762). All five jobs passed: Trivy 0.76.2, ESLint/TypeScript/Next.js build, isolated Supabase migrations and pgTAP, Ruff/compileall/pytest/static migration validation, Gitleaks 8.30.1 and Semgrep 1.187.0.
- Backend pytest: 41 passed, 1 warning in the negative HS256 rejection test (short test-only key). Static migration validation passed for 4 migration files.
- pgTAP suites: identity/RLS 29, invitation delivery 10, verification idempotency 4; all suites reported success (43 planned assertions).

### Hosted migrations and ledger
All four ordered repository migrations are applied to hosted project `chbnaxhkklwudynedhki`; the migration ledger now matches the exact repository timestamps:
1. `20261128000100 identity_organizations`
2. `20261129000100 invitation_email_delivery`
3. `20261129000200 verification_idempotency`
4. `20261129000300 phase02_membership_rls_recursion_fix`

The migration application mechanism initially generated execution-time versions. After verifying the exact migration names, stored SQL statements and one-to-one ledger rows, the ledger versions were reconciled to the repository timestamps. No application migration was rerun during this metadata reconciliation.

### Hosted database verification
- 15 Phase 02 application tables; all 15 have RLS enabled.
- 24 public RLS policies.
- `egvox_api` exists as NOLOGIN, non-superuser and non-BYPASSRLS; postgres can assume it.
- Auth user profile trigger exists; `ensure_rls` remains enabled.
- `public.rls_auto_enable()` is no longer executable by PUBLIC, anon, authenticated or egvox_api.
- Invitation delivery table is readable by egvox_api and not by anon/authenticated.
- `verification-private` bucket is non-public, limited to 10 MiB and PDF/JPEG/PNG. No Storage object policy is configured; FastAPI performs scoped operations using its server-only service-role credential.
- Auth session/refresh-token columns required by the live-session function are present.
- A role-context query under `egvox_api` verified session-check and durable rate-limit function privileges and did not reproduce the profile/membership RLS recursion.

### RLS recursion defect and correction
The first hosted role-context check exposed an infinite RLS recursion between `profiles_select_self` and `members_read`. Migration 4 changes `members_read` so it no longer queries `public.profiles`; access to other organization members still requires the active organization context and `organization.members.read` permission. The isolated CI regression test passed, the fix was applied to hosted Supabase, and a hosted authenticated-role query with a synthetic non-customer claim completed without recursion. This was a database-policy validation only, not a real-user or production smoke test.

### Advisor findings and residual operational scope
- Security Advisor: one INFO finding for `identity_rate_limits` having RLS with no policy; this is intentional backend-only data with no browser grants. Four WARN findings remain for the SECURITY DEFINER authorization helpers `has_permission`, `has_resource_permission`, `is_active_org_member` and `organization_owner_role_valid`. These are intentionally callable by authenticated sessions for RLS authorization and are actor-scoped/read-only; no anonymous execution is granted. A future hardening option is moving helper functions to a non-exposed schema with explicit grants.
- Performance Advisor: 17 unindexed-FK notices, 19 auth/RLS init-plan notices, 2 multiple-permissive-policy notices and 9 unused-index notices. These are performance optimization items, not failed authorization checks; no index/policy churn was applied without workload evidence.
- Health Advisor: no findings.
- Hosted Auth site URL/redirect allowlist, SMTP credentials/sender, email templates, password policy, TOTP enforcement settings, JWT lifetime/signing configuration and session lifetime remain UNVERIFIED through available project tools. No Auth settings were mutated and no production email was sent.
- No deployment, staging environment, real-user test, manual production smoke test or live transaction was performed, in accordance with AGENTS.md.

### Phase 02 disposition
**Hosted database foundation: COMPLETE.** The four ordered migrations, migration ledger, RLS/role/Storage checks and CI regression coverage are complete. Repository Phase 02 engineering remains complete. Hosted Auth/email operational settings are explicitly deferred and must be verified before enabling production registration/invitation email operations. Backup/PITR remains UNVERIFIED under the owner-authorized waiver; this is not evidence of a backup or restore path.


## 12. Governance supersession — operational checks deferred (2026-11-29)

This document remains a deployment-readiness reference, not a Phase 02 engineering completion gate. Any earlier wording that blocks Phase 02 closure or Phase 03 work pending hosted operational configuration is superseded by the current `AGENTS.md` Section 14 and the Phase 02 closure record.

SMTP/sender domain, Auth Site URL/redirects, password policy, TOTP enforcement configuration, JWT/session lifetime, runtime secrets/connectivity and backup/PITR verification are deferred to final deployment/release. They may remain UNVERIFIED during engineering phases. Backup/PITR is not a mandatory phase-completion gate; its availability remains UNVERIFIED and must not be represented as confirmed. This amendment does not authorize production changes or deployment.
