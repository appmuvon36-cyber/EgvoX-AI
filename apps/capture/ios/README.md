# EgvoX Capture for iOS

Native contributor app: Swift 6, SwiftUI, iOS 17 or later, no third-party packages.

| Part | Contents |
|---|---|
| `CaptureCore/` | Swift package without UI: configuration, sign-in, session, API client, telemetry, signature verification. Its tests also run on Linux. |
| `EgvoXCapture/` | The app: Keychain, encrypted SQLite store, screens. New files are picked up by the Xcode project automatically. |
| `EgvoXCaptureTests/`, `EgvoXCaptureUITests/` | Platform tests, and UI tests against a localhost stub that lives only in the test runner. |

## Run

1. Copy `Config/Local.example.xcconfig` to `Config/Local.xcconfig` and fill in the public addresses and publishable key.
2. Open `EgvoXCapture.xcodeproj` in Xcode 26 and run the `EgvoXCapture` scheme.

Without these values the app shows a configuration screen. It refuses a secret or service-role key.

## Test

```sh
swift test --package-path CaptureCore      # CryptoKit signature tests need macOS
xcodebuild test -project EgvoXCapture.xcodeproj -scheme EgvoXCapture \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  EGVOX_API_URL=http://localhost:8099 EGVOX_SUPABASE_URL=http://localhost:8099 \
  EGVOX_SUPABASE_PUBLISHABLE_KEY=ci-placeholder-not-a-secret
```

`.github/workflows/capture-ios.yml` runs both, builds a release and scans the bundle.

## Generated files

`EgvoXCapture/Generated` and `Resources/*.lproj` come from `packages/design-system/capture`. Do not edit them; from the repository root run:

```sh
node packages/design-system/capture/generate.mjs --phase C11 --platform ios
```
