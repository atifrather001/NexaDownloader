# NexaDownloader

<p align="center">
  <img src="Resources/AppIcon.png" width="180" alt="NexaDownloader 3D app icon" />
</p>

NexaDownloader is a free, open source download manager for Mac, on **Apple silicon and Intel**. If you used Internet
Download Manager (IDM) on Windows and want something similar on macOS, it splits each file into up to 32 connections,
pauses and resumes, limits speed, and starts downloads at a set time. Its extension for Chrome, Edge, Brave and Safari
also saves videos, playlists and subtitles from YouTube and other sites.

**[Download NexaDownloader for Mac](https://github.com/atifrather001/NexaDownloader/releases/latest)** (macOS 14 or later),
then follow [Build & Install](#build--install).

> **Not a clone of Internet Download Manager.** This is a from-scratch, original app built for macOS. It is not
> affiliated with Tonec / IDM, and no IDM code or assets were used or reverse-engineered.

## Features

- **Segmented downloads**: split a file into 1–32 parallel connections (IDM-like), each writing into its own part of the file.
- **Pause / resume / cancel** individual or all downloads.
- **Resume** a paused or failed download from where it stopped, or all of them with **Resume All**.
- **Clear Completed**: takes finished downloads off the list. The files stay where they are.
- **Clear All**: empties the list after you confirm. Unfinished downloads lose their partial files; running ones stay.
- **Remove Selected**: tick downloads, or **Select All**, and take just those off the list. Finished files stay where they are.
  It asks first if a ticked download isn't finished, because that stops it and deletes its partial file.
- **Logs**: a tab that records every finished download with its date, size and location, also after the list is cleared.
  **Export CSV…** saves it for Numbers or Excel, and **Clear Logs…** empties it. Neither touches the downloaded files.
- **Playlists and channels**: paste the address of a YouTube playlist or channel, or use the Nexa button on its page. Pick the
  videos and the highest quality you want. See [Playlists and channels](#playlists-and-channels).
- **Scheduler**: start a download, or a whole playlist, at a set time. See [Scheduled downloads](#scheduled-downloads).
- **Browser integration**: the Chrome/Edge/Brave extension puts a **Nexa** button on videos and next to file links (`.mp4`, `.zip`, `.pdf`, …). Clicking it opens a small menu under the button with the available qualities and subtitles, and closes as soon as the download has started. The app's list shows the progress.
- **Small players**: on YouTube's hover previews and miniplayer, and on other small videos, one click on **Nexa** downloads that video in the best quality it comes in, without a list to choose from.
- **Safari**: the same button and menu, from an extension inside the app. See [Safari](#safari).
- **Videos on any site**: works in embedded and custom players too. If yt-dlp doesn't know the page, the app uses the HLS/DASH stream the page is playing.
- **YouTube & streaming sites**: when a video page is detected, NexaDownloader uses yt-dlp to list **all available formats** and lets you pick:
  - **Video resolutions**, ordered highest → lowest (1080p, 720p, 480p, …)
  - **Audio tracks** (best audio / specific bitrate)
  - **Subtitles / SRT** (auto-fetched and embedded)
  Downloads with yt-dlp merge video + audio + subtitles automatically.
- **Plex direct play**: finished videos are checked, and converted only if Plex couldn't play them directly.
  See [Plex and volume](#plex-and-volume).
- **Volume**: optionally raise the sound of finished videos, by 3 dB unless you choose another amount.
- **Speed limit**: optional max speed in KB/s (empty = unlimited).
- **Save location**: choose your default downloads folder.
- **URL scheme**: `nexadownload://download?url=...` lets other apps/extensions send links.
- **Persistence**: downloads survive a restart and resume on launch.
- **Check for Updates**: at the top right of the window, and in About, Settings and the app menu. It downloads the newest GitHub release, checks its SHA-256, and installs it when you click **Install and Reopen**. It only connects when you click.

## Requirements

- macOS 14 (Sonoma) or later
- To build from source: Xcode 15 or later. The Command Line Tools alone are enough up to the macOS 26 SDK.
- (Optional) [yt-dlp](https://github.com/yt-dlp/yt-dlp) for streaming-site resolution:
  `brew install yt-dlp`
- (Optional) `ffmpeg` — required by yt-dlp to merge separate high-resolution video and audio streams:
  `brew install ffmpeg`
- (Optional) Apple Developer ID for codesigning / notarization if you distribute beyond your own Macs.

## Build & Install

### Prebuilt release (no Swift toolchain needed)

Releases are universal (Apple silicon and Intel). Download the latest one from:

**https://github.com/atifrather001/NexaDownloader/releases/latest**

1. Download `NexaDownloader-macOS.zip` and unzip it.
2. Open Terminal in the unzipped `NexaDownloader-macOS` folder and run:

   ```bash
   bash install-release.sh
   ```

   This copies the app to `/Applications`, removes the download quarantine flag, registers the native-messaging host, and opens the extension folder + `chrome://extensions`.
3. Load the folder the script prints (`~/Library/Application Support/NexaDownloader/extension`) via **Load unpacked**.

4. Install YouTube helpers (optional, for streaming sites): `brew install yt-dlp ffmpeg`.

### Quick start (build from source, macOS)

```bash
git clone https://github.com/atifrather001/NexaDownloader.git
cd NexaDownloader
bash bootstrap.sh
```

`bootstrap.sh` checks for Xcode Command Line Tools, installs `yt-dlp` + `ffmpeg` via Homebrew when available, builds the app, installs it to `/Applications`, registers the native-messaging host, and opens the extension folder + `chrome://extensions`. Run it again after pulling changes.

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
and registers the native-messaging host for Chrome, Edge and Brave.

If you have a Developer ID, sign explicitly:

```bash
./install.sh --sign "Developer ID Application: Your Name (TEAMID)"
```

Without `--sign`, the app gets an ad-hoc signature, which is enough on your own Mac.

### 4. Load the browser extension

1. Open Chrome (or Edge).
2. Go to `chrome://extensions` (or `edge://extensions`).
3. Enable **Developer mode** (top-right toggle).
4. Click **Load unpacked** and select the `extension/` folder inside this project.
The extension has a fixed ID, so there is nothing else to configure. After changing the code
without raising the extension's version, click its **Reload** button.

## Safari

The Safari extension is part of `NexaDownloader.app`, so installing the app installs it. To turn it on:

1. Open the app once, then open Safari.
2. **Safari > Settings > Advanced**: tick **Show features for web developers**. (Once.)
3. **Settings > Developer**: tick **Allow unsigned extensions** and confirm with your password.
4. **Settings > Extensions**: tick **NexaDownloader**, then choose **Always Allow on Every Website**. Reload open pages.

Safari switches **Allow unsigned extensions** off again whenever it quits, so repeat step 3 after reopening Safari,
or run `bash safari-on.sh`, which does it for you up to the password prompt.
[Only a signed extension avoids that](https://developer.apple.com/documentation/safariservices/running-your-safari-web-extension):
with a paid Apple Developer account, sign with a Developer ID (`./install.sh --sign …`) and notarize the app (Safari 18.4 or later).

To install on another Mac, build a version for both processor types with `./make_app_bundle.sh --universal`. From the macOS 27 SDK on, that
needs Xcode installed; the script uses it automatically.

## How it works

- `Sources/NexaDownloaderApp/` — the SwiftUI macOS app (main window, download list, settings, about, format picker).
- `DownloadEngine.swift` — the download list: state, persistence, and starting/stopping transfers.
- `DownloadLog.swift` + `LogsView.swift` — the Logs tab, kept in `log.json` next to the download list.
- `HTTPTransfer.swift` — the segmented downloader. It asks for the first byte to learn the size and whether
  the server supports ranges, then N connections write into one `.nexapart` file that is renamed when complete.
  Without range support it uses a single connection.
- `YtDlp.swift` — lists formats with yt-dlp and downloads the chosen ones, with progress and pause/resume.
- `Playlists.swift` + `PlaylistView.swift` — lists playlists and channels with yt-dlp. The videos take turns (`DownloadEngine.swift`).
- `Plex.swift` — checks and converts finished videos with ffprobe and ffmpeg.
- `Schedule.swift` — the start-time controls. The app's one-second timer starts what is due.
- `Notices.swift` — messages above the list, such as steps left after an update.
- `NativeMessagingHost` — a small stdio bridge. Chrome/Edge send it JSON; it launches
  the app via `nexadownload://download?url=...`.
- `BrowserRequests` — answers the extension's requests; shared by the native host and the app.
- `SafariExtension` + `SafariBridge.swift` — Safari runs its extension in a sandbox, so it passes each request to the app
  over a local message port, and starts the app in the background if needed.
- `extension/` — Manifest V3 content script + background worker. The content script
  injects a floating **"Nexa" button** over `<video>` elements (top-right of the video).
  `youtube.js` only tells it which video YouTube's miniplayer is playing. Clicking opens a menu under the button. The native host fills it by running
  `NexaDownloader --formats`, passes your choice to the app, and tells the menu when the download has started, or why it couldn't.

## YouTube / streaming-site workflow

1. Install [yt-dlp](https://github.com/yt-dlp/yt-dlp) and ffmpeg (`brew install yt-dlp ffmpeg`) (found automatically).
2. Open a YouTube (or Vimeo/Facebook/etc.) video page in Chrome/Edge.
3. Click the floating **"Nexa"** button that appears top-right of the video.
4. Pick a resolution (or audio only) from the menu under the button.
5. yt-dlp fetches and merges video + audio + subtitles into your Downloads folder.

## Playlists and channels

- **In the app**: Add Download, and paste the address. **In the browser**: the **Nexa** button at the top right of a playlist or
  channel page, or **Whole playlist…** in the menu of a video that is playing from one.
- The quality is an upper limit. A video that doesn't come in it is saved in the next lower one.
- Files go into a folder named after the list. Videos of a playlist are numbered in its order. Adding the same playlist again
  only downloads what is missing from that folder.
- Videos download one at a time, with a pause of 10 to 20 seconds in between. If YouTube refuses a request, or four videos in a
  row fail, the rest are paused until you click **Resume**.
- **With YouTube sign-in on, this uses your account.** YouTube can suspend accounts used for downloading, and large lists raise
  that risk. The pauses lower it but don't remove it. A spare account is safer.

## Scheduled downloads

Choose **At a set time** when you add a download, in the app or in the Nexa menu, or right-click one in the list.

- NexaDownloader must be open (its window can be closed) and the Mac awake. The app keeps the Mac from going to sleep by itself
  until then, unless you turn that off. It can't stop a laptop from sleeping when you close the lid.
- If the time is missed, the download starts as soon as the app is open and the Mac awake, and a message says so. In Settings
  you can have it stay paused instead.
- Some sites give out links that expire after a while. Those can't be scheduled far ahead.

## Plex and volume

Both are off until you turn them on under **Finished Videos** in Settings. They need ffmpeg (`brew install ffmpeg`), work on
videos downloaded from then on, and leave audio-only downloads alone. The work starts by itself when a download is finished.
The list shows its progress, and what was done.

- **Make videos direct play in Plex** gives you an MP4 with H.264 video and AAC sound that can start playing at once. Only what
  doesn't fit is changed, so a video that is already H.264 keeps its picture untouched. `[Plex]` is added to the name.
- **HDR and Dolby Vision** pictures are never converted, because that would lose the HDR. Those files keep their name.
- **Raise the volume** changes the sound only. A limiter keeps loud passages from distorting.
- The converted file replaces the downloaded one after its length, picture and sound have been checked. If anything goes wrong, or
  you click **Cancel** during the conversion, you keep the file as it was downloaded.
- Videos are converted one at a time. On Apple silicon the Mac's video encoder does it; Intel Macs take longer.

## About screen

The **About** and **Settings** icons sit at the top right of the window. About shows the logos, the version,
Check for Updates, links to this repository, and the version details to paste into a bug report.

## Publishing a release

1. Raise `CFBundleShortVersionString` and `CFBundleVersion` in `Resources/Info.plist`, and commit.
2. Run `./package-release.sh` on a Mac. It builds for both processor types and makes `dist/NexaDownloader-macOS.zip`.
3. Publish it as `v` plus the version, for example `gh release create v1.4.0 dist/NexaDownloader-macOS.zip`.

The tag must be a commit on `main`: on a Mac where Chrome loads the extension from a clone of this repository, the installer
moves that clone forward to the tag. It leaves a clone alone if it has changes, other commits or another branch, and says so.

Raise `version` in `extension/manifest.json` whenever the extension changes. Chrome loads the new files once it differs.

Check for Updates looks for that file name and compares the version in the tag.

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

- Some sites use DRM, require you to be signed in, or refuse automated downloads. Those fail with a message.
- YouTube sometimes refuses requests from a network for a while ("confirm you're not a bot"). Wait and try again, or choose
  a browser under **YouTube sign-in** in Settings (off by default). That reads the browser's cookies, and YouTube can suspend
  accounts used this way, so prefer a spare account.
- macOS 27 keeps apps out of the browsers' folders, so **YouTube sign-in** also needs a permission: in **System Settings >
  Privacy & Security > Files & Folders**, turn on the browser under **NexaDownloader**, then quit and reopen the app. The entry
  appears after macOS has blocked the app once. Without a Developer ID signature macOS sees each update as a different app,
  so the installer removes the old entry and you turn it on again.
- Pause/resume continues where it stopped if the server supports HTTP `Range` requests; otherwise it starts over.
- The native messaging host and URL scheme work best when the app is codesigned; unsigned
  apps may be blocked by Chrome's native-messaging policy on some macOS versions.
- YouTube "video" pages resolve through yt-dlp rather than a direct file link, and the
  format picker needs **Use yt-dlp for streaming sites** in Settings, which is on by default.

## License

MIT — build it, modify it, use it on your Mac Studio and MacBook Pro.
