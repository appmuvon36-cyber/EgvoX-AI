# Phase 15 — Official Project & Workforce Operations

Date: 2026-12-01. Canonical scope: Master PRD v1.3 Phase 15, §11.3 (Official Project creation), §11.4 (workforce
allocation); AGENTS.md §2 (enterprises never recruit directly; binding offers need provider-settled funds). Baseline:
`main` after Phase 14 release (`b13ac3f`). Exit criterion: an enterprise project runs end-to-end using marketplace
supply under platform management.

## 1. Deliverables → implementation
| PRD deliverable | Implementation |
|---|---|
| Official Project generation | `official_projects` created only from a dual-signed contract (one per contract): specification frozen at the contract's confirmed requirement version (equality and SHA-256 enforced), budget = contract total, currency and organization from the contract, restricted visibility (never in the public catalog). Scope, specification and budget are immutable. |
| Budget and cost plan | Internal cost plan lines in integer minor units; planned cost must equal the lines and may not exceed the contract budget (database guard). Visible to EgvoX operations only. |
| Work packages | `official_project_work_packages` (WP-01…): role, target quantity/unit, required capacity per period, acceptance criteria, target countries, linked milestone gate, due date; lifecycle draft → open → in_progress (needs an active allocation) → completed/canceled. |
| Workforce planning / capacity tracking | Confirmed (accepted + active) and pending capacity per work package against the required capacity; capacity gaps on the PM dashboard; enterprise sees aggregates through a numbers-only definer helper. |
| Restricted recruitment | Capacity invitations to eligible marketplace freelancers: approved profile, verified role qualification, published and available listing of the role, target country, no declared conflict with the enterprise and no enterprise membership (guard + eligibility helper). Invitations are time-boxed (≤ 30 days), one open per freelancer and work package, never public. |
| Allocation | `workforce_allocations` lifecycle invited → accepted/declined (reason) → active (when the project is active) → released/replaced (replacement linked); immutable terms. **Non-binding**: no rate or commercial terms are recorded; binding funded engagements follow with enterprise production funding in Phase 16 (AGENTS.md §2). |
| Project manager dashboard | Projects by status, capacity gaps, pending/lapsed invitations, overdue work packages, blocked gates, signed contracts awaiting a project; Data Ops "Work Orders & Projects" console. |
| Milestone control | Gates generated from the contract payment schedule (amounts immutable); planned → in_progress → ready_for_review only when every linked work package is completed; blocked with reason; `accepted` is reserved for enterprise acceptance in Phase 16; a project completes only when every gate is ready for review. |

## 2. Clients
- Data Ops console (platform project manager; read-only for data operations and sales): generation, cost plan, gates, work packages, eligible supply, invitations, allocation release/withdrawal, project lifecycle, operations log.
- Enterprise workspace "Official Projects (Managed)": status, budget, milestone gates and capacity aggregates — no freelancer identities, no cost plan.
- Freelancer workspace and Expo "Official Project invitations": restricted invitations with confirm/decline (reason). The enterprise is not identified to freelancers.

## 3. Defects found while building
- INSERT … RETURNING on `official_projects` failed under RLS because the visibility helper cannot see the row being inserted; platform permissions are now checked inline in the read policy (same pattern as earlier phases).
- Enterprises cannot read allocations by design, so capacity aggregates were zero for them; a numbers-only `official_capacity_summary` definer provides them.

## 4. Automated checks (local, 2026-12-01)
| Check | Result |
|---|---|
| pytest | 224 passed (3 Phase 15) |
| Static migration validation | 20 files passed |
| pgTAP (19 suites) | 398 passed (18 Phase 15) |
| Isolated e2e Phase 08–15 (fresh database, mocked providers) | 314/314 passed (29 new) |
| Web tsc / ESLint (0 errors) / next build; Expo tsc | passed |
| Logged-in render (local API + mock auth, both locales) | PM console, enterprise Official Projects and freelancer invitations render real e2e data; "Work package" kept as PRD term |
| CI on `1de088b`, `0e5b7c9`, `c4e3fc8` (backend + 19 pgTAP suites on the Supabase image, web, Expo, Semgrep, Gitleaks, Trivy) | success |
| Migration md5 | `63dd4924023b0e40fa9ab1d3da97d3bb` |

## 5. Gaps and deferred items
- Hosted migration `20261204000100` applied and services re-pinned to `0c024ce` on 2026-12-01 under owner authorization (see `docs/operations/RELEASE_EVIDENCE_2026-11-30.md`).
- Binding, funded engagements for allocated freelancers, collection/annotation/QA execution under the Official Project, enterprise progress portal, milestone acceptance and invoice reconciliation are Phase 16.
- Assigning a different project manager than the generating PM is not exposed in the UI (the API records the generating PM).
