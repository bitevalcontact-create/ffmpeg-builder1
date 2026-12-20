# macOS build fix

The previous macOS jobs had two independent configuration problems:

1. The workflow installed `nasm` and `pkg-config` through Homebrew on both architectures. The Intel hosted runner emitted Homebrew's notice that Intel bottles were no longer provided, so dependency installation was not a reliable build path.
2. The common FFmpeg flags include `--disable-autodetect`. The macOS configure invocation selected the `avfoundation` input device but did not explicitly enable the AVFoundation framework, and it did not explicitly enable the VideoToolbox framework required by `h264_videotoolbox`.

The corrected workflow:

- Uses the same checksum-verified MacPorts 2.12.7 Sequoia installer on both macOS 15 runners.
- Verifies the downloaded installer against the SHA-256 published with the official MacPorts release before running Apple's package installer.
- Installs only the build-time `nasm` and `pkgconfig` ports needed by this recipe.
- Explicitly enables `avfoundation`, its input device, `videotoolbox`, and the `h264_videotoolbox` encoder.
- Sets `MACOSX_DEPLOYMENT_TARGET=12.0` and checks the final binaries’ `LC_BUILD_VERSION` records, so the macOS 15 build runner does not silently raise the runtime minimum to macOS 15.
- Prints the end of FFmpeg's `ffbuild/config.log` if configure fails.
- Rejects a package that links against MacPorts or Homebrew library directories, so build-host package-manager libraries are not silently shipped as runtime dependencies.

These changes address the failures and warnings observed in the previous workflow run, but they are not proof of a successful native macOS build. Both Intel and Apple Silicon jobs must pass on GitHub Actions before a release tag is pushed. The published binaries target macOS 12.0 (Monterey) or newer.
