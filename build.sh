#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_NAME="SnapTranslate"
APP_BUNDLE="/Applications/${APP_NAME}.app"
BUILD_DIR="${PROJECT_DIR}/.build"
BIN_PATH="${BUILD_DIR}/${APP_NAME}"
ICONSET_DIR="${BUILD_DIR}/AppIcon.iconset"
ICNS_PATH="${PROJECT_DIR}/Resources/AppIcon.icns"
SDK_PATH="$(xcrun --sdk macosx --show-sdk-path)"

cd "$PROJECT_DIR"
mkdir -p "$BUILD_DIR"

echo "[1/4] Compiling ${APP_NAME} (arm64 Release)..."
swiftc -O -swift-version 5 -target arm64-apple-macosx14.0 \
  -sdk "$SDK_PATH" \
  -framework AppKit \
  -framework SwiftUI \
  -framework Carbon \
  -framework Vision \
  -framework ScreenCaptureKit \
  -framework QuartzCore \
  -framework CoreImage \
  -framework ServiceManagement \
  "${PROJECT_DIR}/Sources/SnapTranslate/Models/"*.swift \
  "${PROJECT_DIR}/Sources/SnapTranslate/Services/"*.swift \
  "${PROJECT_DIR}/Sources/SnapTranslate/UI/"*.swift \
  "${PROJECT_DIR}/Sources/SnapTranslate/App/"*.swift \
  -o "$BIN_PATH"

echo "[2/4] Generating AppIcon.icns..."
rm -rf "$ICONSET_DIR"
swift "${PROJECT_DIR}/scripts/generate_icon.swift" "$ICONSET_DIR"
iconutil -c icns "$ICONSET_DIR" -o "$ICNS_PATH"
rm -rf "$ICONSET_DIR"

echo "[3/4] Assembling ${APP_BUNDLE}..."
pkill -f "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}" || true
rm -rf "$APP_BUNDLE"
mkdir -p "${APP_BUNDLE}/Contents/MacOS" "${APP_BUNDLE}/Contents/Resources"

cp "$BIN_PATH" "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
cp "${PROJECT_DIR}/Resources/Info.plist" "${APP_BUNDLE}/Contents/Info.plist"
cp "$ICNS_PATH" "${APP_BUNDLE}/Contents/Resources/AppIcon.icns"
chmod +x "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"

echo "[4/4] Signing and launching..."
codesign --force --sign - --identifier "com.dfrobot.SnapTranslate" \
  -r='designated => identifier "com.dfrobot.SnapTranslate"' "$APP_BUNDLE"
open "$APP_BUNDLE"
sleep 1
pgrep -fl "$APP_NAME"
echo "Done."
