# Phase 03 — Public Content, CMS & Enterprise Inquiry API

Base prefix: `/api/v1`. All persistence is served by the existing FastAPI application and Supabase PostgreSQL. Browser calls use the same-origin Next.js BFF; public calls use a narrow allowlist. No browser Supabase Data API access is used.

## Public content

| Method | Endpoint | Purpose |
|---|---|---|
| GET | `/content?content_type=landing_section&locale=id&limit=100&offset=0` | Published content list; stable pagination supports complete sitemap generation |
| GET | `/content/{content_type}/{slug}?locale=en` | Published content detail |
 
Allowed content types are `landing_section`, `faq`, and `resource`; locales are `id` and `en`. The API returns only rows whose status is published and publication timestamp is due. If the requested locale is missing for a slug, the other published locale is returned as a safe fallback. Public responses omit status, schedule, creator and updater metadata. Scheduled rows are transitioned to published by the backend on public reads and audited. Draft and archived rows are never returned.

## CMS (authenticated Super Admin)

| Method | Endpoint | Permission |
|---|---|---|
| GET | `/admin/content` | `content.read` |
| POST | `/admin/content` | `content.create` |
| POST | `/admin/content/media` | `content.media.upload`; sanitized JPEG/PNG/WebP, max 4 MiB |

| POST | `/admin/content/media` | `content.media.upload` — sanitized JPEG/PNG/WebP, max 4 MiB |
| PATCH | `/admin/content/{id}` | `content.update` |
| POST | `/admin/content/{id}/publish` | `content.publish` |
| POST | `/admin/content/{id}/archive` | `content.archive` |
| GET | `/admin/enterprise-inquiries` | `enterprise.inquiry.read` |
| PATCH | `/admin/enterprise-inquiries/{id}` | `enterprise.inquiry.update` |

All admin endpoints require a verified actor, active profile, server-issued platform role/permission and recent MFA for platform privileged roles. Request models reject unknown fields. Slug conflicts within the same content type and locale return HTTP 409. Use the same slug for Indonesian and English translations to align alternate-language URLs. The browser cannot set publication status or actor identity in content create/update payloads.

## CMS featured media

Featured images are uploaded through the authenticated FastAPI endpoint. FastAPI validates the decoded image, declared MIME, byte size (4 MiB), pixel count (40 megapixels) and animation state, then re-encodes to strip metadata. SVG and animated files are rejected. The backend service credential writes to the existing Supabase Storage bucket `egvox-public-content`; the bucket is public-read but restrictive Storage RLS policies deny browser insert, update and delete. The endpoint records an immutable audit event.

## Enterprise inquiry

| Method | Endpoint | Purpose |
|---|---|---|
| POST | `/public/enterprise-inquiries` | Persist an inquiry; returns ID, submitted status and timestamp |

Required fields include company, country, business email, contact person/phone, domain category, estimated volume, requirement summary, explicit contact consent and locale. The backend validates fields, checks configured Origin, rejects a populated honeypot, limits each normalized business-email HMAC digest to five submissions per fixed hour, stores the inquiry and records an audit event. `INQUIRY_RATE_LIMIT_SECRET` is the preferred server-only HMAC pepper; a backend-only secret fallback is used if it is not set. The raw email is not stored in the rate-limit table. The public response contains no private inquiry fields. Status transitions are forward-only: submitted → reviewing/closed → contacted/qualified → closed; closed is terminal. Same-status updates are idempotent.

## Error behavior

Validation errors return 422; invalid origin returns 403; rate-limit rejection returns 429; slug conflict returns 409; unavailable BFF upstream returns 502/503. Frontend success is shown only after the backend returns 201.

## Operational configuration

- Next.js BFF and server metadata/sitemap fetch require `EGVOX_API_URL` pointing at the existing FastAPI service.
- FastAPI `PUBLIC_WEB_URL` must match the public website origin (default `https://egvox.ai`).
- `DATABASE_URL` must connect to the existing Supabase PostgreSQL project using the backend connection role. `SUPABASE_SERVICE_ROLE_KEY` is required only for backend Storage upload and must never be exposed to the browser. `INQUIRY_RATE_LIMIT_SECRET` is recommended to pepper email rate-limit digests; when omitted, a backend-only database/service secret is used.
- No hosted setting or production deployment was changed during Phase 03 implementation.
