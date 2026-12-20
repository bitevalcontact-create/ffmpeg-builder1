from __future__ import annotations

import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
WORKFLOW = ROOT / ".github" / "workflows" / "build-ffmpeg.yml"
UNIX_SCRIPT = ROOT / "scripts" / "build-unix.sh"
INSTALL_SCRIPT = ROOT / "scripts" / "install-macos-build-deps.sh"


class MacOSBuildConfigurationTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.workflow = WORKFLOW.read_text(encoding="utf-8")
        cls.unix_script = UNIX_SCRIPT.read_text(encoding="utf-8")
        cls.install_script = INSTALL_SCRIPT.read_text(encoding="utf-8")

    def test_mac_build_explicitly_enables_frameworks_when_autodetect_is_disabled(self):
        mac_section = self.unix_script.split('else\n  (\n    cd "$FFMPEG_SRC"', 1)[1].split('  PLATFORM_NAME="macos"', 1)[0]
        for flag in ("--enable-avfoundation", "--enable-indev=avfoundation",
                     "--enable-videotoolbox", "--enable-encoder=h264_videotoolbox"):
            self.assertIn(flag, mac_section)

    def test_macos_build_uses_explicit_pkg_config_and_reports_configure_log(self):
        self.assertIn("--pkg-config=pkg-config", self.unix_script)
        self.assertIn('MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-12.0}"', self.unix_script)
        self.assertIn("BIN_MINIMUM_OS", self.unix_script)
        self.assertIn("tail -n 160 ffbuild/config.log", self.unix_script)

    def test_macos_dependency_installer_uses_pinned_macports_checksum(self):
        self.assertIn('MACPORTS_VERSION="2.12.7"', self.install_script)
        self.assertIn("87b2e87ed7adc4aca947b42eb7ff991614cc0edfccb486237f2bbc75f28aae63", self.install_script)
        self.assertIn('sudo "$PORT" -N install nasm pkgconfig', self.install_script)
        self.assertNotIn("brew install", self.workflow)

    def test_macos_workflow_passes_expected_native_architecture(self):
        self.assertIn('runner: macos-15-intel', self.workflow)
        self.assertIn('runner: macos-15\n', self.workflow)
        self.assertIn('"${{ matrix.arch }}"', self.workflow)

    def test_macos_release_does_not_include_macports_or_homebrew_runtime_libraries(self):
        self.assertIn("/opt/local/lib", self.unix_script)
        self.assertIn("Minimum macOS version: ${MINIMUM_OS:-not-applicable}", self.unix_script)
        self.assertIn("/opt/homebrew", self.unix_script)

    def test_unix_x264_config_does_not_pass_unsupported_disable_shared(self):
        x264_block = self.unix_script.split('cd "$X264_SRC"', 1)[1].split("COMMON_FLAGS=", 1)[0]
        self.assertNotIn("--disable-shared", x264_block)


if __name__ == "__main__":
    unittest.main()
