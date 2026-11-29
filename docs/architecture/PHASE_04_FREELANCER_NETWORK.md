# Phase 04 — Freelancer Network, Portfolio Media & Rights Lifecycle

## Domain boundaries

- `backend/domains/freelancer/api/common.py`: shared typed contracts, role allowlists and lifecycle helpers.
- `profiles.py`: contributor, annotator and QA specialist profile/skill operations.
- `capabilities.py`: capability listing CRUD, public catalog and public DTO projection.
- `portfolio.py`: image portfolio, consent revocation, private preview streaming and moderator preview.
- `portfolio_media.py`: quarantined video upload, processing status and moderator transcode retry.
- `rights_documents.py`: private evidence upload, versioning, review, access audit and revocation.
- `scheduled_lifecycle.py`: owner-scheduled future portfolio takedown.
- `lifecycle_admin.py`: queue observability, manual retry and legal-hold controls.
- `moderation.py`: Super Admin profile, listing, portfolio, skill and qualification decisions.
- `backend/workers/freelancer_lifecycle.py`: database-backed worker for transcode, expiry, purge and reconciliation.
- `backend/app/main.py`: starts the worker inside the existing FastAPI lifespan; no new service is created.

## Media lifecycle

Image uploads retain the existing image re-encode/watermark path. Video uploads are size- and signature-validated and stored in a private quarantine prefix. HTTP 202 indicates quarantine plus durable job enqueue only. The worker validates codecs, duration and dimensions with ffprobe, transcodes a maximum 30-second H.264/AAC MP4 preview, adds a visible watermark and generates a WebP thumbnail. The original stays private.

Object paths are generated server-side and never returned by the API. Public media is proxied by FastAPI with byte-range support for video. The same-origin BFF forwards Range and streams the upstream response body.

## Rights and consent lifecycle

Rights evidence is versioned and stored in a separate private bucket. The portfolio asset has a one-to-one FK to the evidence document. Data Rights Manifest stores ownership basis/confirmation, consent, license, purpose, publish-preview permission, redistribution permission, commercial-use permission, restrictions, evidence ID and expiries as separate assertions.

Evidence approval is not itself a grant of ownership, consent, redistribution or commercial use. Public eligibility requires an approved and unexpired evidence document plus explicit asset-level rights, active consent, approved moderation, ready derivative and published listing.

## Durable worker

The worker uses PostgreSQL jobs with unique idempotency keys, `FOR UPDATE SKIP LOCKED`, a 10-minute lease, eight attempts by default, bounded exponential backoff and dead-letter state. Expired leases are reclaimable. Jobs are transcode, consent expiry, portfolio/preview expiry, evidence expiry, storage purge and hourly storage reconciliation.

Expiry is enforced at request time and in RLS as well as by the worker. Worker delay cannot make expired or revoked media public. Purge loads object references from the database, validates owner/resource path, checks rights status, retention, legal hold and evidence dependency, then deletes private objects idempotently. Metadata and audit events remain.

## Storage and runtime

- `egvox-freelancer-portfolio`: private originals, quarantine, derivatives and thumbnails; maximum 100 MiB.
- `egvox-freelancer-rights-evidence`: private PDF/JPEG/PNG evidence; maximum 10 MiB.
- Existing FastAPI runtime runs the worker task; no new infrastructure service, repo, DB or Supabase project.
- Requires private `DATABASE_URL`, backend-only `SUPABASE_SERVICE_ROLE_KEY`, FFmpeg and ffprobe.

## Phase boundary

No recruitment request, private offer, negotiation, agreement, financial ledger, Work Order, AI, Vendor Project Catalog or Phase 05 implementation is included.
