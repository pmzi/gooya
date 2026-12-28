#!/bin/sh
# Builds build/Gooya.app. Run scripts/setup.sh once first.
set -eu
cd "$(dirname "$0")/.."
swift build -c release
APP=build/Gooya.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/models"
cp "$(swift build -c release --show-bin-path)/Gooya" "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
cp vendor/models/* "$APP/Contents/Resources/models/"
cp Resources/catalog.json Resources/menubar.svg Resources/AppIcon.icns "$APP/Contents/Resources/"
# A stable identity keeps the Accessibility and Microphone grants across rebuilds.
IDENTITY=$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')
codesign --force --sign "${IDENTITY:--}" "$APP"
echo "Built $APP"
