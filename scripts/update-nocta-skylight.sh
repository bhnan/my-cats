#!/bin/bash
# Fetch the current upstream main, then reapply our reviewed safety adaptation.
# Changes to the private ABI always require review and the lock-screen tests.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d "${TMPDIR:-/tmp}/mycats-nocta.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
curl -fsSL https://raw.githubusercontent.com/aNasiusA/nocta/main/Sources/LockScreen/SkyLightBridge.swift -o "$tmp/SkyLightBridge.swift"
if ! patch --quiet -F 0 "$tmp/SkyLightBridge.swift" < Vendor/NoctaSkyLight/local.patch; then
  echo 'Upstream changed incompatibly; review manually before updating.' >&2
  exit 1
fi
if cmp -s "$tmp/SkyLightBridge.swift" Vendor/NoctaSkyLight/SkyLightBridge.swift; then
  echo 'No upstream source change.'
else
  diff -u Vendor/NoctaSkyLight/SkyLightBridge.swift "$tmp/SkyLightBridge.swift" || true
  echo 'Review this upstream diff and rerun the lock-screen tests before adopting it.'
  cp "$tmp/SkyLightBridge.swift" Vendor/NoctaSkyLight/SkyLightBridge.swift
fi
