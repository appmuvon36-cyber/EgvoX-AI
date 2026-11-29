# Phase 04 Operations Runbook

## Configuration

The existing FastAPI runtime starts the freelancer lifecycle worker from its lifespan. Required server-only configuration when `LIFECYCLE_WORKER_ENABLED=true`:

- `DATABASE_URL` — private PostgreSQL runtime connection that can assume `egvox_api` and `egvox_worker`.
- `SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY` — required for private Storage operations (video upload/transcode, evidence documents, purge and reconciliation); service-role credentials remain backend-only.
- `LIFECYCLE_WORKER_ENABLED=true`.
- `LIFECYCLE_WORKER_POLL_SECONDS=3`.
- `LIFECYCLE_WORKER_LEASE_SECONDS=600`.
- `ffmpeg` and `ffprobe` installed in the existing backend runtime for video-transcode jobs. Their absence must not prevent database-only expiry processing; video jobs will retry/dead-letter with an explicit dependency error until the binaries are available.

No new worker service, database, repository or Supabase project is created. Multiple API replicas may run workers concurrently; PostgreSQL leases and `SKIP LOCKED` coordinate job claims.

## Core workflows

- Freelancer profiles, skills, capability listings and Super Admin moderation remain in the existing FastAPI domains.
- Images continue through the existing re-encode and watermark path.
- Video is quarantined privately and returns HTTP 202; a durable job transcodes H.264/AAC MP4 and a WebP thumbnail. The original remains private.
- Rights evidence documents are versioned, checksummed, privately stored and moderator-reviewed.
- Public preview requires a ready derivative, approved asset moderation, active consent, current preview expiry, explicit publish permission and approved/unexpired evidence.
- Public request-time authorization and RLS enforce expiry independently of the worker.

## Lifecycle operations

See [Portfolio Media, Rights Vault & Lifecycle Runbook](PHASE_04_PORTFOLIO_MEDIA_LIFECYCLE.md) for:
- media size/duration/codec policy and FFmpeg processing;
- evidence document vault and Data Rights Manifest;
- scheduled consent/preview/evidence expiry;
- retention, legal hold and storage purge rules;
- durable leases, retries, dead-letter and reconciliation;
- Super Admin queue monitoring and manual recovery.

## Validation

CI applies migrations only to disposable local Supabase and runs Phase 04 freelancer plus portfolio lifecycle pgTAP tests. Backend unit tests include synthetic FFmpeg fixtures. Frontend lint, TypeScript and production build plus repository security scans remain required.

## Release boundary

No hosted Supabase migration, staging deployment, production deployment, production smoke test, real-user test or transaction is authorized. Hosted verification remains unperformed; release is pending separate explicit authorization.
