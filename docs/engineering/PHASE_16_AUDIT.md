# Phase 16 — Enterprise Dataset Production

Date: 2026-12-01. Canonical scope: Master PRD v1.3 Phase 16 (collection, annotation, review, QA, packaging, enterprise
progress portal, final delivery and acceptance, invoice reconciliation), Scenario E steps 7–13, §11.3; AGENTS.md §2
(enterprises never recruit directly; binding offers need provider-settled funds; pending payments are not settled funds;
append-only ledger; no escrow/e-money wording). Baseline: `main` after the Phase 15 release (`b18e5ce`). Exit criterion:
an enterprise can receive an accepted dataset under the platform contract and SLA.

## 1. Design
Production of an Official Project runs inside a **platform-designated operating organization** — EgvoX's own approved
vendor organization (one active designation per settlement currency, Super Admin with recent MFA, audited). That
organization reuses the existing marketplace pipeline end to end, so no parallel collection/QA/packaging stack exists:

`signed contract → Official Project (P15) → allocation accepted (P15) → restricted production listing → discovery and
shortlist limited to allocated freelancers → binding offer funded from settled invoice money → agreement → Work Order
(binding engagement, allocation becomes active) → capture spec, upload, quarantine, independent QA, rights review,
packaging (P09–P13) → enterprise delivery against a milestone gate → enterprise acceptance → revenue recognition →
reconciliation`.

## 2. Deliverables → implementation
| PRD deliverable | Implementation |
|---|---|
| Funding from enterprise payment / invoice | `enterprise_invoices` per milestone gate: amount = payment-schedule amount, contract currency, contract PO number, gap-free `EI-INT/ID-YYYY-NNNNNN`, immutable once issued, void only while unpaid with no payment in progress. Enterprise owners pay through the regional provider (Stripe USD / Midtrans IDR) via `payment_orders.purpose='enterprise_invoice'`; only the signature-verified webhook settles (`settle_enterprise_invoice`, `egvox_payments` only) and credits `enterprise_prepaid`. Pending payments never fund production. |
| Binding paid engagement for allocated freelancers | Finance moves settled money into production funding (`official_production_fundings`, append-only, ledger posted atomically by the guard): bounded by the settled invoice and by the project cost plan; unused funding is released back (never below reserved + committed). The operating organization cannot be topped up or refunded directly; its offers can reserve only for its Official Project's production listings and only within that project's unreserved funding (DB guard + gateway pre-check). A Work Order on a production listing records an `official_engagements` row and activates the accepted allocation. |
| Collection, annotation, review, QA under the Official Project | Restricted production listings (`project_listings.official_project_id`): fixed link, operating organization only, excluded from the public catalog and detail page, no public applications; discovery returns, and shortlists/recruitment candidates accept, only freelancers with an accepted/active allocation (DB guards). Capture, upload/quarantine, independent QA, annotation, rights review and packaging are the existing Phase 09–13 flows. |
| Packaging | Phase 13 packages of production listings; their acceptance is reserved to the enterprise through a submitted delivery (the operating organization cannot accept its own package); packages under review/accepted cannot be canceled or superseded. |
| Enterprise progress portal | `/enterprise/projects/{id}/progress` and the workspace "Official Projects" panel: milestone gates, accepted clips, QA batches, annotation, packages, deliveries and billing totals — aggregates only, no contributor identities. Enterprise modules Production/QA & Deliveries/Billing now render real data (previous Phase 16 placeholders removed). Expo companion screen `/production`. |
| Delivery and milestone acceptance | `enterprise_deliveries`: delivered package of the project, unchanged manifest digest, gate must be ready for review, one open delivery per gate, review deadline from the contract SLA (`acceptance_review_days`, default 10, bounded 1–60). Enterprise owners decide with every criterion answered (idempotent): accept → package accepted, gate `accepted` (the only path to `accepted`), revenue recognised; changes → gate back in progress with the notes. Enterprise owners grant time-boxed downloads to their own members; downloads use the Phase 13 signed-URL path. |
| Invoice reconciliation | `official_production_reconciliation`: invoiced vs contract, paid vs ledger settlement, funding net, reserved/committed, unreserved funding, recognised revenue (`platform_managed_service_revenue`), prepaid unallocated, pending payments, overdue invoices and flags; finance overview across projects; regional provider reconciliation now recognises invoice settlements. |

## 3. Security and data rules
- New tables have RLS; browser roles have no access; the API role cannot rewrite funding/revenue or delete invoices; settlement is webhook-only; definer helpers are revoked from `public/anon/authenticated` and granted to the server roles only.
- Money in integer minor units with explicit currency; ledger postings are balanced and append-only; overdrafts refused by the posting function.
- Wording: enterprise prepaid funds are described as "not escrow"; Recruitment Balance remains "not e-money".
- `official_project_visible` now includes the operating organization's production team; finance operators gain `official_project.read` for reconciliation.

## 4. Defects found while building (fixed)
- Latent `could not determine data type of parameter` errors in audit calls of vendor project submit/moderation/profile updates, CMS writes and invitation delivery (untyped parameters inside `jsonb_build_object`) — explicit casts added. Project submission through the API failed before this fix.
- Public project catalog/detail returned jsonb columns as text and failed response validation whenever a published project existed — decoded before validation.
- Phase 05/06/07 boundary tests asserted that Phase 16 tables do not exist; they now guard Phase 17 control-plane domains.

## 5. Automated checks (local, 2026-12-01)
| Check | Result |
|---|---|
| pytest | 230 passed (6 Phase 16) |
| Static migration validation | 21 files passed |
| pgTAP (20 suites) | 432 passed (34 Phase 16) |
| Isolated e2e Phase 08–16 (fresh database, mocked providers, real FFmpeg/ClamAV protocol) | 391/391 passed (77 new, full production chain) |
| Web tsc / ESLint (0 errors) / next build; Expo tsc | passed |
| Migration md5 (`20261205000100`) | `8331989cb1e7924c52f6a59e015d7a80` |

## 6. Gaps and deferred items
- Hosted migration and deployment need a separate owner release authorization.
- Offline bank-transfer settlement of invoices is not supported (only provider-confirmed settlement); tax lines are zero pending regional tax configuration (Phase 19).
- Rights evidence storage, retention policy and data subject requests remain Phase 17 (control plane), as are refunds/credit notes on paid enterprise invoices.

## 7. CI evidence
- `e91f21a` (Phase 16, includes `cc54321` API fixes): EgvoX CI **success** — backend pytest, static migration validation, 20 pgTAP suites on the Supabase image (incl. Phase 16), web build, Expo typecheck, security scans.
