# Phase 06 — Discovery, Matching & Screening: Scope, Implementation and Evidence

Audit baseline: `main` at `3b2560eab05a6ed53c44b5909ee46337b0649d11` (2026-11-30, Phase 05 closed, before Phase 06 changes).

## 1. Canonical inputs reviewed
- `MASTER_PRD.md` v1.3 (identical to the uploaded `EgvoX_Master_PRD_v1.3_Final.md`; verified with `diff`): §1.2 discovery and search, §4.4–4.7, §6.1–6.2, §14.5, §17.4, §18.3, §21.3–21.5 and §21.10, §25 Phase 06, §26 Scenarios A/C/F, §27 DoD, §28, §29.
- `AGENTS.md`, `CONTRIBUTING.md`, ADR-0001, the governance checklist and every Phase 00–05 audit, API, database, architecture, security, workflow and operations document.
- Phase 04 freelancer schema and Phase 05 Vendor/project/application/invitation code and migrations.

## 2. In-scope requirements (Master PRD §25 Phase 06)
| Deliverable | Implementation |
|---|---|
| Search/filter without price | `GET /public/services` filters: country/coverage, availability, minimum weekly capacity, verified qualification, maximum SLA hours, resolution, FPS, format, device, mounting, tool, activity domain, verified skill. Unknown or price/rate/fee/budget/cost/sort parameters and commercial values return 422 (not silently ignored). |
| Deterministic capability matching | `backend/domains/discovery/matching.py` (pure, no AI, no randomness, clock injected). `GET /vendor/projects/{id}/discovery`. |
| Equipment/spec compatibility | Project `capture_specification`/`device_requirements` required/optional markers compared with listing `technical_details` and `equipment_tools`; required mismatch or undeclared required capability is a hard exclusion. |
| Availability/capacity | `unavailable` is excluded; availability and weekly capacity versus the project's weekly need are scored. |
| Skill/qualification records | Reuses Phase 04 role `qualification_status` and moderator-verified skills (no duplicate tables). QA discovery requires verified QA qualification. |
| QA conflict checks | `freelancer_conflict_declarations`; `discovery_candidate_signals` flags project creator, Vendor organization member, declared conflict, and QA/contributor overlap on the same project. |
| Shortlist and fair discovery | `project_shortlist_entries` with immutable match snapshot and policy version; bounded new/low-exposure fairness component; stable per-project hash tie-break instead of recency. |
| Screening (§21.3, §6.2 non-binding screening) | `screening_invitations` with `non_binding=true` enforced by constraint, mandatory disclaimer, immutable terms trigger, freelancer answer/decline only. |
| Exit: Vendor can create a recruitment request | `recruitment_requests` + `recruitment_request_candidates`, **draft/canceled only**. |

## 3. Explicit exclusions and boundary decisions
- No private offers, offer versions, counteroffers, structured clarifications, recruiter funds checks, fund reservation/authorization, agreements, signatures, Work Orders, fee snapshots, milestones/Change Requests, payments, ledger or payouts (Phase 07/08). No table or DTO in Phase 06 carries price, rate, fee, budget, amount or currency.
- Recruitment Request: Phase 06's exit criterion requires a Vendor to be able to *create* a recruitment request, while Phase 07 lists "Recruitment Request" as a deliverable. Resolution: Phase 06 delivers the entity restricted by database constraint to `draft`/`canceled`; Phase 07 owns `eligibility_check → open → candidate_selection → offer_preparation → …` and must extend the constraint by migration. This is recorded here as the phase boundary, not as a PRD change.
- No AI, no Expo/native work (Phase 18), no Super Admin recruitment-oversight UI (Phase 17), no Enterprise access to discovery (Enterprise roles receive no Phase 06 permission).

## 4. Defects found in earlier phases and fixed
1. **Phase 05 invitation eligibility always failed at runtime.** `POST /vendor/projects/{id}/invitations` joined `user_role_assignments` for the *invitee*, but RLS (`role_assignments_read_self`) only exposes the caller's own rows, so every invite returned 422. Reproduced on the disposable database (old query returned `false` for an eligible freelancer). Fixed by checking the invitee's active persona and conflicts through `discovery_candidate_signals`, which also blocks inviting members of the inviting Vendor.
2. **Phase 05 pgTAP boundary assertion** listed `recruitment_requests` as a forbidden later-phase table. Narrowed to Phase 07+ domains (`private_offers`, `counteroffers`, `work_orders`, `fund_reservations`, `capture_sessions`) because draft recruitment requests are a Phase 06 deliverable.
3. The shared HTTP error handler now surfaces `detail["message"]` for structured errors (eligibility reasons) instead of the generic "Request rejected"; string details are unchanged.

## 5. Files, APIs and database objects
- Migration: `supabase/migrations/20261130000200_phase06_discovery_matching_screening.sql`.
- pgTAP: `supabase/tests/phase06_discovery_matching.test.sql` (39 assertions incl. behavioural RLS/trigger checks); CI step added.
- Backend: `backend/domains/discovery/{matching.py,api/router.py}`, `backend/app/main.py`, `backend/domains/freelancer/api/capabilities.py`, `backend/domains/vendor/api/router.py`, `backend/tests/test_phase06_discovery_matching.py` (30 tests).
- Web PWA: `apps/web/workspace/VendorDiscoveryView.tsx` (`/vendor/discovery`), `apps/web/workspace/FreelancerScreeningView.tsx` (`/freelancer/screening`), catalog filters in `FreelancerCatalogView.tsx`, Recruit Freelancer CTA routing in catalog/detail/profile views, entry links in `VendorPortalView.tsx` and `FreelancerProjectInvitationsView.tsx`, Phase 06 types in `packages/api-contracts/index.ts`.
- Docs: `docs/{api,architecture,database,security,workflows,operations}/PHASE_06_DISCOVERY_MATCHING_SCREENING.md`, this audit and the governance checklist.

UI preservation: new screens reuse the existing Vendor Portal/invitations layout, tokens (`--egvox-*`), brand teal, card/border/radius patterns and bilingual copy. Existing routes, navigation and page composition are unchanged; the only edits to existing screens are added links/filters and the CTA target.

## 6. Automated checks actually run (2026-11-30, local, before commit)
| Check | Command | Result |
|---|---|---|
| Ruff | `ruff check shared app domains workers tests --select F` | All checks passed |
| Compile | `python -m compileall -q app shared domains workers tests` | Passed |
| Backend tests | `pytest -q` | 132 passed (30 new Phase 06), 1 pre-existing test-key warning |
| Static migration validation | `python scripts/validate_migration.py` | Passed for 9 files |
| Migrations | all 9 applied in order to a fresh disposable database, Phase 06 migration re-run for idempotency | Passed |
| pgTAP | `pg_prove` for all 8 suites | Phase 02 29/10/4, Phase 03 42, Phase 04 31/25, Phase 05 25, Phase 06 39 — all PASS |
| API end-to-end (scratch, not committed) | FastAPI `TestClient` + HS256 test tokens + synthetic users on the disposable database | 33/33 checks passed (discovery, conflicts, shortlist, screening, recruitment request, cross-tenant denial, price rejection, Phase 05 invite fix) |
| ESLint | `bun run lint` | 0 errors (35 pre-existing `<img>` warnings, none in new files) |
| TypeScript | `bunx tsc --noEmit` | Passed |
| Next.js build | `bun run build` | Passed; `/vendor/discovery`, `/freelancer/screening` generated |
| Responsive check | Playwright at 390 px and 1280 px | No horizontal overflow; honest error/empty states without API |

Local environment limitation: the Supabase CLI could not pull its Docker images ("Data limit exceeded" from the registry). Database checks therefore ran on PostgreSQL 16 with pgTAP and a minimal Auth/Storage compatibility shim, not on the Supabase PostgreSQL 17 image. The exact-commit GitHub Actions run on the real local Supabase stack is the authoritative database evidence and is recorded in §8 once complete.

Not run: Trivy, Semgrep and Gitleaks (CI-only container scanners); hosted Supabase; deployment; any real-user or production test (prohibited).

## 7. Known gaps (disclosed)
1. Accepted-work quality/on-time signals have no data until Phase 11 acceptance records exist. The component reports `insufficient_sample` and is excluded from the weighted score; no value is fabricated.
2. PRD §1.2 lists language and delivery lead time as search facets. Freelancer profiles have no language attribute and no lead-time field; language is not offered and SLA response hours stand in for lead time. Adding these fields requires a reviewed Phase 04 profile schema extension.
3. Listing capacity units are unit-agnostic; the capacity-versus-need factor is an approximation.
4. Discovery evaluates at most 500 published listings per role per request. This must be revisited (indexed pre-filtering) before large catalog volumes.
5. The public catalog keeps recency ordering; deterministic ranking applies in project-context discovery where eligibility can be evaluated.
6. Hosted Supabase still lacks the Phase 03–05 migrations. Release order: Phase 04 → Phase 05 → Phase 06, each under separate authorization.
7. Platform recruitment oversight UI is a Phase 17 deliverable.

## 8. Exact-commit CI evidence
| Run | Commit | Result |
|---|---|---|
| [#886 / 46411945628](https://github.com/appmuvon36-cyber/EgvoX-AI/actions/runs/46411945628) | `38554eb` | **Failed**: Phase 06 pgTAP, `permission denied for schema auth`. The guard trigger was invoker plpgsql and resolved `auth.uid()` at run time as `egvox_api`, which has no USAGE on the Supabase-managed `auth` schema on real Supabase (the Phase 02 grant is ineffective there; the local shim hid this). Lint/build, Trivy, Semgrep and Gitleaks passed. |
| [#887 / 46412640555](https://github.com/appmuvon36-cyber/EgvoX-AI/actions/runs/46412640555) | `49ae28e` | **Success**, all five jobs: frontend lint/typecheck/build; Trivy, Semgrep, Gitleaks; disposable local Supabase with all 9 migrations, pgTAP Phase 02 (29/10/4), Phase 03 (42), Phase 04 (31/25), Phase 05 (25), Phase 06 (39); Ruff, compileall, pytest and static migration validation. |

Fix commit `49ae28e` makes `guard_screening_invitation_update()` SECURITY DEFINER, revokes direct execute and adds pgTAP coverage. The migration was never applied to a hosted environment, so it was corrected in place.

Phase 06 commits on `main`: `74658d0` (schema), `c7a567d` (matching/API), `e6b84e0` (Phase 05 invite fix), `7adb153` (Web PWA), `38554eb` (docs), `49ae28e` (CI fix).

## 9. Status
**Phase 06 — ENGINEERING COMPLETE** (2026-11-30). All in-scope deliverables and the exit criterion are implemented: a Vendor discovers eligible talent with no price comparison and can create a (draft) recruitment request. Exact-commit CI is green. Hosted migration and deployment remain release-pending under separate authorization (Phase 04 → 05 → 06). Known gaps are listed in §7. Phase 07 has not started.
