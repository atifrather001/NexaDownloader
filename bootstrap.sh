#!/bin/bash
# bootstrap.sh — one-command setup for NexaDownloader on macOS.
#
# Usage (from the repo root):
#   bash bootstrap.sh                     # build, install, register host
#   bash bootstrap.sh --rebuild           # force a clean Swift rebuild first
#   bash bootstrap.sh --fix-origin <ID>   # register a specific extension ID
#
# What it does:
#   1. Checks for Xcode Command Line Tools (swift).
#   2. Installs yt-dlp + ffmpeg with Homebrew if Homebrew is available.
#   3. Builds NexaDownloader.app (make_app_bundle.sh).
#   4. Installs it to /Applications and registers the browser native host
#      (install.sh).
#   5. Opens the extension folder and chrome://extensions so you can load it.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"

REBUILD=0
PASS=()
for arg in "$@"; do
  case "$arg" in
    --rebuild) REBUILD=1 ;;
    *) PASS+=("$arg") ;;
  esac
done

echo "==> NexaDownloader bootstrap"
echo "    Project: $ROOT"

# 1. Swift / Xcode Command Line Tools
if ! command -v swift >/dev/null 2>&1; then
  echo "==> Swift not found. Opening the Xcode Command Line Tools installer..."
  xcode-select --install 2>/dev/null || true
  echo "    Finish that install, then run: bash bootstrap.sh"
  exit 1
fi

# 2. Optional dependencies for YouTube / streaming sites
if command -v brew >/dev/null 2>&1; then
  for pkg in yt-dlp ffmpeg; do
    if ! brew list "$pkg" >/dev/null 2>&1; then
      echo "==> Installing $pkg with Homebrew..."
      brew install "$pkg" || echo "WARNING: could not install $pkg (you can install it later)."
    fi
  done
else
  echo "NOTE: Homebrew not found. For YouTube support install yt-dlp and ffmpeg:"
  echo "      https://github.com/yt-dlp/yt-dlp   (or install Homebrew from https://brew.sh)"
fi

# 3. Build the app bundle (incremental, so always up to date with the source)
if [ "$REBUILD" -eq 1 ]; then
  echo "==> Cleaning previous build..."
  rm -rf "$ROOT/.build"
fi
bash "$ROOT/make_app_bundle.sh"

# 4. Install + register native messaging host (forwards extra flags)
if [ "${#PASS[@]}" -gt 0 ]; then
  bash "$ROOT/install.sh" "${PASS[@]}"
else
  bash "$ROOT/install.sh"
fi

# 5. Help the user load the extension
EXT_DIR="$ROOT/extension"
if [ -d "/Applications/Google Chrome.app" ]; then
  open -a "Google Chrome" "chrome://extensions" 2>/dev/null || true
fi
if [ -d "$EXT_DIR" ]; then
  open "$EXT_DIR" 2>/dev/null || true
fi
