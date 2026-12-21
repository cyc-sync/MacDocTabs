#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="MacDocTabs"
APP_BUNDLE="${ROOT_DIR}/${APP_NAME}.app"
CONTENTS="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS}/MacOS"
RESOURCES_DIR="${CONTENTS}/Resources"
INSTALL_APP=false
if [[ "${1:-}" == "--install" ]]; then
  INSTALL_APP=true
fi

if [[ "${INSTALL_APP}" == "true" ]]; then
  pkill -x "${APP_NAME}" 2>/dev/null || true
  sleep 0.3
fi

rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

if [[ -f "${ROOT_DIR}/Resources/AppIcon.icns" ]]; then
  cp "${ROOT_DIR}/Resources/AppIcon.icns" "${RESOURCES_DIR}/AppIcon.icns"
fi

ARCH="$(uname -m)"
swiftc -O -swift-version 5 \
  -target "${ARCH}-apple-macos13.0" \
  -framework Cocoa \
  -framework SwiftUI \
  -framework ServiceManagement \
  -framework ApplicationServices \
  -framework Carbon \
  "${ROOT_DIR}/Sources/Models.swift" \
  "${ROOT_DIR}/Sources/SettingsStore.swift" \
  "${ROOT_DIR}/Sources/AXWindowManager.swift" \
  "${ROOT_DIR}/Sources/TabBarPanel.swift" \
  "${ROOT_DIR}/Sources/QuickSearchPanel.swift" \
  "${ROOT_DIR}/Sources/SettingsWindowController.swift" \
  "${ROOT_DIR}/Sources/AppDelegate.swift" \
  "${ROOT_DIR}/Sources/main.swift" \
  -o "${MACOS_DIR}/${APP_NAME}"

cat > "${CONTENTS}/Info.plist" << 'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleExecutable</key>
    <string>MacDocTabs</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.local.MacDocTabs</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>MacDocTabs</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>2.0</string>
    <key>CFBundleVersion</key>
    <string>2</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <true/>
</dict>
</plist>
PLIST

SIGN_ID="-"
if security find-identity -v -p codesigning 2>/dev/null | grep -Fq '"MacDocTabs Dev"'; then
  SIGN_ID="MacDocTabs Dev"
fi

if [[ "${SIGN_ID}" == "-" ]]; then
  codesign --force --sign "${SIGN_ID}" "${APP_BUNDLE}"
else
  codesign --force --options runtime --sign "${SIGN_ID}" "${APP_BUNDLE}"
fi
echo "Built ${APP_BUNDLE} (signed with: ${SIGN_ID})"

if [[ "${INSTALL_APP}" == "true" ]]; then
  rm -rf "/Applications/${APP_NAME}.app"
  cp -R "${APP_BUNDLE}" "/Applications/${APP_NAME}.app"
  echo "Installed to /Applications/${APP_NAME}.app"
fi
