# Phase 08 — Payment & Financial Ledger (regional: Stripe/USD International, Midtrans/IDR Indonesia)

Baseline: `main` after Phase 07; Phase 08 commits `1964789`…`d52f691` and this documentation commit. Date: 2026-11-30. Decision record: `ADR-0003-regional-payments-and-locale-routing.md`.

## 1. Owner decisions applied
| Decision | Implementation |
|---|---|
| Stripe for International, Midtrans for Indonesia | Two regional services: `/api/v1/payments/international` (Stripe Checkout, Stripe Connect payouts) and `/api/v1/payments/indonesia` (Midtrans Snap, Midtrans Iris payouts), each with its own webhook, ledger book and invoice sequence (`INV-INT-…`, `INV-ID-…`). |
| English main domain, `/id` Bahasa Indonesia, transactions separated | Locale routing (middleware rewrite of `/id/*`, sticky cookie, hreflang/sitemap). Region is bound server-side to the organization's legal country in an immutable `billing_profiles` row; the URL locale never decides where money moves. |
| Fees borne by the freelancer (service, admin, transaction) | `commission_policies.fee_model='freelancer_borne_v2'` with service fee (bps), admin fee (bps + fixed), transaction fee (bps + fixed) and withholding; DB constraint `offer_versions_net_balance`: recruiter total = gross, net = gross − all fees. No rates seeded (business decision); offers fail closed until a policy version is published. |
| USD International, IDR Indonesia | `payment_regions` (immutable, 2 rows); orders/ledger reject the other currency; offer currency must equal the recruiter's region currency (422). IDR minor units are sen and must be whole rupiah. |

## 2. In-scope deliverables (Master PRD Phase 08) → implementation
| Deliverable | Implementation | Evidence |
|---|---|---|
| Provider top-up, provider-confirmed settlement | Idempotent top-up creates `payment_orders` + hosted checkout; settlement only from signature-verified webhook with matching amount/currency; redirects never settle. Pending top-ups are shown separately and never fund offers. | pytest, e2e (forged/mismatched webhooks rejected) |
| Append-only double-entry ledger | `ledger_accounts/transactions/entries`, definer `post_ledger_transaction`, deferred balance trigger, idempotency keys, no negative customer balances, no UPDATE/DELETE. | pgTAP phase08 (26) |
| Reservation / commitment / release | `LedgerFundingGateway` replaces the Phase 07 `none` adapter: reserve on send, release on withdraw/reject/expiry, commit on agreement → Work Order `funding_confirmed`; change-request increases reserve and commit the delta. | e2e |
| Refunds | Refund of unreserved settled funds; ledger hold; provider refund; webhook completes or compensates. | e2e |
| Invoices / receipts | Gap-free per-region numbering, immutable invoices issued at settlement. | e2e |
| Payouts | Stripe Connect onboarding / Midtrans Iris beneficiary (alias only; no bank numbers stored). Eligibility from accepted milestones only (Phase 11) → honest 0 today. | pytest, e2e |
| Reconciliation | Admin, MFA-gated reconciliation per region (unposted settlements, missing invoices, stale refunds/top-ups, clearing mismatch); runs stored. | e2e |
| Web PWA integration | `/billing`, `/earnings` (+`/id/…`), workspace tabs, Super Admin Finance (payments overview, reconciliation, v2 fee policy), fee disclosure rows, region-aware funding banner, `/checkout` → billing redirect. | tsc, lint, build, runtime routing check |
| Expo integration | `app/billing.tsx`, `app/earnings.tsx`, account links, fee rows (ADR-0003 revision). | tsc, Android export |

## 3. Defects fixed in this phase
- Web money helpers used `Intl` fraction digits (0 for IDR) to convert amounts, which would have produced IDR minor units 100× too small and violated the whole-rupiah constraint. Now ISO exponent 2 for USD and IDR; IDR entered/displayed as whole rupiah (web and mobile).
- `GET /commission-policies/current` returned Phase 07 field names; now returns the v2 schedule and whether it can price offers.

## 4. Exclusions, gaps and release prerequisites
- Live/sandbox provider transactions are not performed (AGENTS §9). Provider calls are tested with injected transports.
- Release prerequisites (AGENTS §14, `UNVERIFIED`): Stripe and Midtrans keys, webhook endpoint registration and secrets, Stripe Connect platform activation, Midtrans Iris activation and approver flow, merchant/legal entity setup, hosted migrations `20261130000100`–`20261130000400` (Phases 05–08) not applied to Supabase project `chbnaxhkklwudynedhki`.
- Commission/fee rates are not seeded; a finance owner must publish USD and IDR policy versions (recent MFA) before offers can be sent.
- Tax invoicing (e.g. e-Faktur) and multi-currency conversion are out of scope.
- `<html lang>` on `/id` pages is set on the client (static root layout); server-rendered metadata, alternates and content are localized.
- Payout execution depends on Phase 11 acceptance postings (`milestone_acceptance` builder exists, not yet invoked).

## 5. Automated checks run locally (2026-11-30)
| Check | Result |
|---|---|
| Ruff (`--select F`), pytest | passed, 154 tests |
| Static migration validation | passed, 11 files |
| Fresh PostgreSQL 16 + Supabase shim: all 11 migrations | applied |
| pgTAP (10 suites) | 261/261 passed |
| Isolated e2e (scratch, mocked providers): Phase 08 | 37/37 passed |
| Web: `tsc --noEmit`, ESLint, `next build` | passed (0 errors, 14 pre-existing warnings) |
| Next runtime routing check (`/`, `/id`, `/id/projects`, `/billing`, `/id/billing`, `/id/checkout`, `?locale=id`, cookie) | expected 200/307 targets |
| Expo: `tsc --noEmit`, `expo export --platform android` | passed |
| CI for `3ab3ce5` (backend) | all 6 jobs succeeded |

| CI for `e476cdb` (web, Expo, docs; includes `5567e88`, `d52f691`) | all 6 jobs succeeded: lint/typecheck/build, FastAPI tests + isolated Supabase migration checks, Expo typecheck, Semgrep, Gitleaks, Trivy |

Engineering status: Phase 08 deliverables are implemented and verified by automated checks. Production activation is **not** authorized; see §4 release prerequisites. Trivy was not run locally (download blocked); it runs in CI.
