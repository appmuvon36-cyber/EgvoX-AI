# Phase 17 — Closure evidence (Super Admin & Data Operations Control Plane)

Date: 2026-12-02. Exit criterion (Master PRD v1.3 Phase 17): *platform operations can administer the full business without
direct database editing.* This document maps every Phase 17 deliverable and every recurring platform operation, per role, to the
console module and API that performs it, and lists what remains outside the application by design.

## 1. Deliverables → evidence
| Phase 17 deliverable | Delivered by | Evidence |
|---|---|---|
| User/org verification | Phase 02 cases + unified queue (Super Admin → User Verification) | `PHASE_17_CLOSURE` block, pgTAP `phase17_platform_admin` |
| Listing moderation | Phase 04/05 modules + unified queue (Listing Moderation) | Phase 04/05 audits, unified queue |
| Project oversight | Super Admin → Project Management | `PHASE_17_OVERSIGHT_AUDIT.md` |
| Order oversight | Super Admin → Orders & Work Orders; Data Ops → SLA | `PHASE_17_OVERSIGHT_AUDIT.md` |
| Media/QA queues | Phase 09/11 modules (Media & QA Review; Data Ops quarantine/QA) | Phase 09/11 audits |
| Annotation oversight | Phase 12 module | Phase 12 audit |
| Enterprise CRM | Phase 14 module (Enterprise & CRM) | Phase 14 audit |
| Finance | Phase 08 payments/reconciliation, Phase 16 invoices, Phase 17 credit notes and dual-control bank settlement | `PHASE_17_FINANCE_AUDIT.md` |
| Rights/compliance | Phase 13 rights review, Phase 17 compliance console (retention, legal holds, DSR) | `PHASE_17_COMPLIANCE_AUDIT.md` |
| Dispute | Phase 11 disputes module | Phase 11 audit |
| Audit | Super Admin → Audit Log; Data Ops → Audit | `PHASE_17_OVERSIGHT_AUDIT.md` |
| Reports | Super Admin → Reports & Analytics; Data Ops → SLA (CSV export) | `PHASE_17_OVERSIGHT_AUDIT.md` |
| Platform administration (exit criterion gap found at closure) | Super Admin → System Configuration: platform access (grant/revoke platform roles, suspend/reactivate accounts), role roster, integration status, governance warnings | §3 below |

## 2. Recurring operations per role (no SQL required)
| Role | Operation | Where |
|---|---|---|
| Super Admin | Grant/revoke platform roles; suspend/reactivate accounts | System Configuration → Platform access (`/admin/access/*`) |
| Super Admin | Designate/retire operating organizations | Enterprise & CRM (`/admin/official/operating-organizations`) |
| Super Admin | Publish fee schedules | Finance & Payouts (`/admin/commission-policies`) |
| Super Admin (MFA) | Approve retention policies / jurisdiction windows | Rights & Compliance → Compliance console |
| Trust & Safety / QA reviewer | Verification and moderation decisions | Unified queue → Freelancer Moderation / Vendor Project Moderation |
| Data Operations | Quarantine, technical review, QA queues, packaging, capture specs, Official Project production | Data Ops modules |
| Platform Project Manager | Official Projects, work packages, milestone gates, invoices | Official Projects console |
| Finance Operator | Reconciliation, refunds, payouts, enterprise invoices, credit notes, offline transfers (dual control) | Finance & Payouts |
| Compliance Officer | DSR queue, legal holds, retention sweeps, audit log | Rights & Compliance, Audit Log |
| Sales/Partnership | Enterprise CRM pipeline, proposals, contracts | Enterprise & CRM |
| All platform roles | Oversight of Work Orders/projects, operational reports | Orders, Project Management, Reports |

## 3. Platform administration block (closure)
Migration `20261210000100_phase17_platform_admin.sql` (no new tables):
- `admin_find_users`, `admin_user_access`, `admin_set_platform_role`, `admin_set_account_status`, `admin_platform_roster` —
  `platform.identity.manage` (Super Admin, recent MFA). Reasons required (≥ 10 chars); audit events `platform.role_granted`,
  `platform.role_revoked`, `identity.profile_status_changed`. Guards: no self-revocation of Super Admin, no self-suspension, the
  last active Super Admin cannot be removed or suspended, erased accounts cannot be reactivated. Suspension blocks the account on
  its next request (profile status is checked on every API call).
- `admin_review_queue` — unified, oldest-first queue across verification, freelancer profiles, service listings, vendor projects,
  rights declarations, media in quarantine/review, disputes, privacy requests and bank transfers awaiting approval; each item links
  to the module where the decision is made.
- `admin_governance_summary` + `/admin/system/configuration` — integration status as booleans only (payments, payouts, SMTP,
  malware scanner configured/reachable, workers), governance warnings (fewer than two Finance Operators, policies awaiting owner
  review), and the release checks deferred by AGENTS.md §14 shown as `unverified`. No secret or environment value is returned.

## 4. Outside the application by design
- Secrets and environment variables (Railway), Supabase Auth hosted settings (Site URL, redirects, password policy incl.
  leaked-password protection, TOTP enforcement, JWT/session lifetimes), SMTP sender domain, backups/PITR — release-gate items
  (AGENTS.md §14), listed as `unverified` on the configuration page.
- Bootstrap of the very first Super Admin (service-role `provision_platform_role`), once per environment.
- Schema migrations (reviewed SQL with release authorization).

## 5. Automated checks (local, 2026-12-02)
| Check | Result |
|---|---|
| pytest | 244 passed |
| Static migration validation | 26 files passed |
| pgTAP (24 suites) | 528 passed (16 platform administration) |
| Isolated e2e Phase 08–17 | 505/505 passed (19 platform administration) |
| Web tsc / ESLint (0 errors) / next build; Expo tsc | passed |

## 6. Known gaps (disclosed)
- Platform consoles are web-only (Expo remains the participant companion app), as in earlier phases.
- Reports are on-demand (no trend snapshots); analytics are Phase 24.
- Bank-transfer evidence is a fingerprint only; duplicate provider payments are flagged, refunds are manual.
- Hosted password leaked-password protection is disabled (security advisor WARN) — release-gate item for the owner.

## 7. Release
- Hosted migrations `20261207000100`–`20261210000100` applied 2026-12-02 (26 recorded); Railway pinned to `09d42a9`. Evidence:
  `docs/operations/RELEASE_EVIDENCE_2026-11-30.md`.
- Owner decisions recorded: leaked-password protection stays disabled (accepted deviation at the release gate).
- Owner actions before the console is usable in production: bootstrap the first Super Admin once (service-role
  `provision_platform_role`), then assign at least two Finance Operators and approve retention policies and response windows in
  the console.
