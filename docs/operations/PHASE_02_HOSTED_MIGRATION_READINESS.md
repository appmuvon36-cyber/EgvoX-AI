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

## 2. Preflight and backup gate

- Confirm target project ref exactly chbnaxhkklwudynedhki; confirm project name, region, PostgreSQL version, health and maintenance window.
- Confirm release commit is reviewed main SHA and CI is green; record SHA in change ticket.
- Capture a fresh recoverable database backup/PITR restore point and verify completion/time. Protect logical exports as production-sensitive data.
- Capture current migration history, schema-only snapshot, role/grant inventory, RLS policies, event triggers, Storage buckets/policies and Auth configuration (read-only).
- Confirm no long-running transaction, lock-sensitive migration or concurrent deploy. Estimate DDL lock impact and maintenance window.
- Require operator and independent reviewer approval of diff, backup and rollback plan.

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
2. Reconfirm backup/PITR restore point and exact target project ref.
3. Review migration diff; abort on unexpected DROP, privilege widening, data rewrite or drift.
4. Apply the three migrations in timestamp order using pinned CLI and approved production connection. Capture output and migration ledger after each file.
5. Run read-only post-migration checks for tables, indexes, functions, grants, RLS, policies, egvox_api membership, event-trigger health and private Storage bucket.
6. Execute authorized low-risk validation for JWT/session lookup, organization-context authorization, invitation digest lifecycle, private document access and audit writes. Do not use real customer PII or send email unless separately approved.
7. Record evidence, timestamps, operator/reviewer, commit SHA and migration versions.

## 5. Rollback and recovery

- Prefer a forward-fix migration for application/schema defects when data is valid. Do not run guessed reverse SQL.
- For corruption or unrecoverable schema state, stop writes, disable affected routes at release layer, preserve evidence and restore pre-change backup/PITR under approved incident procedure.
- Storage objects and database metadata must be reconciled separately; restoring PostgreSQL does not guarantee Storage object rollback. Inventory verification documents and do not delete objects without matching restored metadata.
- Auth settings and email-provider changes are separate operational changes with separate rollback steps. Never use direct SQL against Auth internal tables.
- After rollback, verify application compatibility and migration ledger state.

## 6. Release checklist

- [ ] Explicit release authorization for exact project and commit.
- [ ] Backup/PITR restore point confirmed; restore procedure reviewed.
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
