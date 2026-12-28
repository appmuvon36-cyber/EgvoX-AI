# Capture C7: guidance texts in the admin console

A "Guidance texts" tab in the console module for Capture (FR-C-93), for Data Operations and Super Admin. Staff write a version of the
English and Indonesian texts, review them, and publish. Publishing approves the texts and freezes them. No migration and no new endpoint.

| Part | Files |
|---|---|
| Screen | `apps/web/workspace/CapturePromptsView.tsx`, `CaptureAdminViews.tsx` |
| Rules, labels, refusal texts | `lib/capture-admin.ts`, `lib/capture-admin.test.mjs` |

| Check | Result |
|---|---|
| `node --test lib/capture-admin.test.mjs` | 16 passed, one of them against the shared example catalog |
| ESLint on the changed folders, `tsc --noEmit`, `next build` | Passed, no errors |
| Document written by the form, against `prompt-catalog.schema.json` with the backend validator | No issues |
| Chromium, production build, simulated API, EN and ID, 1280 px and 375 px | Passed: text rules, expired TOTP check with entries kept, missing signing key, publication, new version, edit |

| Gap | State |
|---|---|
| Use against the real API | UNVERIFIED: the C7 routes and migration are not live, so the tab shows an error until they are |
| Choosing a catalog in a recording profile | Not built. Each text needs a cooldown in the profile, and those values wait for OD-C1. The profile form keeps sending no catalog |
| Voice guidance | Off until OD-C6 |
