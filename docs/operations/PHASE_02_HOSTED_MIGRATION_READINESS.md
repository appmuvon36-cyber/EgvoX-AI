# EgvoX Phase 02 — Hosted Supabase Migration Readiness

Project: chbnaxhkklwudynedhki  
Repository: appmuvon36-cyber/EgvoX-AI  
Branch: main  
Engineering migration set: 3 ordered SQL migrations  
Status: READY FOR RELEASE REVIEW; NOT APPLIED  
Authorization: This document is a plan only. It does not authorize or perform hosted mutation.

## 1. Exact migration sequence

Use the repository's pinned Supabase CLI and migration history, not ad-hoc SQL editor copy/paste:

1. 20261128000100_identity_organizations.sql — identity, organizations, memberships, RBAC, verification, audit, RLS, private role, private Storage bucket and rate limits.
2. 20261129000100_invitation_email_delivery.sql — backend-only invitation delivery status metadata.
3. 20261129000200_verification_idempotency.sql — verification submission idempotency digest and uniqueness.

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
4. Apply the three migrations in timestamp order using pinned CLI and approved production connection. Capture output and migration ledger after each file.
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

- [ ] Explicit release authorization for exact project and commit.
- [x] Backup/PITR requirement explicitly waived by project owner; availability remains UNVERIFIED and recovery risk accepted (not backup evidence).
- [ ] Migration diff and hosted schema drift reviewed.
- [ ] Event-trigger owner and egvox_api grants/membership verified.
- [ ] Storage bucket private; policies reviewed.
- [ ] All 3 migrations applied in order; ledger verified.
- [ ] Post-migration grants/RLS/functions/trigger checks passed.
- [ ] Backend runtime and authorized smoke checks passed.
- [ ] Rollback/forward-fix decision and incident owner recorded.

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
