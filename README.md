# OculiX FFmpeg Builder

This is a standalone GitHub repository whose only job is to build and publish pinned FFmpeg packages for OculiX. Keep the OculiX application source on your own computer or in its separate private repository. Upload **only this builder folder** to the FFmpeg builder repository.

The published packages are downloaded automatically by the OculiX installer. End users do not need GitHub accounts, Git, compilers, FFmpeg, or manual binary downloads.

## Release contents and targets

The kit builds FFmpeg **9.1** from the official signed source release, together with x264 at the exact commit in `config/x264-commit.txt`.

| Platform | GitHub-hosted runner | Published asset | Required capture input |
|---|---|---|---|
| Linux x86-64 | `ubuntu-22.04` | `ffmpeg-9.1-linux-x86_64.tar.gz` | `x11grab` |
| Linux ARM64 | `ubuntu-22.04-arm` | `ffmpeg-9.1-linux-aarch64.tar.gz` | `x11grab` |
| Windows x86-64 | `windows-2022` | `ffmpeg-9.1-windows-x86_64.zip` | `gdigrab` |
| Windows ARM64 | `windows-11-arm` | `ffmpeg-9.1-windows-arm64.zip` | `gdigrab` |
| macOS Intel | `macos-15-intel` | `ffmpeg-9.1-macos-x86_64.tar.gz` | `avfoundation` |
| macOS Apple Silicon | `macos-15` | `ffmpeg-9.1-macos-arm64.tar.gz` | `avfoundation` |

Every package includes `bin/ffmpeg`, `bin/ffprobe`, required runtime libraries (where applicable), `BUILD-INFO.txt`, and license notices. The Linux package recursively bundles non-glibc shared-library dependencies. Its runtime baseline is **glibc 2.35 or newer** (Ubuntu 22.04 baseline); it is not a universal musl or old-glibc binary.

All builds enable GPL and `libx264`. The matching FFmpeg and x264 source snapshot, source verification record, and build scripts are attached to every tagged release. Preserve these files and license notices when redistributing the binaries.

## What changed from the previous kit

- Replaced the moving x264 `stable` branch with the full immutable commit in `config/x264-commit.txt`.
- Explicitly enables and checks `x11grab`, `gdigrab`, and `avfoundation` during configuration/build verification.
- Tests a real X11 frame capture under Xvfb in Linux CI, not merely the presence of a device name.
- Recursively collects Linux runtime libraries and checks for unresolved dependencies.
- Recursively collects non-system Windows DLL dependencies.
- Adds a native Windows ARM64 build using the MSYS2 `CLANGARM64` environment.
- Produces the exact asset names and `manifest.json` schema consumed by the OculiX installer integration included with this delivery.
- Removes generated Python bytecode from the repository.

## Linux desktop support: important distinction

The Linux FFmpeg packages contain **X11 `x11grab` capture**. That is appropriate for an X11 desktop session. It does not make native Wayland desktop capture work.

OculiX's current media capture path uses FFmpeg `x11grab` on Linux and explicitly does not implement XDG Desktop Portal/PipeWire capture. A separate `WaylandCaptureBackend` must request permission through the desktop portal and receive frames via PipeWire before Wayland can be claimed as supported. This kit records `wayland_portal_pipewire: false` in the Linux manifest; it does not mislabel X11 support as Wayland support.

## 1. Create a separate GitHub repository

Create a **public** GitHub repository named, for example, `oculix-ffmpeg-builder`. It must be public because OculiX end-user installations need to download release assets without a GitHub login or access token. The repository contains only this build kit, FFmpeg build scripts/workflows, and public FFmpeg/x264 source references—not the OculiX application.

Do not initialize the repository with an extra README or license; this folder already contains them.

## 2. Push this kit from your Linux computer

Extract `oculix-ffmpeg-builder-kit.zip`. Open a terminal **inside the extracted `oculix-ffmpeg-builder` directory**, not inside your OculiX project directory:

```bash
git init
git add .
git commit -m "Add cross-platform OculiX FFmpeg builder"
git branch -M main
git remote add origin https://github.com/YOUR_GITHUB_USERNAME/oculix-ffmpeg-builder.git
git push -u origin main
```

Replace `YOUR_GITHUB_USERNAME` with your real GitHub account name and use the exact repository URL shown by GitHub.

If Git prompts for a password over HTTPS, enter your GitHub username, then paste a GitHub Personal Access Token as the password. Do not put the token in a file or commit it.

If this builder folder already has a `.git` directory and a remote, inspect it with `git remote -v` first; do not run `git init` or add a second `origin` blindly.

## 3. Enable Actions

On the builder repository, open **Settings → Actions → General**. Ensure Actions are allowed. The workflow requests `contents: write` only for the release-publishing job; repository or organization policy must permit that job to create Releases.

No repository secret is required for public GitHub Releases. Do not add your OculiX model/API keys to this repository.

## 4. Run a test build first (does not publish a Release)

1. Open the repository's **Actions** tab.
2. Select **Build FFmpeg**.
3. Select **Run workflow** on branch `main`.
4. Enter `9.1` and start the workflow.
5. Open the run and confirm that source verification and all six platform builds succeed.
6. Open the completed run and download the six `ffmpeg-package-*` artifacts. These are temporary workflow artifacts for inspection/testing.

Manual `workflow_dispatch` runs intentionally do **not** publish a Release. GitHub workflow artifacts are not the stable download endpoint used by the OculiX installer.

## 5. Publish the permanent FFmpeg release

After the test run succeeds, create and push the matching tag from the builder folder:

```bash
git tag ffmpeg-v9.1
git push origin ffmpeg-v9.1
```

The tag starts the complete build again. The release-publishing job waits for all six targets, creates hashes and `manifest.json`, and then publishes the public GitHub Release `ffmpeg-v9.1`.

A release is not published if any platform build or verification fails. Open **Actions → Build FFmpeg → latest tag run** to inspect the failing job. Fix the scripts/configuration, push the fix to `main`, delete the failed tag locally and remotely if needed, then push the same tag again only after reconciling the failed run.

## 6. Connect the published release to your local OculiX project

Use the updated OculiX source archive supplied with this kit delivery. Keep that project local; do not copy it into the builder repository.

In your local OculiX project's `.env`, set the public builder repository:

```dotenv
AUTOMATION_RECORDING_ENABLED=true
OCULIX_FFMPEG_REPOSITORY=YOUR_GITHUB_USERNAME/oculix-ffmpeg-builder
```

The value is `owner/repository`, not a URL. Keep `AUTOMATION_FFMPEG_PATH` empty unless you intentionally want to use a manually managed FFmpeg executable. If recording is false, OculiX correctly skips FFmpeg installation.

Then run the normal setup command from the OculiX project directory:

```bash
uv run python -m automation_agent.installer --setup
```

When recording is enabled, setup will:

1. Detect the operating system and CPU architecture.
2. Fetch the public `manifest.json` from the pinned `ffmpeg-v9.1` GitHub Release.
3. Select the matching platform asset.
4. Download the full package and verify its SHA-256 against the manifest.
5. Safely extract the package, retaining its required `lib/` or DLL files.
6. Check FFmpeg version, required filters, encoder, native capture device, and a one-frame render before atomically installing it under `data/runtime/ffmpeg-9.1/`.

The previously downloaded binary-only package is not trusted as a valid install of the new package layout; setup replaces it after verifying the new complete package. No manual FFmpeg download or PATH change is needed.

## 7. Build a later FFmpeg version

When you intentionally upgrade FFmpeg:

1. Confirm that the exact version and signed source archive exist on `https://ffmpeg.org/releases/`.
2. Change `config/ffmpeg-version.txt` to that exact version.
3. Update `Installer.FFMPEG_VERSION` in your **local OculiX project** to the same version. Keep the version values synchronized.
4. Commit and push the builder change to `main`.
5. Push a matching tag, for example `ffmpeg-v9.1.1`.
6. After all builds and tests succeed, update and redistribute your OculiX project with the new FFmpeg version pin.

The workflow rejects a tag or manual workflow input that does not exactly match `config/ffmpeg-version.txt`.

## Compatibility and verification limits

- The first GitHub Actions run has not been executed by this delivery. The workflow is prepared and its scripts are statically/test validated locally, but native Windows/macOS/Linux builds must pass in your repository before you rely on the release.
- Linux output is built on Ubuntu 22.04 and requires glibc 2.35+. This kit does not produce a musl build.
- Linux X11 capture is tested against Xvfb. Real desktop recording still depends on the user's display session and permissions.
- Wayland portal/PipeWire capture is not implemented in this OculiX version. Use an X11 session for the existing Linux recorder until the separate Wayland backend is implemented.
- macOS screen/audio permissions must be granted by the user to OculiX. Windows capture depends on the user's desktop environment and permissions.
- GitHub-hosted runner availability, quotas, and policy are controlled by GitHub and can change. See the official [GitHub-hosted runners reference](https://docs.github.com/en/actions/reference/runners/github-hosted-runners).
- FFmpeg is a trademark of Fabrice Bellard and the FFmpeg developers. OculiX's builds are third-party builds, not official FFmpeg binaries.

## Troubleshooting

**Actions workflow is missing:** confirm `.github/workflows/build-ffmpeg.yml` was committed to the default branch and Actions are enabled.

**Tag workflow stops before building:** the tag must be exactly `ffmpeg-v9.1` and the config must say `9.1`.

**A manual run has artifacts but no Release:** this is expected; only a matching `ffmpeg-vX.Y` tag run publishes a Release.

**OculiX reports a missing repository setting:** set `OCULIX_FFMPEG_REPOSITORY=owner/repository` in the local OculiX `.env` and rerun setup.

**OculiX reports a 404:** check that the builder repository and `ffmpeg-v9.1` Release are public and that the repository setting is exactly `owner/repository`.

**Checksum mismatch:** do not bypass verification. Investigate the release asset and manifest; publish a corrected release instead.

**Linux reports `x11grab` missing:** inspect the Linux job's FFmpeg configure summary and `-devices` check. The job must fail rather than publish a binary without X11 capture.

**Linux reports `GLIBC_x.y not found`:** the host is older than glibc 2.35 and is outside this build's declared baseline.

**Wayland recording does not capture the full desktop:** expected with the current application. `x11grab` is an X11 capture device, not a Wayland portal/PipeWire backend.
