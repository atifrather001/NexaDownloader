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

# 1. Build the SwiftPM products and the Safari extension, for each processor type.
# (Building both at once with "swift build --arch … --arch …" would need Xcode.)
if [ "$UNIVERSAL" -eq 1 ]; then ARCHS=(arm64 x86_64); else ARCHS=("$(uname -m)"); fi
BUILD="$ROOT/.build/bundle"
rm -rf "$BUILD"
mkdir -p "$BUILD"

# From the macOS 27 SDK on, SwiftUI needs a compiler plugin that comes with Xcode
# but not with the Command Line Tools. Use Xcode if it is installed.
XCODE="/Applications/Xcode.app/Contents/Developer"
if [ -z "${DEVELOPER_DIR:-}" ] && [ -d "$XCODE" ] && DEVELOPER_DIR="$XCODE" xcodebuild -version >/dev/null 2>&1; then
  export DEVELOPER_DIR="$XCODE"
fi
SDK="$(xcrun --sdk macosx --show-sdk-path)"

build_arch() {
  local arch="$1" bin
  local options=(-c "$BUILD_CONFIG" --triple "$arch-apple-macosx14.0" --scratch-path "$ROOT/.build/$arch")
  swift build "${options[@]}" || return 1
  bin="$(swift build "${options[@]}" --show-bin-path)" || return 1
  cp "$bin/NexaDownloader" "$BUILD/NexaDownloader-$arch" || return 1
  cp "$bin/NexaDownloaderHost" "$BUILD/NexaDownloaderHost-$arch" || return 1
  if [ -d "$bin/NexaDownloader_NexaDownloaderApp.bundle" ]; then
    cp -R "$bin/NexaDownloader_NexaDownloaderApp.bundle" "$BUILD/resources-$arch.bundle" || return 1
  fi
  # An app extension has no main(): the system starts it at NSExtensionMain.
  swiftc -O -swift-version 5 -parse-as-library -application-extension \
    -target "$arch-apple-macosx14.0" -sdk "$SDK" \
    -module-name NexaDownloaderSafari -Xlinker -e -Xlinker _NSExtensionMain \
    -o "$BUILD/NexaDownloaderSafari-$arch" "$ROOT"/Sources/SafariExtension/*.swift
}

# The processor types build at the same time, each in its own folder.
PIDS=()
for arch in "${ARCHS[@]}"; do
  echo "==> Building for $arch..."
  build_arch "$arch" >"$BUILD/$arch.log" 2>&1 &
  PIDS+=($!)
done
FAILED=0
for i in "${!ARCHS[@]}"; do
  if ! wait "${PIDS[$i]}"; then
    FAILED=1
    echo "ERROR: the build for ${ARCHS[$i]} failed:" >&2
    cat "$BUILD/${ARCHS[$i]}.log" >&2
  fi
done
[ "$FAILED" -eq 0 ] || exit 1
for name in NexaDownloader NexaDownloaderHost NexaDownloaderSafari; do
  lipo -create "$BUILD/$name"-* -output "$BUILD/$name"
done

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
cp "$BUILD/NexaDownloader" "$BUILD/NexaDownloaderHost" "$MACOS/"
chmod +x "$MACOS/NexaDownloader" "$MACOS/NexaDownloaderHost"

# Copy Info.plist
cp "$ROOT/Resources/Info.plist" "$CONTENTS/Info.plist"

# Copy icon + About-screen logos
if [ -f "$ROOT/Resources/AppIcon.icns" ]; then
  cp "$ROOT/Resources/AppIcon.icns" "$RESOURCES/AppIcon.icns"
fi
cp "$ROOT"/Sources/NexaDownloaderApp/Resources/* "$RESOURCES/"

# Copy the SwiftPM resource bundle too, so Bundle.module keeps working if present.
RESOURCE_BUNDLE="$BUILD/resources-${ARCHS[0]}.bundle"
if [ -d "$RESOURCE_BUNDLE" ]; then
  cp -R "$RESOURCE_BUNDLE" "$RESOURCES/NexaDownloader_NexaDownloaderApp.bundle"
fi

# The extension for Chrome, Edge and Brave. The app puts it in place when it opens.
cp -R "$ROOT/extension" "$RESOURCES/extension"

# The Safari extension: the same files as for Chrome, inside the app.
APPEX="$CONTENTS/PlugIns/NexaDownloaderSafari.appex/Contents"
mkdir -p "$APPEX/MacOS"
cp "$BUILD/NexaDownloaderSafari" "$APPEX/MacOS/"
cp "$ROOT/Resources/Safari/Info.plist" "$APPEX/Info.plist"
for key in CFBundleShortVersionString CFBundleVersion; do
  plutil -insert "$key" -string "$(plutil -extract "$key" raw "$CONTENTS/Info.plist")" "$APPEX/Info.plist"
done
cp -R "$ROOT/extension" "$APPEX/Resources"
plutil -remove key "$APPEX/Resources/manifest.json"   # Chrome's fixed extension ID

# PkgInfo
echo "APPL????" > "$CONTENTS/PkgInfo"

"$ROOT/sign-app.sh" "$APP_ROOT"

echo "==> Done: $APP_ROOT"
echo "    Run ./install.sh to install it and connect the browsers."
