#!/bin/bash
# register-host.sh
# Registers NexaDownloader's native messaging host for Chrome and Edge.
#
# Usage:
#   bash register-host.sh
#   bash register-host.sh --fix-origin <EXTENSION_ID>
#   bash register-host.sh --app "/Applications/NexaDownloader.app"
#   bash register-host.sh --extension-dir "/path/to/extension"
set -euo pipefail

APP="/Applications/NexaDownloader.app"
FIX_ORIGIN=""
EXTENSION_DIR=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --fix-origin) FIX_ORIGIN="${2:-}"; shift 2 ;;
    --app) APP="${2:-}"; shift 2 ;;
    --extension-dir) EXTENSION_DIR="${2:-}"; shift 2 ;;
    *) echo "Unknown option: $1" >&2; exit 1 ;;
  esac
done

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
if [[ -z "$EXTENSION_DIR" && -d "$SCRIPT_DIR/extension" ]]; then
  EXTENSION_DIR="$SCRIPT_DIR/extension"
fi

HOST_BIN="$APP/Contents/MacOS/NexaDownloaderHost"
if [[ ! -x "$HOST_BIN" ]]; then
  echo "ERROR: native host binary not found at $HOST_BIN" >&2
  echo "Install NexaDownloader.app to /Applications first (or pass --app <path>)." >&2
  exit 1
fi

CHROME_DIR="$HOME/Library/Application Support/Google/Chrome/NativeMessagingHosts"
EDGE_DIR="$HOME/Library/Application Support/Microsoft Edge/NativeMessagingHosts"
mkdir -p "$CHROME_DIR" "$EDGE_DIR"

# Find the extension ID from Chrome/Edge profiles: match by extension path, or
# by the manifest name "NexaDownloader" (so it works even if the folder moved).
detect_extension_id() {
  python3 - "$EXTENSION_DIR" <<'PY' 2>/dev/null || true
import json, os, sys

ext_dir = sys.argv[1] if len(sys.argv) > 1 else ""
ext_path = os.path.realpath(ext_dir) if ext_dir else ""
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
                    real = os.path.realpath(path)
                except Exception:
                    real = path
                if ext_path and real == ext_path:
                    print(ext_id)
                    sys.exit(0)
                try:
                    with open(os.path.join(real, "manifest.json"), "r", encoding="utf-8") as f:
                        manifest = json.load(f)
                    if manifest.get("name") == "NexaDownloader":
                        print(ext_id)
                        sys.exit(0)
                except Exception:
                    pass
PY
}

if [[ -z "$FIX_ORIGIN" ]]; then
  FIX_ORIGIN="$(detect_extension_id || true)"
fi

if [[ -z "$FIX_ORIGIN" ]]; then
  echo ""
  echo "==> The NexaDownloader extension is not loaded in Chrome/Edge yet."
  echo "    1. Open chrome://extensions (or edge://extensions)"
  echo "    2. Enable Developer mode, click 'Load unpacked'"
  if [[ -n "$EXTENSION_DIR" && -d "$EXTENSION_DIR" ]]; then
    echo "    3. Select this folder: $EXTENSION_DIR"
  fi
  echo "    4. Run this script again, or pass your extension ID:"
  echo "       bash register-host.sh --fix-origin <EXTENSION_ID>"
  exit 1
fi

if ! printf '%s' "$FIX_ORIGIN" | grep -Eq '^[a-p]{32}$'; then
  echo "ERROR: '$FIX_ORIGIN' does not look like a Chrome extension ID (32 letters a-p)." >&2
  exit 1
fi

ORIGIN="chrome-extension://$FIX_ORIGIN/"
TEMPLATE="$SCRIPT_DIR/extension/com.nexadownloader.host.json.template"
TMP_JSON="$(mktemp)"

if [[ -f "$TEMPLATE" ]]; then
  sed "s|@@HOST_PATH@@|$HOST_BIN|g; s|@@EXTENSION_ORIGIN@@|$ORIGIN|g" "$TEMPLATE" > "$TMP_JSON"
else
  cat > "$TMP_JSON" <<EOF
{
  "name": "com.nexadownloader.host",
  "description": "NexaDownloader native messaging host for macOS",
  "path": "$HOST_BIN",
  "type": "stdio",
  "allowed_origins": [
    "$ORIGIN"
  ]
}
EOF
fi

cp "$TMP_JSON" "$CHROME_DIR/com.nexadownloader.host.json"
cp "$TMP_JSON" "$EDGE_DIR/com.nexadownloader.host.json"
rm -f "$TMP_JSON"

echo "==> Native messaging host registered."
echo "    Host binary:     $HOST_BIN"
echo "    Extension ID:    $FIX_ORIGIN"
echo "    Chrome manifest: $CHROME_DIR/com.nexadownloader.host.json"
echo "    Edge manifest:   $EDGE_DIR/com.nexadownloader.host.json"
echo ""
echo "    Fully quit Chrome (Cmd+Q), reopen it, and click the Nexa button."
