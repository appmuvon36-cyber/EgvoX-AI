#!/bin/bash
# Usage: run.sh <video> <python with numpy> <cpu>. Times decoding alone and with each analyser on one CPU, three times.
set -euo pipefail
cd "$(dirname "$0")"
decode=(ffmpeg -v error -nostdin -threads 1 -i "$1" -an -vf "scale=320:180:flags=area,format=gray" -fps_mode passthrough -f rawvideo -)
out=$(mktemp -d); trap 'rm -r "$out"' EXIT
TIMEFORMAT='%R s wall, %U s user, %S s system'
for round in 1 2 3; do
  for tool in cat "$2 signals.py" rust/target/release/frame-signals-benchmark; do
    echo -n "$(basename "$1") $(basename "${tool%% *}") round $round: "
    time taskset -c "$3" bash -c 't=$1; shift; "$@" | $t' _ "$tool" "${decode[@]}" > "$out/$(basename "${tool%% *}")"
  done
done 2>&1
cmp "$out/$(basename "$2")" "$out/frame-signals-benchmark" && echo "same signals, $(wc -l < "$out/frame-signals-benchmark") frames"
