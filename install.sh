#!/bin/bash
# install.sh
# Installs NexaDownloader.app, codesigns it (optional), registers the native
# messaging host for Chrome and Edge, and tells you how to load the extension.
#
# Usage:
#   ./install.sh                    # interactive, prompts for codesign identity
#   ./install.sh --no-sign            # skip codesigning (URL scheme still works locally)
#   ./install.sh --sign "Developer ID Application: Your Name (TEAMID)"
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="NexaDownloader.app"
APP_SRC="$ROOT/$APP_NAME"
APP_DST="/Applications/$APP_NAME"

NO_SIGN=0
SIGN_ID=""
FIX_ORIGIN=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --no-sign) NO_SIGN=1; shift ;;
    --sign) SIGN_ID="$2"; shift 2 ;;
    --fix-origin) FIX_ORIGIN="$2"; shift 2 ;;
    *) echo "Unknown option: $1" >&2; exit 1 ;;
  esac
done

echo "==> NexaDownloader installer"

# ---------------------------------------------------------------------------
# 1. Make sure the app bundle exists
# ---------------------------------------------------------------------------
if [ ! -d "$APP_SRC" ]; then
  echo "App bundle not found at $APP_SRC. Building it now..."
  if command -v swift >/dev/null 2>&1; then
    bash "$ROOT/make_app_bundle.sh"
  else
    echo "ERROR: swift is not installed and no prebuilt bundle found." >&2
    echo "Install Xcode Command Line Tools: xcode-select --install" >&2
    exit 1
  fi
fi

if [ ! -d "$APP_SRC" ]; then
  echo "ERROR: $APP_SRC still missing after build." >&2
  exit 1
fi

# ---------------------------------------------------------------------------
# 2. Copy to /Applications
# ---------------------------------------------------------------------------
echo "==> Installing $APP_NAME to /Applications..."
if [ -d "$APP_DST" ]; then
  rm -rf "$APP_DST"
fi
cp -a "$APP_SRC" "$APP_DST"
echo "   Installed: $APP_DST"

HOST_BIN="$APP_DST/Contents/MacOS/NexaDownloaderHost"

# ---------------------------------------------------------------------------
# 3. Codesign (optional but recommended)
# ---------------------------------------------------------------------------
if [[ "$NO_SIGN" -eq 1 ]]; then
  echo "==> Skipping codesigning (--no-sign)"
else
  echo "==> Codesigning bundle..."
  if [[ -n "$SIGN_ID" ]]; then
    codesign -s "$SIGN_ID" --deep --force --entitlements "$ROOT/Resources/Entitlements.plist" "$APP_DST" || {
      echo "WARNING: codesigning failed. Continuing unsigned." >&2
    }
  else
    # Try to find any valid Mac/Developer ID identity
    FOUND_ID=$(security find-identity -v -p codesigning 2>/dev/null | grep -E '"[0-9A-F]{40}"' | head -1 | sed -E 's/.*"([^"]+)".*/\1/' || true)
    if [[ -n "$FOUND_ID" ]]; then
      echo "   Found signing identity: $FOUND_ID"
      codesign -s "$FOUND_ID" --deep --force --entitlements "$ROOT/Resources/Entitlements.plist" "$APP_DST" || {
        echo "WARNING: codesigning failed. Continuing unsigned." >&2
      }
    else
      echo "   No codesigning identity found. Run with --sign \"<identity>\" or install Xcode."
      echo "   The app will still work for local testing, but native messaging may require signing."
    fi
  fi
fi

# ---------------------------------------------------------------------------
# 4. Register native messaging host for Chrome and Edge
# ---------------------------------------------------------------------------
echo "==> Registering native messaging host..."

# Determine extension origin. For an unpacked extension Chrome assigns a stable
# id only after it's loaded once. We load the extension first below, then
# rewrite the manifest with the real chrome-extension:// id.
CHROME_DIR="$HOME/Library/Application Support/Google/Chrome/NativeMessagingHosts"
EDGE_DIR="$HOME/Library/Application Support/Microsoft Edge/NativeMessagingHosts"
mkdir -p "$CHROME_DIR" "$EDGE_DIR"

# Write a placeholder; we'll fix allowed_origins after the extension is loaded.
cp "$ROOT/extension/com.nexadownloader.host.json.template" /tmp/nexahost.json
sed -i '' "s|@@HOST_PATH@@|$HOST_BIN|g" /tmp/nexahost.json
sed -i '' "s|@@EXTENSION_ORIGIN@@|chrome-extension://placeholder/|g" /tmp/nexahost.json
cp /tmp/nexahost.json "$CHROME_DIR/com.nexadownloader.host.json"
cp /tmp/nexahost.json "$EDGE_DIR/com.nexadownloader.host.json"
echo "   Host manifest written to Chrome and Edge NativeMessagingHosts folders."

# ---------------------------------------------------------------------------
# 4b. Fix allowed_origins once the extension id is known
# ---------------------------------------------------------------------------
if [[ -n "$FIX_ORIGIN" ]]; then
  ORIGIN="chrome-extension://$FIX_ORIGIN/"
  for f in "$CHROME_DIR/com.nexadownloader.host.json" "$EDGE_DIR/com.nexadownloader.host.json"; do
    if [ -f "$f" ]; then
      sed -i '' "s|chrome-extension://placeholder/|$ORIGIN|g" "$f"
      echo "   Updated $f -> allowed_origin $ORIGIN"
    fi
  done
  echo ""
  echo "   Reload the extension in Chrome/Edge for the change to take effect."
fi

# ---------------------------------------------------------------------------
# 5. Load the unpacked extension so Chrome assigns it an ID
# ---------------------------------------------------------------------------
echo ""
echo "==> Extension: $ROOT/extension"
echo "   Open Chrome/Edge, go to chrome://extensions (or edge://extensions),"
echo "   enable Developer mode, click 'Load unpacked', and select:"
echo "     $ROOT/extension"
echo ""
echo "   Once loaded, note the extension id and re-run this script with:"
echo "     ./install.sh --fix-origin <EXTENSION_ID>"
echo ""
echo "   (Or edit the allowed_origins in the two host.json files manually.)"
echo ""
echo "   Chrome:   $CHROME_DIR/com.nexadownloader.host.json"
echo "   Edge:     $EDGE_DIR/com.nexadownloader.host.json"

# ---------------------------------------------------------------------------
# 6. Done
# ---------------------------------------------------------------------------
echo ""
echo "==> Install complete."
echo "   Launch NexaDownloader from /Applications, then use the extension"
echo "   on YouTube or any site to send downloads to the app."
