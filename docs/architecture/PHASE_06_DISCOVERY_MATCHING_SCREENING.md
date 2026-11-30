# Phase 06 Architecture — Discovery, Matching & Screening

## Placement
A new bounded domain `domains.discovery` inside the existing FastAPI modular monolith, registered in `app/main.py`. It depends on `domains.organizations` (permissions/active organization), Phase 04 freelancer records and Phase 05 projects/applications. No new service, repository, database, Supabase project or queue. Browser → Next.js BFF → FastAPI → PostgreSQL (RLS as `egvox_api`).

## Matching engine (`domains/discovery/matching.py`)
Pure functions; inputs are a project, candidate rows, per-candidate signals, an immutable policy and an injected `now`. No AI, randomness, price or demographic input.

1. **Hard eligibility** (any failure excludes, reason codes are counted): active persona for the listing role; approved profile and published listing; not `unavailable`; conflicts (`project_creator`, `vendor_organization_member`, `declared_conflict`); QA requires verified qualification and no non-QA shortlist on the same project; non-QA candidates cannot already be the project's QA; project geography (`geography.countries`) must include the candidate country or coverage; every *required* capture/device requirement must be declared and matched (contributors).
2. **Scoring (policy v1 weights)**: capability match 25, specification compatibility (optional requirements) 15, verified skills 15, availability/capacity 15, SLA fit 5, profile completeness 5, accepted-work performance 10 (only above the minimum sample; otherwise excluded and renormalized), fairness exposure 10 (new listing ≤30 days and/or <3 platform shortlists). Score = 100 × Σ(wᵢ·vᵢ)/Σwᵢ over scored components.
3. **Ordering**: score descending, then SHA-256(project, freelancer, listing) — stable per project, independent of recency or ids.

Spec mapping (project → listing `technical_details`): perspective→`capture_perspective`, camera_mounting/mounting→`mounting`, resolution→`resolutions`, fps→`fps`, codec/container→`formats`, stabilization, field_of_view; device camera→`devices`/`camera`/`equipment_tools`; required audio→`audio_capability`. Requirements marked `not_applicable` or without a comparable `value` (e.g. min/max ranges) are not evaluated.

## Cross-tenant data access
A Vendor must not read other users' role assignments, memberships, conflict declarations or other Vendors' shortlists. The only cross-tenant read is `discovery_candidate_signals`, which returns minimal derived signals after a project-permission check. All other reads run under existing RLS.

## Phase 07 hand-off
`recruitment_requests` is created in `draft`. Phase 07 adds recruiter eligibility/funds checks, reservation, offers and the remaining lifecycle states by migration, reusing the candidate snapshots (score, policy version, published project version).
