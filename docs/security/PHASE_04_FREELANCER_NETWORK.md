# Phase 04 Security & Privacy

## Authentication and authorization

- Supabase Auth remains the identity source.
- Every workspace mutation uses the existing FastAPI actor dependency.
- Profile/listing/portfolio ownership is checked against the authenticated user on every mutation.
- Freelancer role IDs must be present in active Phase 02 persona assignments and profile-role records.
- Listing creation is restricted to an assigned, profile-configured role.
- Super Admin actions require the existing permission system; privileged platform roles inherit recent MFA enforcement.
- Frontend persona state is never used as authorization evidence.

## Permissions

- `freelancer.profile.read`, `freelancer.profile.write`
- `freelancer.listing.read`, `freelancer.listing.write`, `freelancer.listing.submit`
- `freelancer.portfolio.manage`
- `freelancer.moderation.read`, `freelancer.moderation.decide`

## BOLA/IDOR controls

- Owner-scoped SQL predicates are applied to profile, skill, listing and portfolio queries.
- Listing-to-persona and portfolio-to-listing ownership are enforced by composite foreign keys.
- Skill association is verified against the same owner before insert.
- Moderator queue/detail endpoints require moderation permissions.
- Public APIs expose only published/approved resources and allowlisted fields.
- API regression tests exercise owner-scoped profile/listing/portfolio access and backend permission enforcement for moderation.
- The shared public rate-limit cleanup runs while its pooled connection is still acquired; a regression test guards this connection lifecycle.

## Portfolio rights

The upload contract requires ownership basis, explicit consent, license identifier, permitted public-preview purpose, rights evidence reference, restriction notes, anonymization declaration and optional expiry. The Data Rights Manifest records owner, consent, license, permitted purpose, redistribution=false, AI-training=false, restrictions, evidence reference and expiry.

Original assets remain private. Public and moderator endpoints return only the watermarked WebP preview, never the source path or raw source object. Revoke/takedown updates database access state before object purge. Expired consent is rejected at read time. Failed purge is persisted and retriable.

## Public rate limiting and privacy

Public catalog/profile/detail/preview routes use HMAC-SHA256 over an action namespace and the request client's network address, stored only as a hash in the existing backend-only rate-limit table. Raw IP values are not stored. The existing `INQUIRY_RATE_LIMIT_SECRET` is reused; missing configuration fails closed with 503. Authenticated writes use the existing per-actor durable rate limiter. Responses carry request IDs.

## Commercial restrictions

- No commercial columns in capability listing storage.
- Pydantic DTOs explicitly allowlist public response fields.
- Pydantic validation rejects commercial field names and pricing language in profile/listing public text.
- No public price filter, price sort, bid or buy-now route.
- Private commercial offers remain outside Phase 04.

## Operational limitations

Image-only previews are supported. No video preview/transcoding, public legal evidence document upload, or scheduled expiry worker is implemented in this phase. No hosted settings, migration or deployment changes are made.
