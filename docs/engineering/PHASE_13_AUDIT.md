# Phase 13 — Dataset Packaging & Delivery

Date: 2026-12-01. Canonical scope: Master PRD v1.3 Phase 13, §10.1 (rights registry), §10.2 (consent and privacy), §10.3
(rights gate), §18.3 Rights tables and AGENTS.md §2/§8 (upload does not transfer rights; missing or inconsistent rights block
commercial delivery). Baseline: `main` after Phase 12 (`23abdc4`). Exit criterion: the Vendor receives a complete package
according to the Work Order and license. Enterprise delivery through Official Projects remains Phase 16.

## 1. Deliverables → implementation
| PRD deliverable | Implementation |
|---|---|
| Rights manifest (and the rights gate it depends on) | `media_rights_declarations`: per QA-accepted media version the contributor declares ownership basis, operational processing grant (required), participant consent, bystander handling, location data, site permission, sensitive environment, evidence references (document SHA-256 computed in the browser; documents stay with the contributor) and a statement. Facts are immutable; a new declaration supersedes an open one. Only an independent platform rights reviewer (`compliance_officer`, `data_operations`, `super_admin`; never the contributor or a member of the recruiting organization) can verify or reject — enforced by a database guard. Contributors can revoke a verified declaration (consent revocation); affected packages are reported and their managers notified. |
| Dataset manifest / file inventory / metadata export / annotation export | Validation freezes a draft into five immutable `dataset_manifests` with canonical SHA-256: dataset (package, license, counts, digests of the other four), inventory (file name, checksum, size, MIME, Work Order), metadata (container, codecs, duration, resolution, fps, QA decision, capture specification version), annotation (accepted Phase 12 output per file) and rights (per-file facts, evidence hashes, reviewer timestamp, license, ownership notice). No storage keys, signed URLs, contact data or private evidence descriptions are included. Inventory is also available as CSV (formula-neutralized). |
| Versioning | `dataset_packages` versions per project (`unique(project_id,version)`, parent link). Lifecycle `draft → validated → delivered → accepted / changes_requested → superseded`, plus `canceled`; validated content is immutable (guard). One open version per project. After a change request, a new version carries over every file that still passes the rights gate and reports the rest. |
| Delivery workspace | Web Vendor "Deliveries": candidates with rights state and license options from Work Order rights terms, draft builder (add/remove files), validate & freeze, deliver, manifests, grants, downloads, acceptance and new version. Packages contain only QA-accepted media with a verified declaration and a Work Order license identical to the package license (license/territory/duration/permitted use; AI training is recorded separately as not specified/not granted/granted). Delivering marks the media versions `delivered`. |
| Download / access grants | `delivery_grants` to active members of the receiving organization only, at most 30 days, with a download quota; revocable. Each file download is a short-lived signed URL (≤ 15 min) issued against an active grant, counted, and audited in `media_access_events` (purpose `delivery`) and `delivery_events`; revoked rights or retention end deny the download. |
| Buyer acceptance | `package_acceptances` (immutable) by members with `vendor.delivery.accept` (Vendor owner/admin) against the delivered manifest digest, with five objective criteria (inventory, metadata, annotation, rights manifest, license). Acceptance requires every criterion met; a change request needs an unmet criterion and notes. The database blocks acceptance when any packaged file lost verified rights or QA acceptance. |

## 2. Clients
- Web: freelancer "Deliveries" tab → rights & consent declarations and revocation; Vendor "Deliveries" tab → delivery workspace; Data Ops "Packaging & Delivery" / "Content & Consent Review" and Super Admin "Rights & Compliance" → independent rights review queue and delivery overview.
- Expo: "Rights & deliveries" screen with rights review status and download grants. Documented deviation: declaring rights (document fingerprinting), building packages and acceptance are Web-only desktop operations (PRD §14.4.3); native parity follows Phase 18.

## 3. Defects found while building
- Platform rights reviewers could not list declarations because the queue joined Work Order, organization and media tables they cannot read (RLS) — the queue now uses the read-only `rights_declaration_context` definer (caught by e2e).
- Contributors cannot see packages (correct), so revocation impact is computed by a narrow `rights_revocation_impact` definer that returns identifiers only (caught by e2e).
- Phase 06 `DRAFT_NOTICE` still told users that offers and Work Orders were "not available yet"; corrected (found during the localization follow-up).

## 4. Automated checks (local, 2026-12-01)
| Check | Result |
|---|---|
| pytest | 216 passed (6 Phase 13, 2 new i18n) |
| Static migration validation | 17 files passed |
| pgTAP (16 suites, migration applied twice) | 353 passed (21 new) |
| Isolated e2e Phase 08–13 (fresh database, mocked providers/storage) | 234/234 passed (47 new) |
| ruff (F) | passed |
| Web tsc / ESLint (0 errors) / next build; Expo tsc | passed |
| Authenticated page render (local, both locales) | see `I18N_AUDIT_2026-12-01.md` |
| CI on `50371b7` (backend + 16 pgTAP suites on the Supabase image), `9ed52a9`, `c1396dd`, `3538922` | success |
| Migration file md5 | `4df9806aa56050ea5a35895ac72150cb` |

## 5. Gaps
- Hosted migration `20261202000100` applied and services re-pinned to `02d8bb6` on 2026-12-01 under owner authorization (see `docs/operations/RELEASE_EVIDENCE_2026-11-30.md`).
- Evidence documents are not uploaded to EgvoX storage; only their fingerprints are recorded and reviewers request the documents outside the platform. A private evidence store with retention rules can follow when required.
- Retention/deletion policies and data-subject requests (§18.3 `retention_policies`, `data_subject_requests`) are not implemented in this phase.
- Enterprise delivery and enterprise acceptance (Official Projects) are Phase 16.
- No browser screenshot review of the delivery screens was taken; they reuse existing PWA tokens and components.
