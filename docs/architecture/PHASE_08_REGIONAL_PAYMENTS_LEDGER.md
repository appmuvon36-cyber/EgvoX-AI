# Phase 08 architecture
See ADR-0003. Summary:
- FastAPI domain `backend/domains/payments`: `regions.py` (region registry), `providers.py` (Stripe/Midtrans adapters, signature verification, injectable transport), `ledger.py` (posting builders, balances), `api/router.py` (regional routers, webhooks, admin).
- `backend/domains/contracts/funding.py`: `LedgerFundingGateway` is the funding adapter for Phase 07 offers and Work Orders.
- Web PWA: `apps/web/workspace/PaymentsViews.tsx` (VendorBillingView, FreelancerEarningsView, AdminPaymentsView), routes `/billing`, `/earnings`, locale middleware (`middleware.ts`, `lib/locale-path.ts`).
- Expo: `apps/mobile/app/billing.tsx`, `apps/mobile/app/earnings.tsx`.
- Data flow: top-up → hosted provider page → signed webhook → `payment_orders.settled` + ledger posting + invoice → available balance → offer send reserves → agreement commits → Work Order `funding_confirmed`.
