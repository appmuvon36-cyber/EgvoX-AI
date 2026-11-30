# Phase 08 API — Regional payments and ledger (`/api/v1`)
All amounts are integer minor units with explicit currency (USD cents; IDR sen, whole rupiah only). Commands marked † require `Idempotency-Key`.

| Method & path | Permission | Notes |
|---|---|---|
| GET `/payments/regions` | public | International = Stripe/USD/en, Indonesia = Midtrans/IDR/id, limits, `provider_configured`. |
| GET `/payments/billing-profile?organization_id` | `vendor.billing.read` | Region derived from legal country; `provisional` until first billing command. |
| GET `/payments/{region}/balance?organization_id` | `vendor.billing.read` | available / reserved / committed / refund_pending (ledger) + pending top-ups (not funds). 409 if wrong region. |
| POST `/payments/{region}/topups?organization_id` † | `vendor.billing.manage` | `{amount_minor}` → `checkout_url`; 503 when the provider is unconfigured. |
| GET `/payments/{region}/topups`, `/topups/{id}`, `/invoices`, `/refunds` | `vendor.billing.read` | Org-scoped. |
| POST `/payments/{region}/refunds?organization_id` † | `vendor.billing.manage` | `{payment_order_id, amount_minor, reason}`; only unreserved settled funds. |
| GET `/payments/{region}/payout-accounts` | `freelancer.payout.manage` | Own accounts only. |
| POST `/payments/international/payout-accounts/onboarding` | `freelancer.payout.manage` | Stripe Connect account link. |
| POST `/payments/indonesia/payout-accounts/beneficiary` | `freelancer.payout.manage` | Midtrans Iris beneficiary; only a masked hint is stored. |
| GET `/payments/{region}/payouts/eligibility`, GET/POST† `/payouts` | `freelancer.payout.manage` | Payable only from accepted milestones (Phase 11). |
| POST `/webhooks/stripe` | Stripe signature | HMAC-SHA256, 300 s tolerance, body limit, idempotent per event id. |
| POST `/webhooks/midtrans` | Midtrans signature | SHA-512(order_id+status_code+gross_amount+server_key), idempotent. |
| GET `/admin/payments/overview?region` | `finance.payments.read` | Orders by status, ledger balances, recent verified events. |
| POST/GET `/admin/payments/reconciliation?region` | `finance.payments.manage` + recent MFA / `finance.payments.read` | Stored runs. |
| GET `/commission-policies/current?currency` | authenticated | v2 freelancer-borne schedule + `usable`. |
| POST `/admin/commission-policies` | `commission.policy.manage` + recent MFA | `{currency USD|IDR, service_fee_bps, admin_fee_bps, admin_fee_fixed_minor, transaction_fee_bps, transaction_fee_fixed_minor, withholding_bps, description}`. |
| GET `/vendor/organizations/{id}/recruitment-funding` | org member | `{region, provider, currency, provider_configured, billing_profile, available_minor, notice}`. |

Offer versions now include `admin_fee_minor` and `transaction_fee_minor`. TypeScript contracts: `packages/api-contracts/index.ts`.
