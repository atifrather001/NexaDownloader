#!/bin/bash
# make_app_bundle.sh
# Builds NexaDownloader.app from the SwiftPM products and Info.plist.
# Run from the NexaDownloader project root:
#   ./make_app_bundle.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
BUILD_CONFIG="release"
UNIVERSAL=0
for arg in "$@"; do
  case "$arg" in
    --universal) UNIVERSAL=1 ;;
    *) echo "Unknown option: $arg" >&2; exit 1 ;;
  esac
done

# 1. Build the SwiftPM products
if [ "$UNIVERSAL" -eq 1 ]; then
  echo "==> Building universal SwiftPM package (arm64 + x86_64)..."
  swift build -c "$BUILD_CONFIG" --arch arm64 --arch x86_64
  BUILD_DIR="$ROOT/.build/apple/Products/Release"
  if [ ! -x "$BUILD_DIR/NexaDownloader" ]; then
    BUILD_DIR="$ROOT/.build/apple/Products/release"
  fi
else
  echo "==> Building SwiftPM package ($BUILD_CONFIG)..."
  swift build -c "$BUILD_CONFIG"
  BUILD_DIR="$ROOT/.build/$BUILD_CONFIG"
fi

if [ ! -d "$BUILD_DIR" ]; then
  echo "ERROR: build output directory not found: $BUILD_DIR" >&2
  exit 1
fi
APP_BIN="$BUILD_DIR/NexaDownloader"
if [ ! -x "$APP_BIN" ]; then APP_BIN="$BUILD_DIR/NexaDownloaderApp"; fi
HOST_BIN="$BUILD_DIR/NexaDownloaderHost"
if [ ! -x "$HOST_BIN" ]; then HOST_BIN="$BUILD_DIR/NativeMessagingHost"; fi

if [ ! -x "$APP_BIN" ]; then
  echo "ERROR: App binary not found at $APP_BIN" >&2
  exit 1
fi
if [ ! -x "$HOST_BIN" ]; then
  echo "ERROR: Host binary not found at $HOST_BIN" >&2
  exit 1
fi

# 2. Assemble the .app bundle
APP_NAME="NexaDownloader.app"
APP_ROOT="$ROOT/$APP_NAME"
CONTENTS="$APP_ROOT/Contents"
MACOS="$CONTENTS/MacOS"
RESOURCES="$CONTENTS/Resources"

echo "==> Assembling $APP_NAME..."
rm -rf "$APP_ROOT"
mkdir -p "$MACOS" "$RESOURCES"

# Copy binaries
cp "$APP_BIN" "$MACOS/NexaDownloader"
cp "$HOST_BIN" "$MACOS/NexaDownloaderHost"
chmod +x "$MACOS/NexaDownloader" "$MACOS/NexaDownloaderHost"

# Copy Info.plist
cp "$ROOT/Resources/Info.plist" "$CONTENTS/Info.plist"

# Copy icon + About-screen logo assets
if [ -f "$ROOT/Resources/AppIcon.icns" ]; then
  cp "$ROOT/Resources/AppIcon.icns" "$RESOURCES/AppIcon.icns"
fi
if [ -f "$ROOT/Sources/NexaDownloaderApp/Resources/AboutLogo.png" ]; then
  cp "$ROOT/Sources/NexaDownloaderApp/Resources/AboutLogo.png" "$RESOURCES/AboutLogo.png"
fi

# Copy the SwiftPM resource bundle too, so Bundle.module keeps working if present.
RESOURCE_BUNDLE="$BUILD_DIR/NexaDownloader_NexaDownloaderApp.bundle"
if [ -d "$RESOURCE_BUNDLE" ]; then
  cp -R "$RESOURCE_BUNDLE" "$RESOURCES/"
fi

# PkgInfo
echo "APPL????" > "$CONTENTS/PkgInfo"

echo "==> Done: $APP_ROOT"
echo ""
echo "Next steps:"
echo "  1. Codesign the bundle (required for native messaging host & URL scheme):"
echo "     codesign -s \"<Your Developer ID>\" --deep --force --entitlements Resources/Entitlements.plist \"$APP_ROOT\""
echo "  2. Move it to /Applications"
echo "  3. Run ./install.sh to register the browser native-messaging host"
