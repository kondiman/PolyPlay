#!/bin/bash
# Bygger et MEGET lille udsnit af FFmpeg (LGPL) til poly play:
#   - mkv-demuxer (åbner .mkv)
#   - lyd-dekodere til typiske film-lydspor (AAC, AC-3, E-AC-3, DTS, TrueHD, FLAC, Opus …)
#   - hevc/h264 software-afkodere: bruges KUN når Macen ikke har hardware til filen
#     (fx 10-bit hevc på ældre Intel-Macs). Ellers afkoder Macens egen hardware.
# Resultat: vendor/ffmpeg/{include,lib} med universelle dylibs (arm64 + x86_64).
# Kører kun hvis vendor/ffmpeg ikke allerede findes (GitHub Actions cacher mappen).
set -euo pipefail
cd "$(dirname "$0")/.."

VER=7.1
ROOT="$PWD"
OUT="$ROOT/vendor/ffmpeg"
WORK="$ROOT/.ffmpeg-build"

if [ -f "$OUT/lib/libavformat.dylib" ]; then
  echo "▸ ffmpeg findes allerede – springer over"
  exit 0
fi

mkdir -p "$WORK"
cd "$WORK"
if [ ! -d "ffmpeg-$VER" ]; then
  echo "▸ henter ffmpeg $VER"
  curl -fsSL -o ffmpeg.tar.xz "https://ffmpeg.org/releases/ffmpeg-$VER.tar.xz"
  tar xf ffmpeg.tar.xz
fi

COMMON=(
  --disable-everything
  --disable-programs
  --disable-doc
  --disable-network
  --disable-autodetect
  --disable-avdevice
  --disable-avfilter
  --disable-swscale
  --enable-shared
  --disable-static
  --enable-pic
  --enable-pthreads
  --install-name-dir=@rpath
  --enable-protocol=file
  --enable-demuxer=matroska,mov
  --enable-decoder=hevc,h264,aac,aac_latm,ac3,eac3,dca,truehd,mlp,flac,opus,vorbis,mp3,mp2,mp1,alac,pcm_s16le,pcm_s16be,pcm_s24le,pcm_s32le,pcm_f32le
  --enable-parser=h264,hevc,aac,aac_latm,ac3,dca,mlp,flac,opus,vorbis,mpegaudio
)

HOST="$(uname -m)"
echo "▸ maskinen er $HOST"
for ARCH in arm64 x86_64; do
  echo "▸ bygger ffmpeg til $ARCH"
  B="$WORK/build-$ARCH"
  P="$WORK/out-$ARCH"
  rm -rf "$B" "$P"
  mkdir -p "$B"
  cd "$B"
  # byg normalt til maskinens egen chip, krydskompilér til den anden
  EXTRA=()
  if [ "$ARCH" != "$HOST" ]; then
    EXTRA+=(--enable-cross-compile --arch="$ARCH" --target-os=darwin)
  fi
  if [ "$ARCH" = "x86_64" ] && ! command -v nasm >/dev/null 2>&1; then
    echo "  (nasm mangler – bygger uden x86-assembler, langsommere afkodning)"
    EXTRA+=(--disable-x86asm)
  fi
  "$WORK/ffmpeg-$VER/configure" \
    --prefix="$P" \
    "${COMMON[@]}" \
    ${EXTRA[@]+"${EXTRA[@]}"} \
    --cc="clang -arch $ARCH" \
    --extra-cflags="-mmacosx-version-min=12.0" \
    --extra-ldflags="-arch $ARCH -mmacosx-version-min=12.0" \
    > configure.log || { tail -40 configure.log; tail -60 ffbuild/config.log; exit 1; }
  make -j"$(sysctl -n hw.ncpu)" > make.log 2>&1 || { tail -60 make.log; exit 1; }
  make install > /dev/null
  cd "$WORK"
done

echo "▸ samler universelle dylibs"
rm -rf "$OUT"
mkdir -p "$OUT/lib"
cp -R "$WORK/out-arm64/include" "$OUT/include"
for f in "$WORK"/out-arm64/lib/*.dylib; do
  name="$(basename "$f")"
  if [ -L "$f" ]; then
    cp -P "$f" "$OUT/lib/$name"
  else
    lipo -create "$f" "$WORK/out-x86_64/lib/$name" -output "$OUT/lib/$name"
  fi
done
ls -la "$OUT/lib"
du -sh "$OUT/lib"
echo "✓ ffmpeg klar"
