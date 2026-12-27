# apps/capture: scope

Native EgvoX Capture apps for contributors: `android/` (Kotlin, Compose) and `ios/` (Swift, SwiftUI).

Follow the root `AGENTS.md` and `docs/capture/AGENTS_CAPTURE.md`; the stricter rule applies. No Capture code belongs in
`apps/mobile` or the web app, and the apps call only FastAPI `/api/v1` and Supabase Auth.
