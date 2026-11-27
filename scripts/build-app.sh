#!/bin/bash
# Builds "Heydot.app" into ./build from the Swift package.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --product Heydot
BIN="$(swift build -c release --show-bin-path)/Heydot"

APP="build/Heydot.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Heydot"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp scripts/hook.py "$APP/Contents/Resources/hook.py"   # Settings → Health repairs hooks with it
cp Resources/AppIcon.icns "$APP/Contents/Resources/"   # Dot; notifications carry it too
# macOS plays custom notification sounds only from the app bundle
cp /System/Library/Sounds/{Glass,Sosumi,Pop}.aiff "$APP/Contents/Resources/"

# Ad-hoc signature: enough for a locally built app to run and to register "Open at login".
codesign --force --sign - "$APP" >/dev/null
echo "$APP"
