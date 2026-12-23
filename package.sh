#!/usr/bin/env bash
# Builds SnapTranslate and produces dist/SnapTranslate-<version>.dmg, -arm64.zip, and SHA256SUMS.txt
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_NAME="SnapTranslate"
APP_BUNDLE="/Applications/${APP_NAME}.app"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "${PROJECT_DIR}/Resources/Info.plist")"
DIST="${PROJECT_DIR}/dist"
STAGE="${DIST}/stage"
DMG_PATH="${DIST}/${APP_NAME}-${VERSION}.dmg"
ZIP_PATH="${DIST}/${APP_NAME}-${VERSION}-arm64.zip"

"${PROJECT_DIR}/build.sh"

rm -rf "$DIST"
mkdir -p "$STAGE"
ditto "$APP_BUNDLE" "${STAGE}/${APP_NAME}.app"
ln -s /Applications "${STAGE}/Applications"

if [[ -f "${PROJECT_DIR}/Resources/AppIcon.icns" ]]; then
  cp "${PROJECT_DIR}/Resources/AppIcon.icns" "${STAGE}/.VolumeIcon.icns"
  if command -v SetFile >/dev/null 2>&1; then
    SetFile -c icnC "${STAGE}/.VolumeIcon.icns" || true
    SetFile -a C "$STAGE" || true
  fi
fi

hdiutil create -volname "$APP_NAME" -srcfolder "$STAGE" -ov -format UDZO "$DMG_PATH" >/dev/null
ditto -c -k --keepParent "${STAGE}/${APP_NAME}.app" "$ZIP_PATH"
rm -rf "$STAGE"

(cd "$DIST" && shasum -a 256 "${APP_NAME}-${VERSION}.dmg" "${APP_NAME}-${VERSION}-arm64.zip" > SHA256SUMS.txt)

echo "Packaged artifacts in ${DIST}:"
ls -lh "$DIST"
cat "${DIST}/SHA256SUMS.txt"
