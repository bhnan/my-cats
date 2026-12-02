#!/bin/bash
# Paired comparison: three rounds, 10s warm-up + 50s sampling per off/on phase.
set -euo pipefail
cd "$(dirname "$0")/../.."
out="$HOME/Projects/my-cats-assets/spike/performance/round2/paired"
mkdir -p "$out"
app="$PWD/Spikes/ComparisonApp/build/MyCatsComparison.app"
probe=/tmp/mycats-comparison-environment-surface
if [[ ! -x "$probe" ]]; then swiftc Spikes/ComparisonApp/environment.swift -o "$probe"; fi
pid=''
cleanup() { if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then kill -TERM "$pid" 2>/dev/null || true; fi; }
trap cleanup EXIT INT TERM
for round in 1 2 3; do
  for variant in E4 E6 E7 E8 R1; do
    if pgrep -x ComparisonApp >/dev/null; then echo 'Unexpected ComparisonApp process' >&2; exit 1; fi
    echo "$(date -u +%FT%TZ) ${variant}-r${round} off: warm-up"
    "$probe" | tee -a "$out/environment.log"
    sleep 10
    scripts/measure.sh --duration 50 --output "$out/${variant}-r${round}-off.csv" > "$out/${variant}-r${round}-off-summary.txt"
    echo "$(date -u +%FT%TZ) ${variant}-r${round} on: warm-up"
    "$probe" | tee -a "$out/environment.log"
    open -n "$app" --args --variant "$variant"
    sleep 2
    pid=$(pgrep -x ComparisonApp)
    if [[ -z "$pid" || "$pid" == *$'\n'* ]]; then echo 'ComparisonApp PID is not unique' >&2; exit 1; fi
    sleep 8
    scripts/measure.sh --pid "$pid" --duration 50 --output "$out/${variant}-r${round}-on.csv" > "$out/${variant}-r${round}-on-summary.txt"
    cleanup
    sleep 1
    if kill -0 "$pid" 2>/dev/null; then echo 'ComparisonApp did not exit' >&2; exit 1; fi
    pid=''
    echo "$(date -u +%FT%TZ) ${variant}-r${round} complete"
  done
done
trap - EXIT INT TERM
echo 'All paired measurements complete'
