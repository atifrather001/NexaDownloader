#!/bin/bash
# install.sh
# Builds NexaDownloader.app if needed, installs it to /Applications, signs it,
# and registers the native messaging host with Chrome, Edge and Brave.
#
# Usage:
#   ./install.sh
#   ./install.sh --sign "Developer ID Application: Your Name (TEAMID)"
#   ./install.sh --fix-origin <EXTENSION_ID>   # allow an extra extension ID
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
APP_SRC="$ROOT/NexaDownloader.app"
APP_DST="/Applications/NexaDownloader.app"
SIGN_ID="-"   # ad-hoc: fine for your own Mac
REGISTER_ARGS=(--app "$APP_DST")

while [[ $# -gt 0 ]]; do
  case "$1" in
    --sign) SIGN_ID="$2"; shift 2 ;;
    --no-sign) shift ;;   # kept for older instructions; the ad-hoc signature needs no identity
    --fix-origin) REGISTER_ARGS+=(--fix-origin "$2"); shift 2 ;;
    *) echo "Unknown option: $1" >&2; exit 1 ;;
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

if [ ! -d "$APP_SRC" ]; then
  bash "$ROOT/make_app_bundle.sh"
fi

echo "==> Installing to $APP_DST..."
# Quit a running copy, or it would keep running the old version.
osascript -e 'if application id "com.nexadownloader.app" is running then tell application id "com.nexadownloader.app" to quit' >/dev/null 2>&1 || true
for _ in 1 2 3 4 5 6; do pgrep -x NexaDownloader >/dev/null || break; /bin/sleep 0.5; done
pkill -x NexaDownloader || true
OLD_SIGNATURE="$(signature "$APP_DST")"
rm -rf "$APP_DST"
cp -a "$APP_SRC" "$APP_DST"
"$ROOT/sign-app.sh" "$APP_DST" "$SIGN_ID"
forget_old_permission "$OLD_SIGNATURE"

echo "==> Connecting the browser extension to the app..."
bash "$ROOT/register-host.sh" "${REGISTER_ARGS[@]}"
open -g "$APP_DST"   # last, because it checks the same files; also tells Safari about the extension

echo ""
echo "==> Load the extension once in each browser:"
echo "    chrome://extensions (or edge://, brave://) -> Developer mode -> Load unpacked ->"
echo "    $ROOT/extension"
echo "    If it is already loaded from this folder, click its Reload button."
echo ""
echo "==> Safari: see \"Safari\" in README.md for how to turn the extension on."
