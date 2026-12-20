# Optional OculiX installer integration

This repository only builds and publishes FFmpeg packages. It does not modify, package, or publish the OculiX application. Integrate a published release into the local OculiX installer only after all six native build jobs pass.

The public release exposes `manifest.json` and six checksummed target packages with these keys: `linux-x86_64`, `linux-aarch64`, `windows-x86_64`, `windows-arm64`, `macos-x86_64`, and `macos-arm64`.

Linux packages contain X11 `x11grab` only. The manifest explicitly reports `wayland_portal_pipewire: false`; a separate XDG Desktop Portal/PipeWire capture backend is required for native Wayland recording.
