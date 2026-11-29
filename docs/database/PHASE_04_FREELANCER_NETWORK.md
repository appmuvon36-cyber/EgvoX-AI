# Phase 04 Database & Storage

Migration: `20261129000500_phase04_freelancer_network.sql`.

## Tables

- `public.freelancer_profiles`
- `public.freelancer_profile_roles`
- `public.freelancer_skills`
- `public.service_listings`
- `public.service_listing_skills`
- `public.portfolio_assets`
- `public.freelancer_moderation_events`

The migration registers freelancer profile/listing/portfolio/moderation permissions and assigns them through the existing role-permission system. It does not create a new Supabase project or database.

## Integrity

- One profile per existing Auth user.
- Role profiles are unique by `(user_id, role_id)`.
- Listing role must exist on that freelancer's profile (`service_listing_persona_fk`).
- Listing identity is unique by `(id, freelancer_user_id)`.
- Portfolio listing must belong to the same freelancer (`portfolio_listing_owner_fk`).
- Portfolio listing association is mandatory.
- Listing skill associations are checked by FastAPI against the listing owner's skill records.
- Consent expiry is timezone-aware and future-dated when supplied.
- Redistribution and AI-training flags are database-constrained false.
- Audit events are append-only to the API role.

## RLS and grants

RLS is enabled for every Phase 04 table. Browser roles `anon` and `authenticated` have no direct freelancer business CRUD grants. The backend `egvox_api` role receives only the operations needed by FastAPI. Public read policies require published listing + approved profile; public skill and role-qualification policies are limited to verified/published records. Portfolio public reads additionally require approved moderation, active consent and unexpired consent.

## Storage

Bucket: `egvox-freelancer-portfolio`, private, JPEG/PNG/WebP source accepted by API, maximum upload size 8 MiB. FastAPI re-encodes source and preview to WebP, strips source metadata, and watermarks the preview. Browser object insert/update/delete policies are not created. Only FastAPI with server-only `SUPABASE_SERVICE_ROLE_KEY` writes, reads or purges objects.

`storage_purge_pending` persists failed cleanup so an authorized Super Admin can retry. Rights and audit metadata remain for traceability after object purge.

## Public commercial boundary

The listing table contains no public price, hourly rate, unit rate, price range or currency columns. Public DTOs are allowlisted and text validation rejects pricing terms. No price filters, price sorting or public bidding data are introduced.
