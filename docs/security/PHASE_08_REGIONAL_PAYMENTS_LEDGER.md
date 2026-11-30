# Phase 08 security review
| Threat | Control |
|---|---|
| Forged settlement | Signature verification (Stripe HMAC + timestamp tolerance, Midtrans SHA-512), amount and currency must match the order; redirects never settle. |
| Replay / duplicate events | `provider_events` unique (provider, event_id) + ledger idempotency keys. |
| Double spend / overdraft | Ledger non-negative customer balance check inside the posting function; reservations require settled available funds. |
| Ledger tampering | Append-only triggers; no INSERT/UPDATE/DELETE grants; only the definer posting function writes; compensating entries for corrections. |
| Cross-organization access (BOLA) | Every billing route resolves org permission; payout routes scoped to the actor; webhook role is RLS-subject. |
| Region/currency confusion | Immutable billing profile; region routers reject other regions (409); offers reject non-region currency (422). |
| Card / bank data exposure | Hosted checkout; bank details held by Midtrans Iris; only masked hints stored. Secrets server-side, validated at startup, never logged. |
| Client-trusted amounts | Fees computed server-side from immutable policy versions; client sends only gross and terms. |
| Privileged finance actions | Reconciliation and fee policy require finance permissions and recent MFA. |
Residual: provider configuration, webhook secret rotation and live endpoint verification are release prerequisites (`UNVERIFIED`).
