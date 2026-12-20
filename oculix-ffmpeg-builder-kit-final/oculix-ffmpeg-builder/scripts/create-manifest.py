#!/usr/bin/env python3
"""Create a release manifest consumed by OculiX's FFmpeg installer."""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path

TARGETS = {
    "linux-x86_64": ("linux", "x86_64", "x11grab"),
    "linux-aarch64": ("linux", "aarch64", "x11grab"),
    "windows-x86_64": ("windows", "x86_64", "gdigrab"),
    "windows-arm64": ("windows", "arm64", "gdigrab"),
    "macos-x86_64": ("macos", "x86_64", "avfoundation"),
    "macos-arm64": ("macos", "arm64", "avfoundation"),
}


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--version", required=True)
    parser.add_argument("--directory", type=Path, required=True)
    args = parser.parse_args()
    if not args.version or any(c not in "0123456789." for c in args.version):
        raise SystemExit("Invalid version")
    assets: dict[str, dict[str, object]] = {}
    for key, (os_name, arch, capture) in TARGETS.items():
        suffix = ".zip" if os_name == "windows" else ".tar.gz"
        filename = f"ffmpeg-{args.version}-{os_name}-{arch}{suffix}"
        path = args.directory / filename
        if not path.is_file():
            raise SystemExit(f"Missing required platform asset: {filename}")
        assets[key] = {
            "file": filename,
            "sha256": sha256(path),
            "size": path.stat().st_size,
            "capture_device": capture,
            "wayland_portal_pipewire": False if os_name == "linux" else None,
            "linux_glibc_min": "2.35" if os_name == "linux" else None,
        }
    source_candidates = sorted(args.directory.glob(f"ffmpeg-{args.version}-sources.tar.xz"))
    if len(source_candidates) != 1:
        raise SystemExit("Missing or ambiguous corresponding-source archive")
    source = source_candidates[0]
    manifest = {
        "schema_version": 1,
        "version": args.version,
        "release_tag": f"ffmpeg-v{args.version}",
        "build_recipe": "OculiX FFmpeg Builder",
        "assets": assets,
        "sources": {
            "file": source.name,
            "sha256": sha256(source),
            "size": source.stat().st_size,
        },
    }
    output = args.directory / "manifest.json"
    output.write_text(json.dumps(manifest, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    print(f"Wrote {output}")


if __name__ == "__main__":
    main()
