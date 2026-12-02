#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
bin=$(swift build -c release --show-bin-path)/SpikeApp
app="$PWD/build/MyCatsSpike.app"
mkdir -p "$app/Contents/MacOS"
cp "$bin" "$app/Contents/MacOS/SpikeApp"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>SpikeApp</string>
<key>CFBundleIdentifier</key><string>local.mycats.spike</string>
<key>CFBundleName</key><string>我家的猫技术验证</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSUIElement</key><true/>
<key>NSAppleEventsUsageDescription</key><string>我家的猫需要读取桌面上文件夹的位置，让猫咪可以坐在文件夹上或靠着它。只读取位置，不会打开或改动任何文件。</string>
</dict></plist>
PLIST
codesign --force --sign - "$app"
echo "Built $app"
