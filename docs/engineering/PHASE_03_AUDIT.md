# Phase 03 — Public Website & CMS Audit

**Date:** 2026-11-29  
**Repository:** `appmuvon36-cyber/EgvoX-AI`  
**Branch:** `main` (direct commits only)  
**Canonical scope:** `MASTER_PRD.md` v1.3, Phase 03  
**Status:** ENGINEERING COMPLETE — initial audit baseline retained below as historical evidence; final certification is in Section 9.

## 1. Governing requirements

Phase 03 deliverables:
- Public landing page sections.
- Multi-language content.
- SEO.
- FAQ and resources.
- CMS/admin controls.
- Project preview section.
- Freelancer preview section.
- Enterprise partnership form.

Exit criterion: a complete public website with functioning CTA and durable lead capture.

Phase boundary: do not implement Phase 04 Freelancer Network & Service Catalog, Phase 05 Dataset Vendor Project Catalog, enterprise CRM pipeline, recruitment, payments, media submission, or later business workflows. Public previews may only display actual approved/published records exposed through a public read API; no mock or seeded business data may appear in production.

## 2. Repository baseline inspected

- Root Next.js App Router and existing corporate/public shell remain the source of truth.
- `app/page.tsx` delegates to `apps/web/corporate-site/CorporateLandingView.tsx`.
- Existing header/footer and responsive design system are reusable; no replacement app or new service is needed.
- Existing localization dictionary supports Indonesian and English, while parts of the landing page and FAQ are hard-coded inline.
- Existing resource page is `app/resources/page.tsx`.
- Existing enterprise form route is `app/enterprise/partnership/page.tsx`, backed by `EnterprisePartnershipView`.
- Existing Super Admin control plane is `apps/admin/super-admin/SuperAdminPortal.tsx`; no dedicated CMS content-management module is present in its current navigation/modules.
- FastAPI currently registers Identity and Organizations routers only. No public content/CMS API domain or enterprise inquiry persistence API is present.
- Existing Supabase migration chain ends at `20261129000300_phase02_membership_rls_recursion_fix.sql`; no Phase 03 content/inquiry migration exists.
- Public metadata is currently global in `app/layout.tsx`; no sitemap/robots route was found in the repository tree at audit time.

## 3. Findings and required corrections

### P0 — Lead capture is not durable
The homepage and enterprise partnership form call `submitEnterpriseInquiry` from `useAppState`. This is client-side application state, not a FastAPI-backed persisted lead. The UI can display a submitted state without a durable server record. Replace this with a typed public FastAPI submission endpoint, server-side validation, consent capture, abuse/rate controls, and a truthful success/error state. Do not route this public inquiry into authenticated organization onboarding or create an organization automatically.

### P0 — Public previews use fabricated business records
`CorporateLandingView` imports static `PROJECT_LISTINGS` and `FREELANCER_SERVICES`; `lib/catalog-data.ts` contains synthetic vendors, projects, people, ratings, counts, deadlines, budgets and service listings. These must not be shown as real public inventory. Until actual approved public records are available from their later-phase domains, render an honest empty/preview state with clear links/CTAs. Do not build Phase 04/05 catalog CRUD in Phase 03 to work around the dependency.

### P1 — CMS is absent
No CMS content schema, FastAPI content API, publish/draft workflow, or Super Admin CMS interface was found. Implement a bounded content-management capability for public pages, FAQ and resources only. Require Super Admin authorization on every write/publish action, immutable audit evidence, safe content validation and draft/published separation. Public clients must never write directly to Supabase.

### P1 — Localization is partial
Indonesian and English dictionaries exist, but significant public landing/FAQ/resource copy remains inline. Consolidate public-managed copy into locale-aware content contracts and ensure missing translations fall back safely without rendering raw keys or fabricated content.

### P1 — SEO coverage is incomplete
Global metadata exists, but route-specific metadata, canonical/alternate language metadata, sitemap and robots behavior require implementation and validation. Metadata must not assert unsupported inventory counts, testimonials, customer logos or operational claims.

### P1 — Resource/support form behavior
The resource support form currently clears local state and displays a success toast without a durable support record. Phase 03 must not falsely represent an unsaved request as submitted. Either connect it to an explicitly scoped durable intake endpoint or present an honest mail/contact route without a success claim.

## 4. Implementation constraints

- Preserve existing public UI composition, design tokens, typography, brand assets and responsive behavior; only make changes needed to satisfy Phase 03 deliverables and remove false data/success.
- Use the existing FastAPI runtime and Supabase PostgreSQL. No new database, Firebase data source, backend service or direct browser Supabase CRUD.
- Add ordered SQL migrations and isolated local Supabase tests; never reset or mutate hosted production during this phase.
- Keep public read endpoints narrowly scoped to published content and approved public previews. Keep CMS mutations Super Admin-only with recent MFA and explicit permissions.
- Do not create staging, deploy, run real-user tests or perform production smoke/transactions.
- Keep all changes directly on `main`; no branch or implementation PR.

## 5. Phase 03 work sequence

1. Establish typed public content and enterprise inquiry contracts, schema/migration and FastAPI endpoints.
2. Add isolated database/RLS/permission tests and backend validation/rate controls.
3. Add Super Admin CMS draft/edit/publish controls with audit history.
4. Integrate landing, FAQ, resources and enterprise lead form through typed FastAPI APIs.
5. Remove static mock project/freelancer/vendor business records from production public previews; show only approved API data or honest empty states.
6. Complete multilingual content fallback, route metadata, canonical/alternate links, sitemap and robots.
7. Run exact-main CI (backend tests, local Supabase migrations/pgTAP, frontend lint/typecheck/build, security scans), document results and verify Phase 03 exit criteria.

## 6. Initial baseline disposition

- Phase 03 has started.
- No Phase 03 application code, schema or hosted Supabase changes have been made in this audit step.
- Highest-priority blockers are false local-only lead submission and synthetic public catalog previews.
- CMS/API/schema implementation is required before Phase 03 can be called complete.


---

## 7. Implementation progress and evidence reconciliation — 2026-11-29

The following records supersede the initial baseline findings above where implementation has since been committed. The original findings remain as the audit history.

### Implemented on main

- Ordered migration `20261129000400_phase03_public_content_cms_inquiries.sql` adds `public_content`, `enterprise_inquiries`, `public_inquiry_rate_limits`, and `content_audit_events`, with constraints, indexes, RLS, backend-only grants, content/inquiry permissions and bilingual editorial seed. This is a local/CI migration artifact only; hosted Supabase was not changed.
- FastAPI content router is registered in the existing application and provides public published content list/detail, CMS list/create/update/publish/schedule/archive, and enterprise inquiry create/list/status update endpoints.
- Content contracts enforce `id`/`en`, content types, slug and field lengths; the public inquiry contract validates consent, email, phone, source and required business context.
- CMS actions check server-issued permissions on every operation. Platform-role actions inherit recent MFA enforcement from Phase 02. Content and inquiry actions write audit events.
- Enterprise intake persists before returning HTTP 201. It checks configured Origin, honeypot, IP-digest hourly rate limit and stores no raw IP/user-agent.
- Super Admin has a CMS & Inquiries navigation module using the existing shell and typed API client.
- Landing page and enterprise partnership form use FastAPI rather than local-only inquiry submission. Public FAQ, landing editorial sections and resources retrieve published locale-specific CMS content.
- Synthetic project/freelancer previews and unsupported public operational statistics were removed from public paths. Unapproved listing detail paths return 404 and catalog pages show honest empty states.
- Resource detail, sitemap, robots, canonical, language alternates and Open Graph metadata routes were added. Locale selector synchronizes URL query state and document language.
- New focused backend contract/static security tests and a 23-assertion Phase 03 pgTAP suite were added to CI.

### Migration and data impact

Migration adds four tables: `public.public_content`, `public.enterprise_inquiries`, `public.public_inquiry_rate_limits`, and `public.content_audit_events`. It adds seven permission records and Super Admin role-permission links. Seeded rows are editorial content only (landing intro, FAQ and enterprise guide in Indonesian and English); no business inventory, profile, vendor, project, freelancer, rating, availability or transaction fixtures are created.

### Current verification state

- **Implemented:** Phase 03 files and direct commits exist on `main`.
- **Locally Verified:** not independently run in this agent session; CI disposable local Supabase and backend/frontend jobs are the required evidence.
- **CI Verified:** GitHub Actions run #560 passed on exact main implementation commit `44141fb210a845cd9389c73df9f268bab1fb489e`. All five required jobs succeeded: backend + isolated Supabase migration checks, frontend lint/typecheck/build, Semgrep, Trivy and Gitleaks.
- **Hosted Verified:** not performed; hosted Supabase was not mutated.
- **Release Pending:** `EGVOX_API_URL`, FastAPI `PUBLIC_WEB_URL`, backend-only `SUPABASE_SERVICE_ROLE_KEY`, dedicated `INQUIRY_RATE_LIMIT_SECRET`, hosted migration authorization and approved domain/SEO settings require separate release preparation. Inquiry rate limiting is HMAC-keyed by normalized business email, not proxy IP. No deployment or production smoke test was performed.

### Known scope boundaries

- No public project or freelancer records are shown until real records are approved by their future domains. This is intentional and does not implement Phase 04/05 catalog workflows.
- Scheduled publication is processed on a public content read when the scheduled timestamp is due; exact-time publication without traffic would require a later separately scoped scheduler.
- CMS featured-image upload is implemented through the existing FastAPI service and Supabase Storage. Raw production media submission, video collection and project delivery remain out of scope.
- No enterprise CRM pipeline, quote/contract, recruitment, payment, raw production media submission or later-phase workflow is implemented.

### Phase status

**Historical status only.** Final certification and current status are recorded in Section 9 below.


---

## 8. Implementation hardening continuation — 2026-11-29

This section supersedes outdated statements in Section 7 where later direct commits expanded and hardened the Phase 03 implementation.

### Additional implemented changes

- CMS featured-image upload is now integrated into the existing Super Admin editor. The new POST /api/v1/admin/content/media endpoint requires the dedicated server-issued content.media.upload permission and recent MFA inherited from Phase 02 platform authorization.
- Migration provisions the existing Supabase project's egvox-public-content public-read bucket with a 4 MiB object limit and JPEG/PNG/WebP MIME allowlist. Restrictive Storage object policies deny browser insert, update and delete for this bucket, even if broader policies are introduced later. FastAPI uses the backend-only Supabase service credential; no service key is exposed to Next.js.
- Image upload validates decoded file format, declared MIME agreement, byte size, pixel dimensions and animation; EXIF orientation is applied and metadata is stripped by re-encoding. SVG and animated media are rejected. Media upload events are added to the immutable content audit log.
- Inquiry rate limiting now uses an HMAC digest of normalized business email, avoiding the incorrect assumption that FastAPI sees the original visitor IP behind the same-origin Next.js BFF. A dedicated INQUIRY_RATE_LIMIT_SECRET is supported; a backend-only secret fallback is used when not set. Raw email/IP is not stored in the rate-limit table.
- Inquiry status transitions are forward-only and validated in the backend under row lock. closed is terminal; duplicate same-status updates are idempotent and no longer create duplicate audit transitions.
- Both public inquiry forms include honeypot fields. The enterprise success state no longer claims that an RFP pipeline or document tracking workspace is already available.
- CMS preview now includes image, summary, body and search-result metadata. Inquiry status controls show only permitted next states.
- The CMS convention uses the same slug for Indonesian and English translations so canonical and hreflang resource paths align; database uniqueness remains scoped to content type, slug and locale.
- Phase 03 migration now uses IF NOT EXISTS, recreates its named policies idempotently, and upserts the CMS Storage bucket.
- Locale-specific SEO metadata now also covers marketplace project and freelancer service catalog pages; dynamic resource sitemap entries include both language alternates. Canonical/Open Graph URLs derive from the configured site metadata base.
- Runtime environment examples document the canonical site URL and optional inquiry HMAC secret.

### Current migration footprint

The migration still adds four PostgreSQL tables:
- public.public_content
- public.enterprise_inquiries
- public.public_inquiry_rate_limits
- public.content_audit_events

It adds eight permission records, assigns them to the existing Super Admin platform role, and provisions one public-read Storage bucket. No new database, Supabase project, backend service, or application was created. No hosted migration was applied.

### Updated verification requirements

- Backend unit coverage now includes CMS field validation, inquiry consent, lifecycle transitions, HMAC key privacy/normalization, image decode/MIME/size validation, upload authorization and migration rerun assertions.
- Phase 03 pgTAP plan is 42 assertions, including RLS/grant checks, CMS media permission, public Storage bucket and immutable audit grant checks.
- The CI run on commit 21e9238de9c291963b8b022823826846acf6f358 passed ESLint, TypeScript, Semgrep, Trivy and Gitleaks, but Next.js production build failed because client components were missing use client directives. That issue was corrected in subsequent commits. The next CI run must validate the latest exact-main SHA; do not reuse the earlier partial result as final evidence.
- This was an intermediate verification snapshot. Final exact-main CI, migration, pgTAP and backend results are recorded in Section 9.

### Current operational and release boundaries

- Hosted Supabase remains unchanged during this continuation.
- The egvox-public-content bucket exists only as a migration artifact until the separately authorized hosted migration is applied.
- CMS image upload requires the existing backend-only SUPABASE_SERVICE_ROLE_KEY; production runtime configuration remains release-pending.
- Set INQUIRY_RATE_LIMIT_SECRET to a dedicated high-entropy secret for stable HMAC keys across credential rotation. If unset, the API falls back to a backend-only credential.
- No deployment, staging, production smoke test, real-user test, real transaction, or Phase 04 implementation has occurred.

Phase status: see the final ENGINEERING COMPLETE certification in Section 9.


---

## 9. Final engineering certification — 2026-11-29

**Phase 03 — Public Website, Content API, CMS & Enterprise Inquiry: ENGINEERING COMPLETE.**

### Exact implementation and CI evidence

- Implementation commit validated: `44141fb210a845cd9389c73df9f268bab1fb489e`
- GitHub Actions: [Run #560 — SUCCESS](https://github.com/appmuvon36-cyber/EgvoX-AI/actions/runs/46257339520)
- CI ran against the exact `main` head SHA. All five required jobs completed successfully:
  1. FastAPI tests and isolated Supabase migration checks.
  2. Frontend ESLint, TypeScript and Next.js production build.
  3. Semgrep source scan.
  4. Trivy dependency scan.
  5. Gitleaks secret scan.

### Verification detail

- **Database / locally verified in disposable CI Supabase:** all five ordered migrations applied successfully, including `20261129000400_phase03_public_content_cms_inquiries.sql`.
- **Phase 03 pgTAP:** 42/42 assertions passed. These cover Phase 03 table/RLS/grant controls, permission policies, private inquiry access, published content read boundary, immutable audit privileges, locale-scoped slug uniqueness, Storage RLS and restrictive browser-write denial.
- **Existing Phase 02 database suites:** identity/RLS, invitation delivery and verification idempotency suites all passed on the same disposable database.
- **Backend:** 56 tests passed; Ruff passed; Python compileall passed; static migration validator passed for 5 migration files.
- **Frontend:** ESLint passed, TypeScript passed and optimized Next.js production build passed (49/49 static pages generated).
- **Security:** Semgrep, Trivy and Gitleaks all passed.

### Delivered implementation

- FastAPI public content list/detail endpoints with published-only filtering, safe public DTO projection, locale fallback and stable pagination.
- Super Admin CMS create/edit/order/preview/publish/schedule/archive for landing sections, FAQ and resources.
- Backend permission checks, recent-MFA inheritance, immutable content/inquiry audit events and CMS media permission.
- Featured-image upload via FastAPI to the existing Supabase Storage project; JPEG/PNG/WebP validation, 4 MiB and 40-megapixel limits, re-encoding/metadata stripping, and restrictive browser write denial.
- Enterprise inquiry persistence and lifecycle, consent validation, origin check, honeypot, HMAC-based email rate limiting and truthful post-persistence confirmation.
- Public project/freelancer previews with no fabricated inventory, counts, ratings or availability; empty states explain that public catalogs are not yet available.
- Bilingual public content with locale fallback, localized metadata, canonical/hreflang URLs, Open Graph, dynamic sitemap and robots/noindex for private routes.
- Updated API, database, architecture, security, operations and engineering documentation.

### Migration footprint

Migration `20261129000400_phase03_public_content_cms_inquiries.sql` adds four PostgreSQL tables:
- `public.public_content`
- `public.enterprise_inquiries`
- `public.public_inquiry_rate_limits`
- `public.content_audit_events`

It registers eight permissions, assigns them to the existing Super Admin role and provisions the existing project's `egvox-public-content` Storage bucket. No new database, Supabase project, backend service, application or repository was created.

### Verification boundary and release-pending items

- **Implemented:** all in-scope Phase 03 code and integrations are committed.
- **Locally Verified:** disposable local Supabase migrations, RLS/pgTAP, backend tests, static migration checks and frontend build passed in CI.
- **CI Verified:** exact implementation SHA above; all five jobs passed.
- **Hosted Verified:** not performed. Hosted Supabase project `chbnaxhkklwudynedhki` was not mutated.
- **Release Pending:** apply the migration to hosted Supabase only under separate authorization; configure `EGVOX_API_URL`, `PUBLIC_WEB_URL`, `SUPABASE_SERVICE_ROLE_KEY`, `INQUIRY_RATE_LIMIT_SECRET`, and approved public domain/SEO settings. No staging, deployment, production smoke test, real-user test or live transaction was performed.

Scheduled publication is transitioned by the backend when public content is read after the due time. Exact-time publication during zero traffic would require a separately scoped scheduler. This does not block the Phase 03 engineering DoD. CMS editorial image upload is implemented; raw production video/media submission is a later workflow.

### Phase decision

**Phase 03 ENGINEERING COMPLETE.** No Product Owner Acceptance or Acceptance Owner approval is required. Hosted configuration and release validation remain separate operational work and do not reverse engineering completion.

**Next phase:** Phase 04 — Freelancer Network & Service Catalog. Phase 04 has not been started in this implementation.
