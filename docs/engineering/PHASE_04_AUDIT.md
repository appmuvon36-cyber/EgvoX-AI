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

## Continuation implementation locations

- \`backend/domains/freelancer/api/portfolio_media.py\` — authenticated video quarantine upload and processing status.
- \`backend/domains/freelancer/api/rights_documents.py\` — private evidence upload, versioning, review, revoke and authorized download.
- \`backend/domains/freelancer/api/scheduled_lifecycle.py\` — scheduled portfolio takedown.
- \`backend/domains/freelancer/api/lifecycle_admin.py\` — moderator job queue, retries, legal holds and lifecycle audit.
- \`backend/workers/freelancer_lifecycle.py\` — video transcode, expiry, purge and Storage reconciliation worker.
- \`supabase/migrations/20261129000600_phase04_portfolio_media_rights_workers.sql\` — lifecycle schema, RLS, worker role/grants and private evidence bucket.
- \`supabase/tests/phase04_portfolio_lifecycle.test.sql\` and \`backend/tests/test_phase04_portfolio_lifecycle.py\` — migration/API invariants.
- \`backend/tests/test_freelancer_lifecycle_worker.py\` — worker lease/retry/path and synthetic FFmpeg checks.
- \`docs/operations/PHASE_04_PORTFOLIO_MEDIA_LIFECYCLE.md\` — media, rights, retention, recovery and release runbook.

## Main implementation locations

- `backend/domains/freelancer/api/common.py` — shared DTOs, role allowlists and lifecycle helpers.
- `backend/domains/freelancer/api/profiles.py` — profile and skill lifecycle API.
- `backend/domains/freelancer/api/capabilities.py` — capability listing and public catalog API.
- `backend/domains/freelancer/api/portfolio.py` — private portfolio, rights and preview API.
- `backend/domains/freelancer/api/moderation.py` — moderation and qualification API.
- `backend/domains/freelancer/api/router.py` — bounded router composition.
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
- `backend/tests/test_phase04_freelancer_network.py` — DTO, route, owner-scope, moderation-permission and rate-limit connection-scope tests.
- `supabase/tests/phase04_freelancer_network.test.sql`

## Security and data boundaries

Public capability responses are Pydantic allowlisted DTOs. They do not include owner IDs, email, internal review status, storage paths, rights evidence references, moderation notes, or commercial fields. Public skills are restricted to verified skills. Qualification status is exposed separately from user-submitted qualifications. Only published listings belonging to approved freelancer profiles are discoverable.

Portfolio originals remain in private Storage. The public route serves only an approved, watermarked WebP preview when the associated listing and profile are published/approved and consent is active and unexpired. Revoke and takedown block public access before attempting object purge. A failed purge is persisted for authorized retry.

## Phase 04 continuation — portfolio media, evidence vault and workers

Migration \`20261129000600_phase04_portfolio_media_rights_workers.sql\` extends the existing Phase 04 schema without creating another database or Supabase project.

- Video upload is FastAPI-authorized, MIME/container-signature checked, bounded to 100 MiB and stored in the private quarantine prefix. HTTP 202 means quarantine plus durable job enqueue only.
- The existing lifecycle worker validates video metadata using ffprobe, rejects unsupported codec/duration/dimensions/frame rate/audio channels, transcodes a maximum 30-second H.264/AAC MP4 derivative with a visible watermark, and generates a WebP thumbnail. The source remains private.
- Rights evidence documents are versioned per owner/type, SHA-256 checked, limited to PDF/JPEG/PNG and 10 MiB, stored in a separate private bucket, moderator-reviewed, revocable, expirable and downloadable only through owner/moderator-authorized FastAPI proxies.
- The structured Data Rights Manifest keeps ownership, consent, license, preview publication, redistribution and commercial-use assertions separate. Evidence approval alone does not set these permissions.
- PostgreSQL lifecycle jobs use unique idempotency keys, \`FOR UPDATE SKIP LOCKED\`, leases, bounded exponential retry, dead-letter state, manual moderator recovery and append-only lifecycle events.
- Consent, preview, scheduled takedown and evidence expiry are queued from PostgreSQL. Public preview API and RLS re-check expiry, rights, evidence, publication and derivative readiness on every request.
- Purge checks resource identity, server-stored object paths, retention, legal hold and evidence dependency. Reconciliation checks missing referenced objects and logs orphan object candidates; it does not delete unreferenced objects automatically.
- The worker runs within the existing FastAPI lifespan. FFmpeg/ffprobe are required only for video-transcode jobs; database-only expiry and purge processing must remain available if those binaries are absent.

## Verification status

Final implementation source verification:

- Implementation source SHA: \`032c161924ba568088dafecbe8ce34595cf335e9\`.
- GitHub Actions run: [#874 — EgvoX CI](https://github.com/appmuvon36-cyber/EgvoX-AI/actions/runs/46286234060).
- CI result: **success** on the exact implementation source SHA.
- Frontend: ESLint, TypeScript and Next.js production build passed.
- Security: Trivy dependency scan, Semgrep source scan and Gitleaks secret scan passed.
- Backend: Python static checks and backend test suite passed, including worker lease renewal/lost-ownership and FFmpeg cancellation coverage.
- Database: all ordered repository migrations applied to disposable local Supabase; Phase 02 security/invitation/verification pgTAP, Phase 03 CMS/inquiry pgTAP, Phase 04 freelancer network pgTAP and Phase 04 portfolio media/lifecycle pgTAP passed.
- Media: FFmpeg/ffprobe were installed in the CI job and the synthetic bounded video transcode + thumbnail test passed.
- Locally verified: no separate developer-local checkout/runtime execution is claimed; the disposable local Supabase and FFmpeg checks above were executed by CI.
- Hosted verified: no. No hosted Supabase migration, production Storage operation, deployment or production smoke test was performed.
- Release pending: yes. Hosted migration and production deployment require separate explicit authorization.

## Known boundaries and remaining operational prerequisites

1. The backend runtime must provide private \`DATABASE_URL\`, \`SUPABASE_URL\`, backend-only \`SUPABASE_SERVICE_ROLE_KEY\`, and FFmpeg/ffprobe for video jobs. The repository does not prove that the hosted runtime has these variables/binaries configured.
2. Worker execution is enabled by the existing FastAPI lifespan setting. Multiple API replicas coordinate through PostgreSQL job leases; deployment-level replica/resource configuration has not been hosted-verified.
3. Evidence moderation is a human review control. Automated code cannot infer the legal scope of a PDF/image; reviewers must validate the specific ownership/consent/license/permission claims represented by the manifest.
4. Reconciliation reports orphan candidates for moderator/operations review; it deliberately does not automatically delete objects without a verified database dependency/retention decision.
5. Recruit Freelancer remains an entry CTA. Recruitment requests, private offers, counteroffers, negotiation, agreements, fund reservation, payment and Work Orders remain out of scope for Phase 04.
6. Phase 05 — Dataset Vendor Portal & Project Catalog — has not been started.

## Phase boundary

Phase 05 — Dataset Vendor Portal & Project Catalog — is the next phase. It has not been started by this delivery.
