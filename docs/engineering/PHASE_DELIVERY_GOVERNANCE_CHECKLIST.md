# EgvoX Phase & Delivery Governance Checklist

This checklist supplements `AGENTS.md` and EgvoX Master PRD v1.3.

## Mandatory operating rules
- [ ] All code, fixes, docs and migrations are committed directly to `main`.
- [ ] No feature/phase/development/staging branches and no implementation PR workflow.
- [ ] Work is restricted to the currently authorized phase; no out-of-phase feature/domain work.
- [ ] Existing Web PWA UI/UX is preserved.
- [ ] React Native Expo adopts the existing Web PWA styling, layout, design tokens, assets and interaction patterns in full; deviations are documented with rationale and impact.
- [ ] Production business data is real and served by Python FastAPI from the existing Supabase PostgreSQL project.
- [ ] Demo/mock business data is removed from production paths; honest empty/error states replace fake values.
- [ ] No real-user, live transaction, production-data, field or public-pilot testing.
- [ ] No staging environment, staging deployment or staging service.
- [ ] Appropriate automated checks are run in isolated local/CI environments and evidence is recorded.
- [ ] Phase completion is determined by implementation evidence, documented exit criteria and engineering checks; no Product Owner acceptance role or gate is required.
- [ ] No deployment or production mutation without separate explicit release authorization.

## Phase execution record
For each phase, record:
1. Phase identifier and exact in-scope PRD requirements.
2. Explicit exclusions and dependencies.
3. Files, APIs, database objects and UI areas changed.
4. Commits on `main` with commit SHA.
5. Automated checks actually run, commands and results.
6. Security/data-integrity review relevant to the phase.
7. Known gaps and unresolved blockers.
8. Phase status: Not started / In progress / Complete, with date and evidence references.

## Strict phase boundary
- [ ] No feature, domain, schema, API, screen or infrastructure outside the active phase was implemented.
- [ ] Dependencies outside the phase are documented as blockers, not implemented opportunistically.
- [ ] Current phase deliverables are complete and documented before moving to the next phase.

## Expo visual parity review
- [ ] Existing Web PWA screen and route mapped to the Expo screen.
- [ ] Layout hierarchy and information architecture adopted.
- [ ] Typography, colors, spacing, radii, elevation, icons and assets aligned to Web PWA design tokens.
- [ ] Responsive behavior adapted to native screen sizes without changing the design direction.
- [ ] Interaction patterns and navigation semantics remain consistent.
- [ ] Any unavoidable platform-specific deviation is documented with rationale and impact.

## Testing vs phase completion
Automated checks are engineering verification. They do not authorize real-world testing, staging, production transactions or release.

No real-world testing or staging is permitted. Phase completion is based on the required implementation, documented evidence, relevant automated checks and PRD exit criteria. Production release remains a separate authorization gate.


## Phase 00 execution record — 2026-11-28

- [x] Active phase and exact Phase 00 scope checked against Master PRD v1.3.
- [x] Repository governance documents and main-only direct-commit rules inspected.
- [x] Main-only direct commit path retained; no branch or implementation PR created.
- [x] Branch protection state and rulesets inspected; integration limitation recorded in ADR-0001. Protection is not claimed active.
- [x] Non-deploying CI includes dependency, source-code and secret scanners with explicit tool versions.
- [x] Final CI run #15 completed frozen dependency install, ESLint, TypeScript no-emit, Next.js build, Trivy, Semgrep and Gitleaks successfully.
- [x] Initial Gitleaks candidate triaged as Firebase Web SDK public API key; narrow file/rule allowlist applied and scan passed without exposing candidate values.
- [x] Supabase `public.rls_auto_enable()` event-trigger attachment, type, owner, SECURITY DEFINER, search_path, ACL and Security Advisor findings inspected read-only.
- [x] No Supabase DDL, migration, data write, policy/grant/trigger/function change or deployment performed.
- [x] No staging, real-user testing, production smoke test, real transaction or UI/UX change performed.
- [x] Phase 00 COMPLETE — Master PRD exit criteria and engineering evidence documented; branch-protection access limitation remains transparently recorded.

### Commits and evidence

- CI baseline: `03ab621d787c9454932a8126a9c395904a12ea4d`.
- Gitleaks reporting refinements: `22077b3ff189b73712715d5c990935e9246aa7e3`, `12a791fa04b724fe8dbef9349af62ae4cfd2a03e`, `30bf97c5b9230d55976c1231cfe3983a45a946d6`, `3b4e1da904ddc506a7aa89684d7eebd252010db7`.
- Prior baseline CI success (before security jobs were added): https://github.com/appmuvon36-cyber/EgvoX-AI/actions/runs/46153802721
- Initial security CI run (Trivy/Semgrep passed; Gitleaks candidate; build cancelled): https://github.com/appmuvon36-cyber/EgvoX-AI/actions/runs/46154665480
- Latest queued security CI run at audit update: https://github.com/appmuvon36-cyber/EgvoX-AI/actions/runs/46154783907


### Phase 00 closure

- [x] Repository build and all required CI security baseline checks passed on main.
- [x] Branch-protection limitation is documented; no PR requirement or unsupported protection claim was introduced.
- [x] Supabase `rls_auto_enable()` was verified read-only; no production database mutation.
- [x] No staging, deployment, real-user test, production smoke test or real transaction.
- [x] No Product Owner acceptance or approval gate introduced.


## Phase 01 execution checklist — 2026-11-28

- [x] Re-fetched main and read AGENTS.md, Master PRD v1.3, CONTRIBUTING.md and Phase 00 governance evidence.
- [x] Audited existing design tokens, CSS, root layout/font setup, design-system components, navigation shells, routes and official brand asset.
- [x] Preserved existing App Router routes, navigation shells and page composition.
- [x] Added platform-neutral token contract and semantic web theme mappings.
- [x] Added shared core UI primitives and improved modal keyboard/accessibility behavior.
- [x] Reused existing official logo and compact icon; did not redraw or fabricate monochrome assets.
- [x] Added Phase 01 design-system documentation.
- [x] TypeScript, ESLint and Next.js production build — CI run #24 passed.
- [x] Static component/token import review — completed and documented.
- [x] Phase 01 closure — final CI run #25 passed and closure evidence committed.

Phase 01 remains IN PROGRESS until the CI run and closure evidence are verified.


## Phase 01 execution record — 2026-11-28

- [x] Active Phase 01 scope verified from Master PRD v1.3; Phase 02 and later work excluded.
- [x] Latest main fetched; AGENTS.md, MASTER_PRD.md, CONTRIBUTING.md, Phase 00 audit and governance checklist reviewed.
- [x] Existing root App Router routes, corporate/marketplace/workspace/navigation modules, design-system/localization/shared-types packages, CSS/theme/font config and official logo asset audited.
- [x] Existing Web PWA route/page composition and navigation shells preserved.
- [x] Central token contract and semantic light/dark web theme mappings implemented.
- [x] Inter typography, spacing/breakpoint/layout/radius/shadow/focus/motion tokens established.
- [x] Shared Button, TextInput, SelectInput, ComboBox, FileInput, FormField, Badge, Card, Alert, Skeleton, EmptyState and Table primitives exported.
- [x] Existing Modal keyboard focus behavior and PWA/offline touch targets improved.
- [x] Official supplied wordmark and icon reused; no artwork altered or fabricated.
- [x] Responsive/UX/accessibility and adoption documentation published.
- [x] CI run #24 passed frozen install, ESLint, TypeScript, Next.js build, Trivy, Semgrep and Gitleaks on commit `67e62bacfeace4789b4d8e6440fe40942c10c6e2`.
- [x] No Supabase schema/data changes, backend/API/auth, AI feature, Expo scaffold, staging, real-world testing or deployment.
- [x] Phase 01 COMPLETE; non-blocking asset, legacy-adoption and exhaustive accessibility audit gaps documented.

### Phase 01 evidence

- Implementation commit: `67e62bacfeace4789b4d8e6440fe40942c10c6e2`.
- CI: https://github.com/appmuvon36-cyber/EgvoX-AI/actions/runs/46156774627
- Design documentation: `docs/design-system/`.
- Detailed audit: `docs/engineering/PHASE_01_AUDIT.md`.

## Phase 02 execution record — 2026-11-28

- [x] Re-fetched `main` and re-read `AGENTS.md`, Master PRD v1.3, `CONTRIBUTING.md`, Phase 00 governance/audit and Phase 01 design-system documentation.
- [x] Audited the existing monorepo, root App Router, existing apps/packages, auth/onboarding/account/admin/operations routes and Supabase baseline.
- [x] Kept the existing applications and Phase 01 design system; added one FastAPI runtime with separate Identity and Organizations bounded domains.
- [x] Implemented Supabase Auth BFF flows, HttpOnly cookies, CSRF, refresh, signout and verified FastAPI JWT actor context.
- [x] Implemented profile/preferences lifecycle, freelancer/Vendor/Enterprise onboarding and explicit terms acceptance.
- [x] Implemented organization membership/context, invitations, RBAC, resource/project assignment primitives and backend-only database role.
- [x] Implemented verification drafts/submissions, private document storage integration and recent-MFA reviewer decisions.
- [x] Replaced Super Admin/Operations mock authentication gates with Supabase Auth and server-issued platform roles; extended all platform role routing.
- [x] Added API/database/architecture/security documentation and updated phase audit.
- [x] Added focused JWT/MFA/invitation/migration security tests and static migration checks.
- [ ] MFA recovery codes or complete automated factor-loss recovery procedure — outstanding blocker.
- [ ] Hosted Supabase Auth/SMTP/redirect/JWT/MFA and database-role configuration — requires separate authorized production configuration.
- [ ] Invitation email delivery and durable rate limiting/idempotency — outstanding operational gaps.
- [ ] Run migration and RLS pgTAP tests against an isolated local Supabase instance — pending Supabase CLI/runtime access; static migration validation passed; production migration remains prohibited.
- [x] CI run `46179500782` on commit `ad1b1c1d017544be07e019ae5b8a806bb26fe4cc`: backend static checks, 16 pytest tests, static migration validation, ESLint, TypeScript, Next.js build, Gitleaks, Semgrep and Trivy all passed.
- [ ] Phase 02 COMPLETE — blocked until the above implementation and validation gaps are closed.

### Phase 02 evidence and boundary

- Main-only direct commits; no branch, implementation PR, Railway service, staging environment or deployment.
- Migration artifact: `supabase/migrations/20261128000100_identity_organizations.sql`; not applied to hosted Supabase.
- RLS/privilege tests: `supabase/tests/phase02_identity_rls.test.sql`.
- Static migration validator: `backend/scripts/validate_migration.py`.
- API, database, architecture and security docs: `docs/api/PHASE_02_IDENTITY.md`, `docs/database/PHASE_02_IDENTITY.md`, `docs/architecture/PHASE_02_IDENTITY.md`, `docs/security/PHASE_02_SECURITY.md`.
- Detailed audit and open blockers: `docs/engineering/PHASE_02_AUDIT.md`.
- Exact commit CI evidence: `ad1b1c1d017544be07e019ae5b8a806bb26fe4cc`, run `46179500782` — success. The documentation-only follow-up is commit `18c549a39a1d9ffe32a6e427b9bd96070d0946ca`; no code changed after the successful CI run.
- Phase status: **IN PROGRESS**. Do not begin Phase 03 until the remaining Phase 02 gaps have implementation and isolated database evidence.


## Phase 02 02F–02J continuation record — 2026-11-29

- [x] Existing Phase 02 migration was executed by disposable local Supabase CI; its 28 pgTAP assertions passed on commit `67c9abf92b72ad51a9ee8058c81fff169d823cea`.
- [x] Added a second ordered migration for private invitation delivery status; exact-main migration+pgTAP rerun remains required after this addition.
- [x] Added provider-neutral email adapter with SMTP transport, secure fragment link, escaped template, three-attempt retry and sanitized status/error persistence.
- [x] Removed raw invitation token from create/resend API responses; token is never persisted in delivery metadata.
- [x] Added automated isolated provider tests for retry, provider-not-configured, escaping and token secrecy.
- [x] Added server-only SMTP environment documentation.
- [x] Preserved manual dual-control MFA recovery and AAL2 enforcement; no bypass or self-escalation path.
- [ ] Universal idempotency-key persistence/replay semantics for all mutation endpoints.
- [ ] Complete automated frontend contract coverage for all identity/organization pages and error/loading/permission states.
- [ ] Latest exact-commit CI including all ordered migrations, pgTAP and backend tests.
- [ ] Hosted Supabase Auth/SMTP configuration remains UNVERIFIED and is intentionally not mutated.
- [ ] Phase 02 remains IN PROGRESS; Phase 03 remains blocked.


## Phase 02 closure continuation — 2026-11-29 (02F–02J)

- [x] Existing local Supabase CI evidence: disposable stack startup and original migration reset succeeded; original pgTAP suite reported 28/28 PASS on commit `67c9abf92b72ad51a9ee8058c81fff169d823cea`.
- [x] Provider-neutral invitation email adapter, SMTP TLS configuration, bounded retry, fragment-token link and sanitized delivery status implemented.
- [x] Invitation delivery outbox has RLS and grants restricted to `egvox_api`; separate pgTAP checks cover the boundary and no-token storage design.
- [x] Verification submission requires idempotency key; SHA-256 digests and unique index provide deterministic replay protection. Frontend and BFF pass a stable key.
- [x] Added focused tests for email retry, provider-not-configured, template escaping, token secrecy, frontend BFF and idempotency contract.
- [ ] Exact latest-main CI must pass the original 28 pgTAP assertions plus invitation-delivery and verification-idempotency suites, all backend pytest/static checks, and frontend/security checks.
- [ ] Hosted SMTP/Auth settings remain UNVERIFIED; no hosted configuration or database mutation is authorized in this task.
- [ ] Phase 02 remains IN PROGRESS until exact-commit evidence and release-only prerequisites are reconciled. Phase 03 is blocked.

## Phase 02 — superseding exact-main evidence (2026-11-29)

The prior checklist entries above are historical snapshots. The following exact-main result supersedes any earlier item that said the latest CI or ordered migration validation was still pending:

- [x] Exact latest validated commit: `b1c6709bbb56a9d1c17d0bc6df2894649bbffd03`.
- [x] [CI run 46184472243](https://github.com/appmuvon36-cyber/EgvoX-AI/actions/runs/46184472243) — overall success; all five jobs completed.
- [x] Disposable local Supabase startup and all 3 ordered repository migrations applied.
- [x] Identity/RLS pgTAP 28/28; invitation delivery pgTAP 10/10; verification idempotency pgTAP 4/4 — total 42/42 PASS.
- [x] Backend Ruff/compileall, 31 pytest tests and static validation of 3 migrations passed.
- [x] Frontend ESLint, TypeScript and Next.js production build passed.
- [x] Trivy, Semgrep and Gitleaks passed.
- [x] Invitation delivery adapter, manual dual-control MFA recovery runbook, hosted Auth/SMTP configuration checklist and honest UNVERIFIED status are documented.
- [ ] Hosted Supabase Auth/SMTP settings and production DB-role assumption: UNVERIFIED; require authorized verification and approved secret configuration.
- [ ] Hosted production schema/RLS/Storage provisioning: not applied by design; requires separate migration plan, backup/security review and explicit release authorization.
- [ ] Real invitation email delivery: not tested because SMTP credentials are not configured; adapter returns `failed/provider_not_configured` instead of false success.

**Phase 02 status: IN PROGRESS.** Engineering implementation and exact-commit automated gate are green. Hosted/release prerequisites remain unverified, so Phase 02 must not be labeled COMPLETE and Phase 03 must not begin. This is not a Product Owner acceptance gate. No hosted mutation, deployment, staging or real-user test was performed.

## Phase 02 — final superseding engineering closure (2026-11-29)

This section supersedes all earlier historical Phase 02 `IN PROGRESS` checklist snapshots above.

- [x] Current repository head reviewed on `main`; latest audit reconciliation is documentation-only and introduces no code or migration changes.
- [x] CI #316 (`46249280592`) passed all five required jobs on implementation commit `6f50933346e89587261435c063887caaaf71313e`; current audit-only follow-up does not alter the tested implementation.
- [x] Four ordered migrations applied successfully to disposable local Supabase; static migration validation passed 4/4.
- [x] pgTAP: identity/RLS 29/29 (the original 28 checks plus one RLS-recursion regression), invitation delivery 10/10, verification idempotency 4/4; total 43/43.
- [x] Backend Ruff/compileall and pytest: 41 passed, one test-only short-HS256-key warning.
- [x] Frontend locked install, ESLint, TypeScript and Next.js production build passed.
- [x] Trivy, Semgrep and Gitleaks passed.
- [x] Hosted database foundation: four migrations, RLS/role/private verification storage and RLS-recursion correction are recorded as applied and verified in `docs/engineering/PHASE_02_AUDIT.md` Section 16. This is historical separately authorized activity, not a new hosted mutation in this continuation.
- [x] Hosted Auth Site URL/redirects, SMTP/templates, password policy, TOTP policy, JWT signing/lifetime and session settings remain UNVERIFIED and are operational/release prerequisites, not unresolved repository implementation blockers.
- [x] No application deployment, staging, real-user test, production smoke test, production email or live transaction was performed.
- [x] Phase 02 ENGINEERING COMPLETE. Phase 03 — Public Website & CMS — is the next phase and has not been started.

Evidence: `docs/engineering/PHASE_02_AUDIT.md`, Sections 16–18; CI #316: https://github.com/appmuvon36-cyber/EgvoX-AI/actions/runs/46249280592.


## Phase 02 final documentation reconciliation — 2026-11-29

This section supersedes historical checklist entries above that state Phase 02 remains blocked by unimplemented invitation delivery, undocumented MFA recovery, fewer than four migrations, or unapplied hosted database foundation. Those statements were snapshots from earlier commits and are not current.

- [x] API docs accurately describe invitation SMTP adapter, bounded retry, token non-disclosure and `failed/provider_not_configured` behavior.
- [x] Database and migration docs list all four ordered migrations, local 43/43 pgTAP evidence and hosted database execution record.
- [x] Security docs accurately distinguish documented manual dual-control MFA factor-loss recovery from non-existent automated self-service recovery.
- [x] Hosted Auth/SMTP and runtime activation remain explicitly UNVERIFIED/RELEASE PENDING; no secret is fabricated and no production setting is changed.
- [x] Final CI #316 evidence remains available for the unchanged implementation commit; this documentation-only reconciliation triggers the normal CI workflow on the resulting `main` head.

Phase 02 remains ENGINEERING COMPLETE. Phase 03 has not been started.


## Governance amendment — deployment-only operational prerequisites (2026-11-29)

This amendment supersedes any earlier checklist wording that made hosted operational configuration or backup/PITR verification a prerequisite to engineering phase closure.

- [x] Hosted SMTP credentials and sender domain — deferred to final deployment/release; may remain UNVERIFIED.
- [x] Supabase Auth Site URL and redirect allowlist — deferred to final deployment/release; may remain UNVERIFIED.
- [x] Hosted password policy — deferred to final deployment/release; may remain UNVERIFIED.
- [x] Hosted TOTP enforcement settings — deferred to final deployment/release; may remain UNVERIFIED.
- [x] Hosted JWT signing/lifetime and session lifetime — deferred to final deployment/release; may remain UNVERIFIED.
- [x] Production runtime secrets and application connectivity — deferred to final deployment/release; may remain UNVERIFIED.
- [x] Operational backup/PITR availability and restore verification — deferred; UNVERIFIED is accepted for engineering phase closure and no mandatory backup/PITR phase gate applies.
- [x] These deferrals do not certify production readiness and do not authorize deployment, production mutation, real-user tests or live transactions.

Engineering phases close on their in-scope implementation, security controls, automated engineering evidence and PRD exit criteria. Final deployment has a separate operational checklist and authorization.


## Phase 03 execution record — 2026-11-29

- [x] Phase 02 closure and deployment-only deferrals recorded in `AGENTS.md`, Phase 02 audit and hosted readiness reference.
- [x] Re-read Master PRD v1.3 Phase 03 scope and reviewed AGENTS.md, CONTRIBUTING.md, current routes, public landing/resources/enterprise form, localization, Super Admin shell, FastAPI router registration and migration chain.
- [x] Created `docs/engineering/PHASE_03_AUDIT.md` with scope boundary, baseline findings, P0/P1 issues and implementation sequence.
- [x] Durable public enterprise inquiry API and storage.
- [x] Public content/CMS schema, FastAPI API and Super Admin controls.
- [x] Remove fabricated project/freelancer/vendor records from production public previews; show only approved live records or honest empty states.
- [x] Complete locale-aware public content, FAQ/resources and SEO/sitemap/robots.
- [x] Exact-main CI and Phase 03 exit-criteria verification — run #560 passed all five jobs.
- [x] Phase 03 ENGINEERING COMPLETE — no Product Owner Acceptance or Acceptance Owner approval required.

Phase 03 status: **ENGINEERING COMPLETE**. See final certification in `docs/engineering/PHASE_03_AUDIT.md`. Phase 04/05 business-domain implementation was not included.


## Phase 03 — Public Website & CMS evidence (2026-11-29)

- [x] Public content and enterprise inquiry schema migration artifact committed.
- [x] FastAPI public content, CMS and inquiry routes registered in the existing runtime.
- [x] Public content reads are published-only, locale-scoped with safe fallback, stable pagination and public DTO metadata minimization.
- [x] CMS permissions, recent MFA inheritance and audit events implemented.
- [x] Enterprise inquiry persistence, consent, origin check, honeypot and HMAC-based business-email rate limiting implemented.
- [x] Super Admin CMS module integrated into the existing navigation shell.
- [x] Public landing/FAQ/resources consume CMS content through the typed API path.
- [x] Synthetic business previews and unsupported operational claims removed from public preview paths.
- [x] Bilingual locale URL state, metadata, canonical/alternate links, sitemap and robots routes implemented.
- [x] Phase 03 pgTAP and focused backend test files committed and wired into CI.
- [x] Exact latest-main CI: run #560 passed all five required jobs on implementation SHA `44141fb210a845cd9389c73df9f268bab1fb489e`.
- [ ] Hosted migration/Auth configuration and release checks (separate authorization; intentionally not performed in this phase).
- [x] Phase 03 engineering completion certification — all in-scope DoD and exact-main CI evidence passed.

Evidence status remains separated: implementation, disposable local Supabase, CI, hosted and release verification are distinct. Phase 03 engineering DoD is evidenced; Phase 04 is the next phase but has not started.


### Phase 03 continuation — media and inquiry hardening (2026-11-29)

- [x] Super Admin featured-image upload through authenticated FastAPI and backend-only Supabase Storage credential.
- [x] Public-read CMS media bucket with restricted MIME types, size limit, image decoding/re-encoding and audit event.
- [x] HMAC-protected per-business-email inquiry rate limit; no raw email/IP rate-limit key storage.
- [x] Forward-only enterprise inquiry lifecycle with backend row lock and audit metadata.
- [x] Honeypot controls on both public partnership forms and removal of unsupported RFP workspace tracking claims.
- [x] CMS preview includes featured image and SEO search preview.
- [x] Locale-aware SEO coverage for public catalog routes and dynamic resource hreflang sitemap entries.
- [x] Migration rerun safety and 42 focused Phase 03 pgTAP assertions (42/42 passed in CI #560).
- [x] Latest-main CI run #560 — all five required jobs passed.
- [x] Phase 03 engineering completion certification — ENGINEERING COMPLETE.


## Phase 03 final verification record — 2026-11-29

- [x] Exact main implementation commit `44141fb210a845cd9389c73df9f268bab1fb489e` verified by [CI run #560](https://github.com/appmuvon36-cyber/EgvoX-AI/actions/runs/46257339520).
- [x] All five required CI jobs passed: backend + isolated Supabase, frontend lint/typecheck/build, Semgrep, Trivy and Gitleaks.
- [x] Five ordered migrations applied to disposable local Supabase; Phase 03 pgTAP 42/42 passed; all Phase 02 pgTAP suites passed.
- [x] Backend 56 tests, Ruff, compileall and static migration validation (5 files) passed.
- [x] Frontend ESLint, TypeScript and Next.js production build passed.
- [x] Phase 03 engineering DoD certified complete. No PO acceptance/acceptance owner gate.
- [ ] Hosted Supabase migration and production runtime configuration remain release-pending and require separate authorization. They are not Phase 03 engineering blockers.
- [ ] Phase 04 remains the next phase and has not started.


## Phase 04 — Freelancer Network & Service Catalog

- [x] Audit canonical PRD v1.3, AGENTS.md, CONTRIBUTING.md, Phase 00–03 records and existing architecture.
- [x] Reuse existing Supabase Auth, FastAPI modular monolith, RLS, Storage, typed client/BFF and Super Admin shell.
- [x] Implement Contributor, Annotator and QA Specialist profiles with multi-role support.
- [x] Implement skills, verification, qualification review and listing skill association.
- [x] Implement capability listing CRUD, submission, moderation and publication lifecycle.
- [x] Enforce public commercial-data prohibition through schema, validation and Pydantic response allowlists.
- [x] Implement public catalog, capability detail, public freelancer profile and Recruit Freelancer entry CTA.
- [x] Implement private portfolio image upload, rights manifest, watermark, consent expiry, revoke, takedown and purge retry.
- [x] Implement moderator queue, evidence inspection, protected preview, state-aware decisions and audit events.
- [x] Add ordered migration, RLS/grants, ownership constraints and pgTAP coverage.
- [x] Add backend Phase 04 unit/API contract tests and include Phase 04 pgTAP in CI workflow.
- [x] Add Phase 04 architecture, API, database, security, workflow, operations and audit documentation.
- [ ] Record final passing CI run against the final main commit.
- [ ] Hosted verification: not performed; requires separate authorization.
- [ ] Release/deployment: pending separate authorization; no staging or production action in Phase 04.

Known implementation limits: portfolio previews are still-image only; legal rights evidence is a reference plus Data Rights Manifest rather than a separate document vault; consent expiry is enforced on read without a scheduled worker; storage purge retries are moderator initiated. Full recruitment engine remains deferred.

Next phase: Phase 05 — Dataset Vendor Portal & Project Catalog. Do not begin before Phase 04 CI evidence is recorded.


## Phase 04 / Phase 05 reconciliation — 2026-11-30

This supersedes the unchecked Phase 04 item "Record final passing CI run against the final main commit" above and adds the missing Phase 05 closure entry.

- [x] Phase 04 exact-commit CI is recorded in `docs/engineering/PHASE_04_AUDIT.md` (implementation SHA `032c161924ba568088dafecbe8ce34595cf335e9`, run 46286234060, success).
- [x] Phase 05 exact-commit CI is recorded in `docs/engineering/PHASE_05_AUDIT.md` (SHA `24752b0e80709b73ed97adb45aed98bd02953879`, run 46292775388, success).
- [x] Phase 05 — Dataset Vendor Portal & Project Catalog: **ENGINEERING COMPLETE** on that evidence. Hosted migration/deployment remain release-pending (Phase 04 before Phase 05).
- [x] Post-closure defect found during Phase 06: Vendor invitations always failed at runtime because invitee role assignments are not readable under RLS. Fixed in Phase 06 (see `docs/engineering/PHASE_06_AUDIT.md` §4).


## Phase 06 execution record — Discovery, Matching & Screening (2026-11-30)

- [x] Re-read Master PRD v1.3 (identical to the uploaded final file), AGENTS.md, CONTRIBUTING.md, ADR-0001 and Phase 00–05 evidence; listed in-scope deliverables, exclusions and dependencies in `docs/engineering/PHASE_06_AUDIT.md`.
- [x] Price-free public search filters; price/rate/fee/budget/sort parameters rejected with 422.
- [x] Deterministic matching engine with hard eligibility, equipment/spec compatibility, availability/capacity, verified skills/qualification, documented immutable ranking policy v1 and bounded fairness exposure.
- [x] QA/self-dealing conflict checks and freelancer conflict declarations.
- [x] Shortlist with match snapshots, non-binding screening invitations, screening outcomes.
- [x] Exit: Vendor creates a recruitment request (draft/canceled only; Phase 07 owns the rest of the lifecycle).
- [x] Ordered idempotent migration, RLS, grants, guarded SECURITY DEFINER functions and 39-assertion pgTAP suite wired into CI.
- [x] FastAPI domain, 30 backend tests, Web PWA screens in the existing visual language, typed contracts, documentation.
- [x] Local checks: Ruff, compileall, pytest 132, migration validation, all 8 pgTAP suites, 33/33 API end-to-end checks, ESLint, tsc, Next.js build, responsive screenshots (PostgreSQL 16 shim; Supabase images unavailable locally).
- [x] Main-only direct commit; no branch PR, staging, deployment, hosted mutation, real-user test or transaction.
- [x] Exact-commit CI: run #886 failed (Phase 06 pgTAP, auth schema usage); fixed in `49ae28e`; run #887 (46412640555) passed all five jobs including Phase 06 pgTAP 39/39.

Phase 06 status: **ENGINEERING COMPLETE** (2026-11-30). Hosted release pending. Next phase: Phase 07 — Negotiation, Work Order & Contract Engine (not started).


## Phase 07 execution record — Negotiation, Work Order & Contract Engine, fail-closed (2026-11-30)
- [x] Owner instruction: Phase 07 with a fail-closed approach, remediation of Phase 00–06, Expo foundation under a recorded revision (ADR-0002).
- [x] Phase 00–06 audit: fixture business data and simulated actions removed from production paths; workspace, admin and ops surfaces mapped to FastAPI or explicit phase notices; PRD routes fixed; freelancer applications API added (see `PHASE_07_AUDIT.md` §3–4).
- [x] Phase 07 schema, fail-closed funding gateway, offers/versions/negotiation, eligibility evidence, agreements, Work Orders, milestones, Change Requests, commission policy, idempotency.
- [x] Web PWA screens on PRD §4.1 routes; workspace shell integration.
- [x] Expo SDK 58 app foundation (`apps/mobile`) with CI typecheck and offline bundle.
- [x] Local checks: pytest 142, migration validation, 9 pgTAP suites, end-to-end 33/33 + 32/32, ESLint/tsc/Next build, mobile tsc + bundle.
- [x] Final commit `0e4260d` CI run 46417892122 passed all jobs.
- [x] Final-head CI: `e54e46f` run 46420532849 passed all six jobs (after fixing a mobile `npm ci` peer resolution failure in run 46419790498).

Phase 07 status: **ENGINEERING COMPLETE (fail-closed)**. Next phase: Phase 08 — Payment & Financial Ledger (not started).
- [ ] Binding offers in production — blocked by Phase 08 provider adapter and PRD §32 decisions (by design).
