#!/usr/bin/env bash
# ==============================================================================
# scripts/release.sh — Release build, signing, single-version DMG, & auto-install
# ==============================================================================
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

BUILD_DIR=".build-release"
STAGE_DIR="${BUILD_DIR}/stage"
OUTPUT_DIR="artifacts/release"
INSTALL_PATH="/Applications/Mindrr.app"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
# shellcheck source=scripts/signing.sh
source "scripts/signing.sh"
resolve_signing_identity

echo "=== 1/6 Verifying package and building app ==="
SIGNING_IDENTITY="${SIGNING_IDENTITY}" SIGNING_LABEL="${SIGNING_LABEL}" ./scripts/verify.sh

echo "=== 2/6 Cleaning debug builds and legacy release artifacts ==="
if [ -x "${LSREGISTER}" ] && [ -d ".build-xcode/Build/Products/Debug/Mindrr.app" ]; then
  "${LSREGISTER}" -u "$(pwd)/.build-xcode/Build/Products/Debug/Mindrr.app" >/dev/null 2>&1 || true
fi
rm -rf "${BUILD_DIR}" "${OUTPUT_DIR}" ".build-xcode" "App/.build" "MindKit/.build"
find artifacts -maxdepth 2 -name "Mindrr-*.dmg" -delete 2>/dev/null || true
mkdir -p "${BUILD_DIR}" "${STAGE_DIR}" "${OUTPUT_DIR}"

echo "=== 3/6 Building release archive ==="
xcodebuild -project Mindrr.xcodeproj -scheme Mindrr \
  -configuration Release \
  -destination 'generic/platform=macOS' \
  -derivedDataPath "${BUILD_DIR}/DerivedData" \
  build -quiet \
  ARCHS="arm64 x86_64" \
  ONLY_ACTIVE_ARCH=NO \
  CODE_SIGN_IDENTITY="${SIGNING_IDENTITY}" \
  CODE_SIGN_STYLE=Manual \
  DEVELOPMENT_TEAM="${DEVELOPMENT_TEAM:-}"

BUILT_APP="${BUILD_DIR}/DerivedData/Build/Products/Release/Mindrr.app"
if [ ! -d "${BUILT_APP}" ]; then
  echo "Error: Release build not found at ${BUILT_APP}" >&2
  exit 1
fi
VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "${BUILT_APP}/Contents/Info.plist")
BUILD_NUMBER=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "${BUILT_APP}/Contents/Info.plist")
DMG_NAME="Mindrr-${VERSION}.dmg"
DMG_PATH="${OUTPUT_DIR}/${DMG_NAME}"

# Copy app to staging directory
cp -R "${BUILT_APP}" "${STAGE_DIR}/Mindrr.app"
ln -s /Applications "${STAGE_DIR}/Applications"

echo "=== 4/6 Codesigning (${SIGNING_LABEL}) ==="
SIGNING_OPTIONS=(--force --options runtime)
if [ "${SIGNING_IS_DEVELOPER_ID}" = "1" ]; then
  echo "Signing with Developer ID: ${SIGNING_LABEL}"
  SIGNING_OPTIONS+=(--timestamp)
else
  echo "Signing with: ${SIGNING_LABEL}"
fi
codesign "${SIGNING_OPTIONS[@]}" \
  --entitlements QuickLookExtension/Resources/QuickLook.entitlements \
  --sign "${SIGNING_IDENTITY}" \
  "${STAGE_DIR}/Mindrr.app/Contents/PlugIns/QuickLookExtension.appex"
codesign "${SIGNING_OPTIONS[@]}" \
  --entitlements ThumbnailExtension/Resources/Thumbnail.entitlements \
  --sign "${SIGNING_IDENTITY}" \
  "${STAGE_DIR}/Mindrr.app/Contents/PlugIns/ThumbnailExtension.appex"
codesign "${SIGNING_OPTIONS[@]}" \
  --entitlements App/Resources/Mindrr.entitlements \
  --sign "${SIGNING_IDENTITY}" \
  "${STAGE_DIR}/Mindrr.app"

echo "=== 5/6 Packaging DMG ==="
bash scripts/dmg/package.sh "${STAGE_DIR}" "${DMG_PATH}"

# Notarization if credentials provided
if [ -n "${NOTARY_KEYCHAIN_PROFILE:-}" ]; then
  echo "Submitting to Apple Notary Service via profile ${NOTARY_KEYCHAIN_PROFILE}..."
  xcrun notarytool submit "${DMG_PATH}" --keychain-profile "${NOTARY_KEYCHAIN_PROFILE}" --wait
  xcrun stapler staple "${DMG_PATH}"
elif [ -n "${APPLE_ID:-}" ] && [ -n "${APP_SPECIFIC_PASSWORD:-}" ] && [ -n "${TEAM_ID:-}" ]; then
  echo "Submitting to Apple Notary Service via Apple ID..."
  xcrun notarytool submit "${DMG_PATH}" \
    --apple-id "${APPLE_ID}" \
    --password "${APP_SPECIFIC_PASSWORD}" \
    --team-id "${TEAM_ID}" \
    --wait
  xcrun stapler staple "${DMG_PATH}"
else
  echo "Note: Notarization skipped (set NOTARY_KEYCHAIN_PROFILE or APPLE_ID/APP_SPECIFIC_PASSWORD/TEAM_ID to enable)."
fi

echo "=== 6/6 Installing ${VERSION} to ${INSTALL_PATH} ==="
if pgrep -x "Mindrr" >/dev/null 2>&1; then
  osascript -e 'tell application id "com.maplet.app" to quit' >/dev/null 2>&1 || killall Mindrr >/dev/null 2>&1 || true
  for _ in {1..20}; do
    pgrep -x "Mindrr" >/dev/null 2>&1 || break
    sleep 0.2
  done
fi

MOUNT_DIR=$(mktemp -d "${BUILD_DIR}/install-mount.XXXXXX")
hdiutil attach "${DMG_PATH}" -quiet -nobrowse -noautoopen -readonly -mountpoint "${MOUNT_DIR}"
rm -rf "${INSTALL_PATH}"
ditto "${MOUNT_DIR}/Mindrr.app" "${INSTALL_PATH}"
hdiutil detach "${MOUNT_DIR}" -quiet
xattr -dr com.apple.quarantine "${INSTALL_PATH}" 2>/dev/null || true

if [ -x "${LSREGISTER}" ]; then
  [ -d "${BUILT_APP}" ] && "${LSREGISTER}" -u "$(pwd)/${BUILT_APP}" >/dev/null 2>&1 || true
  "${LSREGISTER}" -f "${INSTALL_PATH}" >/dev/null 2>&1 || true
fi
qlmanage -r >/dev/null 2>&1 || true
qlmanage -r cache >/dev/null 2>&1 || true

DMG_SIZE=$(stat -f %z "${DMG_PATH}")
DMG_SHA256=$(shasum -a 256 "${DMG_PATH}" | cut -d ' ' -f 1)
rm -rf "${BUILD_DIR}"

echo ""
echo "🎉 Release build & installation complete!"
echo "   Version:   ${VERSION} (${BUILD_NUMBER})"
echo "   DMG:       ${DMG_PATH} (${DMG_SIZE} bytes)"
echo "   Installed: ${INSTALL_PATH}"
echo "   SHA256:    ${DMG_SHA256}"
