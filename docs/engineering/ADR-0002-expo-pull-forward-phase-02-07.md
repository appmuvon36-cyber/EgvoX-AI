# ADR-0002: Authorized pull-forward of the Expo native app for Phase 02–07 scope

- Status: Accepted — authorized by the project owner on 2026-11-30 (in-session decision: "Revisi tercatat: Expo s/d Phase 07")
- Scope: Phase revision record required by AGENTS.md §1 and §11 and Master PRD §29

## Context
Master PRD v1.3 places React Native Expo in **Phase 18**, which depends on Phases 04, 05, 07 and 09. AGENTS.md forbids pulling later-phase work forward without a documented PRD/phase revision. The project owner asked for the Expo app and backend to be built together with Phase 07, and chose a recorded revision limited to features that already exist through Phase 07.

## Decision
1. Pull forward an **Expo app foundation** (`apps/mobile`) covering only Phase 02–07 capabilities that already have FastAPI contracts:
   authentication and session, persona-aware navigation, public project and freelancer catalogs, project applications,
   applications/invitations/screening for freelancers, Vendor discovery entry points, recruitment inbox and offer actions,
   agreements, Work Orders and notifications.
2. The app adopts the existing Web PWA visual language: it consumes the Phase 01 platform-neutral token contract
   (`packages/design-system/tokens.ts`) for color, spacing and radii, and mirrors Web PWA screen composition and copy.
3. Same business contracts: every business call goes to FastAPI `/api/v1` with a Supabase Auth bearer token.
   Supabase is used only for authentication (publishable key); no service-role credential and no direct business CRUD.
4. Remain in Phase 18 (not pulled forward): secure private media upload (depends on Phase 09), push notifications,
   store build/signing/release configuration, offline sync, device-specific capture flows, and release checks.
5. Phase 18 remains "not started" in the roadmap; this foundation is recorded as a dependency-limited early start and
   does not change the Phase 08–17 order.

## Documented platform deviations (AGENTS.md §3)
- Web cookies + same-origin BFF/CSRF cannot be used by a native client; native stores Supabase tokens in the OS secure
  store (`expo-secure-store`) and calls FastAPI directly with `Authorization: Bearer`. Impact: FastAPI CORS is not
  involved; token refresh is handled client-side against Supabase Auth.
- Web sidebar navigation maps to a native bottom tab bar per persona (the Web PWA already uses a bottom bar on mobile).
- Long Web forms (offer terms builder, project builder, KYB evidence upload) are not duplicated natively; native shows
  the record and links the user to the Web PWA for these authoring flows. Impact: Vendors author offers/projects on web.

## Consequences
- Native and web share API contracts and server-side rules; there is no client-side authorization or financial logic.
- Automated checks for the app are TypeScript type-checking in CI; device/simulator testing and store builds are Phase 18
  release work and are not claimed.
