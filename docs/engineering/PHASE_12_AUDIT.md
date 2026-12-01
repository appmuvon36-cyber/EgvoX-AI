# Phase 12 — Annotation Workspace & Freelancer Annotation

Date: 2026-12-01. Canonical scope: Master PRD v1.3 Phase 12, §8.3 (task lifecycle), §8.4 (workspace), §8.5 (schema and
exports), §9.1 layers 6–7 (annotation schema validation and quality review), §9.2–9.3 (objective acceptance, partial
acceptance) and §12.3 (accepted-unit payable). Baseline: `main` after Phase 11 (`07f9ff0`). Exit criterion: a Vendor can
order optional annotation and receive accepted annotation output.

## 1. Deliverables → implementation
| PRD deliverable | Implementation |
|---|---|
| Annotation project | `annotation_projects` per Vendor project and service type (approved taxonomy `annotation_service_types`, 11 seeded; keypoint/pose and review types are seeded inactive and cannot be activated until their workspace exists). Optional: a project without annotation is unaffected. Status lifecycle draft → active → paused/closed, organization-scoped. |
| Schema builder / versioning | `annotation_schemas` + immutable `annotation_schema_versions` (labels, attributes, required fields, track policy, instructions/SOP). `normalize_definition` validates keys (snake_case, unique), label/attribute types and limits. A published version can never change; a new version is a new row; tasks bind one version. |
| Task segmentation / assignment | Tasks are created only from **QA-accepted** media versions (Phase 11) with an immutable time range; `segment_ranges` splits a media duration into fixed windows. Assignment requires a funded annotator Work Order of the same organization and project (listing role `freelancer_annotator`) and a milestone; a reviewer must be independent (not the annotator, not a contributor of the media). All enforced by a database guard, not only the API. |
| Annotation workspace | Web `/annotation/tasks/[id]`: video player with timeline, frame/time navigation, in/out marks, label taxonomy panel, segment/bbox/classification/caption editing, track identifiers, attribute editor, schema validation before submit, autosave of drafts (rate-limited), version history of submissions, export preview and keyboard shortcuts (Space play/pause, ←/→ frame, Shift+←/→ 1 s, `[`/`]` in/out). Desktop-first per §8.4; mobile shows task status only. Media is streamed through short-lived signed URLs authorized per task. |
| Submission | Immutable `annotation_submissions` (validated data, schema version, media version, SHA-256), idempotent submit command; lifecycle follows §8.3 exactly (`draft → ready → assigned → in_progress → submitted → reviewer_assigned → review → revision_requested/accepted/rejected → finalized`). |
| Reviewer workflow | Review queue for assigned independent reviewers and the recruiting organization; immutable `annotation_reviews` with reason codes (`annotation_reason_codes`) and objective criteria answers; idempotent review command. |
| Revisions | Revision requests are limited by the task revision limit (from the Work Order terms); the limit is enforced by the guard and shown in the UI ("no unlimited rejection"). |
| Export | JSON (`egvox.annotation.v1` with schema), JSONL and CSV of **accepted** output only; response carries `X-Content-SHA256`; CSV neutralizes spreadsheet formula injection; export events are recorded in `annotation_exports`. RLDS/LeRobot/robotics formats are not offered (§8.5). |
| Annotator payouts | Acceptance writes a balanced `annotation_acceptances` record and posts the release through `post_ledger_transaction` (`reference_type = 'annotation_acceptance'`), reusing the Phase 11 cumulative fee proration from the immutable Work Order fee snapshot. Insufficient committed funds produce `release_blocked` with a retry command; never a fabricated release. |

## 2. Clients
- Web: annotation workspace page; freelancer "Annotation" tab (assigned tasks, review tasks); vendor annotation view (projects, schema builder, segmentation, assignment, reviewer, exports); Data Ops "Annotation" module; Super Admin "Annotation oversight" (service types activation, overview). BFF passes `content-disposition` and `x-content-sha256` for exports.
- Expo: `annotation` screen shows assigned tasks and their status. Documented deviation: labeling is Web-only because PRD §8.4 states complex labeling is desktop/tablet-first.

## 3. Defects found while building
- RLS recursion between `annotation_schemas` and `annotation_schema_versions` → resolved with a read-only `annotation_schema_visible` definer helper (revoked from public/anon/authenticated).
- Rate-limit configuration above 1000/min was rejected by the limiter → draft autosave limit set to 900/min.
- Annotator task list became empty once a task closed because `media_files` RLS hid the media row → left join on media.

## 4. Automated checks (local, 2026-12-01)
| Check | Result |
|---|---|
| pytest | 208 passed (13 Phase 12 + 3 i18n) |
| Static migration validation | 16 files passed |
| pgTAP (15 suites, migrations applied twice) | 332 passed (13 new) |
| Isolated e2e Phase 08–12 (fresh database, mocked providers/storage) | 187/187 passed (44 new) |
| ruff (F) | passed |
| Web tsc / ESLint (0 errors, 12 pre-existing warnings) / next build; Expo tsc | passed |
| CI on `f9193b8`, `3e31c5d`, `3af2df2` | success |
| Migration file md5 | `280bdc7d6d4ddf3382a3bcb4a98f45a9` |

## 5. Gaps
- Hosted migration `20261201000100` applied and services re-pinned to `3de167b` on 2026-12-01 under owner authorization (see `docs/operations/RELEASE_EVIDENCE_2026-11-30.md`).
- Keypoint/pose and review-only service types stay inactive (no workspace tool yet).
- No browser screenshot review of the annotation workspace was taken; it reuses existing PWA tokens/components.
- Dataset manifest, rights manifest, delivery grants and buyer acceptance are Phase 13.
- Localization status of this phase is recorded in `I18N_AUDIT_2026-12-01.md`.
