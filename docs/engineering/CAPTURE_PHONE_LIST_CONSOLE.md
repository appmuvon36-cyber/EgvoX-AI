# Capture phone list in the console (FR-C-07)

| Part | Files |
|---|---|
| "Phone list" tab: add, edit, activate and retire a phone | `apps/web/workspace/CapturePhoneListView.tsx`, `CaptureAdminViews.tsx` |
| Name of a registered phone, and "Add to list" for an unknown one | `CaptureDevicesView.tsx` |
| Rules and refusal text | `lib/capture-admin.ts`, `lib/capture-admin.test.mjs` |

Contract: `packages/api-contracts/capture/openapi-c2-c5.draft.yaml` (ab71bab, 2cacd3f). No migration and no endpoint here. Who: Super Admin
(`capture.device.manage`).

- No phone is entered or suggested by the console. A recommended phone needs the link of its specification.
- "Tested" shows only for an entry with a test report.
- The tab is hidden while the server answers 404, so the console can be released before the API.

| Check | Result |
|---|---|
| `node --test lib/capture-admin.test.mjs` | 21 passed |
| ESLint on the changed folders, `tsc --noEmit`, `next build` | Passed, no errors |
| Chromium, production build, simulated API: EN 375 px and ID 1280 px for this tab; all other Capture screens again | Passed: draft from an unknown phone, missing link, one-language note, expired TOTP check with entries kept, code already taken, test report, named phone, server without the list |

| Gap | State |
|---|---|
| The API routes | Not built yet by the backend; the screen follows the contract only |
| Use against the real API with a staff account | UNVERIFIED |
| Deployment | Live on adm.egvox.com since 2026-12-30 (ddb1397), approved by the owner; the tab stays hidden until the API has the routes |
