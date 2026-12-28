#!/usr/bin/env bash
# Gradle names a failed phone test only in a file on the runner. This puts the reason into the job log.
set -uo pipefail

find app/build/outputs/androidTest-results -name '*.xml' -exec grep -hE -A 12 '<testcase|<failure' {} + | cut -c1-600 | head -150
echo "--- phone log"
grep -E 'AndroidRuntime|TestRunner|CameraX|Camera2|CXCP|MediaCodec|CCodec|egvox' logcat.txt | grep -E ' [EWF] |TestRunner' | tail -120 | cut -c1-300
