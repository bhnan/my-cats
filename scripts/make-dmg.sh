#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
repo="$(pwd)"
packs="${MYCATS_PACKS_DIR:-$HOME/Projects/my-cats-assets/packs}"
icon_source="${MYCATS_ICON_SOURCE:-$packs/xiashu.character/hubs/front.png}"
version=1.1.8
build_number=$(git rev-list --count HEAD)
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
raw=$(mktemp -d "${TMPDIR:-/tmp}/mycats-m10.XXXXXXXX")
work="$raw.noindex"
mv "$raw" "$work"
app="$work/stage/我家的猫.app"
cleanup() {
  "$lsregister" -u "$app" >/dev/null 2>&1 || true
  python3 -c 'import shutil,sys; shutil.rmtree(sys.argv[1], ignore_errors=True)' "$work"
}
trap cleanup EXIT
mkdir -p "$work/stage" "$work/icons.iconset" "$repo/dist"
for item in xiashu.character xiaodongxi.character xiaodongxi+xiashu.pair toy_yarn_ball.toy toy_wand_lure.toy toy_wand_stick.toy food_treat.toy; do
  test -d "$packs/$item" || { echo "Missing built-in pack: $packs/$item" >&2; exit 1; }
done
test -f "$icon_source" || { echo "Missing icon source: $icon_source" >&2; exit 1; }
swift build -c release --arch arm64 --scratch-path "$work/swift"
bin_dir=$(swift build -c release --arch arm64 --scratch-path "$work/swift" --show-bin-path)
resources="$app/Contents/Resources"
mkdir -p "$app/Contents/MacOS" "$resources/scripts" "$resources/config" \
  "$resources/BuiltinPacks/characters" "$resources/BuiltinPacks/pairs" "$resources/BuiltinPacks/toys"
cp "$bin_dir/MyCatsApp" "$app/Contents/MacOS/MyCatsApp"
cp Resources/scripts/*.scripts.json "$resources/scripts/"
cp Resources/config/*.json "$resources/config/"
cp -R "$packs/xiashu.character" "$packs/xiaodongxi.character" "$resources/BuiltinPacks/characters/"
cp -R "$packs/xiaodongxi+xiashu.pair" "$resources/BuiltinPacks/pairs/"
cp -R "$packs/toy_yarn_ball.toy" "$packs/toy_wand_lure.toy" "$packs/toy_wand_stick.toy" "$packs/food_treat.toy" "$resources/BuiltinPacks/toys/"
# Package build markers let equal-format built-ins upgrade without changing pack JSON.
for group in characters pairs toys; do
  for pack in "$resources/BuiltinPacks/$group/"*; do
    printf "%s\n" "$build_number" > "$pack/.mycats-builtin-build"
  done
done
cp Vendor/box2d/LICENSE "$resources/Box2D-LICENSE.txt"
cp Vendor/NoctaSkyLight/LICENSE "$resources/NoctaSkyLight-LICENSE.txt"
cp THIRD_PARTY_NOTICES "$resources/THIRD_PARTY_NOTICES.txt"
# The crop is taken from the already compiled transparent front pose, not generated artwork.
sips -c 320 320 --cropOffset 110 175 "$icon_source" --out "$work/crop.png" >/dev/null
swift scripts/make-icon.swift "$work/crop.png" "$work/icon-base.png"
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" "$work/icon-base.png" --out "$work/icons.iconset/icon_${size}x${size}.png" >/dev/null
  double=$((size * 2))
  sips -z "$double" "$double" "$work/icon-base.png" --out "$work/icons.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$work/icons.iconset" -o "$resources/MyCats.icns"
# Evidence is outside dist, which contains only the release dmg.
if [[ -n "${MYCATS_ICON_EVIDENCE_DIR:-}" ]]; then
  mkdir -p "$MYCATS_ICON_EVIDENCE_DIR"
  cp "$work/icons.iconset/icon_512x512@2x.png" "$MYCATS_ICON_EVIDENCE_DIR/icon-1024.png"
  cp "$work/icons.iconset/icon_32x32.png" "$MYCATS_ICON_EVIDENCE_DIR/icon-32.png"
fi
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>MyCatsApp</string>
<key>CFBundleIdentifier</key><string>local.mycats</string>
<key>CFBundleName</key><string>我家的猫</string>
<key>CFBundleDisplayName</key><string>我家的猫</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>$build_number</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleIconFile</key><string>MyCats.icns</string>
<key>LSMinimumSystemVersion</key><string>27.0</string>
<key>LSUIElement</key><true/>
<key>NSAppleEventsUsageDescription</key><string>我家的猫需要读取桌面上文件夹的位置，让猫咪可以坐在文件夹上或靠着它。只读取位置，不会打开或改动任何文件。</string>
</dict></plist>
PLIST
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
ln -s /Applications "$work/stage/Applications"
output="$repo/dist/MyCats-$version.dmg"
hdiutil create -quiet -ov -volname '我家的猫' -srcfolder "$work/stage" -format UDZO "$output"
echo "Built: $output version=$version build=$build_number"
