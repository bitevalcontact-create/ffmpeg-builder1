#!/usr/bin/env bash
set -euo pipefail

VERSION="${1:?Usage: build-windows.sh VERSION SOURCE_ROOT OUTPUT_DIR x86_64|arm64}"
SOURCE_ROOT="${2:?Missing source root}"
OUTPUT_DIR="${3:?Missing output directory}"
TARGET_ARCH="${4:?Missing target architecture}"
SOURCE_ROOT="$(cygpath -u "$SOURCE_ROOT")"
OUTPUT_DIR="$(cygpath -u "$OUTPUT_DIR")"
FFMPEG_SRC="$SOURCE_ROOT/ffmpeg-${VERSION}"
X264_SRC="$SOURCE_ROOT/x264"
[[ -d "$FFMPEG_SRC" && -d "$X264_SRC" ]] || { echo "Source bundle is missing FFmpeg or x264 source" >&2; exit 1; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
PREFIX="$WORK/prefix"
PKG="$WORK/package"
mkdir -p "$PREFIX" "$PKG/bin" "$PKG/licenses" "$OUTPUT_DIR"
MINGW_PREFIX="${MINGW_PREFIX:?Set MINGW_PREFIX to /ucrt64 or /clangarm64}"
export PATH="$MINGW_PREFIX/bin:/usr/bin:$PATH"
export PKG_CONFIG="$MINGW_PREFIX/bin/pkg-config"
export PKG_CONFIG_PATH="$PREFIX/lib/pkgconfig:$MINGW_PREFIX/lib/pkgconfig"
export PKG_CONFIG_LIBDIR="$PREFIX/lib/pkgconfig:$MINGW_PREFIX/lib/pkgconfig"
JOBS=4

case "$TARGET_ARCH" in
  x86_64)
    TARGET_HOST="x86_64-w64-mingw32"
    CROSS_PREFIX="x86_64-w64-mingw32-"
    export CC="${CC:-gcc}"
    export AR="${AR:-ar}"
    export RANLIB="${RANLIB:-ranlib}"
    ;;
  arm64)
    TARGET_HOST="aarch64-w64-mingw32"
    CROSS_PREFIX="aarch64-w64-mingw32-"
    export CC="${CC:-aarch64-w64-mingw32-clang}"
    export CXX="${CXX:-aarch64-w64-mingw32-clang++}"
    export AR="${AR:-aarch64-w64-mingw32-ar}"
    export RANLIB="${RANLIB:-aarch64-w64-mingw32-ranlib}"
    export NM="${NM:-aarch64-w64-mingw32-nm}"
    export STRIP="${STRIP:-aarch64-w64-mingw32-strip}"
    ;;
  *) echo "Unsupported Windows target architecture: $TARGET_ARCH" >&2; exit 2 ;;
esac

# Build a static x264 library for the target Windows architecture.
(
  cd "$X264_SRC"
  if [[ "$TARGET_ARCH" == "x86_64" ]]; then
    ./configure --host="$TARGET_HOST" --cross-prefix="$CROSS_PREFIX" \
      --prefix="$PREFIX" --enable-static --disable-shared --disable-cli --disable-opencl
  else
    CC="$CC" AR="$AR" RANLIB="$RANLIB" ./configure --host="$TARGET_HOST" \
      --cross-prefix="$CROSS_PREFIX" --prefix="$PREFIX" \
      --enable-static --disable-shared --disable-cli --disable-opencl
  fi
  make -j"$JOBS"
  make install
)

FFMPEG_CONFIGURE=(
  "--prefix=$PREFIX"
  --target-os=mingw32
  "--arch=$([[ "$TARGET_ARCH" == "arm64" ]] && echo aarch64 || echo x86_64)"
  "--pkg-config=$PKG_CONFIG"
  --pkg-config-flags=--static
  "--extra-cflags=-I$PREFIX/include -I$MINGW_PREFIX/include"
  "--extra-ldflags=-L$PREFIX/lib -L$MINGW_PREFIX/lib -static"
  --enable-gpl
  --enable-libx264
  --enable-avdevice
  --enable-indev=gdigrab
  --enable-indev=dshow
  --enable-static
  --disable-shared
  --disable-debug
  --disable-doc
  --disable-ffplay
  --enable-ffmpeg
  --enable-ffprobe
  --disable-autodetect
)
if [[ "$TARGET_ARCH" == "x86_64" ]]; then
  FFMPEG_CONFIGURE+=(--cross-prefix="$CROSS_PREFIX" --enable-cross-compile)
else
  FFMPEG_CONFIGURE+=(
    --cross-prefix="$CROSS_PREFIX"
    --enable-cross-compile
    --cc="$CC" --cxx="$CXX" --ar="$AR" --ranlib="$RANLIB" --nm="$NM" --strip="$STRIP"
  )
fi

(
  cd "$FFMPEG_SRC"
  ./configure "${FFMPEG_CONFIGURE[@]}"
  make -j"$JOBS"
  make install
)

cp "$PREFIX/bin/ffmpeg.exe" "$PKG/bin/ffmpeg.exe"
cp "$PREFIX/bin/ffprobe.exe" "$PKG/bin/ffprobe.exe"
cp "$FFMPEG_SRC/COPYING.GPLv2" "$PKG/licenses/FFmpeg-COPYING.GPLv2"
cp "$X264_SRC/COPYING" "$PKG/licenses/x264-COPYING"

# Recursively collect non-Windows DLL imports. Each copied DLL is examined too,
# so transitive runtime DLLs are included and missing ones fail the build.
SYSTEM_DLL_RE='^(KERNEL32|USER32|GDI32|ADVAPI32|SHELL32|OLE32|OLEAUT32|COMDLG32|COMCTL32|WS2_32|IPHLPAPI|WINMM|VERSION|SETUPAPI|DXGI|D3D11|D3D9|D3D9ON12|DWMAPI|SHLWAPI|CRYPT32|BCRYPT|SECUR32|CFGMGR32|POWRPROF|IMM32|UCRTBASE|NTDLL|MSVCRT|API-MS-WIN-.*|EXT-MS-WIN-.*)\.DLL$'
declare -A SEEN_DLLS=()
QUEUE=("$PKG/bin/ffmpeg.exe" "$PKG/bin/ffprobe.exe")
INDEX=0
while [[ $INDEX -lt ${#QUEUE[@]} ]]; do
  BIN="${QUEUE[$INDEX]}"
  INDEX=$((INDEX + 1))
  while IFS= read -r DLL; do
    [[ -n "$DLL" ]] || continue
    DLL_UPPER="${DLL^^}"
    [[ "$DLL_UPPER" =~ $SYSTEM_DLL_RE ]] && continue
    [[ -n "${SEEN_DLLS[$DLL_UPPER]+x}" ]] && continue
    SEEN_DLLS[$DLL_UPPER]=1
    FOUND="$(find "$MINGW_PREFIX/bin" -maxdepth 1 -iname "$DLL" -type f -print -quit)"
    if [[ -z "$FOUND" ]]; then
      echo "Unresolved non-system Windows runtime dependency: $DLL (required by $BIN)" >&2
      exit 1
    fi
    DEST="$PKG/bin/$(basename "$FOUND")"
    if [[ ! -f "$DEST" ]]; then
      cp "$FOUND" "$DEST"
      QUEUE+=("$DEST")
    fi
  done < <(objdump -p "$BIN" | awk '/DLL Name:/ { print $3 }')
done

cat > "$PKG/BUILD-INFO.txt" <<INFO
FFmpeg version: ${VERSION}
Platform: windows
Architecture: ${TARGET_ARCH}
x264 commit: $(git -C "$X264_SRC" rev-parse HEAD)
Capture input device: gdigrab
Wayland portal/PipeWire capture: not applicable
Features: ffmpeg, ffprobe, libx264, avdevice, gdigrab, dshow
Toolchain environment: ${MSYSTEM:-unknown}
INFO

VERSION_LINE="$("$PKG/bin/ffmpeg.exe" -hide_banner -version | sed -n '1p')"
printf '%s\n' "$VERSION_LINE"
[[ "$VERSION_LINE" == *"version ${VERSION}"* ]] || { echo "Unexpected FFmpeg version line" >&2; exit 1; }
ENCODERS="$("$PKG/bin/ffmpeg.exe" -hide_banner -encoders 2>&1)"
grep -q 'libx264' <<< "$ENCODERS" || { echo "libx264 encoder missing" >&2; exit 1; }
grep -Eq '(^|[[:space:]])mpeg4([[:space:]]|$)' <<< "$ENCODERS" || { echo "mpeg4 fallback encoder missing" >&2; exit 1; }
"$PKG/bin/ffmpeg.exe" -hide_banner -v error -f lavfi -i 'testsrc2=size=128x72:rate=1' -t 1 -c:v libx264 -f null -
DEVICES="$("$PKG/bin/ffmpeg.exe" -hide_banner -devices 2>&1)"
grep -Eq '(^|[[:space:]])gdigrab([[:space:]]|$)' <<< "$DEVICES" || {
  echo "Required capture device gdigrab is missing" >&2
  printf '%s\n' "$DEVICES" >&2
  exit 1
}

ASSET="ffmpeg-${VERSION}-windows-${TARGET_ARCH}.zip"
(cd "$PKG" && zip -qr "$OUTPUT_DIR/$ASSET" .)
printf 'Created %s\n' "$OUTPUT_DIR/$ASSET"
