#!/usr/bin/env bash
set -euo pipefail

PLATFORM="${1:?Usage: build-unix.sh linux|macos VERSION SOURCE_ROOT OUTPUT_DIR}"
VERSION="${2:?Usage: build-unix.sh linux|macos VERSION SOURCE_ROOT OUTPUT_DIR}"
SOURCE_ROOT="${3:?Usage: build-unix.sh linux|macos VERSION SOURCE_ROOT OUTPUT_DIR}"
OUTPUT_DIR="${4:?Usage: build-unix.sh linux|macos VERSION SOURCE_ROOT OUTPUT_DIR [expected_arch]}"
EXPECTED_ARCH="${5:-auto}"

if [[ "$PLATFORM" == "macos" ]]; then
  # Build on current macOS runners without raising the runtime minimum to 15.0.
  # FFmpeg/VideoToolbox users must have macOS Monterey (12.0) or newer.
  export MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-12.0}"
fi

case "$PLATFORM" in linux|macos) ;; *) echo "Unsupported Unix platform: $PLATFORM" >&2; exit 2 ;; esac
FFMPEG_SRC="$SOURCE_ROOT/ffmpeg-${VERSION}"
X264_SRC="$SOURCE_ROOT/x264"
[[ -d "$FFMPEG_SRC" && -d "$X264_SRC" ]] || { echo "Source bundle is missing FFmpeg or x264 source" >&2; exit 1; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
PREFIX="$WORK/prefix"
PKG="$WORK/package"
mkdir -p "$PREFIX" "$PKG/bin" "$PKG/licenses" "$OUTPUT_DIR"
JOBS="$(getconf _NPROCESSORS_ONLN 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 2)"
if [[ "$JOBS" -gt 6 ]]; then JOBS=6; fi
export PKG_CONFIG_PATH="$PREFIX/lib/pkgconfig:$PREFIX/share/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
unset PKG_CONFIG_LIBDIR || true

(
  cd "$X264_SRC"
  ./configure --prefix="$PREFIX" --enable-static --enable-pic --disable-cli --disable-opencl
  make -j"$JOBS"
  make install
)

COMMON_FLAGS=(
  "--prefix=$PREFIX"
  "--pkg-config-flags=--static"
  "--extra-cflags=-I$PREFIX/include"
  "--extra-ldflags=-L$PREFIX/lib"
  "--extra-libs=-lpthread -lm"
  --enable-gpl
  --enable-libx264
  --enable-avdevice
  --enable-static
  --disable-shared
  --disable-debug
  --disable-doc
  --disable-ffplay
  --enable-ffmpeg
  --enable-ffprobe
  --disable-autodetect
)

if [[ "$PLATFORM" == "linux" ]]; then
  (
    cd "$FFMPEG_SRC"
    ./configure "${COMMON_FLAGS[@]}" \
      --enable-libxcb \
      --enable-libxcb-shm \
      --enable-libxcb-xfixes \
      --enable-indev=x11grab
    make -j"$JOBS"
    make install
  )
  PLATFORM_NAME="linux"
  ARCH="$(uname -m)"
  case "$ARCH" in x86_64|aarch64) ;; *) echo "Unsupported Linux architecture: $ARCH" >&2; exit 1 ;; esac
  if [[ "$EXPECTED_ARCH" != "auto" && "$ARCH" != "$EXPECTED_ARCH" ]]; then
    echo "Runner architecture mismatch: expected $EXPECTED_ARCH, detected $ARCH" >&2
    exit 1
  fi
  cp "$PREFIX/bin/ffmpeg" "$PKG/bin/ffmpeg"
  cp "$PREFIX/bin/ffprobe" "$PKG/bin/ffprobe"
  cp "$FFMPEG_SRC/COPYING.GPLv2" "$PKG/licenses/FFmpeg-COPYING.GPLv2"
  cp "$X264_SRC/COPYING" "$PKG/licenses/x264-COPYING"

  # Bundle every recursively resolved non-glibc runtime library. lddtree is
  # recursive; SONAME names are used so the ELF loader can resolve dependencies.
  LIBDIR="$PKG/lib"
  mkdir -p "$LIBDIR"
  for BIN in "$PKG/bin/ffmpeg" "$PKG/bin/ffprobe"; do
    while IFS= read -r LIBPATH; do
      [[ "$LIBPATH" == /* && -f "$LIBPATH" ]] || continue
      LIBNAME="$(basename "$LIBPATH")"
      case "$LIBNAME" in
        linux-vdso*|ld-linux*|libc.so*|libm.so*|libpthread.so*|libdl.so*|librt.so*|libresolv.so*|libutil.so*|libanl.so*|libnss_*.so*) continue ;;
      esac
      SONAME="$(readelf -d "$LIBPATH" 2>/dev/null | sed -n 's/.*(SONAME).*\[\(.*\)\].*/\1/p' | head -n 1)"
      [[ -n "$SONAME" ]] || SONAME="$LIBNAME"
      cp -L "$LIBPATH" "$LIBDIR/$SONAME"
    done < <(lddtree -l "$BIN")
  done
  for LIB in "$LIBDIR"/*; do
    [[ -f "$LIB" ]] && patchelf --set-rpath '$ORIGIN' "$LIB"
  done
  for BIN in "$PKG/bin/ffmpeg" "$PKG/bin/ffprobe"; do
    patchelf --set-rpath '$ORIGIN/../lib' "$BIN"
  done
  ASSET="ffmpeg-${VERSION}-linux-${ARCH}.tar.gz"
  CAPTURE_DEVICE="x11grab"
  GLIBC_BASELINE="2.35"
else
  (
    cd "$FFMPEG_SRC"
    if ! ./configure "${COMMON_FLAGS[@]}" \
      --pkg-config=pkg-config \
      --enable-avfoundation \
      --enable-indev=avfoundation \
      --enable-videotoolbox \
      --enable-encoder=h264_videotoolbox; then
      echo "FFmpeg macOS configure failed; final config.log follows:" >&2
      tail -n 160 ffbuild/config.log >&2 || true
      exit 1
    fi
    make -j"$JOBS"
    make install
  )
  PLATFORM_NAME="macos"
  ARCH="$(uname -m)"
  case "$ARCH" in x86_64|arm64) ;; *) echo "Unsupported macOS architecture: $ARCH" >&2; exit 1 ;; esac
  if [[ "$EXPECTED_ARCH" != "auto" && "$ARCH" != "$EXPECTED_ARCH" ]]; then
    echo "Runner architecture mismatch: expected $EXPECTED_ARCH, detected $ARCH" >&2
    exit 1
  fi
  cp "$PREFIX/bin/ffmpeg" "$PKG/bin/ffmpeg"
  cp "$PREFIX/bin/ffprobe" "$PKG/bin/ffprobe"
  cp "$FFMPEG_SRC/COPYING.GPLv2" "$PKG/licenses/FFmpeg-COPYING.GPLv2"
  cp "$X264_SRC/COPYING" "$PKG/licenses/x264-COPYING"
  ASSET="ffmpeg-${VERSION}-macos-${ARCH}.tar.gz"
  CAPTURE_DEVICE="avfoundation"
  GLIBC_BASELINE="not-applicable"
  MINIMUM_OS="$MACOSX_DEPLOYMENT_TARGET"
  # Verify the deployment target really reached the final linked binaries.
  for BIN in "$PKG/bin/ffmpeg" "$PKG/bin/ffprobe"; do
    BIN_MINIMUM_OS="$(otool -l "$BIN" | awk '
      $1 == "cmd" && $2 == "LC_BUILD_VERSION" { in_build=1; next }
      in_build && $1 == "minos" { print $2; exit }
      $1 == "cmd" { in_build=0 }
    ')"
    if [[ "$BIN_MINIMUM_OS" != "$MINIMUM_OS" ]]; then
      echo "Unexpected macOS minimum version for $BIN: expected $MINIMUM_OS, got ${BIN_MINIMUM_OS:-unknown}" >&2
      exit 1
    fi
    if otool -L "$BIN" | tail -n +2 | grep -E '/opt/homebrew|/opt/local/lib|/usr/local/opt|/usr/local/Cellar'; then
      echo "Unexpected package-manager runtime dependency in $BIN" >&2
      exit 1
    fi
  done
fi

X264_COMMIT="$(git -C "$X264_SRC" rev-parse HEAD)"
cat > "$PKG/BUILD-INFO.txt" <<INFO
FFmpeg version: ${VERSION}
Platform: ${PLATFORM_NAME}
Architecture: ${ARCH}
x264 commit: ${X264_COMMIT}
Capture input device: ${CAPTURE_DEVICE}
Wayland portal/PipeWire capture: not included; requires a separate OculiX capture adapter
Linux glibc baseline: ${GLIBC_BASELINE}
Minimum macOS version: ${MINIMUM_OS:-not-applicable}
Features: ffmpeg, ffprobe, libx264, avdevice, ${CAPTURE_DEVICE}
INFO

VERSION_LINE="$("$PKG/bin/ffmpeg" -hide_banner -version | sed -n '1p')"
printf '%s\n' "$VERSION_LINE"
[[ "$VERSION_LINE" == *"version ${VERSION}"* ]] || { echo "Unexpected FFmpeg version line" >&2; exit 1; }
ENCODERS="$("$PKG/bin/ffmpeg" -hide_banner -encoders 2>&1)"
grep -q 'libx264' <<< "$ENCODERS" || { echo "libx264 encoder missing" >&2; exit 1; }
grep -Eq '(^|[[:space:]])mpeg4([[:space:]]|$)' <<< "$ENCODERS" || { echo "mpeg4 fallback encoder missing" >&2; exit 1; }
"$PKG/bin/ffmpeg" -hide_banner -v error -f lavfi -i 'testsrc2=size=128x72:rate=1' -t 1 -c:v libx264 -f null -
DEVICES="$("$PKG/bin/ffmpeg" -hide_banner -devices 2>&1)"
grep -Eq "(^|[[:space:]])${CAPTURE_DEVICE}([[:space:]]|$)" <<< "$DEVICES" || {
  echo "Required capture device ${CAPTURE_DEVICE} is missing" >&2
  printf '%s\n' "$DEVICES" >&2
  echo "FFmpeg configure summary:" >&2
  grep -E 'x11grab|avfoundation|libxcb' "$FFMPEG_SRC/ffbuild/config.log" | tail -n 30 >&2 || true
  exit 1
}
if [[ "$PLATFORM" == "macos" ]]; then
  grep -q 'h264_videotoolbox' <<< "$ENCODERS" || { echo "h264_videotoolbox encoder missing" >&2; exit 1; }
fi

if [[ "$PLATFORM" == "linux" ]]; then
  # Test an actual X11 capture against a virtual X server (no physical display needed).
  command -v xvfb-run >/dev/null || { echo "xvfb-run is required for Linux capture smoke tests" >&2; exit 1; }
  xvfb-run -a sh -c '"$1" -hide_banner -loglevel error -f x11grab -framerate 1 -video_size 320x240 -i "$DISPLAY" -frames:v 1 -f null -' sh "$PKG/bin/ffmpeg"
  for BIN in "$PKG/bin/ffmpeg" "$PKG/bin/ffprobe"; do
    LDD_OUTPUT="$(ldd "$BIN")"
    if grep -q 'not found' <<< "$LDD_OUTPUT"; then
      echo "Unresolved Linux runtime dependency in $BIN" >&2
      printf '%s\n' "$LDD_OUTPUT" >&2
      exit 1
    fi
  done
  for LIB in "$LIBDIR"/*; do
    [[ -f "$LIB" ]] || continue
    LDD_OUTPUT="$(ldd "$LIB" 2>&1 || true)"
    if grep -q 'not found' <<< "$LDD_OUTPUT"; then
      echo "Unresolved bundled library dependency: $LIB" >&2
      printf '%s\n' "$LDD_OUTPUT" >&2
      exit 1
    fi
  done
  # Check the packaged runtime in a clean Ubuntu 22.04 container so libraries
  # installed on the GitHub runner cannot accidentally hide missing dependencies.
  if command -v docker >/dev/null 2>&1; then
    docker run --rm -v "$PKG:/opt/ffmpeg:ro" ubuntu:22.04 \
      /opt/ffmpeg/bin/ffmpeg -hide_banner -v error -f lavfi \
      -i 'testsrc2=size=128x72:rate=1' -t 1 -c:v mpeg4 -f null -
    docker run --rm -v "$PKG:/opt/ffmpeg:ro" ubuntu:22.04 \
      /opt/ffmpeg/bin/ffmpeg -hide_banner -devices 2>&1 | grep -Eq '(^|[[:space:]])x11grab([[:space:]]|$)'
  else
    echo "Docker is required for the clean Ubuntu 22.04 package runtime test" >&2
    exit 1
  fi
fi

if [[ "$PLATFORM" == "linux" || "$PLATFORM" == "macos" ]]; then
  tar -czf "$OUTPUT_DIR/$ASSET" -C "$PKG" .
fi
printf 'Created %s\n' "$OUTPUT_DIR/$ASSET"
