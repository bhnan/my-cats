#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if grep -nRE '^[[:space:]]*(@testable[[:space:]]+)?import[[:space:]]+((class|struct|enum|protocol|func|var|let|typealias)[[:space:]]+)?(AppKit|SpriteKit|Cocoa|Metal)([[:space:].;]|$)' Sources/Core Sources/Body Sources/Mind --include='*.swift'; then
  echo "Error: Core, Body and Mind must not import AppKit, SpriteKit, Cocoa or Metal." >&2
  exit 1
fi
frameworks=/Library/Developer/CommandLineTools/Library/Developer/Frameworks
plugins=/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing
swift test \
  -Xswiftc -F"$frameworks" \
  -Xlinker -F"$frameworks" \
  -Xlinker -rpath -Xlinker "$frameworks" \
  -Xswiftc -plugin-path -Xswiftc "$plugins"

# The input guard self-test uses synthetic rectangles only; it never posts events.
swift scripts/test-mouse-driver.swift --selftest
