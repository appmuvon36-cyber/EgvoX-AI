#!/usr/bin/env bash
# SEC-APP-1, SEC-APP-6 and SEC-APP-7 on the built artefact rather than on the source.
set -euo pipefail

apk=$1
sdk=${ANDROID_HOME:-$(sed -n 's/^sdk\.dir=//p' local.properties)}
aapt=$(find "$sdk/build-tools" -name aapt2 | sort -V | tail -1)
unpacked=$(mktemp -d)
trap 'rm -rf "$unpacked"' EXIT
unzip -q "$apk" -d "$unpacked"
test -f "$unpacked/classes.dex"

if grep -raqE 'service_role|BEGIN [A-Z ]*PRIVATE KEY|sb_secret_[A-Za-z0-9]|cap-000000-00|d75a980182b10ab7' "$unpacked"; then
  echo "Forbidden content in the APK"
  exit 1
fi

# RECEIVE_BOOT_COMPLETED and WAKE_LOCK let WorkManager go on with uploads after a restart of the phone (FR-C-32).
expected="android.permission.ACCESS_NETWORK_STATE
android.permission.CAMERA
android.permission.INTERNET
android.permission.RECEIVE_BOOT_COMPLETED
android.permission.RECORD_AUDIO
android.permission.VIBRATE
android.permission.WAKE_LOCK"
permissions=$("$aapt" dump permissions "$apk" | sed -n "s/^uses-permission: name='\(.*\)'$/\1/p" |
  grep -v 'DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION$' | LC_ALL=C sort)
if [ "$permissions" != "$expected" ]; then
  echo "Unexpected permissions: $permissions"
  exit 1
fi

"$aapt" dump xmltree --file AndroidManifest.xml "$apk" > "$unpacked/manifest.txt"
grep -q 'allowBackup(0x01010280)=false' "$unpacked/manifest.txt"
if grep -qE 'debuggable.*=true|usesCleartextTraffic.*=true' "$unpacked/manifest.txt"; then
  echo "Release build is debuggable or allows cleartext traffic"
  exit 1
fi
echo "Release APK check passed"
