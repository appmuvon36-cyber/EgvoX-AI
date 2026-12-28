# Capture C6: phones and on-device models in the admin console

Two more tabs in the console module for Capture. No migration and no new endpoint.

| Tab | Who | What |
|---|---|---|
| Phones (FR-C-95) | Super Admin, the only role with `capture.device.manage` | Registered phones, the two risk signals (integrity check failed, another phone of the account revoked before), revocation with a reason |
| AI models (FR-C-94) | Data Operations and Super Admin | Model files (hash in the browser, resumable upload, server check), bundle drafts from a pasted manifest with rights per model, publishing, new version, revocation of a bundle or one model |

| Part | Files |
|---|---|
| Screens | `apps/web/workspace/CaptureDevicesView.tsx`, `CaptureModelsView.tsx`, `CaptureAdminViews.tsx` |
| Shared list and reason field | `apps/web/workspace/capture-admin-ui.tsx` (`usePages`, `PagedList`, `ReasonField`) |
| Rules, labels, refusal texts | `lib/capture-admin.ts`, `lib/capture-admin.test.mjs` |
| Upload | `lib/media-upload.ts`, unchanged |

Rules that are easy to miss:

- Publishing a bundle signs it. It does not enable detection, which waits for OD-C1. The screen says so.
- Rights may be missing in a draft; the server then refuses to publish and the screen names the model.
- The upload address and its token are never shown or logged. As for Marketplace media, the browser keeps the resume address in
  `localStorage` until the upload ends.
- The models tab stays mounted after its first use, so an upload or a draft survives a switch to another tab.

| Check | Result |
|---|---|
| `node --test lib/capture-admin.test.mjs` | 14 passed |
| ESLint on the changed folders, `tsc --noEmit`, `next build` | Passed, no errors |
| Chromium, production build, simulated API and storage, EN and ID, 1280 px and 375 px (phones: ID 1280, EN 375) | Passed: paging, revocation, expired TOTP check with entries kept, file too large, damaged upload, repeated upload, incomplete and invalid manifests, refused and successful publication, new version |

| Gap | State |
|---|---|
| Use against the real API and storage | UNVERIFIED: the C6 routes and migration are not live, so the models tab shows an error until they are |
| Files above the storage plan limit | Storage refuses them; the screen says the file is too large |
| Canary release, on/off per version | Not in the contract yet |
