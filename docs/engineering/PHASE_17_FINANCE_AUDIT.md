# Phase 17 — Finance block (enterprise credit notes/refunds, dual-control bank-transfer settlement)

Date: 2026-12-02. Scope: `PHASE_17_PLAN.md` §2 items 4–5 (deferred from Phase 16 by the owner). Sources: Master PRD v1.3 Phase 17
(finance control plane), §2.2 (audit), AGENTS.md §2 (append-only ledger, compensating entries, integer minor units, no escrow /
e-money language), §5–§7 (backend-only rules, idempotency, never trust client amounts). Baseline: `c554b2d`.
Migration: `20261207000100_phase17_finance.sql`.

## 1. Requirements → implementation
| Requirement | Implementation |
|---|---|
| Credit notes for paid enterprise invoices | `enterprise_credit_notes` (numbered `CN-INT/ID-YYYY-NNNNNN`, immutable, never deleted). Issued only against `paid` invoices by `finance.enterprise.credit_note` (Super Admin, Finance Operator; recent MFA). Unpaid invoices are voided instead. Idempotent by key. |
| Refund through the settling channel | Provider-settled invoices: refund record linked to the credit note, submitted to Stripe/Midtrans in the same request (a provider rejection rolls everything back: nothing issued, nothing posted); completion only by the signature-verified webhook. Bank-settled invoices: refund by bank transfer, confirmed by a different finance operator with bank reference and evidence fingerprint, or canceled. |
| Compensating ledger entries | Issue: enterprise prepaid → refund pending (and, when the credit reaches recognised revenue, platform managed-service revenue → enterprise prepaid first). Completion: refund pending → provider clearing / bank clearing. Failure or cancellation: full reversal (refund pending → enterprise prepaid, revenue restored). Dedicated ledger kinds; earlier postings are never edited. |
| Blocked when committed to production | Creditable = settled total − production funding still drawn − earlier credits. Funding must be released (Phase 16 rules: never below reservations/commitments) before it can be credited; credited money cannot fund production; revenue recognition excludes credited amounts. |
| Offline bank-transfer settlement, dual control | `enterprise_bank_settlements`: finance operator A records amount (must equal the invoice), bank reference (unique per region), value date and evidence SHA-256 (computed in the browser; the statement is not uploaded). Operator B (database-enforced `decided_by <> recorded_by`) approves → bank clearing → enterprise prepaid, invoice `paid` with `bank_settlement_id`, revenue recognition if the milestone was accepted; or rejects with a reason. No provider checkout while a transfer is recorded; no bank settlement while a provider payment is open or settled. All decisions audited. |
| Reconciliation | Project reconciliation counts provider and bank settlements, credits, reversed revenue, pending bank settlements and duplicate payments (new flags `credit_exceeds_paid`, `duplicate_payment`). Regional reconciliation adds bank clearing vs approved transfers − bank refunds, duplicate invoice payments and transfers awaiting approval > 3 days. A provider payment that settles for an invoice already paid another way is not posted and is flagged for manual refund. |
| Control plane UI | Super Admin → Finance: enterprise invoice console (search, credit position, credit note issue, bank refund confirm/cancel, offline transfer recording) and the dual-control approval queue. Enterprise workspace (web) and Expo production screen list credit notes (read-only). |

## 2. Security
- 3 new tables with RLS; no browser-role privileges; no direct API-role writes (all writes through definer functions with permission checks and audit events); provider refund results executable by `egvox_payments` only.
- Cross-organization reads for finance through restricted definer functions (`finance_*`); enterprise members read only their own organization's credit notes.
- Replaced functions (impact reviewed, behaviour preserved otherwise): `post_ledger_transaction`, `enterprise_invoice_guard`, `payment_order_purpose_guard`, `settle_enterprise_invoice`, `official_recognize_invoice`, `official_funding_guard`, `official_production_reconciliation`.
- No new secrets; no live transactions (provider calls mocked in isolated tests).

## 3. Automated checks (local, 2026-12-02)
| Check | Result |
|---|---|
| pytest | 239 passed (4 new) |
| Static migration validation | 23 files passed |
| pgTAP (22 suites) | 498 passed (34 Phase 17 finance) |
| Isolated e2e Phase 08–17 (fresh database, mocked Stripe/Midtrans) | 473/473 passed (36 new finance checks incl. provider rejection rollback, webhook completion, revenue reversal, dual control, bank clearing reconciliation, immutability) |
| Web tsc / ESLint (changed files, 0 errors) / next build; Expo tsc | passed |

## 4. Gaps
- Bank-statement evidence is a fingerprint only; the statement file is kept by finance outside EgvoX (no evidence upload in this block).
- Duplicate provider payments are detected and flagged, not refunded automatically (manual refund decision).
- Tax on credit notes is out of scope (Phase 19 tax configuration; invoices carry no tax today).
- Hosted migration and deployment need separate owner authorization.

## 5. CI evidence
- `7dea4bb` (backend, migration, pgTAP) and `985c419` (web/Expo UI): EgvoX CI **success**.
