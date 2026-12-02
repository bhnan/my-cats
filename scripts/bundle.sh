#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "${MYCATS_HANDLING_DRIVER:-0}" == 1 ]]; then
  swift build -c release -Xswiftc -DMYCATS_TEST_DRIVER
  bin_dir=$(swift build -c release -Xswiftc -DMYCATS_TEST_DRIVER --show-bin-path)
else
  swift build -c release
  bin_dir=$(swift build -c release --show-bin-path)
fi
app="$(pwd)/build/development.noindex/我家的猫.app"
mkdir -p "$app/Contents/MacOS"
cp "$bin_dir/MyCatsApp" "$app/Contents/MacOS/MyCatsApp"
mkdir -p "$app/Contents/Resources/scripts"
cp Resources/scripts/*.scripts.json "$app/Contents/Resources/scripts/"
mkdir -p "$app/Contents/Resources/config"
cp Resources/config/*.json "$app/Contents/Resources/config/"
cp Vendor/NoctaSkyLight/LICENSE "$app/Contents/Resources/NoctaSkyLight-LICENSE.txt"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>MyCatsApp</string>
  <key>CFBundleIdentifier</key><string>local.mycats</string>
  <key>CFBundleName</key><string>我家的猫</string>
  <key>CFBundleDisplayName</key><string>我家的猫</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleShortVersionString</key><string>0.0.1</string>
  <key>LSUIElement</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>我家的猫需要读取桌面上文件夹的位置，让猫咪可以坐在文件夹上或靠着它。只读取位置，不会打开或改动任何文件。</string>
</dict>
</plist>
PLIST
codesign --force --sign - "$app"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$app" >/dev/null 2>&1 || true
echo "Built and ad-hoc signed: $app"
