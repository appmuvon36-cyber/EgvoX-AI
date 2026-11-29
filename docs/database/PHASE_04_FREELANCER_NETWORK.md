# Phase 04 Database — Portfolio Media, Rights Vault & Workers

## Ordered migration

`supabase/migrations/20261129000600_phase04_portfolio_media_rights_workers.sql`

The migration is ordered after the base freelancer network migration. It has not been applied to hosted Supabase.

## Portfolio asset extensions

Adds media kind and processing state, media version, preview MIME, thumbnail path, duration/dimensions/codecs, sanitized processing error, processed/quarantine timestamps, preview expiry, scheduled takedown, retention and legal hold. It adds separate ownership confirmation, permission to publish preview, redistribution permission, commercial-use permission and evidence document FK. Media MIME and size constraints allow image formats plus MP4/MOV/WebM, capped at 100 MiB.

Legacy portfolio rows default to image/ready at schema level but do not automatically receive ownership confirmation, publish-preview permission or approved evidence. They therefore do not become public solely because of the migration.

## New tables

- `rights_evidence_documents`: owner, evidence type, version, private object path, filename, MIME, size, SHA-256, moderation status/reason/reviewer, expiry, revocation, retention, legal hold, purge timestamp and audit timestamps.
- `portfolio_lifecycle_jobs`: durable job type/resource, unique idempotency key, JSON payload, status, attempt count/max, available time, lease owner/expiry, error and completion timestamps.
- `portfolio_lifecycle_events`: append-only lifecycle events with job/resource reference and structured details.

Portfolio assets reference one rights evidence document through an FK and partial unique index; a single evidence version cannot be silently reused across unrelated assets.

## RLS and grants

- Evidence documents, jobs and lifecycle events have RLS enabled.
- Browser `anon` and `authenticated` roles receive no direct rights-evidence or job-table access.
- `egvox_api` has owner/moderator-scoped evidence access and moderator queue visibility.
- `egvox_worker` is NOLOGIN, non-superuser and cannot bypass RLS. The private backend database role can assume it; its policies/grants cover only lifecycle jobs/events, portfolio lifecycle columns, evidence lifecycle columns and the metadata it must inspect.
- Public portfolio asset selection requires approved listing/profile, approved moderation, active rights/consent, explicit preview permission, ready derivative, unexpired preview/scheduled takedown and approved/unexpired evidence.

## Storage

- Existing `egvox-freelancer-portfolio` bucket remains private and is capped at 100 MiB. Server-generated prefixes separate quarantine, originals and derivatives.
- `egvox-freelancer-rights-evidence` is created private, capped at 10 MiB, and restricted to PDF/JPEG/PNG.
- No Storage path or service-role credential is returned to public or workspace clients.

## Retention defaults

- Portfolio media: at least 30 days after revocation, expiry or takedown.
- Rights evidence: at least 365 days after revocation or expiry.
- Legal hold blocks purge. Purge retains relational metadata and audit events.

The CI pgTAP suite validates tables, columns, RLS, worker role, grants, private bucket, size limit, evidence uniqueness and queue lease constraint using a disposable local Supabase database.
