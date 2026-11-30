# Phase 06 Operations and Release Notes

## Runtime configuration
No new environment variables, services, workers or Storage buckets. Uses the existing FastAPI runtime, BFF, Supabase Postgres/Auth and CI. Ranking policy v1 is seeded by the migration; a new policy is a new immutable version (migration), never an update.

## Status
- Implemented: yes. Locally verified: yes (see `docs/engineering/PHASE_06_AUDIT.md` §6; PostgreSQL 16 + pgTAP shim because Supabase images could not be pulled).
- CI verified: yes — commit `49ae28e`, run [46412640555](https://github.com/appmuvon36-cyber/EgvoX-AI/actions/runs/46412640555), success.
- Hosted verified: no. Release pending: yes.

## Release sequencing (separate authorization required)
1. Phase 04 migrations → 2. Phase 05 migration → 3. `20261130000200_phase06_discovery_matching_screening.sql` → 4. deploy the exact application commit → 5. authorized hosted verification. The Phase 05 invitation fix depends on the Phase 06 function, so Phase 05 and Phase 06 application code must be released together with both migrations.

## Rollback
Application rollback to the Phase 05 commit is safe after the migration (new tables are unused by Phase 05 code), except that Phase 05 invitations return to the pre-fix failing behaviour. Schema rollback would drop Phase 06 tables and data and requires an approved plan; do not drop tables holding business records without one.

No hosted migration, deployment, staging, production smoke test, real user or transaction was performed.
