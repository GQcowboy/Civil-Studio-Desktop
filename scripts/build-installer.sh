#!/bin/zsh
# Builds a Release copy of Civil Studio Desktop and packages it as a drag-to-
# Applications disk image and a .pkg installer in dist/.
#
#   scripts/build-installer.sh            # ad-hoc signed (runs on this Mac; other Macs need right-click ▸ Open)
#   SIGN_IDENTITY="Developer ID Application: …" scripts/build-installer.sh
set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME="Civil Studio Desktop"
SCHEME="CivilStudioDesktop"
VERSION="$(sed -n 's/.*MARKETING_VERSION: "\(.*\)"/\1/p' project.yml | head -1)"
DERIVED="${DERIVED:-build/DerivedData}"
DIST="dist"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"

echo "▸ Generating project"
xcodegen generate >/dev/null

echo "▸ Building Release ($SCHEME $VERSION)"
xcodebuild -project CivilStudioDesktop.xcodeproj -scheme "$SCHEME" -configuration Release -derivedDataPath "$DERIVED" \
  CODE_SIGN_IDENTITY="$SIGN_IDENTITY" CODE_SIGN_STYLE=Manual build 2>&1 | grep -E "error:|warning: .*deprecated|BUILD" | sort -u || true
BUILT="$(ls -d "$DERIVED/Build/Products/Release/"*.app 2>/dev/null | head -1)"
[[ -n "$BUILT" && -d "$BUILT" ]] || { echo "build failed: no .app in $DERIVED/Build/Products/Release"; exit 1; }

rm -rf "$DIST"; mkdir -p "$DIST"
STAGE="$(mktemp -d)"
APP="$STAGE/$APP_NAME.app"
cp -R "$BUILT" "$APP"

echo "▸ Signing ($SIGN_IDENTITY)"
codesign --force --deep --sign "$SIGN_IDENTITY" "$APP"
codesign --verify --deep --strict "$APP"

echo "▸ Disk image"
ln -s /Applications "$STAGE/Applications"
cp README.md "$STAGE/Read Me.md"
hdiutil create -volname "$APP_NAME" -srcfolder "$STAGE" -ov -format UDZO -quiet "$DIST/$APP_NAME $VERSION.dmg"

echo "▸ Installer package"
pkgbuild --component "$APP" --install-location /Applications --identifier com.civilstudio.desktop --version "$VERSION" "$DIST/$APP_NAME $VERSION.pkg" >/dev/null
rm -rf "$STAGE"

if [[ "$SIGN_IDENTITY" == "-" ]]; then
  echo "▸ Ad-hoc signed: on another Mac, right-click the app and choose Open the first time (or run: xattr -dr com.apple.quarantine \"/Applications/$APP_NAME.app\")."
fi
ls -la "$DIST"
