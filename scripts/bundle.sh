#!/bin/bash
# Bygger "Poly Play.app" (universal: Apple silicon + Intel) og en zip.
# Kører på macOS – lokalt eller i GitHub Actions.
set -euo pipefail
cd "$(dirname "$0")/.."

APP="build/Poly Play.app"
rm -rf build && mkdir -p build

echo "▸ bygger arm64"
swift build -c release --arch arm64
echo "▸ bygger x86_64"
swift build -c release --arch x86_64

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create \
  .build/arm64-apple-macosx/release/PolyPlay \
  .build/x86_64-apple-macosx/release/PolyPlay \
  -output "$APP/Contents/MacOS/PolyPlay"
cp Resources/Info.plist "$APP/Contents/Info.plist"

echo "▸ app-ikon"
ICONSET=build/AppIcon.iconset
mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
  sips -z $s $s Resources/AppIcon.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  d=$((s * 2))
  sips -z $d $d Resources/AppIcon.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

echo "▸ signerer (ad hoc)"
codesign --force --deep --sign - "$APP"

echo "▸ zip"
ditto -c -k --keepParent "$APP" "build/PolyPlay.zip"
echo "✓ færdig: build/PolyPlay.zip"
