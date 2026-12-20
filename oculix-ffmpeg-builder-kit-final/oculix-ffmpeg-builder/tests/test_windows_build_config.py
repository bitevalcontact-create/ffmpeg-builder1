from __future__ import annotations

import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "scripts" / "build-windows.sh"


class WindowsBuildConfigurationTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.script = SCRIPT.read_text(encoding="utf-8")

    def test_native_msys2_build_does_not_force_cross_compilation(self):
        active_lines = "\n".join(
            line for line in self.script.splitlines()
            if not line.lstrip().startswith("#")
        )
        self.assertNotIn("--enable-cross-compile", active_lines)
        self.assertNotIn("--cross-prefix=", active_lines)

    def test_windows_architectures_use_native_tool_names(self):
        self.assertIn('export CC="${CC:-gcc}"', self.script)
        self.assertIn('export CC="${CC:-clang}"', self.script)
        self.assertIn('export AR="${AR:-llvm-ar}"', self.script)

    def test_native_architecture_and_msys_environment_are_checked(self):
        self.assertIn('EXPECTED_MSYSTEM="$( [[ "$TARGET_ARCH" == "x86_64" ]] && echo UCRT64 || echo CLANGARM64 )"', self.script)
        self.assertIn('COMPILER_TRIPLE="$("$CC" -dumpmachine 2>/dev/null || true)"', self.script)
        self.assertIn('"$OBJDUMP" -p "$BIN"', self.script)

    def test_x264_does_not_receive_unsupported_disable_shared_option(self):
        x264_config = self.script.split("# Build static x264", 1)[1].split("FFMPEG_CONFIGURE=", 1)[0]
        self.assertNotIn("--disable-shared", x264_config)
        self.assertIn("--enable-static", x264_config)

    def test_x264_uses_and_preflights_native_strings_utility(self):
        self.assertIn('export STRINGS="${STRINGS:-strings}"', self.script)
        self.assertIn('"$OBJDUMP" "$STRINGS" "$PKG_CONFIG"', self.script)

    def test_windows_arm64_build_uses_conservative_parallelism(self):
        self.assertIn('if [[ "$TARGET_ARCH" == "arm64" ]]; then\n  JOBS=2', self.script)

    def test_ffmpeg_receives_explicit_native_toolchain(self):
        configure = self.script.split("FFMPEG_CONFIGURE=(", 1)[1].split("\n)", 1)[0]
        for option in ("--cc=$CC", "--cxx=$CXX", "--ar=$AR", "--ranlib=$RANLIB", "--nm=$NM", "--strip=$STRIP"):
            self.assertIn(option, configure)

    def test_windows_package_copies_executables_before_dependency_scan(self):
        self.assertIn('cp "$PREFIX/bin/ffmpeg.exe" "$PKG/bin/ffmpeg.exe"', self.script)
        self.assertIn('cp "$PREFIX/bin/ffprobe.exe" "$PKG/bin/ffprobe.exe"', self.script)
        self.assertLess(self.script.index('cp "$PREFIX/bin/ffmpeg.exe"'), self.script.index('QUEUE=("$PKG/bin/ffmpeg.exe"'))

    def test_windows_package_includes_ffmpeg_and_x264_license_notices(self):
        self.assertIn('cp "$FFMPEG_SRC/COPYING.GPLv2" "$PKG/licenses/FFmpeg-COPYING.GPLv2"', self.script)
        self.assertIn('cp "$X264_SRC/COPYING" "$PKG/licenses/x264-COPYING"', self.script)


if __name__ == "__main__":
    unittest.main()
