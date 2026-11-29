# Phase 04 Security — Portfolio Media & Rights Evidence

## Authentication and authorization

All profile, listing, media, evidence and moderation business operations pass through FastAPI `/api/v1`. Supabase Auth identity is resolved server-side. Role and ownership are not accepted from frontend metadata. Freelancer mutations are scoped to the authenticated user; moderator actions require backend permission checks.

## Media upload and preview

- Image upload is bounded, MIME/signature checked, re-encoded and watermarked.
- Video upload is bounded to 100 MiB, accepts only MP4/MOV/WebM MIME with matching container signature, and enters a private quarantine prefix.
- Worker ffprobe validation restricts codecs, source duration to 120 seconds, dimensions to 7680×4320 and 16 megapixels.
- Video derivative is H.264/AAC MP4, at most 30 seconds, width capped at 1280 px, with watermark and WebP thumbnail.
- Original video remains private. Public preview reads only the derivative; range requests are proxied through FastAPI/BFF.
- Server-side generated object paths are loaded from database, checked against owner/resource identity and never trusted from request payloads.

## Rights and evidence

Ownership, consent, license, permission to publish preview, redistribution and commercial-use permissions are separate fields. AI training permission remains false and outside this phase. A versioned, SHA-256 checked evidence document must be approved and unexpired before media upload/publication. Evidence bucket is private. Owner/moderator downloads are authorized API proxies with no-store headers and access audit. No permanent signed URL is issued.

## Public eligibility

Every public preview request and public RLS check requires:
- published listing and approved freelancer profile;
- approved portfolio moderation and active rights;
- ready media derivative;
- explicit ownership, consent and preview-publication permission;
- unexpired consent and preview, and no effective scheduled takedown;
- approved, non-revoked, non-purged and unexpired rights evidence.

A delayed worker cannot make an expired or revoked asset public.

## Worker and purge safety

Worker role is NOLOGIN and subject to RLS. Queue claims use row locks with SKIP LOCKED and a bounded lease. Jobs are idempotent, retryable with bounded exponential backoff, audited and dead-lettered after the maximum attempts. Worker does not accept object paths from the client. Purge checks resource ownership, rights state, retention, asset and associated evidence legal holds, and active evidence dependencies. Deletion is idempotent; a retry after an object has already disappeared is safe.

Legal hold can be placed/released by authorized moderators. Manual retry is permission-checked and revalidates eligibility, retention and legal hold. Reconciliation checks original/derivative object existence and evidence object existence; missing evidence is rejected and dependent public media is blocked.

## Secrets and release

`SUPABASE_SERVICE_ROLE_KEY` is backend-only and never passed to the browser. The lifecycle worker uses the existing private PostgreSQL connection and existing Supabase Storage. No hosted migration, staging, production deployment, smoke test or real-user test was performed. Release remains pending separate authorization.
