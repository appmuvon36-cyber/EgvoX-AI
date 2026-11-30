# Phase 07 Database

Migration `supabase/migrations/20261130000300_phase07_negotiation_work_orders.sql` (ordered, idempotent, re-run verified; not applied to hosted).

New tables: `commission_policies` (immutable, admin-inserted, none seeded), `command_idempotency`, `offers`, `offer_versions` (immutable; balanced fee waterfall checks), `offer_events` (immutable), `recruitment_eligibility_checks` (immutable), `fund_reservations` (fail-closed provider check), `structured_clarifications`, `agreements`, `work_orders`, `work_order_term_versions` (immutable), `work_order_milestones`, `change_requests` (one open per Work Order).

Altered: `recruitment_requests` status lifecycle + request terms columns; `project_applications` status adds `offer_pending`, `accepted`.

Functions: `offer_party_role(uuid)` (SQL, definer, egvox_api only) used by party RLS; `write_phase07_audit_event(...)` allowlisted audit writer; `reject_phase07_immutable_mutation()` trigger.

RLS on all 13 tables; no `anon`/`authenticated` privileges; freelancers never see drafts, eligibility checks or reservations; other Vendors see nothing. Evidence: `supabase/tests/phase07_negotiation_work_orders.test.sql` (30 assertions).
