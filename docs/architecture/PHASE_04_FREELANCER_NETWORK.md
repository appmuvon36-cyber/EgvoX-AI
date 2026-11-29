# Phase 04 Architecture — Freelancer Network

## Runtime placement

The feature remains inside the existing monorepo and modular monolith:

- `apps/web/workspace`: freelancer-owned profile, skills, listing and portfolio management.
- `apps/web/marketplace`: public catalog, capability detail, public freelancer profile and Recruit Freelancer CTA.
- `apps/admin/super-admin`: moderation queue and decisions.
- `backend/domains/freelancer/api/common.py`: shared Pydantic contracts, role allowlists and lifecycle/authorization helpers.
- `backend/domains/freelancer/api/profiles.py`: freelancer profile and skill lifecycle.
- `backend/domains/freelancer/api/capabilities.py`: listing CRUD, skill association and public catalog.
- `backend/domains/freelancer/api/portfolio.py`: private media, rights/consent and preview access.
- `backend/domains/freelancer/api/moderation.py`: profile, listing, portfolio, skill and qualification moderation.
- `backend/domains/freelancer/api/router.py`: composition root for the bounded routers.
- `backend/shared`: actor authorization, request context and rate limiting.
- `packages/api-contracts`: shared TypeScript request/response contracts.
- `supabase/migrations`: Phase 04 schema, constraints, RLS, permissions and Storage bucket.

FastAPI is the only business-operation boundary. The browser calls the existing typed API client/BFF and does not write freelancer business records directly to Supabase.

## Domain model

- `freelancer_profiles`: one profile per Auth user; public identity, coverage, experience, capacity, availability, SLA, service scope and profile lifecycle.
- `freelancer_profile_roles`: one or more assigned persona profiles; role-specific details and qualification status.
- `freelancer_skills`: user-owned skill records and verification status.
- `service_listings`: capability listing owned by a freelancer and tied to an existing profile role.
- `service_listing_skills`: listing-to-skill associations; backend validates that each skill belongs to the listing owner.
- `portfolio_assets`: listing-linked private source and watermarked preview, rights evidence reference, Data Rights Manifest, consent, expiry and purge state.
- `freelancer_moderation_events`: append-only decision and lifecycle audit.

Composite foreign keys ensure a listing role exists on the same freelancer profile and a portfolio asset references a listing owned by the same freelancer.

## Lifecycle

Profile: `draft → submitted → under_review → approved`; moderation may request revision, suspend or archive.

Listing: `draft → submitted → under_review → approved → published`; revision, rejection, suspension and archive paths are explicit. Publication is blocked until the owner profile is approved.

Portfolio: `pending → under_review → approved`; revision, rejection, suspension, archive and takedown paths are explicit. Public access additionally requires active, unexpired consent and a published associated listing.

Skill: `pending → verified | rejected`. Role qualification is independently marked `unverified | pending | verified | rejected` by authorized moderation.

## Public read model

The public service catalog and detail endpoints use explicit Pydantic DTOs. Role-specific technical details are projected through allowlists. Public skills are verified-only. The public listing query is ordered by publication time; there is no price field, price filter, price sort, bidding, public offer or price-based ranking.

Public eligibility requires both `service_listings.status='published'` and `freelancer_profiles.profile_status='approved'`. RLS applies the same condition to public listing, role qualification, skill association and portfolio reads.

## Portfolio data flow

1. Freelancer selects an owned capability listing and submits a rights declaration.
2. FastAPI validates ownership, consent, license, permitted purpose, evidence reference and optional expiry.
3. FastAPI decodes and re-encodes the image, strips metadata and creates a watermarked preview.
4. Both source and preview are stored in the private `egvox-freelancer-portfolio` bucket using server-only Storage credentials.
5. Moderators inspect rights evidence and a protected watermarked preview.
6. Public preview access is served only after moderation approval and publication eligibility.
7. Revoke, takedown or expiry blocks public access. Revoke/takedown also attempts private object purge; a failed purge is persisted for retry.

## Phase boundaries

The Recruit Freelancer CTA opens the authenticated workspace entry only. It does not create a recruitment request. No vendor project catalog, recruitment offer, agreement, payment, ledger, work order or execution engine is added here.
