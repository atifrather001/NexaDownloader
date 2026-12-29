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

version_of() { plutil -extract version raw "$1/manifest.json" 2>/dev/null || true; }

# Notes for the app to show when it opens (see UpdateSteps in Notices.swift).
NOTES="$SUPPORT_DIR/update-notes.txt"
note() {
  echo "    Note ($1): $2"
  mkdir -p "$SUPPORT_DIR"
  echo "$1|$2" >> "$NOTES"
}

# Puts the new extension in place in one step, so Chrome never loads half of it.
replace_extension() {
  rm -rf "$EXT_DST.new"
  cp -R "$EXT_SRC" "$EXT_DST.new"
  rm -rf "$EXT_DST"
  mv "$EXT_DST.new" "$EXT_DST"
}

# Brings a git checkout of NexaDownloader to this release, but only if that is a
# plain step forward on main. Prints the reason if not; never touches local work.
update_checkout() {
  local top="$1" version="$2" remote
  xcode-select -p >/dev/null 2>&1 || { echo "git is not installed"; return 1; }
  export GIT_TERMINAL_PROMPT=0
  local git=(git -C "$top" -c core.hooksPath=/dev/null -c http.lowSpeedLimit=1000 -c http.lowSpeedTime=15)
  remote="$("${git[@]}" config --get remote.origin.url 2>/dev/null || true)"
  case "$remote" in
    *github.com[:/]atifrather001/NexaDownloader|*github.com[:/]atifrather001/NexaDownloader.git) ;;
    *) echo "it is not a clone of the NexaDownloader repository"; return 1 ;;
  esac
  [ "$("${git[@]}" symbolic-ref --short HEAD 2>/dev/null || true)" = main ] || { echo "it is not on the main branch"; return 1; }
  [ -z "$("${git[@]}" status --porcelain --untracked-files=no 2>/dev/null || echo unknown)" ] || { echo "it has changes that are not committed"; return 1; }
  "${git[@]}" fetch --quiet origin "refs/tags/v$version:refs/tags/v$version" >/dev/null 2>&1 || { echo "version $version could not be fetched from GitHub"; return 1; }
  "${git[@]}" merge --ff-only --quiet "refs/tags/v$version" >/dev/null 2>&1 || { echo "it has commits or files of its own"; return 1; }
}

# Updates one more folder that a browser loads the extension from.
update_loaded_extension() {
  local folder="$1" parent="$1" reason
  if diff -rq "$EXT_SRC" "$folder" >/dev/null 2>&1; then return 0; fi
  while [ "$parent" != "/" ] && [ ! -e "$parent/.git" ]; do parent="$(dirname "$parent")"; done
  if [ "$parent" = "/" ]; then
    # A copy from an earlier release, for example in Downloads. Nothing in it is deleted.
    cp -R "$EXT_SRC/." "$folder/"
  elif ! reason="$(update_checkout "$parent" "$APP_VERSION")"; then
    note extension-skipped "Chrome loads it from $folder, and that folder was left alone because $reason. Update it with git, or load $EXT_DST instead."
    return 1
  fi
  echo "    Updated the extension in $folder"
}

# Before 1.8 the extension didn't notice that its files had been replaced.
needs_reload() {
  case "$1" in ""|1.[0-7]) [ -n "$1" ] ;; *) return 1 ;; esac
}

echo "==> NexaDownloader release installer"

if [ "$REGISTER_ONLY" -eq 0 ]; then
  if [ ! -d "$APP_SRC" ]; then
    echo "ERROR: NexaDownloader.app not found next to this script ($ROOT)." >&2
    echo "Unzip the whole NexaDownloader-macOS.zip and run this script from inside it." >&2
    exit 1
  fi

  # Read this first: replacing the app can end its permission to look.
  APP_VERSION="$(plutil -extract CFBundleShortVersionString raw "$APP_SRC/Contents/Info.plist")"
  LOADED_FROM="$(bash "$ROOT/register-host.sh" --list-folders 2>/dev/null || true)"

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
  echo "    Installed: $APP_DST"
fi

# Keep a stable copy of the extension and scripts in Application Support, so
# the unpacked extension keeps working even if the download folder is cleaned.
if [ -d "$EXT_SRC" ]; then
  mkdir -p "$SUPPORT_DIR"
  rm -f "$NOTES"
  RELOAD=0
  OLD_VERSION="$(version_of "$EXT_DST")"
  replace_extension
  # Where the browsers' settings can't be read, assume they use this folder.
  if [ -z "${LOADED_FROM:-}" ] && needs_reload "$OLD_VERSION"; then RELOAD=1; fi
  # A browser may load it from somewhere else, such as a git checkout.
  while IFS= read -r folder; do
    [ -n "$folder" ] && [ -d "$folder" ] || continue
    if [ "$(cd "$folder" && pwd -P)" != "$(cd "$EXT_DST" && pwd -P)" ]; then
      OLD_VERSION="$(version_of "$folder")"
      update_loaded_extension "$folder" || continue
    fi
    if needs_reload "$OLD_VERSION"; then RELOAD=1; fi
  done <<< "${LOADED_FROM:-}"
  [ "$RELOAD" -eq 0 ] || note extension-reload "$(version_of "$EXT_SRC")"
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

# Last, because the app checks the same files when it opens. Also tells Safari about the extension.
[ "$REGISTER_ONLY" -eq 1 ] || open -g "$APP_DST"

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
