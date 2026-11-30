# Phase 07 — Negotiation, Work Order & Contract Engine (fail-closed) · Earlier-phase remediation · Expo foundation

Baseline: `main` at `45b117f` (Phase 06 engineering complete). Date: 2026-11-30.

## 1. In-scope Phase 07 requirements (Master PRD §25, §6.2, §21.4–21.6)
| Deliverable | Implementation |
|---|---|
| Recruitment Request | Phase 06 draft entity extended: `draft → open → offer_preparation → partially_filled/filled/closed/canceled`; opening requires valid KYB and non-price request terms (acceptance criteria, rights, consent, data security, cancellation, offer expiry). |
| Private offer and immutable versions | `offers` + `offer_versions` (immutable trigger). Full PRD §6.2 terms: scope, deliverables, volume/units, price basis, currency, integer minor-unit gross, milestones (must sum to gross), deadline, SLA, revisions, acceptance criteria, rights/licence, consent, cancellation and dispute terms. |
| Structured counteroffers and clarifications, no chat | Counteroffer changes only typed fields and creates a new version with `changed_fields` and reason; clarifications are typed topics, one question/one answer, max 5 open, answered by the other party only. |
| Recruiter eligibility and funds checks | `recruitment_eligibility_checks` records KYB, authorized-recruiter permission (`vendor.offer.send`, owner/admin only), candidate re-evaluation (Phase 06 matching incl. conflicts) and funds status on every send/accept attempt. |
| Fund reservation/authorization (fail-closed) | `FundingGateway` abstraction; the only adapter (`none`) returns `provider_not_configured`. `fund_reservations` cannot be `reserved/authorized/committed` without a provider and provider reference (DB check). Increased counteroffers need an incremental reservation. |
| Agreement and signature workflow | `agreements` with SHA-256 of accepted terms+fees, confirmation by both parties (`click_through_confirmation`; e-signature provider is PRD §32 open decision). |
| Work Order generation | Created automatically when both parties confirm; `work_order_term_versions` immutable; status `funding_pending` (funding confirmation is provider capture, Phase 08). |
| Fee disclosure snapshot | Database-enforced balanced waterfall (gross, platform fee and payer, processing fee, withholding, recruiter total, freelancer net) per version and copied into Work Order terms. Rates come from admin-published, immutable `commission_policies`; **none seeded** (open business decision). |
| Milestones and Change Requests | Milestones per terms version; Change Requests (one open at a time) decided by the other party; accepted change → new terms version; commitment increases fail closed. |

Idempotency (`command_idempotency`, request-hash bound) on send, accept, agreement confirmation and Change Request decisions.

## 2. Exclusions and blockers
- Real payment provider, top-up, settlement, capture/commit, release, refunds, ledger, invoices and payouts: **Phase 08**. Blocked additionally by PRD §32 decisions (legal entity, provider, fee payer, commission rates). Until then binding offers cannot be sent in production — by design.
- E-signature provider (PRD §32 #7) — confirmations are recorded against a terms hash.
- Platform recruitment oversight UI — Phase 17.

## 3. Earlier-phase audit and remediation (Phase 00–06)
| Finding | Severity | Fix |
|---|---|---|
| `useAppState` seeded fabricated wallet balance, top-ups, offers, Work Orders, payouts, reviews, submissions, notifications, proposals, ops/admin queues from `lib/catalog-data.ts` and `lib/ops-admin-data.ts` into production routes (AGENTS §4) | Critical | Fixtures removed; app state starts empty; `ops-admin-data.ts` deleted; `catalog-data.ts` keeps only taxonomy labels (fabricated counts removed). |
| ~35 local "business actions" (top-up/settle, create offer, respond, payout, review, create project/service, KYC, admin finance/rights/disputes/RBAC, ops uploads/quarantine) mutated browser state and reported success without a backend | Critical | Replaced by honest messages that point to the real workflow or the delivering phase; no state mutation. |
| `/workspace`, `/vendor/dashboard`, `/freelancer/dashboard`, `/enterprise/dashboard` rendered a 3,100-line fixture prototype (fake names, organisations, balances) | Critical | Shell rebuilt with the same layout/navigation; persona from `/me/roles`; tabs render real views (mapping §4) or Phase panels. |
| `/checkout` simulated top-ups and settlement | Critical | Honest Phase 08 status page. |
| Super Admin dashboard KPIs ("52,481 verified users") and fixture modules; Data Ops portal entirely fixture-driven | High | Real Admin home + commission policy module; non-backed modules show their delivering phase; fixture modules deleted. |
| `/projects/[slug]` and `/marketplace/services/[slug]` (PRD routes) returned 404 | Medium | Routed to the existing real detail views. |
| Freelancers could not list or withdraw their applications (PRD §17.4) | Medium | `GET /freelancer/project-applications`, `GET /applications/{id}`, `POST /applications/{id}/withdraw` + web view. |
| Phase 05 pgTAP/Phase 06 pgTAP boundary assertions listed Phase 07 tables | Low | Moved to Phase 08+ domains. |
| `/providers/[slug]` public Vendor profile not implemented (no public Vendor slug) | Gap | Disclosed; needs a reviewed schema addition. |

Removed unrouted/prototype files: `ProfileViews.tsx`, `ServiceDetailView.tsx`, `CustomerWorkspaceModals.tsx`, `AnnotationWorkspaceView.tsx`, `SuperAdminDashboardView.tsx`, `SuperAdminModulesPart1/2.tsx`, `DataOpsDashboardView.tsx`, `DataOpsPipelineModules.tsx`, `lib/ops-admin-data.ts`. Global modals reduced to a real-API notifications modal.

## 4. Fixture-to-API migration map (AGENTS §4)
| Surface | Component | Endpoint(s) | Authorization | Loading / empty / error |
|---|---|---|---|---|
| Workspace overview (freelancer) | `WorkspaceShell` | `/freelancer/project-applications`, `/freelancer/project-invitations`, `/freelancer/screening-invitations`, `/recruitment/inbox`, `/work-orders`, `/notifications` | own records | skeleton / "—" per failed metric / sign-in prompt |
| Workspace overview (vendor) | `WorkspaceShell` | `/vendor/dashboard`, `/recruitment/offers`, `/work-orders?organization_id` | org permissions, active org | same |
| Browse / projects | `ProjectCatalogView`, `VendorPortalView` | `/public/projects`, `/vendor/projects` | public / org | existing states |
| Applications | `FreelancerApplicationsView` | `/freelancer/project-applications`, `/applications/{id}/withdraw` | own | empty + browse link |
| Recruitment offers | `VendorRecruitmentView`, `FreelancerRecruitmentInboxView`, `OfferDetailView` | `/recruitment/*`, `/vendor/organizations/{id}/recruitment-funding` | org / party | fail-closed banner, empty, errors |
| Work Orders | `WorkOrdersListView`, `WorkOrderDetailView`, `AgreementView` | `/work-orders*`, `/agreements/*`, `/change-requests/*` | party | empty, errors |
| Billing / earnings / uploads / annotation / delivery / enterprise programs | `PhaseUnavailable` | none (later phases) | — | explicit phase notice |
| Admin finance | `CommissionPolicyAdminView` | `/commission-policies/current`, `/admin/commission-policies` | `commission.policy.manage` + recent MFA | "no policy → offers fail closed" |

## 5. Expo native foundation (ADR-0002)
`apps/mobile` — Expo SDK 58 (`expo@58.0.25`, `expo-router@58.0.31`), TypeScript, expo-router, secure token storage, FastAPI client with the same contracts, theme from `packages/design-system/tokens.ts`. Screens: sign-in, register, persona home, project/freelancer catalogs, project detail + apply, recruitment inbox/offers with actions and clarifications, agreement confirmation, Work Orders with Change Request decisions, applications, screening, notifications, account. Excluded (Phase 18): private media upload, push, store builds/signing, offline sync. SDK 57 was replaced by SDK 58 because `expo-router@57` pulls `query-string@7`/`decode-uri-component@0.2.2` with HIGH advisories; SDK 58 has none HIGH/CRITICAL (`npm audit`: 3 moderate, `minimatch` in build tooling).

## 6. Automated checks run locally (2026-11-30)
| Check | Result |
|---|---|
| Ruff, compileall, pytest | passed; **142 tests** (11 new Phase 07) |
| Static migration validation | passed, 10 files |
| Migrations on fresh disposable PostgreSQL 16 + pgTAP shim (Supabase images unavailable locally) | all 10 applied; Phase 07 migration re-run idempotent |
| pgTAP | all 9 suites pass (Phase 07: 30 assertions) |
| API end-to-end (scratch, synthetic data) | Phase 06 33/33, Phase 07 32/32 — incl. fail-closed send, no commission policy, idempotent replay, counteroffer, incremental reservation refusal, agreement → Work Order, Change Request, cross-tenant denial |
| ESLint / tsc / Next build | 0 errors (14 pre-existing-pattern warnings) / passed / passed, all new routes generated |
| Mobile | `tsc --noEmit` passed; offline `expo export --platform android` bundle succeeded |

Phase 07 downstream flows (send → accept → agreement → Work Order) are exercised only with an isolated **test** gateway in the scratch end-to-end script; production code has no gateway that can confirm funds.

Intermediate commit `6749c57` CI run failed (TypeScript/test) because staged deletions from `git rm` were included in earlier commits than intended; the final commit `0e4260d` CI run `46417892122` **passed all jobs** (including Phase 07 pgTAP on the real local Supabase stack). Final-head CI for this documentation/Expo batch is recorded below.

## 7. Known gaps
1. No binding offer can be sent in production until Phase 08 provides a provider adapter and the PRD §32 payment/legal decisions are made.
2. Commission policy must be published by a finance administrator before any offer can be drafted in a currency.
3. Mobile: offer/project authoring, KYB evidence and price/milestone counteroffers stay on the Web PWA (documented deviation); no device/simulator or store testing (Phase 18).
4. Public Vendor provider profile (`/providers/[slug]`) still missing.
5. Enterprise persona has no backend until Phase 14; it shows honest phase notices.
6. Hosted Supabase still lacks Phase 03–07 migrations; release order 04 → 05 → 06 → 07 under separate authorization.

## 8. Exact-commit CI evidence
| Run | Commit | Result |
|---|---|---|
| 46417892122 | `0e4260d` (Phase 07 backend + web + remediation) | success, all jobs incl. Phase 07 pgTAP on local Supabase |
| 46419790498 | `32bb5c4` (Expo + docs) | failed only `Expo mobile typecheck` at `npm ci`: optional `react-dom` peer resolved to 19.3.1 vs SDK `react@19.3.0`; Trivy, Semgrep, Gitleaks, backend/Supabase and web jobs passed |
| [46420532849](https://github.com/appmuvon36-cyber/EgvoX-AI/actions/runs/46420532849) | `e54e46f` (react-dom pinned to 19.3.0) | **success, all six jobs**: web lint/typecheck/build, Expo typecheck + offline Android bundle, Trivy (incl. mobile lockfile), Semgrep, Gitleaks, FastAPI tests + all 10 migrations + 9 pgTAP suites on disposable local Supabase |

## 9. Status
**Phase 07 — ENGINEERING COMPLETE (fail-closed)** on 2026-11-30: every Phase 07 deliverable is implemented and the exit rule holds — only a verified, authorized and provider-funded recruiter can send a binding offer (in production none can until Phase 08), and an accepted, mutually confirmed agreement creates an immutable Work Order. Phase 00–06 remediation and the ADR-0002 Expo foundation are complete with the disclosed gaps in §7. Hosted migration and deployment remain release-pending. Phase 08 has not started.
