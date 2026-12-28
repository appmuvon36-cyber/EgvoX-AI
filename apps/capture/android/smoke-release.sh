#!/usr/bin/env bash
# Starts the shrunk release build once. The other phone tests use the debug build and would not notice what shrinking removed.
set -euo pipefail

sdk=${ANDROID_HOME:?}
apk=app/build/outputs/apk/release/app-release-unsigned.apk
signer=$(find "$sdk/build-tools" -name apksigner | sort -V | tail -1)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# A key for this run only.
keytool -genkeypair -keystore "$work/key" -storepass for-this-run -alias key -keyalg RSA -dname CN=ci 2> /dev/null
"$signer" sign --ks "$work/key" --ks-pass pass:for-this-run --out "$work/app.apk" "$apk"
adb uninstall ai.egvox.capture > /dev/null 2>&1 || true
adb install "$work/app.apk"
adb logcat -c
adb shell am start -W -n ai.egvox.capture/.MainActivity
sleep 15
adb logcat -d -b crash
adb shell uiautomator dump /sdcard/screen.xml > /dev/null
adb shell cat /sdcard/screen.xml | grep -oE '(text|content-desc)="[^"]+"' | sort -u
adb shell pidof ai.egvox.capture
echo "The release build runs"
