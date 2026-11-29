# Phase 02 database migration

Migration: `supabase/migrations/20261128000100_identity_organizations.sql`

Creates profiles/preferences, organization records/memberships, hashed invitations, persona/platform role assignments, role-permission mapping, verification cases/documents, audit events, Auth-user profile bootstrap, RLS policies and a private verification Storage bucket.

Security:
- Platform role assignment is restricted to a service-role-only provisioning RPC; public onboarding cannot assign platform roles.
- Freelancer self-assignment is limited to three persona roles.
- Organization owner membership must match the creating user and organization kind.
- Invitation transitions and verification decisions use SECURITY DEFINER RPCs with explicit actor/permission/assurance checks.
- Verification documents are private; signed downloads require row authorization.
- Existing `public.rls_auto_enable()` direct EXECUTE grants are revoked from `PUBLIC`, `anon`, and `authenticated`.

Release gate: verify the event-trigger owner still retains execution privileges, validate SQL/RLS/Storage policies against an isolated Supabase-compatible database, take a backup, review the diff, and obtain explicit release authorization. The migration's hosted application status is superseded by the final four-migration execution record below.


## Final Phase 02 migration-set status — 2026-11-29

The file above is migration 1 of 4, not the entire Phase 02 database change set. The ordered sequence is:
1. `20261128000100_identity_organizations.sql`
2. `20261129000100_invitation_email_delivery.sql`
3. `20261129000200_verification_idempotency.sql`
4. `20261129000300_phase02_membership_rls_recursion_fix.sql`

All four migrations pass disposable local Supabase execution in CI #316, and all pgTAP suites pass 43/43 assertions (29 identity/RLS, 10 invitation delivery, 4 verification idempotency). The static migration validator passes 4/4 files. The four migrations are also recorded as applied and verified on hosted project `chbnaxhkklwudynedhki` in `docs/engineering/PHASE_02_AUDIT.md` Section 16, under separate authorization. No hosted DDL is performed by this documentation update.

Do not use the historical one-migration release-gate wording above as the current hosted status. Hosted Auth configuration and application deployment remain separate release operations. Backup/PITR availability is UNVERIFIED; the owner waiver is not backup evidence.
