#!/bin/sh
# Builds build/Gooya.app. Run scripts/setup.sh once first.
# SIGN=- makes an ad-hoc signed build, which carries no developer identity. OUT changes the folder.
set -eu
cd "$(dirname "$0")/.."
swift build -c release
APP=${OUT:-build}/Gooya.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/models"
cp "$(swift build -c release --show-bin-path)/Gooya" "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
INPUT="$APP/Contents/Library/Input Methods/GooyaInput.app"
mkdir -p "$INPUT/Contents/MacOS"
cp "$(swift build -c release --show-bin-path)/GooyaInput" "$INPUT/Contents/MacOS/"
cp Resources/Input.plist "$INPUT/Contents/Info.plist"
cp vendor/models/* "$APP/Contents/Resources/models/"
cp Resources/catalog.json Resources/menubar.svg Resources/AppIcon.icns "$APP/Contents/Resources/"
# The app shows what is new from its own release notes after an update.
cp "releases/$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist).md" "$APP/Contents/Resources/changelog.md"
# Debug symbols carry the paths of the folder the app was built in.
strip -S "$APP/Contents/MacOS/Gooya" "$INPUT/Contents/MacOS/GooyaInput"
# A stable identity keeps the Microphone grant across rebuilds. The app and its input method only talk to
# each other when the same team signed both, with the hardened runtime.
IDENTITY=${SIGN:-$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')}
codesign --force --options runtime --sign "${IDENTITY:--}" "$INPUT"
codesign --force --options runtime --entitlements Resources/Gooya.entitlements --sign "${IDENTITY:--}" "$APP"
echo "Built $APP"
