# Phase 02 — Identity, Authentication & Organizations Audit & Implementation Record

**Date:** 2026-11-28  
**Repository:** `appmuvon36-cyber/EgvoX-AI`  
**Branch:** `main` (direct commits only)  
**Canonical specification:** `MASTER_PRD.md` v1.3  
**Governance:** `AGENTS.md`, `CONTRIBUTING.md`, Phase 00–01 records  
**Status:** ENGINEERING COMPLETE — hosted database foundation applied and verified; hosted Auth operational configuration and application deployment remain separate operational/release follow-ups  
**Production impact:** The four Phase 02 database migrations were previously applied to hosted Supabase under separately recorded owner authorization and verified (Section 16). No hosted Auth setting change, production email, application deployment, staging, real-user test, production smoke test or live transaction was performed during the final engineering closure.

## 1. Audit baseline and governing boundaries

The initial Phase 02 audit used baseline commit `00e90d7de0f605fab0575e181e122ad099de0c68`. It re-read the governance/PRD documents, checked the monorepo tree, audited existing login/register/onboarding/account/admin/operations flows and inspected the existing Supabase project read-only.

The baseline findings remain valid as historical evidence:
- Root Next.js App Router and existing `apps/web`, `apps/admin`, `apps/operations`, design system and shared packages were retained.
- No FastAPI backend, application migration directory, identity schema, organization schema or typed API contract existed at the baseline.
- Login/register and onboarding were local-state flows; Super Admin/Operations used client-side session flags and demo credentials/MFA.
- Local KYC state could display verification status without a persisted reviewer decision.
- Supabase project `chbnaxhkklwudynedhki` was active/healthy with PostgreSQL 17.12; no application public tables, RLS policies, migrations, storage buckets, Auth users, sessions or MFA factors were found at baseline.
- At the initial audit baseline, Supabase Security Advisor reported broad EXECUTE grants on `public.rls_auto_enable()`. The subsequent hosted migration revoked PUBLIC/anon/authenticated execution; the post-migration state is recorded in Section 16.

No existing app/service was duplicated. Identity and Organizations are bounded domains inside one FastAPI runtime.

## 2. Implemented repository structure

Added or updated:
- `backend/app`, `backend/shared`, `backend/domains/identity/api`, `backend/domains/organizations/api`
- `backend/tests`, `backend/scripts`, backend configuration and environment documentation
- `supabase/config.toml`, `supabase/migrations/20261128000100_identity_organizations.sql`, `supabase/tests/phase02_identity_rls.test.sql`
- Existing root Next.js BFF routes under `app/api/auth` and `app/api/v1`
- Existing account/onboarding/auth pages and existing Admin/Operations surfaces
- `packages/api-client-ts` and typed response contracts in the identity/organization FastAPI routers
- `packages/shared-types` extended with platform role identifiers
- `docs/architecture`, `docs/api`, `docs/database`, `docs/security` and engineering phase evidence

The existing root App Router and Phase 01 design system were preserved. No second web app, database, Railway service or independent identity service was created.

## 3. Nine-deliverable status matrix

| # | Deliverable | Current implementation evidence | Status / remaining gap |
|---|---|---|---|
| 01 | Supabase Auth integration | Same-origin BFF for signup/signin/signout/email verification/password recovery/refresh/TOTP; FastAPI JWKS/HS256 allowlist, issuer/audience/exp/iat/sub/role and anonymous checks | Implemented in code. Hosted Auth templates/SMTP/redirect/provider configuration not verified. |
| 02 | User profile lifecycle | Auth-user trigger creates profile/preferences idempotently; GET/PATCH `/me`; profile status service-role function; typed DTOs | Implemented in code. Production trigger/migration not applied. |
| 03 | Organization onboarding | Vendor/Enterprise schema and API, terms acceptance, business identifiers/contact/address/purpose, initial owner membership, submitted verification state, catalog publishing forced false | Implemented in code. Real organization documents/verification are not live-tested. |
| 04 | Organization membership | Membership lifecycle, owner/admin/member role restrictions, explicit active-org context, switch API, generic resource/project assignment relation and permission helper | Implemented in code. Later project domains must call the resource authorization helper; no project CRUD was added. |
| 05 | Invitation lifecycle | High-entropy token, digest-only storage, confirmed email binding, expiry, row locking, accept/reject/revoke/resend, duplicate-member prevention and audit | Implemented in code. Email delivery provider is not configured; administrator receives a shareable one-time link. |
| 06 | RBAC and permissions | All listed persona/platform role IDs and permission mappings; platform provisioning is service-role-only; RLS and `egvox_api` private database role; no browser DML grants | Implemented in code. Resource assignment is a generic authorization primitive; project-specific policy mapping remains a later-domain dependency. |
| 07 | Verification submission | Draft/submit/status API, private document upload/list/download, MIME/signature/size validation, reviewer RPC, decision reason and evidence requirement | Implemented in code. Reviewer operational workflow and document storage have not been tested against the hosted project. |
| 08 | Privileged MFA | Supabase TOTP enroll/challenge/verify/unenroll UI; AAL2 plus recent TOTP AMR checks in API/RLS/reviewer RPC and Admin/Operations gates | Core enforcement implemented. No recovery-code or self-service factor-loss flow; manual recovery procedure remains a blocker. |
| 09 | Session management | HttpOnly access/refresh cookies, CSRF double-submit/same-origin checks, refresh rotation, global signout, expired refresh cookie clearing, request ID propagation, local JWT lifetime 900 seconds | Implemented in code. Global signout cannot revoke an already issued JWT before expiry; hosted expiry/session configuration remains unverified. |

## 4. Security controls and notable blocker fixes

- FastAPI no longer trusts frontend role state or user-editable metadata.
- Anonymous Supabase JWT actors are rejected.
- Supabase browser `authenticated` role receives SELECT-only privileges on Phase 02 tables. A private `NOLOGIN egvox_api` role owns application DML/RPC execution inside the backend transaction; it is not BYPASSRLS.
- Mutating invitation, verification, audit and provisioning RPCs are not executable by browser-authenticated clients.
- Direct verification-case UPDATE grants and policy were removed so reviewer decisions cannot bypass recent MFA and audit.
- Invitation acceptance requires an active profile, confirmed Auth email, matching invitation email, unexpired digest, row lock and no pre-existing membership.
- Organization context is explicit. Organization-scoped operations compare the requested organization to the active context.
- Resource/project assignments are explicit and service-role provisioned; no project business domain was implemented.
- Private verification documents are stored outside public buckets; only metadata and short-lived signed URLs are returned.
- Profile status, platform role and resource assignment provisioning are restricted to service-role functions.
- Request IDs are sanitized and passed into the transaction for audit correlation.

## 5. Known gaps preventing Phase 02 COMPLETE

1. **MFA recovery:** backup TOTP factor enrollment exists, but no recovery-code lifecycle or fully automated account recovery procedure for loss of all factors. A verified manual support/identity-proof workflow must be designed and implemented.
2. **Hosted Supabase configuration:** production email templates, SMTP, redirect allowlist, password policy, TOTP enforcement, JWT expiry and `postgres` membership in `egvox_api` have not been changed or verified. No production changes were authorized.
3. **Invitation delivery:** no email provider integration; invite links are returned to the authorized organization administrator for manual delivery.
4. **Rate limiting and idempotency:** no durable rate-limiting layer; verification submissions do not yet accept a client idempotency key. Organization registration uniqueness and invitation uniqueness are protected by database constraints.
5. **Database execution evidence:** the migration is a repository artifact only. It has not been applied to local Supabase or hosted production; PostgreSQL role creation, policy behavior, trigger execution and storage bucket validation still require isolated Supabase CLI execution.
6. **CI final state:** CI run #46179500782 for exact commit `ad1b1c1d017544be07e019ae5b8a806bb26fe4cc` completed successfully. Backend static checks, 16 focused tests, static migration validation, ESLint, TypeScript, Next.js production build, Gitleaks, Semgrep and Trivy all passed. Earlier run #46164107238 caught an undefined invitation-token state reference; it was corrected in commit `ad1b1c1d017544be07e019ae5b8a806bb26fe4cc` and verified by the successful run.
7. **No real-world validation:** by instruction, no live Auth, real user, customer document, production smoke test, staging or deployment has been performed.

## 6. Validation evidence

Engineering workflow includes:
- Python static checks and selected identity/security/invitation tests.
- Static SQL migration checks for transaction boundaries, dollar delimiters, RLS coverage, private database role, MFA, verification and storage security invariants.
- Supabase pgTAP policy/privilege test file.
- Frontend ESLint, TypeScript and Next.js production build.
- Existing Trivy, Semgrep and Gitleaks CI jobs.

CI evidence on exact commit `ad1b1c1d017544be07e019ae5b8a806bb26fe4cc` (run `46179500782`): backend Ruff/compileall PASS; pytest `16 passed, 1 warning`; static migration validator PASS; ESLint PASS (0 errors; existing warnings); TypeScript PASS; Next.js production build PASS; Gitleaks PASS; Semgrep PASS; Trivy PASS. The test warning is PyJWT's intentionally short test key in `test_unconfigured_hs256_is_rejected`, not a production secret. The SQL pgTAP file was not executed because Supabase CLI/isolated Postgres was unavailable. No migration was applied.

## 7. Conclusion

**Phase 02 remains IN PROGRESS.** The nine implementation areas now have code and migration artifacts, but the phase cannot be called COMPLETE while MFA recovery, hosted configuration, invitation delivery, rate limiting/idempotency and isolated database execution/CI evidence remain open.

Phase 03 — Public Website & CMS is not started and must remain blocked until the Phase 02 exit criteria are evidenced.
## 8. Follow-up security remediation — 2026-11-29

A fresh read-only audit of the hosted Supabase project and latest `main` was performed before this follow-up. The project still has **zero public application tables, zero application RLS policies and zero Storage buckets**; the Phase 02 migration remains unapplied. The existing `public.rls_auto_enable()` SECURITY DEFINER function remains executable by `anon` and `authenticated` until the reviewed migration is separately authorized and applied. No hosted DDL or Storage/Auth mutation was performed.

Two concrete authorization defects were found and fixed in the repository:

1. **Invitation path organization mismatch:** `POST /organizations/{id}/members` previously accepted the invitation (and created membership) before comparing the returned organization ID to the path ID. The check now occurs inside the locked `accept_org_invitation(token_hash, expected_organization_id)` database transition, before membership insertion. The generic accept route uses the same function's default-null expected organization.
2. **Verification document IDOR:** document list and signed-download endpoints previously queried metadata using case/document IDs without checking whether the actor owned the case, had active organization context plus `verification.read`, or held the privileged reviewer permission. Both queries now enforce those checks before returning metadata or requesting a signed URL. Reviewer access goes through the existing MFA-enforcing permission helper.

Regression evidence added:
- `backend/tests/test_phase02_authorization_regressions.py` — static regression tests for both defects.
- `supabase/tests/phase02_identity_rls.test.sql` — asserts the two-argument invitation function is not executable by browser-authenticated clients and is executable by `egvox_api`.
- `backend/scripts/validate_migration.py` — checks the expected-organization guard is present in the migration.

Commits:
- `754be041b1ec14501d99f2089e298bfd1dcf2484` — FastAPI authorization fixes.
- `dbbbf8e390a6c848c77d5a5a0b62ae3b91b23979` — migration invitation binding.
- `8e6aa23df2541ba7add688cfe3d3d2574ad41831` — pgTAP privilege assertion.
- `e77c51c4e4b50445b128c4f308bf5b56cbb74053` — static migration validator.
- `e9e47e75c7c126f94323ddb616b06bffe9f458e1` — regression tests.

The latest commit's CI has not yet returned at the time of this record. The container runtime cannot resolve GitHub for a local clone, so no local test command is claimed. The previous CI result on the earlier commit does not substitute for CI on this exact revision.

## 9. Remaining Phase 02 blockers

The following are still open and are not represented as completed:
- Isolated local Supabase execution of the full migration and 22 pgTAP assertions.
- A secure, auditable privileged-account factor-loss recovery workflow; a second TOTP factor alone is not a complete recovery procedure.
- Hosted Supabase Auth email templates, SMTP, redirect allowlist, password policy, MFA and JWT lifetime configuration (release-only settings; not modified).
- Invitation email delivery provider and durable delivery process.
- Durable API rate limiting and idempotency for verification submission/mutation requests.
- Production database role assumption and private Storage bucket creation are not verified because the migration has not been applied.

**Phase 02 remains IN PROGRESS.** The two authorization defects above are fixed in code, but completion still requires isolated database/CI evidence and closure of the remaining operational/security gaps. Phase 03 remains blocked.

## 10. RBAC, session and database follow-up — 2026-11-29

The isolated-migration CI attempt exposed that the original baseline migration contained an incomplete `has_permission()` SQL body. The resolver is now rebuilt to check active profiles, persona/platform role assignments, organization memberships, role_permissions, explicit active organization context and recent TOTP/AAL2 for privileged platform roles. The migration was reconstructed from the clean pre-remediation Git baseline rather than retaining duplicated/truncated edits.

Additional code changes now include:
- Atomic expected-organization binding for invitation acceptance.
- Case-owner, active-organization and reviewer authorization on verification document listing and signed download.
- Backend-only durable fixed-window rate limits for onboarding, invitation creation/resend, verification drafts/submissions and document uploads.
- Live Supabase session validation on every FastAPI request using `auth.sessions.not_after` and the presence of an unrevoked refresh token. The private function is executable only by `egvox_api`.
- 28 pgTAP assertions are declared, including backend-only grants for the session and rate-limit functions.
- A dedicated source-level regression test file covers invitation binding, verification document authorization, RBAC resolution, rate limiting and session revocation.

The previous local Supabase attempt failed because the original SQL was incomplete. The corrected migration has not yet completed a successful isolated local Supabase + pgTAP run at the time of this update. Do not interpret the earlier frontend/security scan successes as database validation.

## 11. Remaining Phase 02 blockers

- Successful exact-commit CI run applying the complete migration to disposable local Supabase and executing all 28 pgTAP assertions.
- Hosted Supabase Auth configuration (SMTP/email templates, redirect allowlist, password policy, MFA policy and JWT lifetime) remains unverified and intentionally unchanged.
- Invitation email delivery requires an approved SMTP/provider configuration; the current implementation must not claim automated delivery.
- MFA factor-loss recovery is documented as a dual-control manual procedure, not a self-service recovery feature. Supabase Auth does not provide native recovery codes.
- Production migration, private bucket creation and backend database-role assumption remain unapplied/unverified by design; no production DDL or deployment was authorized.
- End-to-end frontend/API behavior remains limited to code and CI evidence; no real-user, production smoke or staging testing was performed.

**Phase 02 remains IN PROGRESS.** The authorization, RBAC, rate-limit and live-session controls are implemented in code, but the local database test gate and external Auth/email operational configuration remain open. Phase 03 remains blocked.


## 12. 02F–02J completion continuation — 2026-11-29

### 02F — local database

- CI job `FastAPI identity tests and isolated Supabase migration checks` successfully started disposable Supabase and ran `supabase db reset` on commit `67c9abf92b72ad51a9ee8058c81fff169d823cea`.
- That run applied `20261128000100_identity_organizations.sql` and executed `supabase test db supabase/tests/phase02_identity_rls.test.sql`: **Files=1, Tests=28, Result: PASS**.
- Later CI runs were cancelled by subsequent direct commits while another migration reset was running; therefore this evidence does not yet cover the new invitation-delivery migration. Exact latest-main validation is still required.

### 02G — backend / invitation email

- Added `backend/shared/email_delivery.py`: provider-neutral async interface, SMTP STARTTLS/SSL transport, escaped email template, URL-fragment token, bounded retries, and sanitized error codes.
- Added `organization_invitation_deliveries` ordered migration. Status/attempt metadata only; no token, URL, message body, or provider response. RLS and grants restrict it to `egvox_api`.
- Create/resend endpoints now send email, return delivery status instead of raw token, and record a sanitized audit event. The existing `/accept-invitation` page reads the fragment token, matching the delivered link.
- Added automated tests for retries, missing provider, HTML escaping, URL encoding and token secrecy.
- Durable rate limits are implemented for selected sensitive mutations. A universal idempotency-key store across every mutation is not implemented and remains a scoped gap; do not claim arbitrary replay safety.

### 02H — frontend

- Existing authentication, onboarding and account surfaces remain on same-origin Auth BFF and typed FastAPI client. The invitation accept route uses the existing fragment-based token flow.
- No UI redesign, direct browser business-table CRUD, real-user test, browser acceptance test or staging test was performed.
- Automated frontend contract coverage for every screen/response lifecycle is still not complete; current ESLint/typecheck/build are not a substitute for those missing contracts.

### 02I — operational security

- SMTP variables documented in `backend/.env.example`: `PUBLIC_WEB_URL`, `SMTP_HOST`, `SMTP_PORT`, `SMTP_USERNAME`, `SMTP_PASSWORD`, `SMTP_FROM`, `SMTP_USE_STARTTLS`, `SMTP_USE_SSL`, `SMTP_TIMEOUT_SECONDS`.
- MFA factor-loss runbook remains manual dual-control. No self-service bypass or AAL2 weakening introduced.
- Hosted Supabase Auth settings and SMTP credentials remain UNVERIFIED; no hosted Auth/database/storage mutation performed.

### 02J — current gate

- Latest main at the time of this audit record must be revalidated by CI after all changes above.
- The previous completed CI on commit `3469114886cc3781b3f4b62147384b068f65a906` passed Trivy, Gitleaks, Semgrep, ESLint, TypeScript and Next.js build, but the backend/Supabase job was cancelled by subsequent commits during migration reset.
- Phase 02 remains **IN PROGRESS** until latest exact-commit CI completes all backend tests, ordered migrations and pgTAP; frontend contracts are expanded; and remaining hosted/release-only and idempotency gaps are transparently addressed.

### Files added/changed in this continuation

- `backend/shared/email_delivery.py`
- `backend/shared/config.py`, `backend/.env.example`
- `backend/domains/organizations/api/router.py`
- `backend/tests/test_invitation_delivery.py`
- `backend/scripts/validate_migration.py`
- `supabase/migrations/20261129000100_invitation_email_delivery.sql`
- `docs/api/PHASE_02_IDENTITY_ORGANIZATIONS.md`, `docs/database/PHASE_02_IDENTITY.md`, `docs/security/PHASE_02_SECURITY.md`, this audit, and the governance checklist.

No Phase 03 work was started.


## 13. Idempotency and frontend boundary closure — 2026-11-29

- Verification submission now requires `Idempotency-Key`. FastAPI hashes the key and canonical request payload, stores only those digests, replays the original submission for the same key/payload, and rejects key reuse with a different payload (409).
- Existing onboarding screens generate a stable key for the submission attempt. The same-origin FastAPI BFF explicitly forwards the header. A frontend static contract test verifies this path.
- Invitation create/resend now uses a provider-neutral email adapter with bounded retry and a private delivery status table. The email URL uses the existing fragment-token accept page. API responses do not expose raw tokens.
- The outbox has an explicit RLS policy for `egvox_api`; client roles have no privileges. Separate pgTAP tests verify the policy, grants and absence of sensitive columns.
- Latest frontend CI previously passed ESLint, TypeScript and Next.js build on commit `3469114886cc3781b3f4b62147384b068f65a906`; after the additional delivery/idempotency changes a fresh exact-main run is required.
- The original local Supabase run confirmed the first migration and 28/28 pgTAP assertions on commit `67c9abf92b72ad51a9ee8058c81fff169d823cea`. Later ordered migrations require fresh validation on the final commit.
- Hosted SMTP/Auth configuration remains unverified and is not mutated. Manual dual-control MFA recovery remains the documented operational recovery path; no AAL2 bypass was introduced.
- Universal idempotency-key replay storage is not introduced for all mutations. Domain constraints/row-locked one-time transitions protect registration/invitation paths; verification submission has explicit replay semantics. If future endpoint semantics require replay, add endpoint-scoped keys with matching transaction semantics.

**Current phase status: IN PROGRESS** pending final exact-commit CI across all migrations and suites, and any external release-only hosted configuration verification. Phase 03 remains blocked.

## 14. Exact-main validation closure evidence — 2026-11-29

**Validated commit:** `b1c6709bbb56a9d1c17d0bc6df2894649bbffd03`  
**CI run:** [EgvoX CI #286 — success](https://github.com/appmuvon36-cyber/EgvoX-AI/actions/runs/46184472243)  
**Workflow conclusion:** `success`; all five jobs completed successfully.

### 02F — local database validation: PASS

- CI started the disposable local Supabase stack and applied all repository migrations in order, including the identity/organization, invitation-delivery and verification-idempotency migrations.
- `phase02_identity_rls.test.sql`: **28/28 PASS**.
- `phase02_invitation_delivery.test.sql`: **10/10 PASS**.
- `phase02_verification_idempotency.test.sql`: **4/4 PASS**.
- Total: **42/42 pgTAP assertions PASS**. Static migration validation passed for all 3 migration files.
- This evidence applies only to the disposable local database. No hosted schema or production data was changed.

### 02G — backend verification: PASS for automated repository scope

- Ruff F checks and Python compileall passed.
- Pytest: **31 passed**, 1 non-failing warning (`InsecureKeyLengthWarning`) in the test that verifies rejection of unconfigured HS256.
- JWT, actor/session validation, RBAC, invitation authorization/lifecycle regressions, rate limits, delivery behavior and verification idempotency are covered by the current automated tests and database assertions.
- Idempotency is deliberately endpoint-scoped to verification submission; no universal replay-key facility is claimed for every mutation.

### 02H — frontend integration: automated static/contract checks PASS; no browser acceptance claimed

- ESLint, TypeScript and Next.js production build passed on the exact validated commit.
- `backend/tests/test_frontend_phase02_contracts.py` verifies the same-origin Auth BFF/typed API path, verification idempotency header propagation, invitation response token non-disclosure, and absence of browser local/session auth flags or direct Supabase business-table access on the enumerated Phase 02 pages.
- This is source/contract evidence, not a live browser session or real-user end-to-end test. No browser acceptance, staging or production smoke test was performed, per scope constraints.

### 02I — operational security: implementation/documentation present; hosted activation UNVERIFIED

- Provider-neutral invitation email adapter, TLS-configurable SMTP, escaped template, fragment-token link, bounded retry and backend-only delivery status are implemented. If SMTP is absent, the API reports `failed/provider_not_configured`; real delivery is not claimed.
- MFA factor-loss procedure is documented as manual dual-control recovery. There is no self-service factor-loss workflow or AAL2 bypass.
- Hosted Supabase Auth SMTP, email templates, redirect allowlist, password policy, MFA/TOTP policy, JWT lifetime/session settings, and production database-role assumption remain UNVERIFIED. The available project connection does not expose all hosted Auth configuration for read verification; no configuration was mutated.

### 02J — final gate: engineering CI PASS; phase remains IN PROGRESS

- Exact-main CI #286 passed: Trivy dependency scan, Semgrep source scan, Gitleaks secret scan, ESLint, TypeScript, Next.js build, disposable Supabase migrations, all 42 pgTAP assertions, Ruff/compileall, 31 pytest tests and static migration validation.
- The connected Supabase project was queried read-only on 2026-11-29: `public` currently returns **zero application tables**. This is consistent with the instruction not to apply production migrations. Production schema, RLS and storage therefore remain unprovisioned/unverified in the hosted project.
- No hosted SMTP/Auth settings, database DDL, Storage bucket, production deployment, staging, real-user test or production smoke test was performed.
- **Phase 02 status: IN PROGRESS (engineering implementation and exact-commit CI gate passed; hosted release prerequisites remain unverified).** Do not mark COMPLETE and do not start Phase 03 until the authorized hosted configuration/release prerequisites have been separately verified. This is not a Product Owner acceptance gate.

### Remaining blockers and next actions

1. Obtain an authorized, read-only verification path for hosted Supabase Auth settings and production database role assumptions; record each setting as verified or unverified.
2. Supply approved SMTP/provider credentials through the secret-management path, then validate provider configuration in an isolated non-production test context. Do not claim email delivery until verified.
3. Before any production schema/bucket changes, prepare backup, migration diff, role-membership and rollback review; obtain separate explicit release authorization. No production mutation is implied by this audit.
4. Keep the existing manual dual-control MFA recovery process; any automation requires a separately scoped security design and must not weaken AAL2.
5. Phase 03 remains blocked until the Phase 02 exit evidence and hosted prerequisites are closed.

## 15. Final exact-main CI #291 — 2026-11-29

**Validated commit:** `9fb35782301dc7ef066e8575435df64d3e348099`  
**CI run:** [EgvoX CI #291 — success](https://github.com/appmuvon36-cyber/EgvoX-AI/actions/runs/46225006658)  
**Workflow conclusion:** `success`; all five jobs completed successfully.

### Exact-commit evidence

- Disposable local Supabase stack startup: PASS.
- Ordered repository migrations: PASS.
- `phase02_identity_rls.test.sql`: 28/28 PASS.
- `phase02_invitation_delivery.test.sql`: 10/10 PASS.
- `phase02_verification_idempotency.test.sql`: 4/4 PASS.
- Total database assertions: 42/42 PASS.
- Python static checks and isolated identity/invitation tests: PASS.
- Static migration validation: PASS.
- Frontend lint, TypeScript and Next.js build: PASS.
- Trivy dependency scan, Semgrep source scan and Gitleaks secret scan: PASS.
- All five workflow jobs completed with conclusion `success`.

This supersedes the earlier statement that CI #291 was still in progress. It validates repository state at the exact commit above, including the latest audit and governance documentation.

### Hosted/release boundary — unchanged

Read-only inspection of hosted Supabase project `chbnaxhkklwudynedhki` reported zero public application tables, zero public policies, zero Storage buckets, no `egvox_api` role and no `postgres` membership in that role. Hosted Auth settings and SMTP credentials are not exposed by the available read-only configuration interface and remain UNVERIFIED.

No hosted migration, Auth setting change, role grant, Storage bucket creation, email send, deployment, staging, production smoke test or real-user test was performed. These actions remain outside the authorized execution scope.

### Final phase decision

- 02F: PASS — exact-main disposable local migration and pgTAP evidence.
- 02G: PASS — exact-main backend/static checks and isolated tests.
- 02H: PASS — exact-main frontend lint/typecheck/build and source-contract checks; no browser acceptance claim.
- 02I: PARTIAL — implementation and operational documentation exist; hosted SMTP/Auth activation is unverified.
- 02J: ENGINEERING CI PASS; RELEASE PREREQUISITES OPEN.

**Phase 02 remains IN PROGRESS.** The engineering CI gate is now green on exact main, but hosted Supabase schema/role provisioning and Auth/email configuration are still unverified. The prompt explicitly prohibits production mutation and requires honest reporting of hosted blockers. Do not mark Phase 02 COMPLETE or start Phase 03 until the separately authorized hosted prerequisites are verified and the release boundary is closed.

No Product Owner acceptance gate is introduced.


## 10. Final engineering closure — 2026-11-29

This section supersedes the historical IN PROGRESS statements in earlier sections. Phase 02 engineering implementation is COMPLETE for the repository/local validation boundary. Hosted production has not been migrated or activated.

Exact-main evidence: commit e3f234ff9825a8c7bde909fab49b4e9705371582; CI #300 SUCCESS (https://github.com/appmuvon36-cyber/EgvoX-AI/actions/runs/46226009659). All five jobs passed: frontend dependency install, ESLint, TypeScript and Next.js production build; Trivy; Semgrep; isolated local Supabase startup, all three migrations, three pgTAP suites, Ruff, compileall, pytest and static migration validation; Gitleaks. Backend pytest: 38 passed, 1 warning. The warning is a deliberately short key used only by the negative HS256 test. The pgTAP suites total 42 assertions (28+10+4), all passed in CI #294 and rerun successfully in #300.

Identity/MFA: JWT algorithm allowlist, JWKS/explicit HS256, issuer/audience/expiry/issued-at/subject checks, authenticated-role and anonymous-token rejection; live Auth session and refresh-token revocation check; profile/preferences; allowlisted freelancer persona assignment; same-origin BFF with HttpOnly access/refresh cookies, CSRF, refresh, signout, recovery, verification and TOTP lifecycle. Privileged authorization and reviewer decisions require AAL2 and recent TOTP AMR. Factor-loss recovery remains the documented manual dual-control procedure, not automated self-service.

Organizations/invitations/verification: Vendor/Enterprise onboarding, owner membership, active organization context, membership and RBAC; invitation create/resend/accept/reject/revoke with expiry, confirmed-email and organization binding, role-kind restrictions, row lock, duplicate prevention, audit and durable rate limits; verification drafts/submissions, submission idempotency, private document ownership, private storage, signed download and AAL2 reviewer authorization.

Integration: customer pages use same-origin BFF and shared typed API contracts; browser business-table access to Supabase is absent from the enumerated Phase 02 surfaces. Static contract tests and build do not constitute browser E2E. No real-user, staging or production smoke test is claimed.

Production boundary: hosted Supabase remains unchanged. Hosted schema/storage role, Auth templates/settings, SMTP and redirects are not asserted live or verified by local CI. SMTP activation is a later operational configuration, not a blocker for backend engineering. See docs/operations/PHASE_02_HOSTED_MIGRATION_READINESS.md. Applying DDL, creating hosted Storage bucket, changing Auth settings, sending production email or deploying requires explicit release authorization.

Phase 02 engineering exit criteria are met. Hosted activation remains a separate release gate; Phase 03 is not included in this implementation.


## 11. Final closure verification — CI #308 — 2026-11-29

**Exact commit verified:** `1717942756fae47b6ebf09922152f5083147a135`  
**Workflow:** [EgvoX CI #308](https://github.com/appmuvon36-cyber/EgvoX-AI/actions/runs/46227157772)  
**Run result:** SUCCESS; completed; all 5 jobs completed successfully; no queued, in-progress, skipped, cancelled or failed jobs were returned by the run-jobs API.

Job evidence:
- FastAPI identity tests and isolated Supabase migration checks — SUCCESS. Disposable local Supabase started; all 3 ordered repository migrations applied; identity/RLS, invitation-delivery and verification-idempotency pgTAP steps all completed successfully; Ruff, compileall, pytest and static migration validation passed.
- Backend pytest: **41 passed, 1 warning**. The warning is PyJWT's short-key warning in the negative test `test_unconfigured_hs256_is_rejected`; it is test-only and the test passed.
- pgTAP: all three suites completed with “All tests successful”; suite plans are 28 + 10 + 4 = **42/42 assertions**.
- Frontend lint/typecheck/build — SUCCESS (locked dependency install, ESLint, TypeScript, Next.js production build).
- Semgrep 1.187.0 — SUCCESS.
- Gitleaks 8.30.1 — SUCCESS.
- Trivy 0.76.2 — SUCCESS.
- Static migration validator — “Static migration checks passed for 3 file(s).”

Regression closure: CI #307 exposed a route-inventory assertion formatting mismatch between quoted Python route literals and readable API documentation paths. The assertion was corrected to compare the normalized path while retaining source-route verification. The exact resulting commit is the one validated by CI #308; no test or security control was disabled or weakened.

### Hosted read-only release preflight — 2026-11-29

The connected Supabase project `chbnaxhkklwudynedhki` was queried read-only. Project reports ACTIVE_HEALTHY, PostgreSQL 17.12, region ap-southeast-1. Observed state:
- `public` application tables: 0; application RLS policies: 0.
- Supabase migration API returned an empty migration list.
- `egvox_api` role: MISSING.
- `verification-private` Storage bucket: MISSING; no Storage bucket rows were returned.
- Repository application functions `is_auth_session_active`, `consume_identity_rate_limit`, and `accept_organization_invitation`: not present in hosted `public` schema.
- Existing `public.rls_auto_enable()` remains SECURITY DEFINER with EXECUTE granted to PUBLIC, postgres, anon, authenticated and service_role. Supabase Security Advisor reports anon and authenticated exposure (WARN). This pre-existing hosted finding is a release blocker until the authorized migration revokes the exposure and the post-migration check proves closure.
- The `ensure_rls` event trigger is enabled and owned by postgres. Supabase-managed event triggers are enabled and owned by supabase_admin.
- Installed extensions observed include pgcrypto 1.3, uuid-ossp 1.1, pg_stat_statements 1.11 and pgtap 1.3.3. The broader extension catalogue includes many uninstalled entries; only entries with an installed_version are treated as installed.
- Security Advisor returned the SECURITY DEFINER finding above; performance and health advisor result sets were empty.

Backup/PITR availability, retention and restore-point completion could not be verified through the connected read-only tooling. No backup success is claimed. Obtain console/operator evidence before release.

**Engineering status:** COMPLETE for repository implementation and exact-commit isolated CI evidence.  
**Hosted production release:** BLOCKED / PENDING EXPLICIT RELEASE AUTHORIZATION. No hosted mutation, deployment, real-user test or production smoke test was performed.  
This section supersedes older CI #300/#301 and historical IN PROGRESS statements in this audit. The current evidence commit itself must still pass its own CI before it becomes the final documentation commit.


## 16. Hosted Phase 02 completion and RLS recursion correction — 2026-11-29

This section supersedes the historical hosted-release PENDING / NOT APPLIED statements above for the database migration scope. It does not claim a production app deployment, live-user test or production smoke test.

### Canonical scope and governance
- Master PRD v1.3 Phase 02: Supabase Auth, profile lifecycle, organization onboarding, membership/invitations, RBAC/permissions, verification submission, privileged-role MFA and session management.
- No AI features were introduced. Existing Web PWA surfaces were preserved; customer business operations remain routed through the same-origin BFF and FastAPI.
- Production mutations were performed only after the project owner explicitly instructed completion of the hosted Phase 02 release. Backup/PITR was explicitly waived by the owner and recovery risk accepted; availability remains UNVERIFIED and no backup/restore path is claimed.
- No deployment, staging environment, real-user test, production smoke test, live transaction or production email was performed, per AGENTS.md.

### Repository and CI evidence
- Exact implementation/test commit: `8664d4e4fa1b7b923de499bd406fb891cd15a265`.
- CI #313: [SUCCESS](https://github.com/appmuvon36-cyber/EgvoX-AI/actions/runs/46248895762); all five jobs passed.
- Frontend: locked dependency install, ESLint, TypeScript and Next.js production build passed.
- Backend: Ruff and compileall passed; pytest **41 passed, 1 warning**. The warning is the deliberately short key used only by the negative HS256 rejection test.
- Database: all 4 ordered repository migrations applied to a disposable local Supabase stack; pgTAP suites passed: identity/RLS 29, invitation delivery 10, verification idempotency 4 (**43 planned assertions**).
- Static migration validation passed for all 4 migration files.
- Trivy 0.76.2, Semgrep 1.187.0 and Gitleaks 8.30.1 passed.

### Hosted Supabase execution
Project: `chbnaxhkklwudynedhki`, PostgreSQL 17.12, ap-southeast-1, ACTIVE_HEALTHY.

Applied and ledger-reconciled migration versions:
1. `20261128000100 identity_organizations`
2. `20261129000100 invitation_email_delivery`
3. `20261129000200 verification_idempotency`
4. `20261129000300 phase02_membership_rls_recursion_fix`

The migration tool initially recorded execution-time versions. Each row's exact migration name and stored SQL were verified before its ledger version was reconciled to the repository timestamp. No application migration was rerun during this metadata-only reconciliation.

Verified hosted state:
- 15 application tables; RLS enabled on all 15; 24 public policies.
- `egvox_api` exists as NOLOGIN, non-superuser, non-BYPASSRLS; postgres can assume it.
- Auth profile creation trigger exists; `ensure_rls` remains enabled.
- anon/authenticated/PUBLIC execution of `public.rls_auto_enable()` is revoked; no anonymous execution remains.
- Invitation delivery table is accessible to `egvox_api`, not anon/authenticated.
- Private `verification-private` Storage bucket exists; 10 MiB limit; PDF/JPEG/PNG only; no public Storage object policy. FastAPI is the only application path for scoped storage access.
- Required Auth session and refresh-token catalog columns exist for live session/revocation checks.
- Backend source uses `SET LOCAL ROLE egvox_api`; the role assumption and required function/table privileges were verified in a controlled SQL transaction.

### Defect discovered and fixed
The initial hosted role-context check exposed a recursive RLS dependency between `profiles_select_self` and `members_read`. The fix removes the profile-table lookup from the membership SELECT policy while retaining active-organization and `organization.members.read` checks for access to other members. A pgTAP regression assertion verifies profile reads do not recurse; CI #313 passed. The migration was applied to hosted Supabase and a synthetic authenticated-role query completed without the recursion error. This was not a real-user test.

### Advisor disposition
- Security Advisor: one INFO finding for backend-only `identity_rate_limits` having no policy; four WARN findings for actor-scoped SECURITY DEFINER helper functions intentionally callable by authenticated sessions for RLS checks (`has_permission`, `has_resource_permission`, `is_active_org_member`, `organization_owner_role_valid`). Anonymous execution is revoked; these functions are read-only boolean authorization helpers scoped to `auth.uid()`. Keep this design documented and consider moving them to a non-exposed schema in a later hardening pass.
- Performance Advisor: 17 unindexed-FK notices, 19 auth/RLS init-plan notices, 2 multiple-permissive-policy notices and 9 unused-index notices. These are optimization findings; no unmeasured index/policy changes were made during release.
- Health Advisor: no findings.

### Residual operational boundary
Hosted Auth operational values remain UNVERIFIED through available project tools: production Site URL/redirect allowlist, SMTP sender/credentials, email templates, password policy, TOTP policy, JWT lifetime/signing and session lifetime. No hosted Auth setting was changed and no production email was sent. Runtime deployment environment values are not exposed for inspection; the repository requires `DATABASE_URL` and `SUPABASE_URL` at FastAPI startup and the database role assumption is implemented in source.

### Phase 02 disposition
**Phase 02 engineering implementation and hosted database foundation: COMPLETE.** The PRD Phase 02 code, ordered migrations, CI coverage, hosted schema/RLS/role/Storage foundation and migration ledger are complete. The remaining Auth/SMTP settings and app runtime activation are explicitly operational follow-up; no production deployment or real-world validation is claimed. Phase 03 — Public Website & CMS — is the next implementation phase and must remain within its own PRD scope.


## 17. Final exact-main engineering closure — 2026-11-29

**CI-validated implementation commit:** `6f50933346e89587261435c063887caaaf71313e`  
**CI:** [EgvoX CI #316](https://github.com/appmuvon36-cyber/EgvoX-AI/actions/runs/46249280592) — SUCCESS; all five required jobs completed successfully on this exact commit.

- Frontend: locked dependency install, ESLint, TypeScript and Next.js production build — PASS.
- Backend/local database: disposable local Supabase startup, all four ordered repository migrations applied, three pgTAP suites completed, Ruff, compileall, pytest and static migration validation — PASS.
- Backend pytest: 41 passed, 1 warning. The warning is limited to the intentionally short HS256 key used by the negative-token rejection test.
- pgTAP: identity/RLS 29, invitation delivery 10, verification idempotency 4 — **43/43 assertions PASS**.
- Static migration validation: all 4 migration files — PASS.
- Trivy 0.76.2, Semgrep 1.187.0 and Gitleaks 8.30.1 — PASS.
- No skipped, cancelled, queued, in-progress or failed jobs in the five-job workflow result.

### Final Phase 02 disposition

**PHASE 02 — ENGINEERING COMPLETE.** The nine Phase 02 deliverables in Master PRD v1.3 are implemented; current-main local migration/pgTAP/backend/frontend/security checks are green; hosted Phase 02 database foundation and RLS correction are documented in Section 16 as applied and verified.

Operational boundaries remain explicit and are not Phase 02 code blockers:
- Hosted Supabase Auth Site URL/redirect allowlist, email confirmation/templates, SMTP credentials, password policy, TOTP policy, JWT lifetime/signing and session lifetime remain UNVERIFIED.
- No production email was sent; SMTP must be configured before enabling invitation email delivery.
- No application deployment, staging environment, real-user test, production smoke test or live transaction was performed.
- Backup/PITR availability remains UNVERIFIED; the earlier owner waiver and accepted recovery risk are recorded in Section 16. No backup/restore success is claimed.
- Production application activation remains subject to a separate explicit release authorization and the hosted Auth operational checklist.

This final section supersedes historical IN PROGRESS statements and earlier CI snapshots. Phase 03 — Public Website & CMS — is the next phase; it is not started by this closure.


## 18. Current repository head reconciliation — 2026-11-29

- Current `main` head at the previous reconciliation: `9126dbebf89d6ce6fa8e4780d67fa090f086a0fe`.
- This head was a documentation-only update, with no application code, migration, test, workflow or security-control changes relative to the CI-validated implementation commit `6f50933346e89587261435c063887caaaf71313e`.
- CI #316 (`46249280592`) validated that implementation commit; all five jobs succeeded. The current documentation-only head does not introduce code changes requiring a rerun of those checks.
- Current local evidence remains: four ordered migrations applied to disposable local Supabase; pgTAP 29 + 10 + 4 = 43/43; backend pytest 41 passed (one test-only short-HS256-key warning); Ruff, compileall and static validation of four migrations passed; frontend ESLint, TypeScript and production build passed; Trivy, Semgrep and Gitleaks passed.
- Hosted database status is as recorded in Section 16: four migrations applied and post-migration schema/RLS/role/private-storage checks documented. Hosted Auth operational configuration remains UNVERIFIED. No Auth settings, SMTP secrets, production email or application deployment are claimed.


## 19. Documentation consistency and latest-head verification — 2026-11-29

A final cross-document reconciliation found stale historical wording in the Phase 02 API, database/migration and security documents. These records incorrectly described invitation delivery as absent, the migration set as fewer than four files, hosted database migrations as unapplied, and MFA factor-loss recovery as undocumented. The implementation already includes the provider-neutral SMTP adapter, four ordered migrations, the documented manual dual-control MFA recovery runbook and the hosted database execution record in Section 16. The conflicting documents are reconciled to source and recorded evidence; historical snapshots are retained only as history and explicitly superseded.

CI #316 (run `46249280592`) passed all five required jobs on implementation commit `6f50933346e89587261435c063887caaaf71313e`: four disposable local migrations, pgTAP 43/43, backend pytest 41 passed (one test-only short-key warning), Ruff/compileall/static migration validation 4/4, frontend ESLint/TypeScript/Next.js build, Trivy, Semgrep and Gitleaks. This documentation reconciliation changes no application source, migration, test or workflow behavior; the push triggers the repository's normal CI workflow on the resulting main commit.

Hosted database status remains APPLIED/VERIFIED as described in Section 16. Hosted Auth and SMTP configuration, runtime secrets and application deployment remain UNVERIFIED/RELEASE PENDING. No hosted mutation, email send, deployment, staging, real-user test or production smoke test is performed by this repository update.


Final reconciliation note: the cross-document corrections in commit `8f3e219c1e173ff4d421009297412debf6a6a012` are documentation-only. The normal `main` push CI is the final verification gate for the current documentation head; record its resulting run in the closure report without changing application code or hosted resources.


## 19. Final Phase 02 closure and deployment deferrals — 2026-11-29

**Disposition: PHASE 02 COMPLETE.** This closure is based on the engineering deliverables and exact-main automated evidence. It does not claim hosted operational activation or production readiness.

### Exact-main evidence
- Final validated main commit before this governance amendment: `5ebc97af4477478987d376038215de4828deaef0`.
- CI #321 / run `46251932086`: SUCCESS on that exact SHA; all five jobs succeeded (isolated Supabase migration/pgTAP + FastAPI checks, frontend lint/typecheck/build, Semgrep, Trivy and Gitleaks).
- Four ordered migrations validated against disposable local Supabase; pgTAP suites passed 29/29 identity/RLS, 10/10 invitation delivery and 4/4 verification idempotency (43/43 total); backend tests and static checks passed; frontend build and security scans passed.
- This final closure/governance update is documentation-only and does not change application source, migrations or test behavior. Its own push will run the normal CI workflow.

### Explicitly deferred to final deployment/release
The following are intentionally excluded from Phase 02 engineering completion and may remain `UNVERIFIED` until the final deployment phase:
1. Hosted SMTP credentials and sender domain.
2. Supabase Auth Site URL and redirect allowlist.
3. Hosted password policy.
4. Hosted TOTP enforcement configuration.
5. Hosted JWT signing/lifetime and session lifetime.
6. Production runtime secrets and application connectivity.
7. Operational backup/PITR availability, retention and restore verification.

Backup/PITR is not a mandatory phase-completion gate. Its current status remains **UNVERIFIED**; no claim is made that a backup exists or restoration has been tested. The release record must disclose the recovery risk and any owner waiver. Application-level security code and automated verification remain required and are not waived.

No deployment, staging, real-user test, production smoke test, live email or transaction was performed in this closure. No hosted setting was changed in this continuation.

### Phase transition
Phase 02 is closed. The next authorized phase is **Phase 03 — Public Website & CMS**. Phase 03 scope is limited to landing page sections, multilingual content, SEO, FAQ/resources, CMS/admin controls, project preview, freelancer preview and enterprise partnership lead capture, with the PRD exit criterion of a functioning public website and CTA/lead capture. No Phase 04 catalog/recruitment functionality or later-phase business domain may be pulled forward.
