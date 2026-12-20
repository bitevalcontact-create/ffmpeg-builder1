#!/usr/bin/env bash
set -euo pipefail

VERSION="${1:?Usage: create-source-bundle.sh VERSION OUTPUT_DIR}"
OUTPUT_DIR="${2:?Usage: create-source-bundle.sh VERSION OUTPUT_DIR}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EXPECTED_FFMPEG_KEY="FCF986EA15E6E293A5644F10B4322F04D67658D8"
X264_COMMIT="$(tr -d '[:space:]' < "$ROOT/config/x264-commit.txt")"

[[ "$VERSION" =~ ^[0-9]+(\.[0-9]+){1,2}$ ]] || { echo "Invalid FFmpeg version: $VERSION" >&2; exit 2; }
[[ "$X264_COMMIT" =~ ^[0-9a-fA-F]{40}$ ]] || { echo "config/x264-commit.txt must contain a full 40-character commit" >&2; exit 2; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$OUTPUT_DIR" "$WORK/gnupg" "$WORK/source"
chmod 700 "$WORK/gnupg"
export GNUPGHOME="$WORK/gnupg"

BASE="https://ffmpeg.org/releases/ffmpeg-${VERSION}.tar.xz"
curl --fail --location --retry 3 --output "$WORK/ffmpeg.tar.xz" "$BASE"
curl --fail --location --retry 3 --output "$WORK/ffmpeg.tar.xz.asc" "${BASE}.asc"
curl --fail --location --retry 3 --output "$WORK/ffmpeg-devel.asc" "https://ffmpeg.org/ffmpeg-devel.asc"
gpg --batch --import "$WORK/ffmpeg-devel.asc"
ACTUAL_KEY="$(gpg --batch --with-colons --fingerprint "$EXPECTED_FFMPEG_KEY" | awk -F: '$1 == "fpr" { print toupper($10); exit }')"
if [[ "$ACTUAL_KEY" != "$EXPECTED_FFMPEG_KEY" ]]; then
  echo "FFmpeg signing-key fingerprint mismatch: $ACTUAL_KEY" >&2
  exit 1
fi
gpg --batch --verify "$WORK/ffmpeg.tar.xz.asc" "$WORK/ffmpeg.tar.xz"
tar -xJf "$WORK/ffmpeg.tar.xz" -C "$WORK/source"

# Fetch the exact immutable x264 commit configured in this repository; do not
# build from a moving branch such as stable.
git init "$WORK/source/x264"
git -C "$WORK/source/x264" remote add origin https://code.videolan.org/videolan/x264.git
git -C "$WORK/source/x264" fetch --depth 1 origin "$X264_COMMIT"
git -C "$WORK/source/x264" checkout --detach FETCH_HEAD
RESOLVED_X264="$(git -C "$WORK/source/x264" rev-parse HEAD)"
[[ "$RESOLVED_X264" == "$X264_COMMIT" ]] || { echo "Fetched x264 commit mismatch" >&2; exit 1; }

cat > "$WORK/source/SOURCE-INFO.txt" <<INFO
FFmpeg version: ${VERSION}
FFmpeg source URL: ${BASE}
FFmpeg release signature: verified with key fingerprint ${EXPECTED_FFMPEG_KEY}
FFmpeg source archive SHA-256: $(sha256sum "$WORK/ffmpeg.tar.xz" | awk '{print $1}')
x264 source URL: https://code.videolan.org/videolan/x264.git
x264 commit: ${RESOLVED_X264}
Builder repository commit: ${GITHUB_SHA:-local/manual}
INFO

# Keep the exact complete upstream sources. Build metadata is additional.
tar -cJf "$OUTPUT_DIR/ffmpeg-${VERSION}-sources.tar.xz" \
  -C "$WORK/source" "ffmpeg-${VERSION}" x264 SOURCE-INFO.txt
printf 'Prepared FFmpeg %s sources with pinned x264 %s\n' "$VERSION" "$RESOLVED_X264"
