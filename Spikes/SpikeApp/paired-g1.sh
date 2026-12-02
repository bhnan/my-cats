#!/bin/bash
# Run only with the user present after G1: three valid off/on pairs.
set -euo pipefail
cd "$(dirname "$0")/../.."
probeArgs=()
confirmedUnknown=0
confirmationMethod=none
if [[ "${1:-}" == "--user-confirmed-unlocked" ]]; then
  confirmedUnknown=1
  confirmationMethod=user
  probeArgs+=(--user-confirmed-unlocked)
  shift
  echo 'Explicit human confirmation supplied; missing lock flag remains unknown and is monitored.'
fi
if [[ "${1:-}" == "--visually-confirmed-unlocked" ]]; then
  confirmedUnknown=1
  confirmationMethod=visual
  probeArgs+=(--visually-confirmed-unlocked)
  shift
  echo 'Desktop visually confirmed; missing lock flag remains unknown and is monitored.'
fi
appArgs=()
if [[ "${1:-}" == "--e9" ]]; then appArgs+=(--e9); shift; fi
runID=${1:-$(date -u +%Y%m%dT%H%M%SZ)}
if [[ ! "$runID" =~ ^[A-Za-z0-9_-]+$ ]]; then echo 'Invalid run ID' >&2; exit 2; fi
out="$HOME/Projects/my-cats-assets/spike/performance/g1-paired/$runID"
mkdir -p "$out"
printf 'runID=%s; resume with: %q' "$runID" "$0"
printf ' %q' "${probeArgs[@]}" "${appArgs[@]}" "$runID"
printf '\n'
probe=/tmp/mycats-g1-session-status
swiftc Spikes/SpikeApp/session-status.swift -o "$probe"
if ! "$probe" "${probeArgs[@]}"; then echo 'Screen locked, lock state unknown, login window active, or fewer than five normal windows; stop and report.' >&2; exit 3; fi
if pgrep -x SpikeApp >/dev/null; then echo 'SpikeApp is already running; stop before measuring.' >&2;exit 1;fi
caffeinate -d & CAFFEINATE=$!
sleep 0.2
if ! kill -0 "$CAFFEINATE" 2>/dev/null; then echo 'caffeinate failed to start' >&2; exit 1; fi
appPID='';watchPID=''
cleanup() {
  if [[ -n "$appPID" ]] && kill -0 "$appPID" 2>/dev/null; then kill -TERM "$appPID" 2>/dev/null || true; fi
  if [[ -n "$watchPID" ]] && kill -0 "$watchPID" 2>/dev/null; then kill -TERM "$watchPID" 2>/dev/null || true; wait "$watchPID" 2>/dev/null || true; fi
  if kill -0 "$CAFFEINATE" 2>/dev/null; then kill -TERM "$CAFFEINATE" 2>/dev/null || true; wait "$CAFFEINATE" 2>/dev/null || true; fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
app="$PWD/Spikes/SpikeApp/build/MyCatsSpike.app"
for round in 1 2 3; do
  if [[ -f "$out/r$round.valid" ]]; then echo "round $round already valid; skipping"; continue; fi
  attempt=1
  while [[ -e "$out/r${round}-a${attempt}-watch.log" ]]; do attempt=$((attempt+1)); done
  prefix="$out/r${round}-a${attempt}"
  echo "round=$round attempt=$attempt off warm-up"; "$probe" "${probeArgs[@]}" | tee -a "$prefix-phases.log"
  "$probe" --watch > "$prefix-watch.log" & watchPID=$!
  sleep 10
  scripts/measure.sh --duration 50 --output "$prefix-off.csv" > "$prefix-off-summary.txt"
  echo "round=$round attempt=$attempt on warm-up"; "$probe" "${probeArgs[@]}" | tee -a "$prefix-phases.log"
  "$app/Contents/MacOS/SpikeApp" --duration 120 "${appArgs[@]}" > "$prefix-app.log" 2>&1 & appPID=$!
  sleep 2
  if ! kill -0 "$appPID" 2>/dev/null; then echo 'SpikeApp did not start' >&2;exit 1;fi
  sleep 8
  scripts/measure.sh --pid "$appPID" --duration 50 --output "$prefix-on.csv" > "$prefix-on-summary.txt"
  kill -TERM "$appPID" 2>/dev/null || true; wait "$appPID" 2>/dev/null || true; appPID=''
  kill -TERM "$watchPID" 2>/dev/null || true; wait "$watchPID" 2>/dev/null || true; watchPID=''
  invalidPattern='locked=true|frontID=(com\.apple\.loginwindow|unknown)|normalWindows=(-1|[0-4])([^0-9]|$)'
  if (( confirmedUnknown == 0 )); then invalidPattern="$invalidPattern|locked=unknown"; fi
  if grep -Eq "$invalidPattern" "$prefix-watch.log" "$prefix-phases.log"; then
    echo "INVALID round $round attempt $attempt: lock/login/unknown or fewer than five windows observed. Raw files kept; unlock and rerun to retry." >&2
    exit 3
  fi
  echo "attempt=$attempt unlocked_confirmation=$confirmationMethod" > "$out/r$round.valid"
  echo "round=$round attempt=$attempt valid"
done
cleanup
trap - EXIT INT TERM
echo 'Three valid G1 pairs complete; measurement-owned caffeinate stopped.'
