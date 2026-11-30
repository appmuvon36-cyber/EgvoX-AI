# Phase 06 Database Changes

Migration: `supabase/migrations/20261130000200_phase06_discovery_matching_screening.sql` (ordered, idempotent; re-run verified). Not applied to hosted Supabase.

## New tables
| Table | Purpose | Key integrity |
|---|---|---|
| `discovery_ranking_policies` | Versioned ranking weights/fairness config (seeded v1; configuration, not business data) | Immutable trigger; check forbids price/rate/budget/fee/cost/commission weights; `excluded_signals` must contain price, rate, budget, fee |
| `freelancer_conflict_declarations` | Freelancer conflict-of-interest declarations | Subject shape check; one active declaration per subject; withdrawn ⇔ `withdrawn_at` |
| `project_shortlist_entries` | Vendor shortlist with immutable match snapshot | Composite FK to `project_listings(id,organization_id)` and `service_listings(id,freelancer_user_id)`; unique per project+freelancer; score 0–100; status check |
| `screening_invitations` | Non-binding screening | `check(non_binding)`; disclaimer length; 1–10 questions; one pending per entry; guard trigger (immutable terms, pending→responded/declined/expired/revoked only, only the invitee responds) |
| `recruitment_requests` | Draft recruitment request | `status in ('draft','canceled')`; canceled ⇔ reason; FK to the published project version |
| `recruitment_request_candidates` | Candidates snapshot | Append-only for the API; one row per freelancer and per shortlist entry |

Index added: `service_listings_capability_tags_gin` (published listings).

## Functions and triggers
- `discovery_candidate_signals(uuid, uuid[])` — SECURITY DEFINER, `search_path` pinned, executable by `egvox_api` only. Requires `vendor.discovery.read`, `vendor.shortlist.manage` or `vendor.project.invite` on the project's organization; max 500 ids. Returns only active persona role ids, conflict reason codes, QA/non-QA overlap booleans and a shortlist exposure count.
- `write_discovery_audit_event(text,text,uuid,jsonb)` — SECURITY DEFINER allowlisted audit writer (Phase 06 actions only) that validates actor, permission and target before writing `audit_events`.
- `guard_screening_invitation_update()` (BEFORE UPDATE) and `sync_shortlist_from_screening()` (AFTER UPDATE, SECURITY DEFINER, not directly callable) — a freelancer's response advances the Vendor-owned shortlist entry without granting freelancers write access to shortlist rows.

## Permissions
`vendor.discovery.read`, `vendor.shortlist.manage`, `vendor.recruitment_request.read`, `vendor.recruitment_request.write` → `vendor_owner`, `vendor_admin`, `vendor_project_manager`. `freelancer.conflict.manage`, `freelancer.screening.respond` → the three freelancer personas. Enterprise roles receive none.

## RLS and grants
RLS on all six tables. `anon`/`authenticated` have no privileges. `egvox_api`: select on policies; select/insert/update on declarations, shortlist, screening, requests; select/insert on request candidates. Vendors see only their organization's rows; freelancers see only their own declarations and screening invitations and never shortlist scores or notes.

## Evidence
`supabase/tests/phase06_discovery_matching.test.sql` — 39 assertions: structure, no commercial columns, no Phase 07+ tables, policy immutability, price-weight rejection, privilege boundary, and behavioural checks as `egvox_api` (signals, conflicts, cross-Vendor isolation, freelancer isolation, non-binding constraint, draft-only requests, immutable screening terms, trigger-driven status sync, out-of-phase audit rejection).
