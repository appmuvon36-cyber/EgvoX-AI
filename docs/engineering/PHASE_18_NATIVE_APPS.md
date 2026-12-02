# Phase 18 — Native Android & iOS Applications (Expo)

Date: 2026-12-02. Scope: Master PRD v1.3 Phase 18 — Expo app architecture; auth and persona navigation; freelancer service
management; project browsing/applications; order/milestone tracking; secure upload workflow; notifications; vendor/enterprise
companion views; store builds and release configuration. Exit: Android and iOS builds pass release checks and core mobile
workflows function against production-like APIs. ADR-0002 (Expo pull-forward) and AGENTS.md §3 (same FastAPI contracts,
Web PWA visual language) apply.

## 1. Deliverables → implementation
| Deliverable | Implementation |
|---|---|
| Expo app architecture | `apps/mobile` (Expo SDK 58, expo-router, TypeScript). Same `/api/v1` FastAPI contracts as the Web PWA; Supabase Auth session in the OS secure store; no service-role key or business CRUD to Supabase. |
| Auth and persona navigation | Login/registration, persona-aware tabs (freelancer, vendor, enterprise) from `/me` and `/me/roles` (since Phase 02–07). |
| Freelancer service management | New `app/services.tsx`: create, edit (draft / changes requested), submit for moderation, archive price-free capability listings (`/freelancer/services*`); the server rejects commercial terms. |
| Project browsing / applications | Public catalog tab, project detail and applications (since Phase 05–06). |
| Order / milestone tracking | Work Orders, milestones, change requests, capture specification acknowledgement, QA, acceptance and disputes (since Phase 07–11). |
| Secure upload workflow | New native upload (`src/upload.ts`, `src/MediaUploader.tsx`): pick a video, SHA-256 computed on device in 4 MB chunks (multi-GB files never held in memory), private upload session per authorized Work Order, resumable TUS upload with the session's one-object signed token (resume location kept in the secure store), completion; replacement upload for files returned for rework. The server re-verifies checksum/size/type, scans for malware and quarantines. |
| Notifications | In-app notification list (since Phase 05) plus native push: opt-in per device, Expo push token registered for the signed-in user (`/me/push-tokens`), revoked on sign-out or opt-out; tokens revoked automatically for suspended accounts or devices reported as unregistered. The push worker (`workers/push_notifications.py`, `egvox_worker`) delivers each new notification once per device, localized, with only notification id and resource reference as data. Tapping a push opens the notification list. |
| Vendor / enterprise companion views | Billing, recruitment, enterprise requests, Official Project production, invoices and credit notes (since Phase 08–17). |
| Store builds and release configuration | `app.json`: store identifiers `ai.egvox.app` (iOS bundle id, Android package), version 1.0.0, build number / versionCode 1, runtime version policy, iOS export-compliance flag and photo-library usage text, Android `POST_NOTIFICATIONS` and blocked microphone/location permissions, notification plugin. `eas.json`: development, preview (internal APK) and production (AAB / App Store) profiles with remote version auto-increment and a production submit profile (Play internal track, draft). |

## 2. Security
- Push tokens: RLS (own rows only), written through definer functions, no browser-role access; deliveries are worker-only.
  Push content equals the in-app notification (no additional personal data). Optional `EXPO_PUSH_ACCESS_TOKEN` stays server-side.
- Upload: no storage credentials in the app; one-object, expiring signed token per session; the server is the authority on
  checksum, size, MIME, malware and quarantine.
- No secrets in the app bundle: only `EXPO_PUBLIC_*` publishable values, supplied by the build environment.

## 3. Release checks (automated, 2026-12-02)
| Check | Result |
|---|---|
| Expo TypeScript | passed |
| `expo config --type public` (identifiers, plugins, runtime version) | passed |
| Offline Android and iOS release bundles (`expo export --platform android --platform ios`, Hermes bytecode) | passed (both bundles produced); now in CI |
| pgTAP (25 suites) | 538 passed (10 Phase 18) |
| pytest | 247 passed (3 Phase 18) |
| Isolated e2e (fresh database, push service mocked) | 513/513 passed (8 Phase 18: token validation, own-device listing, single delivery per device, localized content, unregistered-device revocation, sign-out revocation) |

## 4. Owner actions required for store builds (cannot be performed from this repository)
- Create/link the Expo (EAS) project (`eas init`) — this fills `expo.extra.eas.projectId`; push stays disabled ("not configured
  for this build") until it is set.
- Set build environment values in EAS: `EXPO_PUBLIC_API_URL`, `EXPO_PUBLIC_SUPABASE_URL`, `EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY`.
- Apple Developer Program and Google Play Console accounts, signing credentials (EAS-managed), store listings, privacy labels /
  data safety forms, then `eas build --profile production` and `eas submit`.
- Optional: `EXPO_PUSH_ACCESS_TOKEN` on the API service (Railway) for Expo enhanced push security.
- After publication, set `NEXT_PUBLIC_ANDROID_STORE_URL` / `NEXT_PUBLIC_IOS_STORE_URL` on the web service so the landing badges
  link to the listings (until then they show "Coming soon").

## 5. Gaps (disclosed)
- Native store binaries are not produced in CI (requires the owner's EAS and store accounts); device testing on physical
  Android/iOS hardware has not been performed (AGENTS.md §9 permits automated checks only).
- Some advanced flows stay deliberately on the Web PWA (offer authoring, project authoring, KYB/MFA enrolment, annotation
  workspace, rights declaration forms), with in-app links; listed as companion scope.
- Hosted migration `20261211000100` and deployment need owner authorization.

## 6. CI evidence
- `416e3e8` (landing/PWA/Data Ops) and `323c372` (Phase 18): all jobs passed except the dependency scan, which flagged a newly
  published advisory (CVE-2026-140252, HIGH) in transitive `tar` 7.5.23 via `@tailwindcss/oxide` 4.1.11 — not introduced by
  these changes.
- `0f4a7b9`: Tailwind patch upgrade 4.1.11 → 4.1.18 removes `tar` from the dependency tree (landing page pixel-identical in an
  automated screenshot diff). EgvoX CI **success** — all jobs, including Trivy, Expo config validation and Android/iOS bundles,
  and the Phase 18 pgTAP suite.
