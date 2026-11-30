# Phase 08 database — `20261130000400_phase08_regional_payments_ledger.sql`
- Role `egvox_payments` (NOLOGIN, RLS-subject) used by webhook handlers via `SET LOCAL ROLE`.
- `payment_regions` (immutable, 2 rows), `billing_profiles` (immutable; `indonesia` ⇔ country `ID`).
- `payment_orders` (region/provider/currency coherence, whole-rupiah IDR, settlement timestamp check), `provider_events` (immutable, unique provider+event id), `invoice_sequences` + `invoices` (gap-free, immutable), `refunds`, `payout_accounts`, `payouts`, `reconciliation_runs`.
- Ledger: `ledger_accounts`, `ledger_transactions`, `ledger_entries` — append-only triggers, deferred balance constraint trigger `ledger_entries_balanced`, non-negative customer balances, idempotency keys; written only by `post_ledger_transaction(...)` (SECURITY DEFINER, executable by `egvox_api`/`egvox_payments`, not by browser roles). View `ledger_account_balances` (security_invoker).
- Helpers: `transition_offer_reservations(offer, 'commit'|'release')`, `offer_reserved_minor(offer)` (party-only), `next_invoice_number(region)`.
- Fees: `commission_policies` gains `region, fee_model, admin_fee_*, transaction_fee_*` + `commission_policies_v2_rules`; `offer_versions` gains `admin_fee_minor, transaction_fee_minor` with `offer_versions_net_balance`. The Phase 07 fail-closed `fund_reservations` check is retained.
- RLS enabled on all 11 new tables; no direct ledger INSERT grants. Verified by `supabase/tests/phase08_regional_payments_ledger.test.sql` (26 assertions).
- Not applied to the hosted project; requires release authorization.
