#!/bin/bash
# Bygger "PolyPlay.app" (universal: Apple silicon + Intel) og en zip.
# Kører på macOS – lokalt eller i GitHub Actions.
set -euo pipefail
cd "$(dirname "$0")/.."

APP="build/PolyPlay.app"
rm -rf build && mkdir -p build

# stempl ejer + unikt build-id ind i binæren (vandmærke, aktiveringskoder)
bash scripts/stamp.sh

# minimalt ffmpeg-udsnit til mkv (springes over hvis det allerede findes)
bash scripts/build-ffmpeg.sh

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

# fjern interne symboler/navne fra binæren, så den er sværere at pille ved
strip -x "$APP/Contents/MacOS/PolyPlay" || true

# licens + copyright med i appen
mkdir -p "$APP/Contents/Resources"
cp Resources/AppIconLit.png Resources/AppIconAmber.png Resources/AppIcon.png "$APP/Contents/Resources/"   # dock-ikonets tilstande
mkdir -p "$APP/Contents/Resources/Legal"
cp LICENSE.txt "$APP/Contents/Resources/Legal/LICENSE.txt"
cp Resources/Legal/LGPL-2.1.txt "$APP/Contents/Resources/Legal/LGPL-2.1.txt" 2>/dev/null || true

echo "▸ ffmpeg-biblioteker ind i appen"
mkdir -p "$APP/Contents/Frameworks"
# kun navnene appen faktisk slår op (fx libavformat.61.dylib)
for f in vendor/ffmpeg/lib/*.dylib; do
  n="$(basename "$f")"
  if [[ "$n" =~ ^lib[a-z]+\.[0-9]+\.dylib$ ]]; then
    cp -L "$f" "$APP/Contents/Frameworks/$n"
  fi
done
ls -la "$APP/Contents/Frameworks"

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
for d in "$APP"/Contents/Frameworks/*.dylib; do
  codesign --force --sign - "$d"
done
codesign --force --sign - "$APP"

echo "▸ zip"
ditto -c -k --keepParent "$APP" "build/PolyPlay.zip"
echo "✓ færdig: build/PolyPlay.zip"
