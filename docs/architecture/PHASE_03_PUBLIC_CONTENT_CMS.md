# Phase 03 — Public Website & CMS Architecture

## Runtime path

Public website / Super Admin UI → typed TypeScript API client → same-origin Next.js BFF (`/api/v1/*`) → existing FastAPI modular monolith → Supabase PostgreSQL.

Featured image uploads pass through authenticated FastAPI, which validates and re-encodes image content before using the backend-only Supabase Storage service credential. The public bucket is read-only to browsers. The content API is registered in the existing `backend/app/main.py` under `/api/v1`; it is not a new service. Database access uses backend role `egvox_api`. Browser code does not query Supabase business tables.

## Domain boundary

- Content domain: `backend/domains/content/api/router.py`.
- Shared authorization and DB role boundary: `backend/shared/security.py`.
- Shared TypeScript contracts: `packages/api-contracts/index.ts`.
- API transport: `packages/api-client-ts/index.ts`.
- Public corporate UI remains under `apps/web/corporate-site/`.
- Marketplace preview components remain under `apps/web/marketplace/`.
- CMS controls integrate into existing `apps/admin/super-admin/`.
- Data Operations remains untouched.

Phase 03 manages editorial content and captures an initial enterprise inquiry only. It does not implement freelancer/vendor catalog CRUD, recruitment, CRM pipeline, payments, or production media submission. CMS editorial featured-image upload is in scope; business media workflows remain deferred.

## Publication lifecycle

Draft → published immediately or scheduled → published by backend once due → archived. Every mutation, media upload and automatic scheduled transition writes a content audit event. Public list/detail APIs expose only published and due records for a valid locale, falling back to the other published locale when a translation is missing. Public projections exclude privileged author and publication metadata.

## Public preview

No business inventory is seeded or fabricated. Project/freelancer catalog pages show honest empty states until approved real public records are available from their future domains. Direct detail routes for unpublished fixtures return 404.

## Locale and SEO

Public language selection supports `id` and `en`, updates URL locale query state and document language. Page/resource metadata uses published CMS fields when the API is configured; canonical, language alternates and Open Graph metadata are provided. Sitemap includes public routes and published CMS resources; robots excludes private areas. Server-side CMS retrieval requires `EGVOX_API_URL`.
