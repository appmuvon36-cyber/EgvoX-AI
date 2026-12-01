# Phase 11 — Data QA & Acceptance

Date: 2026-12-01. Canonical scope: Master PRD v1.3 Phase 11, §9 (QA layers, acceptance criteria, partial acceptance, dispute
lifecycle), §12.3 (accepted-unit payable), §21.8/§21.10 state machines, Scenario F (independent QA) and Definition of Done
items 22 and 24. Baseline: `main` after Phase 10 (`95a9b84`).

## 1. Deliverables → implementation
| PRD deliverable | Implementation |
|---|---|
| Technical validation | File-level checks stay in the Phase 09 worker (checksum, signature, probe, malware scan → `human_review`). Phase 11 adds specification validation at submission: resolution (short side), fps (±1 %/0.5), codec, container, min/max clip duration, audio required/forbidden and orientation are compared with the **bound** spec version; required mismatches or missing metadata = `fail`, optional = `warning`. Findings are stored immutably per item. Human-judgement fields (activity, privacy, lighting, consent) go to the reviewer checklist. |
| Manual review queues | `qa_reviews` batches (one milestone, current validated file versions only, one active batch per version) with review SLA from the Work Order terms. Queues: vendor (own organization), platform (`qa.review`), QA Specialist (own assignments); overdue and unassigned flags. |
| Independent reviewer assignment | `qa_assignments` with recorded conflict checks. Database guard: reviewer ≠ contributor; platform QA and QA Specialists are not members of the recruiting organization; platform QA must hold a QA review role; QA Specialists need a funded QA Work Order (listing role `freelancer_qa_specialist`) for the same organization and project, no active conflict declaration and no media contributed to that project (Scenario F). Rejected assignments are returned as `QA_CONFLICT_OF_INTEREST` and audited. One active reviewer per batch. Final authority: the assigned vendor reviewer or platform QA finalizes; QA Specialist decisions are confirmed by the recruiting organization. |
| QA reason codes | `qa_reason_codes` (technical, specification, content, privacy, metadata) with allowed decisions; 20 approved codes seeded as taxonomy; QA operations can add or deactivate codes. |
| Rework / rejection | `qa_decisions`: one immutable decision per item version, against the batch spec version and media version. Rework/rejection require ≥1 allowed reason code and evidence notes; every Work Order acceptance criterion is answered; accepting a technically failed item needs a documented tolerance. Rework is limited by the Work Order `revision_limit` counted across versions of the file ("no unlimited rejection"). The decision updates the item and the media version (`accepted`/`rework_required`/`rejected`) in the same transaction; a replacement upload creates a new version that re-enters QA. |
| Partial acceptance | Finalizing requires a decision for every item and writes one `acceptance_records` row. Payable units: count bases (clip, session, task, frame, annotation/QA unit) = accepted files; `accepted_video_hour` = accepted duration; fixed/hourly/project/milestone bases release the milestone only when the whole batch is accepted. Unit price = agreed gross ÷ volume; milestones cap each tranche. Accepted units are released even when other files of the batch need rework, are rejected or are disputed (PRD §9.3, DoD 24). |
| Acceptance evidence | Immutable acceptance record with counts, units, fee split, ledger transaction id and a canonical SHA-256 evidence manifest (spec version, binding, terms version, assignment, items, decisions, release). Only a `release_blocked` record may later move to `released` (retry after funding is restored). |
| Link to payment eligibility | Finalization posts `milestone_acceptance` through `post_ledger_transaction`: committed recruiter funds → freelancer payable (net) + platform service/admin/transaction fee and withholding accounts, prorated cumulatively from the immutable Work Order fee snapshot (no rounding drift; exact totals at full acceptance). Payout eligibility reads that payable balance. Unfunded Work Orders or insufficient committed funds produce `release_blocked`, never a fabricated release. |
| Appeal / dispute | `disputes` + `dispute_items` + append-only `dispute_events` (structured statements and evidence references: media versions, decisions, document SHA-256 — no free-form chat). Lifecycle `opened → evidence_requested → under_review → decision_proposed → accepted_by_parties / appealed → resolved` enforced by a DB guard; one appeal, decided by a different independent reviewer and final. Contributor categories: rejection, rework request, review delay (after SLA), other; organization: acceptance by an independent reviewer, other. Overturns change item/media status and post a compensating `dispute_adjustment` (release, or reversal when the payable still covers it; otherwise recorded as `not_payable` for a finance adjustment). |

## 2. Clients
- Web: Work Order detail → "Data QA & acceptance" section (submission of validated files per milestone, batches, review workspace, acceptance evidence with gross/net and payment status, retry of blocked releases, disputes with structured evidence, accept/appeal); vendor "Production & Monitoring" → QA queue (claim, assign QA Specialist); freelancer "Uploads" → QA status, acceptance records and QA Specialist assignments; Data Ops "Quality Assurance" → platform queue, overview and reason codes; Super Admin "Media & QA" and "Disputes & Cases".
- Expo: Work Order detail shows QA batches, acceptance records and disputes, and lets a party accept a proposed dispute decision. Deviation (documented): the review workspace, appeals and evidence submission are Web-only because PRD §14.4.3 makes Data Operations/QA desktop-first; native parity for these follows Phase 18.

## 3. Defects found while building
- Latent Phase 08 defect: the deferred ledger balance check (`assert_ledger_balanced`) ran under the caller's RLS, so any posting touching platform accounts made by a vendor/freelancer session (acceptance releases, Stripe `payout_paid`) was rejected as unbalanced. Fixed as `SECURITY DEFINER` in the Phase 11 migration (caught by e2e).
- Organization membership is stored in `organization_members` (not organization-scoped role assignments); conflict checks were corrected (caught by e2e).
- Platform reviewers cannot read Phase 07 Work Order rows; QA uses a read-only `qa_work_order_context` definer and a denormalized Work Order code instead of widening Phase 07 policies.
- Closed disputes needed to accept the one-time link to their compensating acceptance record.

## 4. Automated checks (local, 2026-12-01)
| Check | Result |
|---|---|
| pytest | 192 passed (15 new) |
| Static migration validation | 15 files passed |
| pgTAP (14 suites, Supabase default privileges emulated, migration applied twice) | 319 passed (22 new) |
| Isolated e2e Phase 08–11 (mocked providers/storage, fake clamd, real ffprobe/ffmpeg) | 143/143 passed (56 new) |
| ruff (F) | passed |
| Web tsc / ESLint (0 errors) / next build; Expo tsc | passed |
| CI `d4b9c64` (backend, migrations + 14 pgTAP suites on the real Supabase image) and `db42e30` (web/Expo) | 6/6 jobs passed each |
| Hosted payload (atomic DO-block wrapper) on a local copy at 000700 | applied; recorded md5 `4fc9f1be458d79d31e63d63080242b92` = repository file |

## 5. Gaps
- Hosted migration applied and services re-pinned on 2026-12-01 under the owner's release authorization (see `RELEASE_EVIDENCE_2026-11-30.md`); other production configuration is deferred to the final deployment phase.
- No browser screenshot review of the new sections was taken; they reuse the existing PWA tokens and components.
- Review delay has no automatic acceptance; it is escalated through a review-delay dispute (contract does not define auto-acceptance).
- Reversals that exceed the remaining freelancer payable (already paid out) are recorded but need a manual finance adjustment.
- Change Requests copy the original fee snapshot (Phase 07 behavior); releases prorate with the snapshot rates.
- Annotation QA (Phase 12), dataset package validation and buyer acceptance (Phase 13) are out of scope.
