#!/bin/sh
# Builds build/Goya.app. Run scripts/setup.sh once first.
set -eu
cd "$(dirname "$0")/.."
swift build -c release
APP=build/Goya.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/models"
cp "$(swift build -c release --show-bin-path)/Goya" "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
cp vendor/models/* "$APP/Contents/Resources/models/"
# A stable identity keeps the Accessibility and Microphone grants across rebuilds.
IDENTITY=$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')
codesign --force --sign "${IDENTITY:--}" "$APP"
echo "Built $APP"
