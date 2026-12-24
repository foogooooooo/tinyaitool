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
cp "Resources/AppIcon.icns" "${BUNDLE}/Contents/Resources/AppIcon.icns"

# 签名身份：ad-hoc 签名的 designated requirement 绑定 cdhash，每次重建都会让
# 辅助功能 / 屏幕录制授权失效。优先用钥匙串里的 Apple Development 证书，授权可跨构建保留。
# 可用 SIGN_IDENTITY="-" 强制 ad-hoc，或指定其他证书名。
if [[ -z "${SIGN_IDENTITY:-}" ]]; then
  SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
    | awk -F'"' '/Apple Development|Developer ID Application/ {print $2; exit}')"
  SIGN_IDENTITY="${SIGN_IDENTITY:--}"
fi
if [[ "${SIGN_IDENTITY}" == "-" ]]; then
  echo "▶ Signing (ad-hoc，重建后需重新授予辅助功能/屏幕录制权限)..."
else
  echo "▶ Signing with stable identity..."
fi
codesign \
  --force \
  --deep \
  --sign "${SIGN_IDENTITY}" \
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
