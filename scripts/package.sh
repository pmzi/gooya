#!/bin/sh
# Builds build/Gooya-<version>.dmg from build/Gooya.app. Run scripts/build.sh first.
set -eu
cd "$(dirname "$0")/.."
APP=build/Gooya.app
codesign --verify --deep --strict "$APP"
VERSION=$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")
DMG=build/Gooya-$VERSION.dmg
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/Gooya.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create -quiet -ov -volname Gooya -srcfolder "$STAGE" -fs HFS+ -format UDZO "$DMG"
hdiutil verify -quiet "$DMG"
echo "Packaged $DMG"
