#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${REPO_ROOT}"

# Ensure full Xcode toolchain is used (required for SwiftUI macros like @State/@Observable)
if [[ -z "${DEVELOPER_DIR:-}" && -d "/Applications/Xcode.app/Contents/Developer" ]]; then
  export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
fi

APP_NAME="LooooooPictures"
BUNDLE_ID="com.ayanamid.loooooopictures"
VERSION="1.1.0"
BUILD_NUMBER="2"
ARCH="arm64"

DIST_DIR="${REPO_ROOT}/dist"
APP_BUNDLE="${DIST_DIR}/${APP_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"
DMG_NAME="${APP_NAME}-${VERSION}-${ARCH}.dmg"
DMG_PATH="${DIST_DIR}/${DMG_NAME}"
SHA256_PATH="${DMG_PATH}.sha256"
DMG_STAGING="${DIST_DIR}/.dmg_staging"
INSTALL_PATH="/Applications/${APP_NAME}.app"

mkdir -p "${DIST_DIR}"

echo "==> [1/6] Generating AppIcon.icns"
swift "${SCRIPT_DIR}/generate_icon.swift"
if [[ ! -f "${DIST_DIR}/AppIcon.icns" ]]; then
  echo "ERROR: dist/AppIcon.icns was not generated." >&2
  exit 1
fi

echo "==> [2/6] Building release binary (arm64)"
swift build -c release --arch arm64

BIN_DIR="$(swift build -c release --arch arm64 --show-bin-path)"
EXECUTABLE="${BIN_DIR}/${APP_NAME}"
if [[ ! -x "${EXECUTABLE}" ]]; then
  echo "ERROR: Release executable not found at ${EXECUTABLE}" >&2
  exit 1
fi

echo "==> [3/6] Assembling ${APP_BUNDLE}"
rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

cp -f "${EXECUTABLE}" "${MACOS_DIR}/${APP_NAME}"
chmod +x "${MACOS_DIR}/${APP_NAME}"
cp -f "${DIST_DIR}/AppIcon.icns" "${RESOURCES_DIR}/AppIcon.icns"

# Copy SwiftPM resource bundles into Contents/Resources (and inspect Bundle.module compatibility)
COPIED_BUNDLES=0
shopt -s nullglob
for bundle_path in "${BIN_DIR}"/*.bundle; do
  bundle_name="$(basename "${bundle_path}")"
  echo "    Copying resource bundle: ${bundle_name} -> Contents/Resources/"
  ditto "${bundle_path}" "${RESOURCES_DIR}/${bundle_name}"
  COPIED_BUNDLES=$((COPIED_BUNDLES + 1))
done
shopt -u nullglob

if [[ "${COPIED_BUNDLES}" -eq 0 ]]; then
  echo "ERROR: No SwiftPM .bundle found in ${BIN_DIR}; localization resources would be missing!" >&2
  exit 1
fi

# Verify zh-Hans.json exists inside the copied resource bundle
LOCALE_CHECK="$(find "${RESOURCES_DIR}" -name "zh-Hans.json" | head -n 1 || true)"
if [[ -z "${LOCALE_CHECK}" ]]; then
  echo "ERROR: zh-Hans.json not found inside ${RESOURCES_DIR}!" >&2
  exit 1
fi
echo "    Verified locale resource: ${LOCALE_CHECK}"

cat > "${CONTENTS_DIR}/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.photography</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key>
            <string>Image Document</string>
            <key>CFBundleTypeRole</key>
            <string>Viewer</string>
            <key>LSHandlerRank</key>
            <string>Alternate</string>
            <key>LSItemContentTypes</key>
            <array>
                <string>public.image</string>
                <string>public.png</string>
                <string>public.jpeg</string>
                <string>public.tiff</string>
                <string>com.compuserve.gif</string>
                <string>public.heic</string>
                <string>org.webmproject.webp</string>
                <string>com.microsoft.bmp</string>
                <string>com.adobe.photoshop-image</string>
                <string>public.camera-raw-image</string>
            </array>
        </dict>
        <dict>
            <key>CFBundleTypeName</key>
            <string>Image Archive</string>
            <key>CFBundleTypeRole</key>
            <string>Viewer</string>
            <key>LSHandlerRank</key>
            <string>Alternate</string>
            <key>CFBundleTypeExtensions</key>
            <array>
                <string>zip</string>
                <string>cbz</string>
            </array>
            <key>LSItemContentTypes</key>
            <array>
                <string>public.zip-archive</string>
                <string>com.ayanamid.loooooopictures.cbz</string>
            </array>
        </dict>
        <dict>
            <key>CFBundleTypeName</key>
            <string>LooooooPictures Reference Board</string>
            <key>CFBundleTypeRole</key>
            <string>Editor</string>
            <key>LSHandlerRank</key>
            <string>Owner</string>
            <key>CFBundleTypeExtensions</key>
            <array>
                <string>looop</string>
            </array>
            <key>LSItemContentTypes</key>
            <array>
                <string>com.ayanamid.loooooopictures.board</string>
            </array>
        </dict>
    </array>
    <key>UTExportedTypeDeclarations</key>
    <array>
        <dict>
            <key>UTTypeIdentifier</key>
            <string>com.ayanamid.loooooopictures.board</string>
            <key>UTTypeDescription</key>
            <string>LooooooPictures Reference Board</string>
            <key>UTTypeConformsTo</key>
            <array>
                <string>public.json</string>
                <string>public.data</string>
            </array>
            <key>UTTypeTagSpecification</key>
            <dict>
                <key>public.filename-extension</key>
                <array>
                    <string>looop</string>
                </array>
            </dict>
        </dict>
        <dict>
            <key>UTTypeIdentifier</key>
            <string>com.ayanamid.loooooopictures.cbz</string>
            <key>UTTypeDescription</key>
            <string>Comic Book ZIP Archive</string>
            <key>UTTypeConformsTo</key>
            <array>
                <string>public.zip-archive</string>
                <string>public.archive</string>
            </array>
            <key>UTTypeTagSpecification</key>
            <dict>
                <key>public.filename-extension</key>
                <array>
                    <string>cbz</string>
                </array>
            </dict>
        </dict>
    </array>
</dict>
</plist>
EOF

echo "==> [4/6] Ad-hoc codesigning ${APP_BUNDLE}"
codesign --force --deep --sign - "${APP_BUNDLE}"
codesign --verify --deep --strict "${APP_BUNDLE}"

echo "==> [5/6] Building DMG & SHA256: ${DMG_PATH}"
rm -rf "${DMG_STAGING}" "${DMG_PATH}" "${SHA256_PATH}"
mkdir -p "${DMG_STAGING}"
ditto "${APP_BUNDLE}" "${DMG_STAGING}/${APP_NAME}.app"
ln -s /Applications "${DMG_STAGING}/Applications"

hdiutil create \
  -volname "${APP_NAME}" \
  -srcfolder "${DMG_STAGING}" \
  -ov \
  -format UDZO \
  "${DMG_PATH}"

rm -rf "${DMG_STAGING}"

(cd "${DIST_DIR}" && shasum -a 256 "${DMG_NAME}" > "${DMG_NAME}.sha256")
if [[ ! -s "${SHA256_PATH}" ]]; then
  echo "ERROR: Failed to generate ${SHA256_PATH}" >&2
  exit 1
fi
echo "    SHA256: $(cat "${SHA256_PATH}")"

echo "==> [6/6] Installing cleanly to ${INSTALL_PATH}"
rm -rf "${INSTALL_PATH}"
ditto "${APP_BUNDLE}" "${INSTALL_PATH}"
codesign --verify --deep --strict "${INSTALL_PATH}"

echo "DONE:"
echo "  App bundle: ${APP_BUNDLE}"
echo "  DMG image : ${DMG_PATH}"
echo "  SHA256    : ${SHA256_PATH}"
echo "  Installed : ${INSTALL_PATH}"
