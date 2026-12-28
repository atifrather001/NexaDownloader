#!/bin/bash
# install-release.sh — installs the prebuilt NexaDownloader.app from an unzipped
# release folder (no Swift build needed).
#
# Usage (from inside the unzipped NexaDownloader-macOS folder):
#   bash install-release.sh
#   bash install-release.sh --update          # used by Check for Updates in the app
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
UPDATE=0
PASS=()
for arg in "$@"; do
  case "$arg" in
    --register-only) REGISTER_ONLY=1 ;;
    --update) UPDATE=1 ;;
    *) PASS+=("$arg") ;;
  esac
done

# macOS ties a privacy permission to the app's signature. Without a signing
# identity that changes with every build, and the old entry in Files & Folders
# then stays listed but does nothing, even when it is switched on. Remove it, so
# macOS lists the new version. Only needed when the signature changed.
signature() { codesign -d -r- "$1" 2>/dev/null || true; }
forget_old_permission() {
  [ "$1" != "$(signature "$APP_DST")" ] || return 0
  # Before macOS 27 this permission does not exist and tccutil fails.
  tccutil reset SystemPolicyAppDataDetailed com.nexadownloader.app >/dev/null 2>&1 || true
}

echo "==> NexaDownloader release installer"

if [ "$REGISTER_ONLY" -eq 0 ]; then
  if [ ! -d "$APP_SRC" ]; then
    echo "ERROR: NexaDownloader.app not found next to this script ($ROOT)." >&2
    echo "Unzip the whole NexaDownloader-macOS.zip and run this script from inside it." >&2
    exit 1
  fi

  if [ "$UPDATE" -eq 1 ]; then
    # The app started this script and is quitting. Whatever happens, open it again:
    # the new version, or the old one if it could not be replaced.
    trap 'open "$APP_DST"' EXIT
    for _ in $(seq 1 60); do pgrep -x NexaDownloader >/dev/null || break; /bin/sleep 0.5; done
    # Nobody can answer a password prompt here, so check before removing anything.
    if [ ! -w /Applications ] || { [ -d "$APP_DST" ] && [ ! -w "$APP_DST" ]; }; then
      echo "ERROR: no permission to replace $APP_DST. Run install-release.sh in Terminal instead." >&2
      exit 1
    fi
    codesign --verify --deep --strict "$APP_SRC"
  fi

  echo "==> Installing app to /Applications..."
  [ "$UPDATE" -eq 1 ] || osascript -e 'if application id "com.nexadownloader.app" is running then tell application id "com.nexadownloader.app" to quit' >/dev/null 2>&1 || true
  for _ in 1 2 3 4 5 6; do pgrep -x NexaDownloader >/dev/null || break; /bin/sleep 0.5; done
  pkill -x NexaDownloader || true
  OLD_SIGNATURE="$(signature "$APP_DST")"
  rm -rf "$APP_DST"
  if ! cp -R "$APP_SRC" "$APP_DST" 2>/dev/null; then
    echo "    Permission denied; retrying with sudo..."
    sudo rm -rf "$APP_DST"
    sudo cp -R "$APP_SRC" "$APP_DST"
    sudo chown -R "$(whoami)" "$APP_DST" 2>/dev/null || true
  fi
  # Remove the download quarantine flag. The app is already signed; signing it
  # again with --deep would break the Safari extension.
  xattr -dr com.apple.quarantine "$APP_DST" 2>/dev/null || true
  codesign --verify --deep --strict "$APP_DST"
  forget_old_permission "$OLD_SIGNATURE"
  [ "$UPDATE" -eq 1 ] || open -g "$APP_DST"   # also tells Safari about the extension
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

# Register the native messaging host.
REGISTER_ARGS=("--app" "$APP_DST")
if [ "${#PASS[@]}" -gt 0 ]; then
  bash "$ROOT/register-host.sh" "${REGISTER_ARGS[@]}" "${PASS[@]}"
else
  bash "$ROOT/register-host.sh" "${REGISTER_ARGS[@]}"
fi

[ "$UPDATE" -eq 0 ] || exit 0   # the browsers are already set up

echo ""
echo "==> Next steps:"
echo "    1. On chrome://extensions, enable Developer mode, click 'Load unpacked'."
echo "    2. Select this folder:"
echo "         $EXT_DST"
echo "    3. Open a YouTube video and click the Nexa button."
echo "       (YouTube needs these helpers: brew install yt-dlp ffmpeg)"

if [ -d "/Applications/Google Chrome.app" ]; then
  open -a "Google Chrome" "chrome://extensions" 2>/dev/null || true
fi
if [ -d "$EXT_DST" ]; then
  open "$EXT_DST" 2>/dev/null || true
fi
