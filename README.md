# NexaDownloader

<p align="center">
  <img src="Resources/AppIcon.png" width="180" alt="NexaDownloader 3D app icon" />
</p>

An original macOS download manager for **Intel and Apple Silicon Macs** (Mac Studio, MacBook Pro, etc.).
It downloads files from YouTube and other sites using segmented multi-connection downloads, with pause/resume,
speed limits, a right-aligned Settings button, and an About screen styled like your requested design.

> **Not a clone of Internet Download Manager.** This is a from-scratch, original app built for macOS. It is not
> affiliated with Tonec / IDM, and no IDM code or assets were used or reverse-engineered.

## Features

- **Segmented downloads**: split a file into 1–32 parallel connections (IDM-like), then merge them.
- **Pause / resume / cancel** individual or all downloads.
- **Browser integration**: Chrome/Edge extension injects a floating **"Nexa" button** over video elements on any site (top-right of the video), plus small **"Nexa"** buttons next to direct downloadable file links (`.mp4`, `.zip`, `.pdf`, …). Clicking sends the link to the Mac app; video pages open the format-picker window.
- **YouTube & streaming sites**: when a video page is detected, NexaDownloader uses yt-dlp to list **all available formats** and lets you pick:
  - **Video resolutions**, ordered highest → lowest (1080p, 720p, 480p, …)
  - **Audio tracks** (best audio / specific bitrate)
  - **Subtitles / SRT** (auto-fetched and embedded)
  Downloads with yt-dlp merge video + audio + subtitles automatically.
- **Speed limit**: optional max speed in KB/s (empty = unlimited).
- **Save location**: choose your default downloads folder.
- **URL scheme**: `nexadownload://download?url=...` lets other apps/extensions send links.
- **Persistence**: downloads survive a restart and resume on launch.
- **About screen** with your requested style (logo, version, divider lines, disclaimer).

## Requirements

- macOS 14 (Sonoma) or later
- Xcode 15+ / Xcode Command Line Tools (`xcode-select --install`)
- (Optional) [yt-dlp](https://github.com/yt-dlp/yt-dlp) for streaming-site resolution:
  `brew install yt-dlp`
- (Optional) `ffmpeg` — required by yt-dlp to merge separate high-resolution video and audio streams:
  `brew install ffmpeg`
- (Optional) Apple Developer ID for codesigning / notarization if you distribute beyond your own Macs.

## Build & Install

### Prebuilt release (no Swift toolchain needed)

Every push to `main` is built on a GitHub macOS runner (universal: Apple Silicon + Intel). Download the latest release from:

**https://github.com/atifrather001/NexaDownloader/releases/latest**

1. Download `NexaDownloader-macOS.zip` and unzip it.
2. Open Terminal in the unzipped `NexaDownloader-macOS` folder and run:

   ```bash
   bash install-release.sh
   ```

   This copies the app to `/Applications`, removes the download quarantine flag, ad-hoc signs it locally, registers the native-messaging host, and opens the extension folder + `chrome://extensions`.
3. If the extension isn't loaded yet, load the folder the script prints (`~/Library/Application Support/NexaDownloader/extension`) via **Load unpacked**, then run:

   ```bash
   bash install-release.sh --register-only
   ```

4. Install YouTube helpers (optional, for streaming sites): `brew install yt-dlp ffmpeg`.

### Quick start (build from source, macOS)

```bash
git clone https://github.com/atifrather001/NexaDownloader.git
cd NexaDownloader
bash bootstrap.sh
```

`bootstrap.sh` checks for Xcode Command Line Tools, installs `yt-dlp` + `ffmpeg` via Homebrew when available, builds the app, installs it to `/Applications`, registers the native-messaging host, and opens the extension folder + `chrome://extensions`. After loading the extension on the first run, run `bash bootstrap.sh` once more so it can auto-detect the extension ID.

### 1. Clone this repository on your Mac Studio or MacBook Pro

```bash
git clone https://github.com/atifrather001/NexaDownloader.git
cd NexaDownloader
```

### 2. Build the app bundle

Open Terminal in the project folder and run:

```bash
chmod +x make_app_bundle.sh install.sh
./make_app_bundle.sh
```

The app icon (`Resources/AppIcon.icns`) and About-screen logo are copied into the
bundle automatically by the build script.

This produces `NexaDownloader.app` in the project folder.

### 3. Install

```bash
./install.sh
```

This copies the app to `/Applications`, attempts codesigning (if you have a signing identity),
and registers the native-messaging host for Chrome and Edge.

If you have a Developer ID, sign explicitly:

```bash
./install.sh --sign "Developer ID Application: Your Name (TEAMID)"
```

To skip codesigning (local testing only):

```bash
./install.sh --no-sign
```

### 4. Load the browser extension

1. Open Chrome (or Edge).
2. Go to `chrome://extensions` (or `edge://extensions`).
3. Enable **Developer mode** (top-right toggle).
4. Click **Load unpacked** and select the `extension/` folder inside this project.
5. Note the extension ID that appears.

### 5. Wire the extension to the native host

After the extension is loaded, re-run install so the native host trusts only your
extension. The script auto-detects the extension ID from your Chrome/Edge profile:

```bash
./install.sh
```

If auto-detection fails, pass the ID shown on `chrome://extensions` explicitly:

```bash
./install.sh --fix-origin <EXTENSION_ID>
```

Then fully quit Chrome (⌘Q), reopen it, and reload the extension.

## How it works

- `Sources/NexaDownloaderApp/` — the SwiftUI macOS app (main window, download list, settings, about, format picker).
- `Sources/NexaDownloaderApp/DownloadEngine.swift` — the segmented downloader: HEAD request for content-length/range support,
  then N parallel `URLSession` downloads to temp part-files, merged on completion.
  Falls back to a single connection when the server doesn't support ranges.
  Also includes `FormatOption`/yt-dlp format listing (`-F`) and format-specific downloads
  with subtitles/audio for streaming sites.
- `NativeMessagingHost` — a small stdio bridge. Chrome/Edge send it JSON; it launches
  the app via `nexadownload://download?url=...`.
- `extension/` — Manifest V3 content script + background worker. The content script
  injects a floating **"Nexa" button** over `<video>` elements (top-right of the video).
  Clicking sends the video URL to the Mac app, which opens the **FormatPickerView**
  so you can choose resolution (high→low), audio, and SRT subtitles before downloading.

## YouTube / streaming-site workflow

1. Install [yt-dlp](https://github.com/yt-dlp/yt-dlp) and ffmpeg (`brew install yt-dlp ffmpeg`) and set yt-dlp's path in Settings.
2. Open a YouTube (or Vimeo/Facebook/etc.) video page in Chrome/Edge.
3. Click the floating **"Nexa"** button that appears top-right of the video.
4. NexaDownloader opens and lists every available resolution (highest → lowest), audio
   track, and subtitle language. Pick your choices and click **Download**.
5. yt-dlp fetches and merges video + audio + subtitles into your Downloads folder.

## About screen

The About screen matches your requested style: centered icon, app name, version, divider,
description text, another divider, and a copyright disclaimer ("Built from scratch — not affiliated
with Internet Download Manager"). The **Settings** button sits all the way to the right of the toolbar,
next to **About**.

## App icon

The 3D app icon is included in the repo:

- `Resources/AppIcon.png` — master 1254×1254 logo
- `Resources/AppIcon.icns` — macOS app icon (bundled into `NexaDownloader.app`)
- `Sources/NexaDownloaderApp/Resources/AboutLogo.png` — logo shown on the About screen
- `extension/icons/` — 16/48/128 px browser-extension icons

To regenerate all of these from a master PNG:

```bash
python3 scripts/generate_icons.py path/to/master-icon.png
```

## Limitations / notes

- This is a day-one build. Some sites use DRM, HLS/DASH streaming, or bot detection that yt-dlp
  or simple range requests can't handle. Those will fall back to a direct download or fail.
- Segmented merging assumes the server supports HTTP `Range` requests and returns the full
  `Content-Length`. Otherwise a single-connection download is used.
- The native messaging host and URL scheme work best when the app is codesigned; unsigned
  apps may be blocked by Chrome's native-messaging policy on some macOS versions.
- YouTube "video" pages resolve through yt-dlp rather than a direct file link, and the
  format picker only appears when **Use yt-dlp for streaming sites** is enabled in Settings.

## License

MIT — build it, modify it, use it on your Mac Studio and MacBook Pro.
