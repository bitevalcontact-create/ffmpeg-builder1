from __future__ import annotations

import hashlib
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "scripts" / "create-manifest.py"


class ManifestTests(unittest.TestCase):
    def test_manifest_requires_all_six_targets_and_records_hashes(self):
        with tempfile.TemporaryDirectory() as temp:
            directory = Path(temp)
            (directory / "ffmpeg-9.1-sources.tar.xz").write_bytes(b"sources")
            names = [
                "ffmpeg-9.1-linux-x86_64.tar.gz",
                "ffmpeg-9.1-linux-aarch64.tar.gz",
                "ffmpeg-9.1-windows-x86_64.zip",
                "ffmpeg-9.1-windows-arm64.zip",
                "ffmpeg-9.1-macos-x86_64.tar.gz",
                "ffmpeg-9.1-macos-arm64.tar.gz",
            ]
            for name in names:
                (directory / name).write_bytes(name.encode())
            subprocess.run([sys.executable, str(SCRIPT), "--version", "9.1", "--directory", str(directory)], check=True)
            manifest = json.loads((directory / "manifest.json").read_text())
            self.assertEqual(set(manifest["assets"]), {
                "linux-x86_64", "linux-aarch64", "windows-x86_64",
                "windows-arm64", "macos-x86_64", "macos-arm64",
            })
            for record in manifest["assets"].values():
                path = directory / record["file"]
                self.assertEqual(record["sha256"], hashlib.sha256(path.read_bytes()).hexdigest())
                self.assertGreater(record["size"], 0)
            self.assertEqual(manifest["assets"]["linux-x86_64"]["capture_device"], "x11grab")
            self.assertFalse(manifest["assets"]["linux-x86_64"]["wayland_portal_pipewire"])

    def test_manifest_fails_when_a_target_is_missing(self):
        with tempfile.TemporaryDirectory() as temp:
            directory = Path(temp)
            (directory / "ffmpeg-9.1-sources.tar.xz").write_bytes(b"sources")
            result = subprocess.run([sys.executable, str(SCRIPT), "--version", "9.1", "--directory", str(directory)], capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("Missing required platform asset", result.stderr)


if __name__ == "__main__":
    unittest.main()
