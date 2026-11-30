# ADR-0003: Regional payment services (Stripe international / Midtrans Indonesia) and locale routing

- Status: Accepted — owner decisions recorded 2026-11-30 (resolves Master PRD §32 items 2, 3 and 5 for Phase 08)
- Scope: Phase 08 — Payment & Financial Ledger; locale URL change is an owner-authorized revision of the Phase 03 locale approach

## Owner decisions
1. **Stripe** serves the **International** region in **USD**; **Midtrans** serves **Indonesia** in **IDR**.
2. Web: the main domain is **English**; URLs under **`/id`** are **Bahasa Indonesia**. Transactions are separated into two regional payment services.
3. Platform fees are **borne by the freelancer**: service fee, admin fee and transaction fee (plus statutory withholding where configured). The recruiter pays exactly the agreed gross amount.
4. Currency follows the provider: USD (Stripe), IDR (Midtrans).

## Architecture
- Two regional services in the FastAPI monolith, each with its own provider adapter, API namespace (`/api/v1/payments/international`, `/api/v1/payments/indonesia`), webhook endpoint, ledger book and invoice sequence (`INV-INT-…`, `INV-ID-…`).
- **Region binding is server-side.** An organization's billing profile is created on first billing use from its legal country (`ID` → Indonesia, otherwise International) and is immutable once a payment exists. The URL locale only selects language and presentation; it never decides where money moves. Offer currency must equal the recruiter's region currency (Scenario G: currency mismatch rejected).
- **Provider-confirmed settlement only.** Hosted payment pages (Stripe Checkout, Midtrans Snap). A top-up becomes settled only after a signature-verified webhook (Stripe `Stripe-Signature` HMAC-SHA256 with timestamp tolerance; Midtrans SHA-512 `signature_key`) with matching amount and currency; redirects never settle anything.
- **Append-only double-entry ledger** per region/currency in integer minor units; balanced transactions enforced at commit; corrections are compensating transactions. Recruitment Balance is a ledger view of provider-settled funds — not e-money, not escrow.
- **Phase 07 integration.** The funding gateway reads the ledger: reservations move settled available funds to reserved; agreement signature commits them and the Work Order becomes `funding_confirmed`; withdrawal/rejection releases them.
- **Payouts.** Stripe Connect transfers (International) and Midtrans Iris payouts (Indonesia). Eligibility requires accepted work (Phase 11), so no payout can be requested before acceptance exists.
- **Fail-closed configuration.** Missing provider credentials disable that region's checkout, refunds and payouts; no simulated success.

## Locale routing
- `/id` and `/id/*` are rewritten to the same pages with locale `id`; unprefixed paths render English. A locale cookie keeps Indonesian sticky by redirecting unprefixed page requests to `/id/…`; switching language updates the cookie and URL. Sitemap/hreflang use `/` (en) and `/id/…` (id).

## Consequences
- IDR amounts are stored in ISO minor units (1/100 rupiah) and must be whole rupiah for Midtrans.
- Live keys, webhook registration, merchant onboarding and Stripe Connect/Midtrans Iris activation are release/operational prerequisites (AGENTS.md §14) and are not verified here. No live or sandbox transaction is performed by engineering checks; provider calls are tested with mocked transports.

## Expo scope extension (recorded revision)
The owner instructed that Phase 08 be integrated across the whole EgvoX web and app ecosystem. ADR-0002 limited the Expo pull-forward to Phases 02–07; this revision extends it to the Phase 08 surfaces only: Vendor Recruitment Balance (`/billing`: balance, hosted top-up opened in the system browser, top-up history, invoices), freelancer Earnings & Payouts (`/earnings`: Stripe Connect onboarding link, Midtrans Iris beneficiary, payout eligibility) and the freelancer-borne fee rows in offer detail. Both use the same FastAPI contracts as the Web PWA; no payment logic runs on the device. Refund requests and admin finance remain Web-only. Remaining Phase 18 items (push, store builds/signing, offline sync, media upload) are unchanged.
