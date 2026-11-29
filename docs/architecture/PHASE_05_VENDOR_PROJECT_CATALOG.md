# Phase 05 Architecture — Vendor Portal and Project Catalog

## Domain boundaries
The implementation extends the existing modular monolith:
- `domains.organizations`: authoritative organization identity, membership, role and authorization.
- `domains.vendor`: Vendor profile, KYB case orchestration, Project Catalog, application and invitation workflows.
- `domains.freelancer`: existing approved freelancer profile and published capability listing used as Phase 05 eligibility inputs.
- Existing Super Admin Control Plane: project and Vendor KYB moderation UI.
- Existing marketplace and workspace routes: public project browsing and Vendor dashboard.

No new service, repository, Supabase project, database, authentication provider, or direct browser database access is introduced.

## Core records
- `organizations`: canonical legal identity, registration details, verification status and catalog eligibility.
- `vendor_profiles`: Vendor operational description/capabilities and authorized representative membership reference.
- `verification_cases` / `verification_documents`: reused Phase 02 KYB lifecycle and private evidence.
- `project_listings`: current editable project and lifecycle.
- `project_listing_versions`: immutable specification snapshots with monotonically increasing version numbers.
- `project_moderation_events`: actor, decision, reason, internal notes and version reference.
- `project_applications`, `project_invitations`, `notifications`: basic Phase 05 interaction and notification lifecycle.

## Specification versioning
Create writes version 1. Every accepted edit creates a new immutable snapshot and increments `current_version`. An edit returns the project to draft/review; it does not rewrite an earlier snapshot. Publication records `published_version`. A project is public only while its current lifecycle is published/active, the published version exists, and its Vendor remains approved and eligible.

The JSON capture specification supports explicit requirement metadata (required/optional/not_applicable) for perspective, mounting, resolution, FPS, codec/container, orientation, duration, audio, stabilization, field of view, lighting, metadata, GPS, consent, bystander handling, redaction and delivery rules. Project-specific validation and acceptance criteria are persisted with each version.

## Trust boundaries
- Browser → Next.js same-origin BFF → FastAPI `/api/v1` → existing PostgreSQL.
- Public read endpoints use allowlisted response fields and public rate limits.
- Vendor writes require organization-scoped permissions.
- Moderation requires platform permission; active Vendor members cannot moderate their own Vendor KYB or projects.
- Private KYB evidence stays in the existing private verification Storage bucket.
