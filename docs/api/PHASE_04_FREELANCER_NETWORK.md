# Phase 04 API — Freelancer Network, Portfolio Media & Rights Vault

All routes are under `/api/v1`. Business operations use FastAPI and the typed API client. Storage paths and signed URLs are not returned.

## Freelancer profile and capability

- `GET/PUT /freelancer/profile`
- `GET/POST/DELETE /freelancer/profile/roles`
- `GET/POST/PATCH/DELETE /freelancer/skills`
- `GET/POST/PATCH/DELETE /freelancer/services`
- `POST /freelancer/services/{listing_id}/submit`
- `GET /freelancer/portfolio`

Role-specific profile fields are allowlisted. QA Specialist requires a conflict-of-interest declaration. Moderator verification is separate from freelancer-provided claims.

## Portfolio media

- `POST /freelancer/portfolio` — image upload; validates, re-encodes and watermarks image. Requires an approved rights evidence document.
- `POST /freelancer/portfolio/video` — multipart video upload with rights JSON; returns HTTP 202 after private quarantine and durable transcode enqueue.
- `GET /freelancer/portfolio/{asset_id}/processing` — owner-only processing status, metadata and sanitized error.
- `DELETE /freelancer/portfolio/{asset_id}` — immediate public takedown by revocation; schedules private purge after retention.
- `POST /freelancer/portfolio/{asset_id}/schedule-takedown` — schedule a future takedown; send `scheduled_at: null` to cancel.
- `GET /public/freelancers/portfolio/{asset_id}/preview` — only ready, approved, rights-valid derivative; supports byte ranges.
- `GET /public/freelancers/portfolio/{asset_id}/thumbnail` — eligible video thumbnail.
- `GET /admin/freelancer/portfolio/{asset_id}/preview` — moderator-only derivative preview.
- `POST /admin/freelancer/portfolio/{asset_id}/retry-transcode` — moderator recovery.
- `POST /admin/freelancer/portfolio/{asset_id}/retry-purge` — moderator purge recovery.
- `POST /admin/freelancer/portfolio/{asset_id}/legal-hold` — place/release asset legal hold.

Video request rights JSON requires `listing_id`, `evidence_document_id`, ownership basis, explicit ownership and consent confirmation, explicit preview permission and license identifier. Redistribution and commercial-use permissions are independent booleans. AI training remains false and outside Phase 04.

## Rights evidence vault

- `POST /freelancer/portfolio/rights-documents?evidence_type=ownership|consent|license|release|authorization|other` — PDF/JPEG/PNG up to 10 MiB.
- `GET /freelancer/portfolio/rights-documents` — owner metadata and versions.
- `GET /freelancer/portfolio/rights-documents/{document_id}/download` — owner-authorized private download; add `?inline=true` for sandboxed private preview.
- `DELETE /freelancer/portfolio/rights-documents/{document_id}` — revoke; blocks dependent public media immediately and schedules retention-aware purge.
- `GET /admin/freelancer/rights-documents` — moderation queue.
- `GET /admin/freelancer/rights-documents/{document_id}/download` — moderator-authorized private proxy and audit.
- `POST /admin/freelancer/rights-documents/{document_id}/review` — approve, reject or request revision.
- `POST /admin/freelancer/rights-documents/{document_id}/legal-hold` — place/release evidence legal hold.

No permanent signed URLs are issued. Evidence downloads are streamed through the API with private no-store headers.

## Lifecycle operations

- `GET /admin/freelancer/lifecycle-jobs` — counts, attempts, leases, last error and dead-letter visibility.
- `GET /admin/freelancer/lifecycle-events` — append-only lifecycle audit.
- `POST /admin/freelancer/lifecycle-jobs/{job_id}/retry` — moderator retry after eligibility, retention and legal-hold checks.

## Public response allowlist

Public capability DTO includes only capability/profile fields and approved preview identifiers, media kind and same-origin preview/thumbnail endpoints. It excludes original media, Storage paths, evidence documents, private rights metadata, moderation notes and all commercial pricing fields.
