# EgvoX Capture for Android

Native contributor app: Kotlin, Jetpack Compose, Android 10 (API 29) or later.

| Part | Contents |
|---|---|
| `core/` | Plain JVM module: configuration, sign-in, session, API client, device registration, sealing, signature verification. |
| `app/` | The app: Android Keystore, SQLCipher database per account, screens. |

## Run

1. Copy `capture.properties.example` to `capture.properties` and fill in the public addresses and publishable key.
2. Open this folder in Android Studio and run `app`.

Without these values the app shows a configuration screen. It refuses a secret or service-role key.

## Test

```sh
./gradlew :core:test :app:testDebugUnitTest   # screens are drawn to app/build/screens
./gradlew :app:lintDebug
./gradlew :app:connectedDebugAndroidTest      # emulator or phone
./gradlew :app:assembleRelease && ./smoke-release.sh   # starts the shrunk build on a connected emulator
./gradlew :app:assembleRelease && ./check-release-apk.sh app/build/outputs/apk/release/app-release-unsigned.apk
```

`.github/workflows/capture-android.yml` runs all of them.

## Generated files

`ui/theme/EgvoxTokens.kt` and `res/values*/capture_strings.xml` come from `packages/design-system/capture`. Do not edit
them; from the repository root run:

```sh
node packages/design-system/capture/generate.mjs --phase C11 --platform android
```

Icons and `capture_brand_mark` are copies of `packages/design-system/capture/assets/android/res`, with
`mipmap-anydpi-v26` stored as `mipmap-anydpi` because the minimum version is above 26.
