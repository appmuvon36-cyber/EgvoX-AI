# Phase 10 — Capture Specification & Collection Operations

Date: 2026-11-30. Canonical scope: Master PRD v1.3 Phase 10, §5 (Egocentric Capture Specification), Scenario B step 4 and
Scenario C steps 9–10. Baseline: `main` after Phase 09 and the browser-access hardening.

## 1. Deliverables → implementation
| PRD deliverable | Implementation |
|---|---|
| Capture taxonomy | `capture_taxonomy_nodes`: category › subcategory › task, bilingual labels, PRD §5.1 categories as approved labels. Sensitive categories (e.g. healthcare) start inactive and cannot be activated without a recorded policy/legal review (DB constraint + API). Managed by `capture.taxonomy.manage`. |
| Capture specification templates | `capture_spec_templates` + immutable `capture_spec_template_versions`; fields from the PRD §5.2 catalog with a default requirement (required/optional/not applicable), no values. Managed by `capture.template.manage`. No template is seeded. |
| Capture specification (per project) | `capture_specifications` (vendor-owned draft) + immutable `capture_specification_versions` with canonical SHA-256. Drafts start from a template and/or the Phase 05 project specification; publishing validates every value against the catalog, requires values for required fields and refuses no-op versions. |
| Versioned SOP | Immutable `capture_sop_versions` with body SHA-256. |
| Work Order references an immutable version | `work_order_capture_bindings` (immutable). Binding version 1 is set by the recruiting organization; any later change needs an accepted, unused Change Request on that Work Order (PRD §5.3; DB check + API). The contributor is notified. |
| Contributor acknowledgement | Immutable `capture_acknowledgements` of the exact binding (spec + SOP version) with the SHA-256 of the acknowledgement statement. Capture sessions **and private uploads (Phase 09)** are blocked until the current binding is acknowledged. |
| Capture session | `capture_sessions`: planned → in_progress → completed/canceled (DB-guarded; closed sessions immutable); coarse location only (city/country, never GPS coordinates); device and mounting. |
| Submission tracking | `capture_session_media` links each file to one session; upload sessions can name the capture session and completion links the file automatically. Per-Work-Order submission summary from the private media registry. |
| Collection dashboard | Vendor organization dashboard (per Work Order: binding/acknowledgement, sessions, submitted files by status, validated duration, target), contributor dashboard, operations overview (`capture.operations.read`). Counts come only from real rows. |

QA validation against the bound version and accept/rework/reject decisions are Phase 11.

## 2. Clients
- Web: vendor "Production & Monitoring" tab → collection dashboard + capture specification editor (template/project import, field requirement editor, publish versions, SOP versions); Work Order detail → capture section (binding, field table, SOP, acknowledgement, sessions, submission tracking); freelancer Uploads tab → collection status; Data Ops "Capture & Collection" and Super Admin "Operations Monitor" → taxonomy, templates and overview.
- Expo: Work Order detail shows the bound specification, SOP and sessions, and lets the contributor acknowledge the version.

## 3. Defects found while building
- `INSERT … RETURNING` on `capture_specifications` failed RLS because the visibility helper (STABLE) cannot see the new row → organization check inlined in the SELECT policy (caught by e2e).
- Contributor binding attempt returned "switch organization" (409) instead of 403 → role checked first.

## 4. Automated checks (local, 2026-11-30)
| Check | Result |
|---|---|
| pytest | 174 passed (8 new) |
| Static migration validation | 14 files passed |
| pgTAP (13 suites, Supabase default privileges emulated) | 297 passed (15 new) |
| Isolated e2e Phase 08–10 (mocked providers/storage, fake clamd, real ffprobe) | 87/87 passed |
| Web tsc / ESLint (0 errors) / next build; Expo tsc | passed |
| CI `1086dfc` (backend + migration on the real Supabase image) | 6/6 jobs passed |
| CI `fc9b657` (runtime fixes) | 6/6 jobs passed |
| Hosted migration `20261130000700` (2026-11-30) | applied; md5 parity, RLS on all tables, 0 browser grants, advisor unchanged (see `RELEASE_EVIDENCE_2026-11-30.md`) |

## 5. Gaps
- No production smoke test or real-user flow was run (AGENTS.md §9); hosted verification is limited to read-only schema checks.
- Mobile capture-session planning and native upload remain Web-only until Phase 18.
- Change Requests do not yet carry a structured "capture specification" change type; any accepted Change Request on the Work Order authorizes one re-binding.
