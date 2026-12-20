#!/usr/bin/env bash
set -euo pipefail

# GitHub's macos-15 and macos-15-intel hosted runners are macOS Sequoia.
# Homebrew no longer builds Intel bottles; install the same pinned MacPorts
# release on both architectures to keep the dependency path consistent.
MACOS_MAJOR="$(sw_vers -productVersion | cut -d. -f1)"
if [[ "$MACOS_MAJOR" != "15" ]]; then
  echo "This pinned MacPorts installer targets macOS 15 Sequoia; runner reports macOS $MACOS_MAJOR." >&2
  exit 1
fi

MACPORTS_VERSION="2.12.7"
MACPORTS_PKG="MacPorts-${MACPORTS_VERSION}-15-Sequoia.pkg"
MACPORTS_URL="https://github.com/macports/macports-base/releases/download/v${MACPORTS_VERSION}/${MACPORTS_PKG}"
# SHA-256 published in MacPorts' official MacPorts-${MACPORTS_VERSION}.chk.txt.
EXPECTED_SHA256="87b2e87ed7adc4aca947b42eb7ff991614cc0edfccb486237f2bbc75f28aae63"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
PKG_PATH="$WORK/$MACPORTS_PKG"

curl --fail --location --retry 3 --retry-all-errors --output "$PKG_PATH" "$MACPORTS_URL"
ACTUAL_SHA256="$(shasum -a 256 "$PKG_PATH" | awk '{print $1}')"
if [[ "$ACTUAL_SHA256" != "$EXPECTED_SHA256" ]]; then
  echo "MacPorts installer SHA-256 mismatch: expected $EXPECTED_SHA256, got $ACTUAL_SHA256" >&2
  exit 1
fi

sudo installer -pkg "$PKG_PATH" -target /
PORT="/opt/local/bin/port"
[[ -x "$PORT" ]] || { echo "MacPorts port command not found after installation" >&2; exit 1; }

# The installer provides MacPorts base; sync the ports tree, then install only
# the build tools needed by this FFmpeg recipe.
sudo "$PORT" -N sync
sudo "$PORT" -N install nasm pkgconfig

export PATH="/opt/local/bin:/opt/local/sbin:$PATH"
for tool in nasm pkg-config; do
  command -v "$tool" >/dev/null 2>&1 || {
    echo "Required macOS build tool was not installed: $tool" >&2
    exit 1
  }
done
nasm -v
pkg-config --version

# Persist the MacPorts path for later steps in this GitHub Actions job.
if [[ -n "${GITHUB_PATH:-}" ]]; then
  printf '%s\n' /opt/local/bin /opt/local/sbin >> "$GITHUB_PATH"
fi
