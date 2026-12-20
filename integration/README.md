# OculiX installer integration

The companion OculiX v10.2 source archive in this delivery already contains the installer integration. You do not need to copy this kit's runtime helper into the project.

Set this in the local OculiX `.env` after publishing the public builder Release:

```dotenv
OCULIX_FFMPEG_REPOSITORY=YOUR_GITHUB_USERNAME/oculix-ffmpeg-builder
```

The project installer downloads `manifest.json`, selects its OS/architecture asset, verifies the archive SHA-256, safely extracts the **entire package** (including Linux shared libraries/Windows DLLs), validates FFmpeg capabilities, and installs atomically.

The manifest target keys are `linux-x86_64`, `linux-aarch64`, `windows-x86_64`, `windows-arm64`, `macos-x86_64`, and `macos-arm64`.
