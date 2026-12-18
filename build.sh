#!/usr/bin/env bash
set -euo pipefail

APP="TinyAITool"
BUNDLE="${APP}.app"
INSTALL_FLAG="${1:-}"

echo "▶ Building ${APP} (release)..."
swift build -c release 2>&1

echo "▶ Creating ${BUNDLE}..."
rm -rf "${BUNDLE}"
mkdir -p "${BUNDLE}/Contents/MacOS"
mkdir -p "${BUNDLE}/Contents/Resources"

cp ".build/release/${APP}" "${BUNDLE}/Contents/MacOS/${APP}"
cp "Resources/Info.plist" "${BUNDLE}/Contents/Info.plist"
cp -R "Resources/WebUI" "${BUNDLE}/Contents/Resources/WebUI"

echo "▶ Signing (ad-hoc)..."
codesign \
  --force \
  --deep \
  --sign - \
  --entitlements "Resources/${APP}.entitlements" \
  "${BUNDLE}"

echo "✅ Built ${BUNDLE}"

if [[ "${INSTALL_FLAG}" == "--install" ]]; then
  echo "▶ Installing to /Applications/${BUNDLE}..."
  rm -rf "/Applications/${BUNDLE}"
  cp -R "${BUNDLE}" "/Applications/${BUNDLE}"
  echo "▶ Refreshing macOS Services registry..."
  /System/Library/CoreServices/pbs -update >/dev/null 2>&1 || true
  echo "✅ Installed to /Applications/${BUNDLE}"
  echo "   Run with: open /Applications/${BUNDLE}"
else
  echo "   Run with: open ${BUNDLE}"
  echo "   To install to /Applications & register right-click Services: ./build.sh --install"
fi
