#!/usr/bin/env bash
# Runs Gradle and tries again only when a package repository answered "too many requests". Real failures end at once.
set -uo pipefail

log=$(mktemp)
for wait in 60 120 240 0; do
  ./gradlew "$@" --console=plain 2>&1 | tee "$log" && exit 0
  grep -q 'status code 429' "$log" || exit 1
  [ "$wait" = 0 ] || { echo "Repository limit reached; trying again in $wait s"; sleep "$wait"; }
done
exit 1
