# Phase 04 API Contract

Base path: `/api/v1`. All write operations require a valid Supabase Auth actor, permission checks and resource ownership checks. Public routes use a privacy-preserving HMAC/IP rate limit and bounded pagination.

## Freelancer workspace

| Method | Path | Purpose |
|---|---|---|
| GET | `/freelancer/profile` | Own profile, assigned roles, skills and available freelancer personas |
| PUT | `/freelancer/profile` | Create/update profile and role details |
| POST | `/freelancer/profile/submit` | Submit profile for moderation |
| GET | `/freelancer/skills` | Own skills |
| POST | `/freelancer/skills` | Add/update a skill; resets verification to pending |
| GET | `/freelancer/services` | Own capability listings and associated skill IDs |
| POST | `/freelancer/services` | Create a draft listing |
| PATCH | `/freelancer/services/{listing_id}` | Update an owned draft/revision listing |
| POST | `/freelancer/services/{listing_id}/submit` | Submit listing for moderation |
| POST | `/freelancer/services/{listing_id}/archive` | Archive owned listing |
| GET | `/freelancer/portfolio` | Own portfolio rights and moderation state |
| POST | `/freelancer/portfolio` | Upload private image sample and rights declaration |
| DELETE | `/freelancer/portfolio/{asset_id}` | Revoke consent, block public access and purge objects |

## Public discovery

| Method | Path | Purpose |
|---|---|---|
| GET | `/public/services?role=&category=&q=&limit=&offset=` | Published catalog, maximum page size 100 |
| GET | `/public/services/{slug}` | Published capability detail, verified skills and approved preview references |
| GET | `/public/freelancers/{username}` | Approved public freelancer profile and published services |
| GET | `/public/freelancers/portfolio/{asset_id}/preview` | Watermarked WebP preview only; active, unexpired consent required |

## Super Admin moderation

| Method | Path | Purpose |
|---|---|---|
| GET | `/admin/freelancer/moderation` | Queue filtered by resource type, status and role |
| POST | `/admin/freelancer/moderation/{resource_type}/{resource_id}` | Profile/listing/portfolio/skill decision |
| POST | `/admin/freelancer/profiles/{user_id}/roles/{role_id}/qualification` | Verify/reject/request revision for role qualification |
| GET | `/admin/freelancer/portfolio/{asset_id}/preview` | Authenticated moderator-only watermarked preview |
| POST | `/admin/freelancer/portfolio/{asset_id}/retry-purge` | Retry private object purge after revoke/takedown/archive |

## Public DTO rules

Public service endpoints return Pydantic allowlisted models. Internal owner IDs, email, moderation reasons, private evidence references, private storage paths, raw media, purge metadata and unlisted technical fields are excluded. Public skills are verified-only. Commercial keys and commercial text are rejected from public profile/listing content; public APIs do not accept price filters or sort fields.

## Errors

- `401/403`: missing actor or permission.
- `404`: resource absent or not owned/eligible for public read.
- `409`: invalid lifecycle transition, role mismatch, unapproved profile or active listing dependency.
- `410`: portfolio consent revoked or expired.
- `413/415`: image size/type/decoding rejected.
- `422`: DTO validation, forbidden commercial field or invalid request.
- `429`: rate limit exceeded; `Retry-After` is returned.
- `502/503`: private Storage configuration or upstream Storage failure.

Recruit Freelancer is an entry CTA only. It does not create a request or offer in Phase 04.
