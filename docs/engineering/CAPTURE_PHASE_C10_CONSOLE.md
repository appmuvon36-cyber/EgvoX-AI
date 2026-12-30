# Capture C10: quality rules and automated evidence in the console

| Part | Files |
|---|---|
| "Quality rules" tab (FR-C-92): draft, edit, publish and new version of a QA policy | `apps/web/workspace/CaptureQualityViews.tsx`, `CaptureAdminViews.tsx` |
| Optional published policy in a task draft, and its name in the task details | `CaptureTaskViews.tsx` |
| Automated evidence beside a recording in the existing QA review (FR-C-64, FR-C-65) | `CaptureEvidence.tsx`, `QaViews.tsx` |
| Rules, labels, refusal texts | `lib/capture-admin.ts`, `lib/capture-admin.test.mjs` |

No migration and no new endpoint. Who: Data Operations and Super Admin (`qa.operations.manage`); the evidence follows the existing review access.

- No limit, deadline or share is suggested. An empty limit is sent as the OD-C1 placeholder and only in a check that is off. An empty
  deadline or share is left out.
- "Required check" is a hard gate. The outcome that staff choose decides hard or soft, so an invalid pair cannot be entered.
- While the server hides the evidence, the review says so and shows no class. A failed required check asks for a tolerance before accepting.
- A recording sent before its checks finished says so and asks for a review of the whole recording. The server does not send this state yet.
- An "at most" limit may be 0; the deployed server refuses 0 until its next release.
- The review of a Marketplace file has no `capture_evaluation` and looks the same as before.

| Check | Result |
|---|---|
| `node --test lib/capture-admin.test.mjs` | 20 passed, one of them against the shared example policy |
| ESLint on the changed folders, `tsc --noEmit`, `next build` | Passed, no errors |
| Document written by the form, against `qa-policy.schema.json` with the backend validator | No issues |
| Chromium, production build, simulated API, EN and ID, 1280 px and 375 px | Passed: undecided limit, refused and successful publication, expired TOTP check with entries kept, choice in a task draft, hidden and failed evidence in a review, a file without evidence |

| Gap | State |
|---|---|
| Use against the real API with a staff account | UNVERIFIED |
| Values of a first policy | Owner decision, after the OD-C1 measurements |
| Deployment | Live on adm.egvox.com since 2026-12-30 (ddb1397), approved by the owner |
