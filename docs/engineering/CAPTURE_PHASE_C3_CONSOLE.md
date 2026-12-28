# Capture C3: admin console

Screens for staff to manage recording profiles and tasks, and the minimum age per country. Design: `docs/capture/CAPTURE_ADMIN_CONSOLE.md`.

## 1. Files

| Part | Files |
|---|---|
| Module "Capture Tasks & Profiles" in `/ops` and `/admin` | `apps/web/workspace/CaptureAdminViews.tsx`, `DataOpsPortal.tsx`, `SuperAdminPortal.tsx` |
| Profiles: list, form, JSON preview, publish, new version | `apps/web/workspace/CaptureProfileViews.tsx` |
| Tasks: list, draft, copy, rights checklist, release, revoke | `apps/web/workspace/CaptureTaskViews.tsx` |
| Shared parts, renewed TOTP check without losing entries | `apps/web/workspace/capture-admin-ui.tsx` |
| Form values to API documents, refusal texts | `lib/capture-admin.ts`, `lib/capture-admin.test.mjs` |
| Minimum age in the country form | `apps/web/workspace/GlobalOperationsViews.tsx`, `lib/global-config.ts` |
| Error code and details on a refused call | `packages/api-client-ts/index.ts` |

No migration and no new endpoint. One change to an existing form: the country form now stays open when saving fails, so entries are kept.

## 2. Checks

| Check | Result |
|---|---|
| `node --test lib/capture-admin.test.mjs` (now also in CI) | 9 passed |
| ESLint, `tsc --noEmit`, `next build` | Passed, no errors |
| Documents from the forms against the backend's JSON Schema and request models | Accepted; undecided audio is refused for publishing only |
| Chromium against the production build with a simulated API, EN and ID, 1280 px and 375 px | 24 task and profile steps and 2 country runs passed |

The browser runs cover: an expired TOTP check, publishing without a signing key, a rights item that went missing before release, revoke,
copy, paging, dialog focus and Escape, no page side-scroll, and a minimum age that is set, cleared or left alone. The simulated API is not
in the repository.

React reports an occasional hydration warning (#418) on `/admin` under load. It happened at the same rate before this change (6 of 64
loads, then 5 of 64).

The public site header and footer no longer show around the console under `/id/ops` and `/id/admin` (`SiteHeader.tsx`, `SiteFooter.tsx`).
`/id/workspace` and the `/id` dashboards have the same path check and were left unchanged, because they belong to the Marketplace.

## 3. Security notes

- FastAPI checks role, AAL2 and a recent TOTP again on every call; the screens only hide what cannot work.
- Staff confirm two rights items. The other six keep the server's answer.
- Undecided values (OD-C1, OD-C6) are sent as `unset` placeholders. The forms suggest no age, limit or video value.

## 4. Gaps

| Point | State |
|---|---|
| Use against the real API | UNVERIFIED: the C3 migration and API deployment come first |
| Production console | Not deployed. `egvox-admin` and `egvox-web` do not follow `main` |
| Publishing a profile | Needs the signing key in Railway |
| Releasing a task | Needs published legal documents, a minimum age, approved retention and an audio decision |
