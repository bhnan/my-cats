#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
bin=$(swift build -c release --show-bin-path)/ComparisonApp
app="$PWD/build/MyCatsComparison.app"
mkdir -p "$app/Contents/MacOS"
cp "$bin" "$app/Contents/MacOS/ComparisonApp"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>ComparisonApp</string>
<key>CFBundleIdentifier</key><string>local.mycats.comparison</string>
<key>CFBundleName</key><string>MyCats Comparison</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$app"
echo "Built $app"
