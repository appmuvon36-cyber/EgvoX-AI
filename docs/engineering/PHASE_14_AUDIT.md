# Phase 14 — Enterprise Partnership & CRM

Date: 2026-12-01. Canonical scope: Master PRD v1.3 Phase 14, §11.1 (enterprise request form) and §11.2 (enterprise
lifecycle up to `contract_signed`); AGENTS.md §2 (enterprises do not recruit marketplace freelancers directly; no chat;
integer minor units). Baseline: `main` after Phase 13 (`3341232`). Exit criterion: an enterprise request can be converted
into an approved contract. Official Projects, workforce, enterprise production, invoicing and funding are Phases 15–16.

## 1. Deliverables → implementation
| PRD deliverable | Implementation |
|---|---|
| Enterprise request intake | `enterprise_requests` with every §11.1 field (company, country, website, business email, contact and role, use case, activity categories, quantity and unit, target locations, capture/annotation/metadata requirements, delivery format, security, deadline, private budget range in minor units, procurement/PO and legal needs, document fingerprints). Submitted from the enterprise workspace (enterprise members) or converted by sales from a Phase 03 public inquiry (one conversion per inquiry; organization linked later). |
| Lead pipeline | Lifecycle `lead_submitted → qualification → discovery → requirements_defined → proposal_draft → proposal_sent → negotiation → contract_pending → contract_signed`, plus `disqualified`/`withdrawn`, enforced by a database guard (no skipping; `requirements_defined` only after enterprise confirmation; `contract_signed` only with a dual-signed contract; closed requests immutable). Manual moves are limited to qualification, discovery and disqualification (with reason); commercial states follow requirement, proposal and contract events. Append-only `crm_events`. |
| Discovery notes | `enterprise_discovery_notes`: structured, append-only, platform-only (topic, source, date). Enterprises cannot read or post them — not a conversation channel. |
| Requirement versions | `enterprise_requirement_versions`: immutable specification with SHA-256; the enterprise owner confirms the latest version; a new version re-opens discovery until confirmed. |
| Proposal / quotation | `enterprise_proposals` versioned per request, quoting a confirmed requirement version; line items priced by the server (quantity in thousandths × unit price, half-up) in integer minor units; subtotal + tax = total; payment schedule must equal the total (database guard re-checks every invariant); validity date; immutable once sent; one open proposal per request; accept/decline by the enterprise owner (idempotent); decline moves the lead to negotiation. |
| Contract | `enterprise_contracts` created only from the accepted proposal with identical currency/total; binding snapshot of scope, money, requirement digest and clauses (`workforce_model`: EgvoX Official Project); draft → pending_signature (terms frozen with a signing digest) → signed by an EgvoX signatory with `crm.contract.approve` and an active owner of the **verified** enterprise organization, both confirming the digest; cancel with reason returns the lead to negotiation. The in-platform signature records acceptance of the digest; it is not presented as a qualified electronic signature. |
| Procurement / PO fields | Billing entity, address, tax ID, procurement contact, supplier registration, payment terms and PO requirement on the contract; the enterprise owner fills billing/procurement details in draft; PO number/amount recorded once while pending or after signature (immutable). |
| SLA and commercial terms | Carried from the accepted proposal into the contract and frozen for signature. |

## 2. Clients
- Web enterprise workspace ("Data Request (RFP)", "Proposal & Quotes", dashboard): intake form, lifecycle stepper, requirement confirmation, proposal decisions, contract procurement details, signature, PO.
- Platform CRM pipeline in Data Ops ("Enterprise Partnership & CRM", available to `platform_sales_partnership`) and Super Admin ("Enterprise & CRM"): inquiry conversion, qualification, discovery notes, requirement versions, server-priced proposals, contract drafting and signature.
- Expo "Enterprise requests": status of requests, proposals and contracts; review, decisions and signing open the Web workspace (document review is desktop-first; native parity follows Phase 18).
- Notifications to enterprise owners and sales are localized when read.

## 3. Defects found while building
- **Production defect (Phase 02):** `POST /organizations/{id}/context` failed with "infinite recursion detected in policy for relation user_preferences" (`user_preferences` → `resource_assignments` → `profiles` → `user_preferences`). Every workspace that switches the active organization (Vendor and Enterprise views) was affected; the hosted policy definitions are identical. Fixed in `20261202000200_fix_user_preferences_policy_recursion.sql` (server-only SECURITY DEFINER assignment check; authorization unchanged) with a pgTAP regression suite and e2e checks. Found only by rendering logged-in pages; previous e2e runs set preferences directly in the database.
- RLS hid enterprise memberships from sales and platform roles from enterprises, so notifications had no recipients — fixed with a narrow `crm_notification_recipients` definer that returns identifiers only.
- Sales staff had no console: the Super Admin portal is super-admin-only, so the CRM pipeline is also exposed in the Data Ops portal, which already admits `platform_sales_partnership`.

## 4. Automated checks (local, 2026-12-01)
| Check | Result |
|---|---|
| pytest | 221 passed (5 Phase 14) |
| Static migration validation | 19 files passed |
| pgTAP (18 suites) | 380 passed (23 Phase 14, 4 context-switch regression) |
| Isolated e2e Phase 08–14 (fresh database, mocked providers) | 285/285 passed (53 new) |
| Web tsc / ESLint (0 errors) / next build; Expo tsc | passed |
| Logged-in render (local API + mock auth, both locales) | enterprise workspace and Data Ops CRM render real e2e data; remaining English on `/id` limited to loanwords |
| CI on `edc224e` (backend + 18 pgTAP suites on the Supabase image, web, Expo, Semgrep, Gitleaks, Trivy) | success. `81e14a8`–`89c1f86` failed only the Trivy job on a newly published critical advisory for transitive `cross-spawn` 7.0.6 (CVE-2026-137199); fixed by overriding to `^7.1.0` (resolved 7.1.2). |
| Migration md5 | fix `c260a746bd4a7ca237e184098a6c3f89`, Phase 14 `a5a61fa7b24c29db02d395e7fb4a75ea` |

## 5. Gaps and deferred items
- Hosted migrations `20261202000200` (production defect fix) and `20261203000100` applied and services re-pinned to `ea251e6` on 2026-12-01 under owner authorization (see `docs/operations/RELEASE_EVIDENCE_2026-11-30.md`).
- Linking a converted inquiry to an enterprise organization takes the organization ID; an organization search for sales belongs to the Phase 17 control plane.
- Enterprise document uploads are recorded as fingerprints only.
- Deferred by phase (AGENTS.md §1/§11): private storage for rights evidence documents, retention policies and data-subject requests (Phase 17 rights/compliance control plane; regional legal configuration Phase 19), and enterprise delivery/acceptance (Phase 16). Not started.
