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
if [[ "$TARGET_ARCH" == "arm64" ]]; then
  JOBS=2  # GitHub Windows ARM64 hosted runners have fewer cores and memory.
else
  JOBS=4
fi

case "$TARGET_ARCH" in
  x86_64)
    TARGET_HOST="x86_64-w64-mingw32"
    # The UCRT64 GitHub runner is already a native Windows x86-64 build
    # environment. Use its unprefixed tools; do not mark this as a cross-build.
    export CC="${CC:-gcc}"
    export CXX="${CXX:-g++}"
    export AR="${AR:-ar}"
    export RANLIB="${RANLIB:-ranlib}"
    export NM="${NM:-nm}"
    export STRIP="${STRIP:-strip}"
    export OBJDUMP="${OBJDUMP:-objdump}"
    export STRINGS="${STRINGS:-strings}"
    ;;
  arm64)
    TARGET_HOST="aarch64-w64-mingw32"
    # CLANGARM64 is likewise a native ARM64 Windows environment. Its
    # toolchain uses clang/LLVM tool names, not a GNU cross-prefix.
    export CC="${CC:-clang}"
    export CXX="${CXX:-clang++}"
    export AR="${AR:-llvm-ar}"
    export RANLIB="${RANLIB:-llvm-ranlib}"
    export NM="${NM:-llvm-nm}"
    export STRIP="${STRIP:-llvm-strip}"
    export OBJDUMP="${OBJDUMP:-llvm-objdump}"
    export STRINGS="${STRINGS:-strings}"
    ;;
  *) echo "Unsupported Windows target architecture: $TARGET_ARCH" >&2; exit 2 ;;
esac

for tool in "$CC" "$CXX" "$AR" "$RANLIB" "$NM" "$STRIP" "$OBJDUMP" "$STRINGS" "$PKG_CONFIG"; do
  command -v "$tool" >/dev/null 2>&1 || {
    echo "Required native Windows toolchain command not found: $tool" >&2
    exit 1
  }
done

EXPECTED_MSYSTEM="$( [[ "$TARGET_ARCH" == "x86_64" ]] && echo UCRT64 || echo CLANGARM64 )"
if [[ "${MSYSTEM:-}" != "$EXPECTED_MSYSTEM" ]]; then
  echo "Wrong MSYS2 environment for $TARGET_ARCH: expected $EXPECTED_MSYSTEM, got ${MSYSTEM:-unset}" >&2
  exit 1
fi
COMPILER_TRIPLE="$("$CC" -dumpmachine 2>/dev/null || true)"
case "$TARGET_ARCH:$COMPILER_TRIPLE" in
  x86_64:x86_64-w64-mingw32*|arm64:aarch64-w64-windows-gnu*|arm64:aarch64-w64-mingw32*) ;;
  *) echo "Compiler target does not match requested Windows architecture: $TARGET_ARCH / $COMPILER_TRIPLE" >&2; exit 1 ;;
esac

echo "Windows build environment: ${MSYSTEM:-unknown}"
echo "C compiler: $CC ($COMPILER_TRIPLE)"
echo "C++ compiler: $CXX"
echo "PE dependency inspector: $OBJDUMP"

# Build static x264 for the native Windows target. The tool variables are
# supplied explicitly; a cross-prefix would make x264/FFmpeg search for
# executables that are not installed in MSYS2's UCRT64/CLANGARM64 environments.
(
  cd "$X264_SRC"
  CC="$CC" AR="$AR" RANLIB="$RANLIB" ./configure \
    --host="$TARGET_HOST" \
    --prefix="$PREFIX" \
    --enable-static --disable-cli --disable-opencl
  make -j"$JOBS"
  make install
)

FFMPEG_CONFIGURE=(
  "--prefix=$PREFIX"
  --target-os=mingw32
  "--arch=$([[ "$TARGET_ARCH" == "arm64" ]] && echo aarch64 || echo x86_64)"
  "--cc=$CC"
  "--cxx=$CXX"
  "--ar=$AR"
  "--ranlib=$RANLIB"
  "--nm=$NM"
  "--strip=$STRIP"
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

(
  cd "$FFMPEG_SRC"
  # This runner's compiler already targets the native Windows architecture.
  # Do not pass --cross-prefix or --enable-cross-compile: FFmpeg would look
  # for prefixed binutils (for example *-strings) and fail its endian test.
  if ! ./configure "${FFMPEG_CONFIGURE[@]}"; then
    echo "FFmpeg Windows configure failed; final config.log follows:" >&2
    tail -n 160 ffbuild/config.log >&2 || true
    exit 1
  fi
  make -j"$JOBS"
  make install
)

# Copy the installed executables into the package before scanning their DLLs.
cp "$PREFIX/bin/ffmpeg.exe" "$PKG/bin/ffmpeg.exe"
cp "$PREFIX/bin/ffprobe.exe" "$PKG/bin/ffprobe.exe"
[[ -s "$PKG/bin/ffmpeg.exe" && -s "$PKG/bin/ffprobe.exe" ]] || {
  echo "FFmpeg executables were not installed into the staging prefix" >&2
  exit 1
}

# Include the GPL source license notices with the distributed binaries.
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
  done < <("$OBJDUMP" -p "$BIN" | awk '/DLL Name:/ { print $3 }')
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
