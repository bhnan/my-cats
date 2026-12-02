#!/bin/bash
set -euo pipefail
repo=$(cd "$(dirname "$0")/../.." && pwd)
if [[ $# -ne 2 ]]; then echo 'usage: run.sh <lure-toy.json> <output-directory>' >&2; exit 2; fi
input=$1
output=$2
work=$(mktemp -d /tmp/mycats-physics-study.XXXXXXXX)
cleanup() { python3 -c 'import shutil,sys; shutil.rmtree(sys.argv[1],ignore_errors=True)' "$work"; }
trap cleanup EXIT
mkdir -p "$work/Sources/Study"
ln -s "$repo/Sources/Core" "$work/Sources/Core"
ln -s "$repo/Sources/Physics" "$work/Sources/Physics"
ln -s "$repo/Vendor/box2d" "$work/Box2D"
cp "$repo/scripts/physics-study/main.swift" "$work/Sources/Study/main.swift"
cat > "$work/Package.swift" <<'PACKAGE'
// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "RopeStudy", platforms: [.macOS("27.0")], targets: [
 .target(name: "Core"),
 .target(name: "Box2D", path: "Box2D", exclude: ["LICENSE", "src/box2d.natvis", "src/box2d.pc.in", "src/CMakeLists.txt", "src/contact_solver_wide.inl", "src/recording_ops.inl"], sources: ["src"], publicHeadersPath: "include", cSettings: [.headerSearchPath("include"), .headerSearchPath("src")]),
 .target(name: "Physics", dependencies: ["Core", "Box2D"]),
 .executableTarget(name: "Study", dependencies: ["Core", "Physics"])
], cLanguageStandard: .c17)
PACKAGE
swift run --package-path "$work" -c release Study "$input" "$output"
