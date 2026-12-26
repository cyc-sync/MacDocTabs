#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="MacDocTabs"
APP_BUNDLE="${ROOT_DIR}/${APP_NAME}.app"
CONTENTS="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS}/MacOS"
HELPERS_DIR="${CONTENTS}/Helpers"
RESOURCES_DIR="${CONTENTS}/Resources"
WATCHER_NAME="MacDocTabsWatcher"
WATCHER_LABEL="com.local.MacDocTabs.watcher"
INSTALL_APP=false
if [[ "${1:-}" == "--install" ]]; then
  INSTALL_APP=true
fi

if [[ "${INSTALL_APP}" == "true" ]]; then
  pkill -x "${APP_NAME}" 2>/dev/null || true
  sleep 0.3
fi

rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}" "${HELPERS_DIR}" "${RESOURCES_DIR}"

if [[ -f "${ROOT_DIR}/Resources/AppIcon.icns" ]]; then
  cp "${ROOT_DIR}/Resources/AppIcon.icns" "${RESOURCES_DIR}/AppIcon.icns"
fi

ARCH="$(uname -m)"
swiftc -O -swift-version 5 \
  -target "${ARCH}-apple-macos13.0" \
  -framework Cocoa \
  -framework ServiceManagement \
  -framework ApplicationServices \
  -framework Carbon \
  "${ROOT_DIR}/Sources/OfficeShortcuts.swift" \
  "${ROOT_DIR}/Sources/TabFeatures.swift" \
  "${ROOT_DIR}/Sources/Models.swift" \
  "${ROOT_DIR}/Sources/BatchOperation.swift" \
  "${ROOT_DIR}/Sources/SettingsStore.swift" \
  "${ROOT_DIR}/Sources/AXWindowManager.swift" \
  "${ROOT_DIR}/Sources/TabBarPanel.swift" \
  "${ROOT_DIR}/Sources/QuickSearchPanel.swift" \
  "${ROOT_DIR}/Sources/SettingsWindowController.swift" \
  "${ROOT_DIR}/Sources/AppDelegate.swift" \
  "${ROOT_DIR}/Sources/main.swift" \
  -o "${MACOS_DIR}/${APP_NAME}"

swiftc -O -swift-version 5 \
  -target "${ARCH}-apple-macos13.0" \
  -framework Cocoa \
  "${ROOT_DIR}/Sources/OfficeWatcher.swift" \
  -o "${HELPERS_DIR}/${WATCHER_NAME}"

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
    <string>2.4</string>
    <key>CFBundleVersion</key>
    <string>7</string>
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
  codesign --force --sign "${SIGN_ID}" "${HELPERS_DIR}/${WATCHER_NAME}"
  codesign --force --sign "${SIGN_ID}" "${APP_BUNDLE}"
else
  codesign --force --options runtime --sign "${SIGN_ID}" "${HELPERS_DIR}/${WATCHER_NAME}"
  codesign --force --options runtime --sign "${SIGN_ID}" "${APP_BUNDLE}"
fi
echo "Built ${APP_BUNDLE} (signed with: ${SIGN_ID})"

if [[ "${INSTALL_APP}" == "true" ]]; then
  rm -rf "/Applications/${APP_NAME}.app"
  cp -R "${APP_BUNDLE}" "/Applications/${APP_NAME}.app"
  echo "Installed to /Applications/${APP_NAME}.app"

  PLIST_PATH="${HOME}/Library/LaunchAgents/${WATCHER_LABEL}.plist"
  if [[ -f "${PLIST_PATH}" ]]; then
    /usr/libexec/PlistBuddy -c "Set :ProgramArguments:0 /Applications/${APP_NAME}.app/Contents/Helpers/${WATCHER_NAME}" "${PLIST_PATH}" 2>/dev/null || true
    launchctl kickstart -k "gui/$(id -u)/${WATCHER_LABEL}" 2>/dev/null || {
      launchctl bootout "gui/$(id -u)/${WATCHER_LABEL}" 2>/dev/null || true
      sleep 0.2
      launchctl bootstrap "gui/$(id -u)" "${PLIST_PATH}" 2>/dev/null || true
    }
    echo "Reloaded LaunchAgent ${WATCHER_LABEL}"
  fi
fi
