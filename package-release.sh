#!/bin/bash
# package-release.sh
# Builds NexaDownloader for Apple silicon and Intel and makes the release file,
# dist/NexaDownloader-macOS.zip. Check for Updates in the app looks for that name.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
"$ROOT/make_app_bundle.sh" --universal

FOLDER="$ROOT/dist/NexaDownloader-macOS"
rm -rf "$ROOT/dist"
mkdir -p "$FOLDER"
cp -R "$ROOT/NexaDownloader.app" "$ROOT/extension" "$FOLDER/"
cp "$ROOT/install-release.sh" "$ROOT/register-host.sh" "$ROOT/safari-on.sh" "$ROOT/README.md" "$ROOT/LICENSE" "$FOLDER/"
chmod +x "$FOLDER"/*.sh
ditto -c -k --norsrc --noextattr --keepParent "$FOLDER" "$ROOT/dist/NexaDownloader-macOS.zip"
echo "==> Release file: $ROOT/dist/NexaDownloader-macOS.zip"
