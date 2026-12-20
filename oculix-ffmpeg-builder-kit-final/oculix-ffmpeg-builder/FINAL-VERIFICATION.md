# Builder kit verification record

This archive contains source-level corrections for the failures observed in the previous GitHub Actions runs. The following checks were run locally before packaging:

- Python regression suite: **17 tests passed**.
- `bash -n` syntax checks: all shell scripts passed.
- Python bytecode compilation: scripts and tests compiled successfully.
- GitHub Actions workflow YAML: parsed successfully; five jobs were found (`prepare-sources`, `build-linux`, `build-windows`, `build-macos`, `publish-release`).
- Manifest regression: all six required platform assets and SHA-256 fields are enforced; a missing platform asset fails manifest creation.

The local environment used for these checks is Linux. It cannot execute the native Windows and macOS GitHub-hosted runners. Therefore this archive is a corrected build candidate, **not evidence that all six native builds have already succeeded**. The first GitHub Actions run after pushing this archive is still required. Do not push the `ffmpeg-v9.1` release tag until all six platform jobs pass.

## Platform-specific changes

- Windows: native UCRT64/CLANGARM64 toolchain selection, compiler-target checks, no incorrect FFmpeg cross-prefix, supported x264 options, matching PE import inspection, and lower parallelism on ARM64.
- macOS: checksum-verified MacPorts bootstrap for Sequoia runners, explicit AVFoundation and VideoToolbox enabling with autodetection disabled, configure log diagnostics, a verified macOS 12.0 deployment target, and checks against package-manager-linked runtime libraries.
- Workflow: current Node 24-compatible GitHub Actions major releases and a release job gated on every platform build.

The release includes Linux X11 capture (`x11grab`), Windows `gdigrab`, and macOS `avfoundation`. Native Wayland portal/PipeWire capture is not part of this kit.
