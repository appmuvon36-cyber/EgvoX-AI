# Phase 03 — Content CMS & Enterprise Inquiry Database

## Migration

- `supabase/migrations/20261129000400_phase03_public_content_cms_inquiries.sql`
- Ordered after the four Phase 02 migrations.
- Intended for isolated local Supabase migration validation in CI. Hosted project `chbnaxhkklwudynedhki` was not mutated in Phase 03.
- Explicit transaction; no synthetic project/vendor/freelancer business records.

## Tables

| Table | Purpose | RLS |
|---|---|---|
| `public_content` | Bilingual editorial landing sections, FAQ and resources; slug/SEO/featured image/order/publication lifecycle | Enabled |
| `enterprise_inquiries` | Private partnership intake and status lifecycle | Enabled |
| `public_inquiry_rate_limits` | Fixed-window abuse counter keyed by HMAC digest of normalized business email | Enabled |
| `content_audit_events` | Immutable content, media and inquiry audit trail | Enabled |

Constraints cover supported content type/locale/status, slug format and uniqueness per type+slug+locale, content lengths, due publication timestamps, mandatory consent, inquiry lifecycle, and rate counter shape. Indexes support public ordering, due scheduled publication, inquiry queue and audit history.

## Database boundary

All four tables revoke access from PUBLIC, anon and authenticated roles. Only backend role `egvox_api` receives the minimum table grants. RLS further restricts:
- Public content reads to published/due rows, with scheduled-due rows visible only to the backend transition. Public API projections omit creator/updater IDs and publication workflow metadata; missing translations fall back to the other published locale.
- CMS writes to permission-gated backend operations.
- Inquiry insertion to the backend and explicit consent.
- Inquiry reads/updates to the corresponding server permission.
- Rate-limit and audit writes to the backend role only.

The migration provisions the `egvox-public-content` Supabase Storage bucket as public-read with a 4 MiB object limit and JPEG/PNG/WebP MIME allowlist. Only the backend service role uploads after image decode, dimension checks, EXIF orientation and metadata-stripping re-encode. Restrictive Storage object policies explicitly deny browser insert, update and delete for this bucket, even if broader policies are introduced later. The migration seeds editorial introduction and FAQ in Indonesian and English. Resource entries can be added through CMS.

The existing Supabase Storage bucket `egvox-public-content` is provisioned as public-read with a 4 MiB limit and JPEG/PNG/WebP allowlist. Three restrictive policies on `storage.objects` deny browser insert, update and delete even if broader policies are introduced later. Only the FastAPI service-role upload path writes media. These are editorial CMS rows, not business inventory, users, projects, vendors, freelancers, statistics or testimonials.

## Validation

`supabase/tests/phase03_content_cms.test.sql` adds 42 pgTAP assertions for tables, RLS, role grants, permissions and bilingual editorial seed. It is run after the existing Phase 02 suites by the repository CI workflow. No hosted migration was run and no production restore/smoke test was performed.
