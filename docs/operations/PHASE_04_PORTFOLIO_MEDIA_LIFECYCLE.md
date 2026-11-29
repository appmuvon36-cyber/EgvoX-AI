# Phase 04 — Portfolio Media, Rights Vault & Lifecycle Operations

## Runtime topology

The lifecycle worker is a bounded backend module at `backend/workers/freelancer_lifecycle.py`. The existing FastAPI lifespan starts it as an asyncio task. It shares the existing backend runtime and existing Supabase project; it does not create a new service or database.

Each API replica may run a worker. Queue claims use PostgreSQL row locking with `FOR UPDATE SKIP LOCKED`, a 10-minute lease, a unique idempotency key, and an attempt counter. A crashed worker's lease can be reclaimed after expiry.

Required backend-only configuration:
- `DATABASE_URL`: private PostgreSQL connection role able to assume `egvox_worker`.
- `SUPABASE_URL`.
- `SUPABASE_SERVICE_ROLE_KEY`: backend-only Storage API credential.
- `LIFECYCLE_WORKER_ENABLED=true`.
- `LIFECYCLE_WORKER_POLL_SECONDS=3`.
- `LIFECYCLE_WORKER_LEASE_SECONDS=600`.

The existing backend runtime must contain `ffmpeg` and `ffprobe`. Debian/Ubuntu package: `ffmpeg`. Missing binaries or Storage credentials cause the worker task to stop and log a startup error; the API process does not silently claim that media jobs are being processed.

## Video media policy

- Accepted MIME/container types: MP4, QuickTime MOV and WebM.
- File size: 100 MiB maximum.
- Source duration: 120 seconds maximum.
- Source dimensions: maximum 7680×4320 and 16 megapixels.
- Accepted source video codecs: H.264, HEVC, VP9, VP8, AV1 and MPEG-4.
- Derivative: H.264/AAC MP4, maximum 30 seconds, width capped at 1280 px, 30 fps, fast-start metadata.
- Thumbnail: WebP extracted from the derivative.
- Watermark: EgvoX Portfolio Preview overlay on the video derivative; the image path retains the existing re-encoded watermarked preview.

Uploads are placed in a private quarantine prefix. HTTP 202 means only that quarantine upload and job enqueue succeeded. It does not mean transcoding or publication succeeded. Owner status exposes queued/processing/ready/failed/expired and a sanitized processing error. Moderator retry is available for failed jobs.

Original source objects remain private. Only a ready derivative with current consent, valid evidence, publication permission and approved moderation can be proxied by the public preview endpoint. Public video playback supports byte-range requests through FastAPI and the same-origin BFF. The raw object path and service-role credential are never returned.

## Rights evidence vault

Evidence documents are private PDF/JPEG/PNG, maximum 10 MiB. Every upload creates a new version per freelancer and evidence type and records SHA-256, MIME, size, uploader and timestamp. Review decisions record moderator identity, decision and reason. Owner and moderator downloads are proxied through the API with no-store headers and access audit events; no permanent signed URL is issued.

The asset's Data Rights Manifest stores distinct assertions:
- ownership basis and explicit ownership confirmation;
- consent confirmation and consent expiry;
- license identifier;
- permission to publish a portfolio preview;
- separate redistribution permission;
- separate commercial-use permission;
- AI training remains false and outside this phase;
- permitted purpose, restrictions, evidence document reference and preview expiry.

A document approval does not itself grant ownership, consent, redistribution or commercial rights. Public preview eligibility requires the asset-level assertions and an approved, unexpired, non-revoked, non-purged evidence document. Evidence is not a public asset or commercial dataset inventory.

## Expiry and purge lifecycle

The worker schedules consent expiry, preview expiry and evidence expiry jobs from PostgreSQL. The public API and public RLS independently check current expiry and evidence on every request, so a delayed or stopped worker cannot keep an expired preview public.

Expiry actions:
1. Set rights status to expired and moderation status to archived.
2. Mark media as expired and public eligibility false.
3. Append lifecycle audit event.
4. Set purge pending and enqueue private object removal after retention.

Retention defaults:
- Portfolio media: at least 30 days after revocation/expiry.
- Rights evidence: at least 365 days after revocation/expiry.
- Moderator legal hold blocks deletion until explicitly released.

Purge never accepts an object path from the browser. The worker loads resource ownership and stored object references from PostgreSQL, validates owner/resource path shape, checks rights status, retention, legal hold and evidence dependencies, then removes original and derivative objects through the private Storage API. Metadata and audit events remain after object purge.

Retry uses bounded exponential backoff from 5 seconds to 1 hour, maximum eight attempts by default. Exhausted jobs enter `dead_letter`. Expired leases can be reclaimed. Moderator controls can retry dead-letter jobs only after eligibility, retention and legal-hold checks. Hourly reconciliation checks that ready derivative objects still exist and requeues stale video processing where no active lease exists.

## Monitoring and recovery

Use authenticated Super Admin API/UI:
- Lifecycle queue and counts: `GET /api/v1/admin/freelancer/lifecycle-jobs`.
- Audit history: `GET /api/v1/admin/freelancer/lifecycle-events`.
- Retry dead-letter/retry job: `POST /api/v1/admin/freelancer/lifecycle-jobs/{job_id}/retry`.
- Place/release asset legal hold: `POST /api/v1/admin/freelancer/portfolio/{asset_id}/legal-hold`.
- Place/release evidence legal hold: `POST /api/v1/admin/freelancer/rights-documents/{document_id}/legal-hold`.

Investigate `last_error`, attempt count, resource state and legal hold before retry. Never delete objects manually by copying a client-provided path. Never approve an asset solely because the media derivative is ready.

## CI and release boundary

CI must apply ordered migrations to disposable local Supabase, run Phase 04 pgTAP suites, run Python/Ruff/compile checks, run synthetic FFmpeg transcode tests, and run frontend lint/typecheck/build and repository security scans.

No hosted migration, staging environment, production deployment, production smoke test, real-user test or transaction is included. Hosted verification remains unperformed. Release requires separate explicit authorization.
