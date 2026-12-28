#!/usr/bin/env bash
# Gradle names a failed phone test only in a file on the runner. This puts the reason into the job log.
set -uo pipefail

find app/build/outputs/androidTest-results -name '*.xml' -exec grep -hE -A 12 '<testcase|<failure' {} + | cut -c1-600 | head -150
echo "--- pictures"
grep -E 'egvox\.light' logcat.txt | cut -c1-300
echo "--- phone log"
grep -E 'AndroidRuntime|TestRunner|CameraX|Camera|CXCP|MediaCodec|ACodec|CCodec|OMX|BufferQueue|egvox' logcat.txt |
    grep -E ' [EWF] |TestRunner|egvox\.' | grep -vE 'WifiService|SQLiteLog|[[:space:]]at ' | head -400 | cut -c1-300
