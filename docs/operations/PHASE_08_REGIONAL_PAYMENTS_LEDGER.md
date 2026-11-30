# Phase 08 operations and release checklist (not executed)
Environment variables (server only): `STRIPE_SECRET_KEY`, `STRIPE_WEBHOOK_SECRET`, `STRIPE_API_BASE` (optional), `MIDTRANS_SERVER_KEY`, `MIDTRANS_IS_PRODUCTION`, `MIDTRANS_IRIS_CREATOR_KEY`, `WEBHOOK_MAX_BODY_BYTES`, `PUBLIC_WEB_URL`. A region with missing keys stays disabled (fail closed).

Before enabling payments (release authorization required, AGENTS §5/§14):
- [ ] Apply migrations 20261130000100…000400 to the hosted project after review; record backup decision.
- [ ] Register webhooks: Stripe → `/api/v1/webhooks/stripe` (checkout.session.completed, checkout.session.async_payment_succeeded/failed, checkout.session.expired, refund.*, account.updated); Midtrans → `/api/v1/webhooks/midtrans` (payment + Iris notifications).
- [ ] Activate Stripe Connect (Express) and Midtrans Iris with approver flow.
- [ ] Publish USD and IDR fee policy versions (finance owner, MFA).
- [ ] Confirm legal positioning: Recruitment Balance is not e-money or escrow.
- [ ] Schedule reconciliation review per region; investigate any mismatch before payouts.
Rollback: disable a region by removing its provider keys (checkout/refund/payout return 503); ledger data is append-only and must not be deleted.
