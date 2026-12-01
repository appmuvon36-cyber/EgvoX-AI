# Phase 17 — Compliance block (rights evidence storage, retention, data subject requests)

Date: 2026-12-01. Scope: first block of Phase 17 per `PHASE_17_PLAN.md` §2 items 1–3. Canonical sources studied before
implementation: Master PRD v1.3 §2.1 (Compliance Officer: rights, consent, retention, data requests), §2.2 (audit of role,
licence and permission changes), §3.4.4–3.4.5 (privileged sessions, MFA, consent/rights review in Data Operations), §7.1–7.6
(private storage, file lifecycle `… → retained/expired/deleted`, access model), §10.1 (rights registry incl. retention and
deletion, consent revocation), §10.2 (data minimisation, retention period, data subject requests; "not legal advice"), §10.3
(rights gate), §10.4 (portfolio evidence), §18.1/§18.3 (explicit retention/deletion workflows; `retention_policies`,
`data_subject_requests`), §18.5 (allowed and denied RLS paths tested), §20.2–20.3 and §20.7 (break-glass, file security,
audit of data export/deletion), §32 item 9 (retention schedule per data category is an owner decision; developers provide
configuration). Baseline: `a04b207`.

## 1. Requirements → implementation
| Requirement | Implementation |
|---|---|
| Rights evidence storage (§10.1–10.3) | Existing private evidence store (`rights_evidence_documents`, Phase 04) reused for media rights declarations: uploads are now malware-scanned (infected files refused and never stored; scanner unavailable → document unusable until a rescan passes). Declarations reference stored documents by id; the SHA-256 is taken from storage, not the client; a database guard requires the contributor's own, clean, unrevoked document with a matching fingerprint. The contributor and independent rights reviewers (not members of the recruiting organization) open evidence through an audited, fingerprint-verified download. |
| Retention policies (§10.1, §18.1, §32.9) | `retention_policies` for 8 data categories with retention days, statutory minimum, action (purge/retain), legal basis, automation flag and owner review state; append-only version history; changes only through an audited function (reason required, never below the minimum, re-approval required); approval restricted to Super Admin with recent MFA. **Seeded values are configuration awaiting owner/legal review.** Financial records and audit logs are retain-only (no automated purge). |
| Retention execution (§7.4, §20.3) | Retention sweeps (rejected media, rights evidence, portfolio media, privacy export copies) schedule purges through the existing workers and are logged (`retention_runs`, audit). Rejected-media retention follows the policy. |
| Legal holds (§20.2) | `legal_holds` on users, organizations, Work Orders, media files, disputes and Official Projects; immutable terms, release with reason, never deleted. Holds suspend media and evidence purges (worker checks plus database backstops) and block erasure. Evidence that supports a declared/verified rights declaration is protected from purge. |
| Data subject requests (§10.2) | Self-service requests (web Account panel and Expo) with identity from the authenticated session; operator-recorded requests for people without accounts (e.g. bystanders in footage) with minimised references and related resources; jurisdiction response windows (configurable, owner review) and one documented extension; lifecycle guard (identity before processing, outcome required, partial fulfilment lists retained-record exceptions); append-only event history; subject notifications. |
| Access / portability | Personal data export built server-side from the subject's own records across domains, without storage keys or other people's data; stored with digest, 7-day expiry and a download limit; purged by the `dsr_exports` retention sweep. |
| Erasure | Assessment lists blocking obligations (legal hold, open Work Orders, open disputes, organization ownership) and retained records (financial, contracts, granted licences). Erasure (recent MFA) de-identifies the profile, archives freelancer profile and listings, revokes portfolio previews (purge scheduled), ends freelancer roles and memberships; contract, payment and rights records are retained and listed as exceptions. |
| Control plane UI | Compliance console in Data Operations ("Compliance & Privacy") and the Super Admin Rights module: overview, request queue and processing, retention policies and sweeps, legal holds, evidence awaiting scan. |

## 2. Security
- 8 new tables with RLS; no browser-role privileges; policies change only through definer functions; definers revoked from browser roles and granted to server roles only; compliance actions audited through a restricted audit function.
- No new secrets; no real-user or live testing.

## 3. Automated checks (local, 2026-12-01)
| Check | Result |
|---|---|
| pytest | 235 passed (4 Phase 17) |
| Static migration validation | 22 files passed |
| pgTAP (21 suites) | 464 passed (32 Phase 17) |
| Isolated e2e Phase 08–17 (fresh database, mocked storage/providers, real ClamAV protocol) | 437/437 passed (46 new) |
| Web tsc / ESLint (0 errors) / next build; Expo tsc | passed |
| Migration md5 (`20261206000100`) | `4de833806648be1e36c9b513ac202b36` |

## 4. Changes to earlier behaviour (intended)
- Rights declarations no longer accept client-supplied evidence hashes; evidence must be a stored, scanned document (Phase 13 e2e updated accordingly).
- Phase 05/06/07 boundary tests now guard Phase 19 domains.

## 5. Gaps
- Retention periods and response windows require owner/legal confirmation before production reliance.
- Supabase Auth identities of erased accounts are not deleted (profiles are de-identified and disabled); removing the auth identity needs an owner decision on fraud/financial retention and the Auth admin integration.
- Restriction, objection and correction requests are processed as documented manual actions (no automated processing switch).
- Hosted migration and deployment need separate owner authorization. Next in Phase 17: finance (credit notes, dual-control bank transfer), oversight, audit viewer, reports.

## 6. CI evidence
- `e35440b` (includes `89401bc`, `ff031c8`): EgvoX CI **success** — backend pytest, static migration validation, 21 pgTAP suites on the Supabase image (incl. Phase 17), web build, Expo typecheck, security scans.
