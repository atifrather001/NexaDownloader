#!/bin/bash
# install.sh
# Installs NexaDownloader.app, codesigns it (optional), registers the native
# messaging host for Chrome and Edge, and tells you how to load the extension.
#
# Usage:
#   ./install.sh                                  # auto-detects extension ID
#   ./install.sh --fix-origin <EXTENSION_ID>      # set it explicitly
#   ./install.sh --no-sign                        # skip codesigning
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

if [ ! -x "$HOST_BIN" ]; then
  echo "ERROR: native host binary missing at $HOST_BIN" >&2
  exit 1
fi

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
      echo "   The app will still work for local testing."
    fi
  fi
fi

# ---------------------------------------------------------------------------
# 4. Register native messaging host for Chrome and Edge
# ---------------------------------------------------------------------------
echo "==> Registering native messaging host..."

CHROME_DIR="$HOME/Library/Application Support/Google/Chrome/NativeMessagingHosts"
EDGE_DIR="$HOME/Library/Application Support/Microsoft Edge/NativeMessagingHosts"
mkdir -p "$CHROME_DIR" "$EDGE_DIR"

# Find the extension id automatically by scanning Chrome/Edge profiles for an
# unpacked extension whose loaded path is this repo's extension/ folder.
detect_extension_id() {
  python3 - "$ROOT/extension" <<'PY' 2>/dev/null || true
import json, os, sys

ext_path = os.path.realpath(sys.argv[1])
home = os.path.expanduser("~")
roots = [
    os.path.join(home, "Library", "Application Support", "Google", "Chrome"),
    os.path.join(home, "Library", "Application Support", "Microsoft Edge"),
]

for root in roots:
    if not os.path.isdir(root):
        continue
    try:
        names = os.listdir(root)
    except OSError:
        continue
    for name in names:
        if name != "Default" and not name.startswith("Profile "):
            continue
        for pref in ("Preferences", "Secure Preferences"):
            p = os.path.join(root, name, pref)
            try:
                with open(p, "r", encoding="utf-8") as f:
                    data = json.load(f)
            except Exception:
                continue
            settings = (data.get("extensions") or {}).get("settings") or {}
            if not isinstance(settings, dict):
                continue
            for ext_id, info in settings.items():
                if not isinstance(info, dict):
                    continue
                path = info.get("path")
                if not path:
                    continue
                if not os.path.isabs(path):
                    path = os.path.join(root, name, path)
                try:
                    if os.path.realpath(path) == ext_path:
                        print(ext_id)
                        sys.exit(0)
                except Exception:
                    pass
PY
}

if [[ -z "$FIX_ORIGIN" ]]; then
  DETECTED="$(detect_extension_id || true)"
  if [[ -n "$DETECTED" ]]; then
    FIX_ORIGIN="$DETECTED"
    echo "   Auto-detected extension id: $FIX_ORIGIN"
  fi
fi

ORIGIN=""
if [[ -n "$FIX_ORIGIN" ]]; then
  ORIGIN="chrome-extension://$FIX_ORIGIN/"
else
  # Preserve an origin that a previous run already registered.
  EXISTING="$(grep -Eo 'chrome-extension://[a-p]{32}/' "$CHROME_DIR/com.nexadownloader.host.json" 2>/dev/null | head -1 || true)"
  if [[ -n "$EXISTING" ]]; then
    ORIGIN="$EXISTING"
    echo "   Keeping existing registered origin: $ORIGIN"
  fi
fi
if [[ -z "$ORIGIN" ]]; then
  ORIGIN="chrome-extension://placeholder/"
fi

cp "$ROOT/extension/com.nexadownloader.host.json.template" /tmp/nexahost.json
sed -i '' "s|@@HOST_PATH@@|$HOST_BIN|g" /tmp/nexahost.json
sed -i '' "s|@@EXTENSION_ORIGIN@@|$ORIGIN|g" /tmp/nexahost.json
cp /tmp/nexahost.json "$CHROME_DIR/com.nexadownloader.host.json"
cp /tmp/nexahost.json "$EDGE_DIR/com.nexadownloader.host.json"

echo "   Host manifest: $CHROME_DIR/com.nexadownloader.host.json"
echo "   Host path:     $HOST_BIN"

if [[ "$ORIGIN" == *"placeholder"* ]]; then
  echo ""
  echo "   !! allowed_origins is still a PLACEHOLDER."
  echo "   !! Load the extension in Chrome first, then run:"
  echo "      ./install.sh --fix-origin <EXTENSION_ID>"
  echo "      (get the ID from chrome://extensions -> NexaDownloader)"
else
  echo "   allowed_origins: $ORIGIN"
  echo ""
  echo "   Extension is registered. Fully quit Chrome (Cmd+Q) and reopen it,"
  echo "   then reload YouTube and click the Nexa button."
fi

# ---------------------------------------------------------------------------
# 5. Extension instructions
# ---------------------------------------------------------------------------
echo ""
echo "==> Extension folder: $ROOT/extension"
echo "   chrome://extensions (or edge://extensions) -> Developer mode ->"
echo "   'Load unpacked' -> select the folder above (not the icons subfolder)."
echo "   If already loaded, click its Reload (↻) button."
