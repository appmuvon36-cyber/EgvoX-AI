# Phase 04 — Engineering Audit & Delivery Record

## Scope and baseline

Phase 04 implements the Freelancer Network and Service Catalog for the existing EgvoX AI monorepo. The audit baseline was the current `main` branch and the canonical `MASTER_PRD.md` v1.3, together with `AGENTS.md`, `CONTRIBUTING.md`, Phase 00–03 engineering records, existing identity/organization/content domains, Supabase policies, FastAPI dependency boundaries, frontend API client, and Super Admin portal.

The implementation reuses the Phase 02 identity/authentication boundary, Phase 03 public API/BFF conventions, existing FastAPI modular monolith, existing Supabase project, existing Storage service credentials, existing Super Admin shell, and existing UI tokens. No new repository, database, Supabase project, application, or service was created.

## Implemented

- Freelancer persona profiles for Video Contributor, Data Annotator, and QA Specialist, including multi-role profiles, role-specific capability details, capacity, availability, coverage, SLA, scope and exclusions.
- Freelancer-owned skill registry with pending/verified/rejected lifecycle and per-skill moderation.
- Capability listing create/read/update/archive, skill association, role eligibility, submission, moderation, approval and publication.
- Public catalog, capability detail, public freelancer profile, qualification indicators and Recruit Freelancer entry CTA.
- Private portfolio asset upload, rights declaration, Data Rights Manifest, watermarking, anonymized preview metadata, consent expiry, revoke/takedown, private object purge and purge retry.
- Super Admin moderation for profile, listing, portfolio, skill and role qualification.
- Typed Pydantic public response DTOs and shared TypeScript API contracts.
- Public API allowlisting, no-commercial-field schema, text-level commercial term rejection, pagination, HMAC IP rate limiting, request ID propagation and audit events.
- RLS, least-privilege grants, composite ownership foreign keys and private Storage bucket.
- Empty/error/retry states. Public catalog reads only live API data; no fallback business fixtures.

## Main implementation locations

- `backend/domains/freelancer/api/router.py`
- `backend/shared/security.py`
- `backend/app/main.py`
- `apps/web/workspace/FreelancerCapabilityManagementView.tsx`
- `apps/web/marketplace/FreelancerCatalogView.tsx`
- `apps/web/marketplace/FreelancerServiceDetailView.tsx`
- `apps/web/marketplace/FreelancerPublicProfileView.tsx`
- `apps/admin/super-admin/FreelancerModerationView.tsx`
- `apps/admin/super-admin/SuperAdminPortal.tsx`
- `packages/api-contracts/index.ts`
- `app/api/v1/[...path]/route.ts`
- `supabase/migrations/20261129000500_phase04_freelancer_network.sql`
- `backend/tests/test_phase04_freelancer_network.py`
- `supabase/tests/phase04_freelancer_network.test.sql`

## Security and data boundaries

Public capability responses are Pydantic allowlisted DTOs. They do not include owner IDs, email, internal review status, storage paths, rights evidence references, moderation notes, or commercial fields. Public skills are restricted to verified skills. Qualification status is exposed separately from user-submitted qualifications. Only published listings belonging to approved freelancer profiles are discoverable.

Portfolio originals remain in private Storage. The public route serves only an approved, watermarked WebP preview when the associated listing and profile are published/approved and consent is active and unexpired. Revoke and takedown block public access before attempting object purge. A failed purge is persisted for authorized retry.

## Verification status

The repository CI workflow now includes the Phase 04 backend test module and pgTAP migration/RLS suite, in addition to existing lint, type-check, build and security scans. The actual result must be recorded against the final `main` commit after CI completes; do not treat a triggered run as a passed run.

- Implemented: yes, in repository source.
- Locally verified: pending CI execution evidence.
- CI verified: pending final CI run.
- Hosted verified: not performed.
- Release pending: yes. No hosted migration, deployment, staging, production smoke test, real-user test or transaction was performed.

## Known scope limitations

1. Portfolio uploads currently accept still images only (JPEG/PNG/WebP), re-encoded as WebP. No video preview/transcoding is implemented; contributor video capability is described through profile/listing specifications and permitted still-image samples.
2. Rights evidence is persisted as a moderator-reviewable evidence reference plus the structured Data Rights Manifest; this phase does not implement a legal-document evidence repository.
3. Consent expiry is enforced on every public preview request. No scheduled expiry worker is introduced in this phase.
4. Storage purge failure is persisted as `storage_purge_pending` and can be retried by an authorized moderator; no background purge worker is added.
5. Recruit Freelancer is an authenticated entry CTA only. Private recruitment request, offers, negotiation, agreements, payments and work orders remain out of scope.
6. Hosted verification and release configuration remain pending separate authorization.

## Phase boundary

Phase 05 — Dataset Vendor Portal & Project Catalog — is the next phase. It has not been started by this delivery.
