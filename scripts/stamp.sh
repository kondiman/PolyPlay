#!/bin/bash
# Bager ejer, et unikt build-id og en hemmelighed ind i BuildStamp.swift før build.
# Styres med miljøvariabler (sættes i GitHub Actions som "secrets"):
#   POLYPLAY_OWNER   fx "Jens Hansen"           (dit navn i copyright/vandmærke)
#   POLYPLAY_SECRET  en lang, hemmelig streng    (nøgle til aktiveringskoder)
#   POLYPLAY_LOCK    1 = enhedslås til, 0 = fra  (standard 0)
set -euo pipefail
cd "$(dirname "$0")/.."

OWNER="${POLYPLAY_OWNER:-[dit navn]}"
SECRET="${POLYPLAY_SECRET:-poly-play-change-me}"
LOCK="${POLYPLAY_LOCK:-0}"
BUILD_ID="$(date -u +%Y%m%d-%H%M%S)-$(printf '%04x' $((RANDOM)))"
LOCK_BOOL=false; [ "$LOCK" = "1" ] && LOCK_BOOL=true

esc() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'; }

cat > Sources/PolyPlay/BuildStamp.swift <<SWIFT
import Foundation

// AUTO-GENERERET af scripts/stamp.sh — rediger ikke.
enum BuildStamp {
    static let owner = "$(esc "$OWNER")"
    static let buildID = "$(esc "$BUILD_ID")"
    static let secret = "$(esc "$SECRET")"
    static let lockEnabled = $LOCK_BOOL
}
SWIFT

echo "▸ stemplet build $BUILD_ID (ejer: $OWNER, lås: $LOCK)"
echo "$BUILD_ID" > build-id.txt 2>/dev/null || true
