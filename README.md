# Capto

**English** · [繁體中文](README.zh-Hant.md)

[Website & demo](https://capto.kenlao.net/) · [Download the latest release](https://github.com/cowsea2012/capto/releases/latest) · [User guide](docs/user-guide.md) · [Security](SECURITY.md)

Capture a region, window or screen, add arrows and text, then copy the result or drag it into another app. Capto also records a screen region to MP4. Images, videos and editable projects stay on your device.

## Install

| Platform | Requirements | Instructions |
| --- | --- | --- |
| macOS | Apple Silicon, macOS 14 or later | Unzip the archive and move Capto.app to Applications. |
| Windows Portable | x64, Windows 10 22H2 or Windows 11 | Extract the entire ZIP into a writable folder. Run the top-level Capto.exe. Keep the Data folder when moving the app. |

Compare your ZIP’s SHA-256 with the value for the same version on the [website](https://capto.kenlao.net/). Use `shasum -a 256 filename.zip` on macOS or `Get-FileHash filename.zip -Algorithm SHA256` in PowerShell. If they differ, do not run the file.

The Mac build uses an Apple Development certificate and has not been notarized. The Windows build has no Authenticode signature. In-app updates use Sparkle Ed25519 on macOS and an RSA-PSS signed manifest on Windows.

## Get started

- **Customize the editor.** Open **Settings → General** to choose English or Traditional Chinese, change the button size, show shortcut hints or reduce motion. Changes are saved automatically. Use **Done** or Esc to return to your canvas.
- **Capture and edit.** Select Region, Screen or Window. Use A for arrows, T for text and V to select. Crop, resize, rotate or pixelate an area. Copy the image, drag a PNG or export PNG or JPEG. Use Save as to keep an editable `.capto` project.
- **Record.** Click Record and drag to select an area on one display. System audio starts off. On Windows, click Stop on the floating bar outside the recording area. If there is no room, Capto shows the stop shortcut before recording starts.
- **Choose folders.** In **Settings → Capture & export**, choose separate folders for recordings and image exports. Reset returns either folder to Downloads. **Settings → About Capto** shows the installed version and platform and lets you check for updates.
- **Use shortcuts.** On Windows, set a global capture shortcut such as Ctrl+Shift+J in **Settings → Shortcuts**. Ctrl+C copies PNG and bitmap data and can also retain selected annotations.

## Build and documentation

The editor uses Rust and GPUI with native macOS and Windows integration. On macOS, run `cargo test --locked --features installed` from `prototype/gpui`. For toolchains, platform-specific builds and signing, see the guides below. The detailed guides are in Traditional Chinese.

[Developer guide](docs/developer-guide.md) · [Mac releases](docs/macos-release.md) · [Windows releases](docs/windows-release.md) · [Public repository checklist](docs/github-public-security.md) · [Earlier development notes](docs/legacy-development.md)
