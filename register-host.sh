#!/bin/bash
# register-host.sh
# Registers NexaDownloader's native messaging host for Chrome, Edge and Brave.
#
# The extension has a fixed ID (set by "key" in extension/manifest.json), so this
# works before the extension is loaded. Copies loaded from another folder by an
# older version are detected and allowed too.
#
# Usage:
#   bash register-host.sh
#   bash register-host.sh --fix-origin <EXTENSION_ID>   # allow one more ID
#   bash register-host.sh --app "/Applications/NexaDownloader.app"
#   bash register-host.sh --list-folders   # only print the folders the extension is loaded from
set -euo pipefail

EXTENSION_ID="lkiicgefiefddgpmeceijfagjfaiekfc"
APP="/Applications/NexaDownloader.app"
EXTRA_IDS=""
LIST_FOLDERS=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --fix-origin) EXTRA_IDS="$EXTRA_IDS ${2:-}"; shift 2 ;;
    --list-folders) LIST_FOLDERS=1; shift ;;
    --app) APP="${2:-}"; shift 2 ;;
    *) echo "Unknown option: $1" >&2; exit 1 ;;
  esac
done

SUPPORT="$HOME/Library/Application Support"
BROWSERS=("Google/Chrome" "Microsoft Edge" "BraveSoftware/Brave-Browser")

# "ID<tab>folder" of loaded extensions whose manifest name is "NexaDownloader".
# Prints nothing where macOS keeps other apps out of the browsers' folders.
detect_extensions() {
  xcode-select -p >/dev/null 2>&1 || return 0   # without it, python3 only opens an installer
  python3 - "$SUPPORT" "${BROWSERS[@]}" <<'PY' 2>/dev/null || true
import glob, json, os, sys

for browser in sys.argv[2:]:
    for prefs in glob.glob(os.path.join(glob.escape(os.path.join(sys.argv[1], browser)), "*", "*Preferences")):
        try:
            with open(prefs, encoding="utf-8") as f:
                settings = json.load(f)["extensions"]["settings"]
        except Exception:
            continue
        for ext_id, info in settings.items():
            try:
                with open(os.path.join(info["path"], "manifest.json"), encoding="utf-8") as f:
                    if json.load(f).get("name") == "NexaDownloader":
                        print(ext_id + "\t" + info["path"])
            except Exception:
                pass
PY
}

if [[ "$LIST_FOLDERS" -eq 1 ]]; then
  detect_extensions | cut -f2 | sort -u
  exit 0
fi

HOST_BIN="$APP/Contents/MacOS/NexaDownloaderHost"
if [[ ! -x "$HOST_BIN" ]]; then
  echo "ERROR: native host binary not found at $HOST_BIN" >&2
  echo "Install NexaDownloader.app to /Applications first (or pass --app <path>)." >&2
  exit 1
fi

ORIGINS=""
for id in $(printf '%s\n' $EXTENSION_ID $EXTRA_IDS $(detect_extensions | cut -f1) | sort -u); do
  if ! printf '%s' "$id" | grep -Eq '^[a-p]{32}$'; then
    echo "ERROR: '$id' does not look like an extension ID (32 letters a-p)." >&2
    exit 1
  fi
  ORIGINS="$ORIGINS${ORIGINS:+, }\"chrome-extension://$id/\""
done

for browser in "${BROWSERS[@]}"; do
  [[ -d "$SUPPORT/$browser" ]] || continue
  mkdir -p "$SUPPORT/$browser/NativeMessagingHosts"
  cat > "$SUPPORT/$browser/NativeMessagingHosts/com.nexadownloader.host.json" <<EOF
{
  "name": "com.nexadownloader.host",
  "description": "NexaDownloader native messaging host for macOS",
  "path": "$HOST_BIN",
  "type": "stdio",
  "allowed_origins": [$ORIGINS]
}
EOF
  echo "    Registered for $browser"
done
