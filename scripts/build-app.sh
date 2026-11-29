#!/bin/bash
# Builds "Agent Deck.app" into ./build from the Swift package.
set -euo pipefail
cd "$(dirname "$0")/.."

# Shortcuts finds the app's actions through Metadata.appintents. Only Xcode ships the tool that makes it, so
# with Xcode it's regenerated (commit Resources/Metadata.appintents when it changes); without, the committed copy is used.
AIMP="$(xcrun --find appintentsmetadataprocessor 2>/dev/null || true)"
CONST_FLAGS=()
if [ -n "$AIMP" ]; then
  CONST_FLAGS=(-Xswiftc -emit-const-values -Xswiftc -Xfrontend -Xswiftc -const-gather-protocols-file -Xswiftc -Xfrontend -Xswiftc "$PWD/scripts/appintents-protocols.json")
fi
swift build -c release --product AgentDeck ${CONST_FLAGS[@]+"${CONST_FLAGS[@]}"}
swift build -c release --product AgentDeckWidget
BIN="$(swift build -c release --show-bin-path)/AgentDeck"
# The tool writes the same actions in a different order each run, so the committed copy changes only when they do.
same_actions() {
  /usr/bin/python3 -c 'import json, sys
norm = lambda x: {k: norm(v) for k, v in x.items()} if isinstance(x, dict) else sorted((norm(v) for v in x), key=lambda v: json.dumps(v, sort_keys=True)) if isinstance(x, list) else x
sys.exit(norm(json.load(open(sys.argv[1]))) != norm(json.load(open(sys.argv[2]))))' "$1" "$2" 2>/dev/null
}
if [ -n "$AIMP" ]; then
  OUT="$(mktemp -d)"
  if "$AIMP" --output "$OUT" --target-triple "$(uname -m)-apple-macos14.0" --module-name AgentDeck \
    --toolchain-dir "$(dirname "$(dirname "$(dirname "$(xcrun --find swift)")")")" --binary-file "$BIN" \
    --source-files Sources/AgentDeck/*.swift --swift-const-vals "$(swift build -c release --show-bin-path)/AgentDeck.build/AgentDeck.swiftconstvalues" \
    --sdk-root "$(xcrun --show-sdk-path)" --compile-time-extraction --platform-family macOS --deployment-target 14.0 \
    --bundle-identifier com.aadilkadiwal.agent-deck --xcode-version "$(xcodebuild -version 2>/dev/null | awk '/Build version/ {print $3}')" >/dev/null 2>&1 \
    && ! same_actions "$OUT/Metadata.appintents/extract.actionsdata" Resources/Metadata.appintents/extract.actionsdata; then
    rm -rf Resources/Metadata.appintents && cp -R "$OUT/Metadata.appintents" Resources/
  fi
  rm -rf "$OUT"
fi

APP="build/Agent Deck.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/AgentDeck"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp scripts/hook.py "$APP/Contents/Resources/hook.py"   # Settings → Health repairs hooks with it
cp Resources/AppIcon.icns "$APP/Contents/Resources/"   # Dot; notifications carry it too
cp -R Resources/Metadata.appintents "$APP/Contents/Resources/"
WIDGET="$APP/Contents/PlugIns/AgentDeckWidget.appex"
mkdir -p "$WIDGET/Contents/MacOS"
cp "$(dirname "$BIN")/AgentDeckWidget" "$WIDGET/Contents/MacOS/"
cp Resources/Widget/Info.plist "$WIDGET/Contents/Info.plist"
# macOS plays custom notification sounds only from the app bundle
cp Resources/Sounds/*.wav "$APP/Contents/Resources/"

# Signed with "Agent Deck Local" when scripts/signing-cert.sh has made it, so macOS keeps its permissions
# across updates; otherwise ad hoc, which runs fine but makes macOS ask again after each build.
KC="$HOME/Library/Keychains/agent-deck-signing.keychain-db"
# The widget is signed first, with its sandbox entitlements; signing the app then seals it in.
if [ -f "$KC" ] && security unlock-keychain -p agent-deck-local "$KC" 2>/dev/null; then
  codesign --force --keychain "$KC" --sign "Agent Deck Local" --entitlements Resources/Widget/Widget.entitlements "$WIDGET" >/dev/null 2>&1
  codesign --force --keychain "$KC" --sign "Agent Deck Local" "$APP" >/dev/null 2>&1
else
  codesign --force --sign - --entitlements Resources/Widget/Widget.entitlements "$WIDGET" >/dev/null 2>&1
  codesign --force --sign - "$APP" >/dev/null 2>&1
fi
echo "$APP"
