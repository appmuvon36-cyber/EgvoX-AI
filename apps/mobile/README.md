# EgvoX Mobile (Expo) — Phase 02–07 foundation

Authorized early start of Phase 18 limited to existing Phase 02–07 capabilities (see `docs/engineering/ADR-0002-expo-pull-forward-phase-02-07.md`).

- Expo SDK 58, TypeScript, expo-router. Theme from `packages/design-system/tokens.ts` (shared with the Web PWA).
- Auth: Supabase Auth REST with the publishable key; tokens in `expo-secure-store`. Business calls: FastAPI `/api/v1` with `Authorization: Bearer`.
- No fixtures or demo data; if configuration is missing the app shows a configuration error.

```bash
cp .env.example .env   # publishable values only
npm ci
npm run typecheck
npx expo start
```

Not included yet (Phase 18): private media upload, push notifications, store builds/signing, offline sync, release checks.
