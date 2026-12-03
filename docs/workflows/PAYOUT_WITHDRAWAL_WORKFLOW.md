# Payout, withdrawal and refund workflow

Master PRD v1.3 §12.3, §12.5, §20.5. Migration `20261216000100_payout_workflow.sql`. This document covers how money
leaves the platform. EgvoX does not describe these flows as escrow, and the Recruitment Balance is not e-money.

## Freelancers and annotators: payout of accepted work

```
QA-accepted units ─▶ freelancer_payable ─▶ (request) queued ─▶ approved ─▶ pending_provider ─▶ paid
                                              │   │                │              │
                                              │   └─ rejected      └─ failed ◀────┘      paid ─▶ reversed (provider)
                                              └─ cancelled (payee)
```

| Step | Who | What happens |
|---|---|---|
| Eligibility | Freelancer | `GET /payments/{region}/payouts/eligibility`: payable balance, active payout account, no open payout, cooling-off over, minimum met |
| Request | Freelancer | `POST /payments/{region}/payouts` (idempotency key). The amount is reserved immediately: ledger `freelancer_payable → payout_pending`. Only one open payout per region |
| Cancel | Payee only | `POST /payments/{region}/payouts/{id}/cancel` while `queued`. A compensating posting returns the reservation |
| Review | Finance operator ≠ payee, MFA | `POST /admin/payouts/{id}/review` `approved` / `rejected` (a reason is required for rejection, and the payee is notified). Dual control: a second, different approver is needed at or above the region threshold, and for **every** payout when no policy is configured |
| Dispatch | Finance, MFA | `POST /admin/payouts/{id}/dispatch`: Stripe transfer (international) or Midtrans Iris payout (Indonesia). If the provider is unavailable, the API returns 503 and the payout stays `approved` |
| Sync | Finance | `POST /admin/payouts/{id}/sync` reads the Midtrans Iris status: completed → `paid`; failed or rejected → `failed` with a compensating posting back to payable |
| Reversal | Stripe webhook only | `transfer.reversed` → `payout_provider_reversed` (role `egvox_payments`): `reversed` plus a compensation to payable |

Guards enforced in the database (trigger `payout_transition_guard`):
- Amount, payee, destination and currency are immutable.
- Only the listed transitions are allowed.
- The payee cannot approve, reject or dispatch their own payout.
- Only the payee can cancel.

Ledger rows are append-only.

Changing the payout destination is blocked while a payout is open. The change is audited, the payee is notified, and
the region's cooling-off period starts.

## Vendors: withdrawing an unused Recruitment Balance

A withdrawal is a **refund to the original payment method** (Phase 17 refunds). Only settled, unreserved balance can be
refunded. Reserved or committed amounts must first be released by their offer or Work Order flow. Finance reviews and
executes refunds; no transfer goes to arbitrary bank details.

## Enterprise buyers

Enterprise buyers pay invoices (bank transfer with dual-control settlement, or provider checkout). Corrections use credit
notes. Enterprise buyers have no withdrawal balance.

## Payout policy (owner decision)

`payout_policies` is **not seeded**. In the internal console, go to Master Data → **Payout policy** and set, per region:
- the minimum payout;
- the two-approver threshold;
- the destination cooling-off in hours (0–720).

Each change is audited. Until a policy exists, every payout requires two finance approvers and no minimum or cooling-off
applies.
