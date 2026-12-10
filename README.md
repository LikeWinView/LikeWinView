# LikeWinView

**A lightweight native image viewer for macOS.**

LikeWinView is an improved fork of [LumaView](https://github.com/ixiehao/LumaView). It keeps the same idea — open an image or folder and browse with the arrow keys, with everyday controls close at hand — and continues from that project with the changes in this repository.

**LikeWinView 1.0.2** · macOS 12+ · [LumaView](https://github.com/ixiehao/LumaView) · [简体中文](README.zh-CN.md) · [日本語](README.ja.md) · [Changelog](CHANGELOG.md)

Apple menu → **About This Mac**: Apple Silicon is an M-series chip, Intel is an Intel processor. A universal build runs on both.

## LikeWinView in use

| Open a file | Browse its folder |
| --- | --- |
| ![LikeWinView welcome screen with one Open File action](docs/assets/lumaview-welcome.png) | ![LikeWinView browsing images with folder position and previous-next controls](docs/assets/lumaview-browse.png) |

## Highlights

- **Browse folders** — open from Finder, choose a file or folder, or drag it in; use `←` / `→` for the previous and next image.
- **See the details** — fit, zoom, pan, rotate, print and inspect embedded EXIF information.
- **Play and read** — play animated GIF and WebP; use `↑` / `↓` to turn PDF pages and keep your reading position.
- **Compare images** — open separate windows, each with its own zoom and browsing position.
- **Built for the Mac** — native SwiftUI, seven languages, Light / Dark / System appearance, and default-app settings.

## Supported formats

- **Images:** JPEG (`.jpg`, `.jpeg`), PNG, HEIC / HEIF, GIF, WebP, TIFF (`.tif`, `.tiff`), BMP, ICO, ICNS and JPEG 2000 (`.jp2`, `.j2k`). Animated GIF and WebP can play.
- **Camera RAW:** `.raw`, DNG, CR2, NEF, ARW, ORF, RW2 and other formats supported by macOS.
- **Documents:** multi-page PDF and the embedded preview of a Sketch (`.sketch`) document.
- **System-dependent:** AVIF and JPEG XL (`.jxl`), as well as other image formats recognized by macOS.

Decoding depends on the macOS version, installed codecs and the individual file. Recognizing a file extension does not guarantee that every file can be opened. Sketch displays its preview, not editable layers.

## Install

Installers published by the original LumaView project are a different app. Use a build of this fork.

1. Build LikeWinView from source, or open a LikeWinView DMG produced from this repository.
2. Drag **LikeWinView.app** to **Applications**.
3. Open LikeWinView from Applications. To open an image directly, Control-click it in Finder and choose **Open With → LikeWinView**.

Quit with `⌘Q` before replacing the app.

### If macOS blocks the first launch

A copy signed with a Developer ID and notarized by Apple opens normally. An unsigned or ad-hoc build can be blocked.

Messages vary by macOS version: the developer may be unverified, or Apple may be unable to check the app for malicious software. If you trust the copy you built or received:

1. Try opening **LikeWinView** from Applications once, then dismiss that alert.
2. Follow the settings path below, find the message about **LikeWinView**, and click **Open Anyway**.
3. Authenticate if prompted, then confirm **Open**. Subsequent launches normally work by double-clicking.

| macOS version | Settings path |
| --- | --- |
| macOS 12 Monterey | Apple menu → **System Preferences → Security & Privacy → General** |
| macOS 13 Ventura or later | Apple menu → **System Settings → Privacy & Security**, then scroll to **Security** |

If **Open Anyway** is missing, try opening LikeWinView again, then return to settings. A damaged-app or malware warning is different: stop and use a fresh build instead of overriding it.

See [Apple's opening instructions](https://support.apple.com/en-us/102445).

### Make LikeWinView the default image viewer

In Finder, select an image → press `⌘I` → choose **LikeWinView** under **Open with** → click **Change All…**.

A DMG is only the installer. Removing it never removes LikeWinView or your images; to uninstall later, move `LikeWinView.app` from Applications to Trash.

## Shortcuts

| Action | Shortcut |
| --- | --- |
| Open file or folder | `⌘ O` |
| Open files in new windows | `⌘ ⇧ O` |
| Previous / next PDF page | `↑` / `↓` |
| Show image information | `⌘ I` |
| Keep file information visible | `⌃ ⌘ I` |
| Show / hide the bottom bar (remembered) | `N` |
| Previous / next image | `←` / `→` |
| Zoom in / out | `⌘ +` / `⌘ -` |
| Fit image | `⌘ 0` |
| Rotate left / right | `⌘ [` / `⌘ ]` |
| Print current image | `⌘ P` |
| Move current file to Trash | `Delete` (confirmation on first use) |

In a multi-page PDF, click the page number or choose **Browse → Go to Page…**.

## Build from source

Use the macOS/Xcode toolchain described in the [development guide](docs/DEVELOPMENT.md). The built app runs on macOS 12 or later, on both Apple Silicon and Intel Macs. The Xcode project and scheme still use the upstream name; the product is **LikeWinView.app**.

```sh
open LumaView.xcodeproj
# Select the LumaView scheme, then press ⌘R.
```

Before opening a pull request, run:

```sh
./Scripts/validate-project.sh
```

Release packaging, manual QA, and performance baselines are documented in
[Release guide](docs/RELEASE.md), [QA guide](docs/QA.md), and
[Performance baseline](docs/PERFORMANCE_BASELINE.md).

## Feedback and contribution

LikeWinView is developed separately from LumaView. Report problems and ideas for this fork in this repository. See [Contributing](CONTRIBUTING.md) for development expectations, [Privacy](PRIVACY.md) for local-data behavior, and [Security](SECURITY.md) for responsible disclosure.

The original project is [LumaView](https://github.com/ixiehao/LumaView) by its contributors. LikeWinView stays under the [MIT License](LICENSE). Tabler icon attribution is listed in [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).

## Development documentation

[Documentation index](docs/README.md) · [Development and validation](docs/DEVELOPMENT.md) · [Website maintenance](docs/WEBSITE.md).

The official website source lives in `website/`; `docs/` is reserved for maintainer documentation.
