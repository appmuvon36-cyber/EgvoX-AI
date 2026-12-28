# Capture C5: processing monitor in the admin console

A third tab, "Processing", in the console module for Capture (FR-C-96). Staff see the media queue, filter it by status, and queue a
failed job again with a reason that the server writes to the audit log.

| Part | Files |
|---|---|
| Screen | `apps/web/workspace/CaptureProcessingView.tsx`, `CaptureAdminViews.tsx` |
| Labels and the `job_not_requeueable` text | `lib/capture-admin.ts`, `lib/capture-admin.test.mjs` |

No migration and no new endpoint.

| Check | Result |
|---|---|
| `node --test lib/capture-admin.test.mjs` | 10 passed |
| ESLint on the changed folders, `tsc --noEmit`, `next build` | Passed, no errors |
| Chromium, production build, simulated API, EN and ID, 1280 px and 375 px | Passed: filter, paging, requeue, expired TOTP check with the reason kept, a job that is no longer failed |

| Gap | State |
|---|---|
| Use against the real API | UNVERIFIED: C5 is not active on the server |
| Queue depth as a number (FR-C-96) | Not shown. The API returns pages of jobs without totals |
| Marketplace files in the list | Shown and marked "Not a Capture recording", because one queue serves both |
| Device list and revocation (FR-C-95) | The API exists; no console screen yet |
