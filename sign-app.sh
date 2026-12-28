#!/bin/bash
# sign-app.sh
# Signs NexaDownloader.app from the inside out. The Safari extension needs its
# own entitlements, so the app can't be signed with "codesign --deep".
#
# Usage: ./sign-app.sh <path to NexaDownloader.app> [identity]
#   The identity defaults to "-", an ad-hoc signature.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
APP="$1"
IDENTITY="${2:--}"

codesign --force --sign "$IDENTITY" "$APP/Contents/MacOS/NexaDownloaderHost"
codesign --force --sign "$IDENTITY" --entitlements "$ROOT/Resources/Safari/Entitlements.plist" \
  "$APP/Contents/PlugIns/NexaDownloaderSafari.appex"
codesign --force --sign "$IDENTITY" --entitlements "$ROOT/Resources/Entitlements.plist" "$APP"
codesign --verify --deep --strict "$APP"
