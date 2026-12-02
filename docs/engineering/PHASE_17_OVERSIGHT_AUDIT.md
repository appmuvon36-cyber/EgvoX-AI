# Phase 17 — Oversight block (Work Order and project oversight, audit log viewer, operational reports)

Date: 2026-12-02. Scope: `PHASE_17_PLAN.md` §2 items 6–8. Sources: Master PRD v1.3 Phase 17 (order oversight, project oversight,
audit, reports; exit: operations administer the business without direct database editing), §2.1–2.2 (platform roles, audit),
AGENTS.md §4 (real data only, honest empty states), §6–§7 (authorization on the server). Migration: `20261208000100_phase17_oversight.sql`
(no new tables).

## 1. Requirements → implementation
| Requirement | Implementation |
|---|---|
| Order oversight | `GET /admin/oversight/work-orders` (status/search filters, keyset by creation time) and `/{id}`: Work Order, offer, milestones per terms version, funding reservations, QA counts, disputes and recent audit events, across organizations, read-only. Freelancers appear by public handle only. |
| Project oversight | `GET /admin/oversight/projects?kind=catalog|official`: vendor catalog projects with application/offer/Work Order pipeline counts; Official Projects with gates accepted, engagements and overdue invoices. |
| Audit log viewer | `GET /admin/audit`: filters by actor, action prefix (wildcards treated literally), target type/id, request id and time window; keyset pagination by id; facets (target types, action prefixes). Readers: `platform.audit.read` (Super Admin, Finance Operator; now also Compliance Officer and Trust & Safety). |
| Operational reports | `GET /admin/reports/operations` (+ `.csv`): verification backlog/age/median decision time, moderation backlog and median decision times, QA open/finalized/decisions, Work Orders by status, disputes, payouts, enterprise invoices (paid, outstanding, overdue, credited, transfers awaiting approval), rights review backlog, privacy requests open/overdue/closed and active legal holds. Backlogs are current; throughput uses a window (≤ 1 year). Computed from stored records only; empty data yields zeros/empty objects, never estimates. |
| Control plane UI | Super Admin modules Orders & Work Orders, Project Management, Audit Log and Reports & Analytics (previously "phase unavailable"); Data Operations SLA (report + Work Order oversight) and Audit modules. Platform consoles remain web-only, as in earlier phases (Expo is the participant companion app). |

## 2. Security
- All reads go through SECURITY DEFINER functions executable by `egvox_api` only, each checking a platform permission (`platform.oversight.read`, `platform.reports.read`, `platform.audit.read`); platform roles need recent MFA. Browser roles have no access to `audit_events`.
- No contact details, storage keys or documents are returned; audit metadata is shown as recorded.
- Read-only router (GET only; asserted by a unit test).

## 3. Automated checks (local, 2026-12-02)
| Check | Result |
|---|---|
| pytest | 241 passed (2 new) |
| Static migration validation | 24 files passed |
| pgTAP (23 suites) | 512 passed (14 Phase 17 oversight) |
| Isolated e2e Phase 08–17 | 486/486 passed (13 new oversight checks) |
| Web tsc / ESLint (0 errors) / next build; Expo tsc | passed |

## 4. Gaps
- Reports are on-demand queries (no scheduled snapshots or trend history); analytics beyond operational counts are Phase 24.
- Audit search by free text in metadata is not offered (exact filters only).
- Hosted migration and deployment need separate owner authorization.

## 5. CI evidence
- `2d12a28`: EgvoX CI **success** — pytest, static migration validation, pgTAP suites incl. Phase 17 finance and oversight, web build, Expo typecheck, security scans.
