# Phase 05 — Repository and Hosted Baseline Audit

Audit baseline: `main` at `07847c7a083a897e6274d7d20df1ba5c81a9f3f8` (2026-11-30, before Phase 05 changes).

## Canonical documents and governance
- Read `MASTER_PRD.md` v1.3, `AGENTS.md`, and `CONTRIBUTING.md` from the repository.
- Phase 02 organization/identity and verification implementation was inspected in backend routers, migrations, and tests.
- Phase 04 freelancer network/capability catalog, moderation, portfolio rights and media lifecycle code/migrations/tests were inspected.
- The implementation retains the existing monorepo and FastAPI modular monolith. No parallel identity, organization, KYB, moderation, database, Supabase project, or service is introduced.

## Existing reusable domains
- Identity and profiles: `backend/domains/identity`, Supabase Auth, `public.profiles`.
- Organization, membership, roles and invitations: `backend/domains/organizations`, `public.organizations`, `organization_members`, `roles`, `permissions`, `role_permissions`.
- Verification and evidence: `verification_cases`, `verification_documents`, private Storage bucket `verification-private`.
- Freelancer eligibility: Phase 04 `freelancer_profiles`, `freelancer_profile_roles`, `service_listings`.
- Audit: `public.audit_events` and `public.write_audit_event`.
- API client/BFF: `packages/api-client-ts`, `app/api/v1/[...path]/route.ts`.
- Super Admin: existing `apps/admin/super-admin`.

## Hosted Supabase read-only audit
- Project: `chbnaxhkklwudynedhki`, name Egvox DB, region `ap-southeast-1`, PostgreSQL 17, status ACTIVE_HEALTHY.
- Hosted migration ledger currently contains only `20261128000100_identity_organizations` and the three Phase 02 follow-up migrations `20261129000100`–`20261129000300`.
- Hosted public schema has the Phase 02 organization and verification tables. The private `verification-private` Storage bucket exists and allows PDF/JPEG/PNG with a 10 MiB limit.
- The Phase 03 and Phase 04 migrations present in Git are not recorded in the hosted migration ledger. This is a release dependency: Phase 05 applications and invitations query Phase 04 freelancer profile/listing tables. Hosted Phase 05 behavior cannot be declared verified until the authorized Phase 04 and Phase 05 migration sequence is applied.
- No hosted migration, data mutation, deployment, staging, or production smoke test was performed.
- Supabase security advisor baseline reports one RLS-enabled table without a policy (`identity_rate_limits`) and warnings for callable SECURITY DEFINER helpers. These are pre-existing Phase 02 findings and are not silently claimed as fixed by Phase 05.

## Phase 05 implementation decisions
- Vendor identity remains an organization of kind `vendor`; profile extensions live in `vendor_profiles`.
- KYB cases/documents reuse Phase 02 `verification_cases` and `verification_documents`; no duplicate evidence vault.
- Projects use `project_listings` and immutable `project_listing_versions`; moderation decisions and history are separate append-only events.
- Applications and invitations are deliberately basic and exclude pricing, private offers, negotiation, funding, contracts, Work Orders, payment and payout.
- Public endpoints use explicit DTO/select lists and require approved, currently eligible Vendor publication.
- Business browser CRUD remains routed through FastAPI and the typed same-origin API client.

## Verification result — exact Phase 05 commit
- Final implementation commit: `24752b0e80709b73ed97adb45aed98bd02953879`.
- GitHub Actions run: [46292775388](https://github.com/appmuvon36-cyber/EgvoX-AI/actions/runs/46292775388) — **success** on the exact commit.
- Frontend ESLint, TypeScript and Next.js production build: passed.
- Gitleaks, Semgrep and Trivy: passed.
- Disposable local Supabase startup and all repository migrations: passed.
- Phase 02 security/invitation/verification pgTAP, Phase 03 CMS pgTAP, Phase 04 freelancer/portfolio pgTAP and Phase 05 Vendor Project Catalog pgTAP: passed.
- Python static checks, isolated identity/invitation tests and static migration validation: passed.

## Remaining release gates
- Hosted Phase 03/04 migrations are not recorded in the target Supabase migration ledger. Phase 04 must be released before Phase 05 because Phase 05 application/invitation eligibility depends on Phase 04 freelancer tables.
- Apply Phase 04 and then Phase 05 migrations only under separately authorized release approval.
- Hosted API/database verification and deployment remain pending; neither was performed in this implementation.
