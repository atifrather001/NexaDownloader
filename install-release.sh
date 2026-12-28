#!/bin/bash
# install-release.sh — installs the prebuilt NexaDownloader.app from an unzipped
# release folder (no Swift build needed).
#
# Usage (from inside the unzipped NexaDownloader-macOS folder):
#   bash install-release.sh
#   bash install-release.sh --register-only
#   bash install-release.sh --fix-origin <EXTENSION_ID>
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
APP_SRC="$ROOT/NexaDownloader.app"
APP_DST="/Applications/NexaDownloader.app"
SUPPORT_DIR="$HOME/Library/Application Support/NexaDownloader"
EXT_SRC="$ROOT/extension"
EXT_DST="$SUPPORT_DIR/extension"

REGISTER_ONLY=0
PASS=()
for arg in "$@"; do
  case "$arg" in
    --register-only) REGISTER_ONLY=1 ;;
    *) PASS+=("$arg") ;;
  esac
done

echo "==> NexaDownloader release installer"

if [ "$REGISTER_ONLY" -eq 0 ]; then
  if [ ! -d "$APP_SRC" ]; then
    echo "ERROR: NexaDownloader.app not found next to this script ($ROOT)." >&2
    echo "Unzip the whole NexaDownloader-macOS.zip and run this script from inside it." >&2
    exit 1
  fi

  echo "==> Installing app to /Applications..."
  rm -rf "$APP_DST"
  if ! cp -R "$APP_SRC" "$APP_DST" 2>/dev/null; then
    echo "    Permission denied; retrying with sudo..."
    sudo rm -rf "$APP_DST"
    sudo cp -R "$APP_SRC" "$APP_DST"
    sudo chown -R "$(whoami)" "$APP_DST" 2>/dev/null || true
  fi
  # Remove the download quarantine flag and ad-hoc sign locally.
  xattr -dr com.apple.quarantine "$APP_DST" 2>/dev/null || true
  codesign --force --deep --sign - "$APP_DST" >/dev/null 2>&1 || true
  echo "    Installed: $APP_DST"
fi

# Keep a stable copy of the extension and scripts in Application Support, so
# the unpacked extension keeps working even if the download folder is cleaned.
if [ -d "$EXT_SRC" ]; then
  mkdir -p "$SUPPORT_DIR"
  rm -rf "$EXT_DST"
  cp -R "$EXT_SRC" "$EXT_DST"
fi
for f in register-host.sh install-release.sh; do
  if [ -f "$ROOT/$f" ]; then
    cp "$ROOT/$f" "$SUPPORT_DIR/$f" 2>/dev/null || true
  fi
done

# Register the native messaging host (auto-detects the extension ID).
REGISTER_ARGS=("--app" "$APP_DST")
if [ -d "$EXT_DST" ]; then
  REGISTER_ARGS+=("--extension-dir" "$EXT_DST")
fi
if [ "${#PASS[@]}" -gt 0 ]; then
  bash "$ROOT/register-host.sh" "${REGISTER_ARGS[@]}" "${PASS[@]}" || true
else
  bash "$ROOT/register-host.sh" "${REGISTER_ARGS[@]}" || true
fi

echo ""
echo "==> Next steps:"
echo "    1. On chrome://extensions, enable Developer mode, click 'Load unpacked'."
echo "    2. Select this folder:"
echo "         $EXT_DST"
echo "    3. Run this installer once more to register the extension ID:"
echo "         bash install-release.sh --register-only"
echo "       (or run: bash \"$SUPPORT_DIR/register-host.sh\")"
echo "    4. Launch NexaDownloader from /Applications, enable 'Use yt-dlp' in"
echo "       Settings, open a YouTube video, and click the Nexa button."

if [ -d "/Applications/Google Chrome.app" ]; then
  open -a "Google Chrome" "chrome://extensions" 2>/dev/null || true
fi
if [ -d "$EXT_DST" ]; then
  open "$EXT_DST" 2>/dev/null || true
fi
