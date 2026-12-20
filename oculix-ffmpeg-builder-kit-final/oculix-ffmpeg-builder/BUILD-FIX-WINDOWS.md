# Windows build fix

The Windows job was configured as a cross-compile even though GitHub Actions runs it inside a native MSYS2 target environment (`UCRT64` for x86-64 and `CLANGARM64` for ARM64).

That caused FFmpeg configure to search for prefixed binutils such as `x86_64-w64-mingw32-strings`, which are not installed under those native MSYS2 environments. The missing utility caused the configure endian test to fail. The x264 configure command also received `--disable-shared`, which x264 does not support; that message was a warning, not the fatal error.

The corrected script:

- Uses the native UCRT64 GCC/binutils tool names for Windows x86-64.
- Uses the native CLANGARM64 Clang/LLVM tool names for Windows ARM64.
- Supplies compiler and binutils explicitly to FFmpeg and x264.
- Removes FFmpeg's `--cross-prefix` and `--enable-cross-compile` flags.
- Removes x264's unsupported `--disable-shared` flag while retaining `--enable-static`.
- Checks required tool commands before starting the build.

The actual Windows builds must still be run on the corresponding GitHub-hosted runners. Local syntax and regression tests do not replace those native builds.

## Distribution notices

The Windows package includes the FFmpeg GPLv2-or-later notice and x264 license notice in `licenses/`, matching the Linux and macOS package layout.
