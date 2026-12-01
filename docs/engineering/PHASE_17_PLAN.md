# Phase 17 — Super Admin & Data Operations Control Plane (plan)

Date: 2026-12-01. Canonical scope: Master PRD v1.3 Phase 17 (user/org verification, listing moderation, project oversight,
order oversight, media/QA queues, annotation oversight, enterprise CRM, finance, rights/compliance, dispute, audit, reports;
exit: platform operations can administer the full business without direct database editing), §10.1–10.3 (rights registry,
consent and privacy incl. retention and data subject requests), §18 (`retention_policies`, `data_subject_requests`),
AGENTS.md §5–§8. Items deferred from Phase 16 by the owner: rights evidence storage, retention, data subject requests, credit
notes/refunds for paid enterprise invoices, offline bank-transfer settlement. Baseline: `main` at `2435846` (Phase 16 released).

## 1. Already delivered (to be linked into the control plane, not rebuilt)
| Deliverable | Existing implementation |
|---|---|
| User/org verification | Phase 02 verification cases and Super Admin verification module |
| Listing moderation | Phase 04 freelancer moderation, Phase 05 project moderation (Super Admin modules) |
| Media/QA queues | Phase 09 quarantine queue, Phase 11 platform QA (Data Ops + Super Admin) |
| Annotation oversight | Phase 12 admin annotation view |
| Enterprise CRM | Phase 14 CRM pipeline (Data Ops + Super Admin) |
| Dispute | Phase 11 disputes admin |
| Finance (regional) | Phase 08 payments overview/reconciliation, Phase 16 enterprise invoice reconciliation |

## 2. In scope (to build)
1. **Rights evidence storage** — private, scoped upload of contract-level and declaration-level evidence (consent forms,
   releases, site permissions) linked to rights declarations; checksum, MIME/size validation, quarantine, short-lived reviewer
   downloads, immutable versions; never public.
2. **Retention policies** — per data category (raw media, rejected media, rights evidence, verification documents, audit,
   payment records) with retention period, legal basis and legal-hold support; scheduled, idempotent purge jobs that respect
   holds and statutory financial retention; purge evidence log.
3. **Data subject requests** — intake (self-service and operator-recorded), identity verification, request types (access,
   correction, deletion, restriction, objection, portability), statutory due dates, assignment to Compliance, fulfilment with
   exceptions (legal hold, financial records, contractual rights already granted), export package, audit trail.
4. **Enterprise invoice credit notes / refunds** — credit notes against paid invoices with provider refund, compensating ledger
   entries (append-only), blocked when amounts are already committed to production; reconciliation updated.
5. **Offline bank-transfer settlement** — finance records a bank reference and evidence hash; a second finance operator
   approves (dual control); only then is the invoice settled; never self-approved; audited.
6. **Order oversight & project oversight** — cross-organization read-only Work Order / offer / funding view for operations.
7. **Audit** — searchable audit log viewer (actors, actions, targets, request ids) for authorized platform roles.
8. **Reports** — operational reports from real data (verification backlog, moderation SLA, QA throughput, payouts, invoices,
   rights/DSR backlog); no fabricated metrics; empty states when no data.

## 3. Dependencies and constraints
- Storage: existing private Supabase Storage bucket strategy (Phase 09) and the ClamAV scanner service.
- Payments: refunds through the existing Stripe/Midtrans adapters; no live transactions in tests (AGENTS.md §9).
- Legal: retention periods and DSR handling require jurisdiction review (PRD §10.2 "not legal advice"); defaults are
  configuration, not legal conclusions, and are recorded as owner-reviewable.
- Out of scope: tax configuration (Phase 19), native app store releases (Phase 18), load tests/backup rehearsal (Phase 20).

## 4. Required evidence
Migrations with pgTAP (RLS, privileges, guards), pytest, isolated e2e extending Phase 08–16, web/Expo typecheck, lint, build,
CI, audit document with known gaps; hosted release only after separate owner authorization.
