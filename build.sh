#!/bin/sh
# Local:   ./build.sh
# Release: SIGN_ID="Developer ID Application: Name (TEAMID)" NOTARY_PROFILE=reel ./build.sh
set -e
if [ "$(id -u)" = 0 ]; then echo "Run without sudo" >&2; exit 1; fi
if [ -n "$NOTARY_PROFILE" ] && [ -z "$SIGN_ID" ]; then echo "Notarization needs SIGN_ID" >&2; exit 1; fi
swift build -c release --arch arm64 --arch x86_64
rm -rf Reel.app Reel-release.zip
mkdir -p Reel.app/Contents/MacOS Reel.app/Contents/Resources
# The output folder differs between Xcode versions, so ask SwiftPM
BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/Reel"
[ -f "$BIN" ] || BIN="$(find .build -type f -name Reel -path '*Release*' ! -path '*dSYM*' ! -path '*Intermediates*' | head -n 1)"
[ -f "$BIN" ] || { echo "Built binary not found under .build" >&2; exit 1; }
cp "$BIN" Reel.app/Contents/MacOS/Reel

TMP=$(mktemp -d); SET="$TMP/AppIcon.iconset"; mkdir "$SET"
for s in 16 32 128 256 512; do
  sips -z $s $s icon.png --out "$SET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) icon.png --out "$SET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$SET" -o Reel.app/Contents/Resources/AppIcon.icns
rm -rf "$TMP"

cat > Reel.app/Contents/Info.plist <<P
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Reel</string>
<key>CFBundleIdentifier</key><string>app.reel.editor</string>
<key>CFBundleName</key><string>Reel</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSSpeechRecognitionUsageDescription</key><string>Reel transcribes your video to make subtitles.</string>
</dict></plist>
P

codesign --force --options runtime ${SIGN_ID:+--timestamp} --sign "${SIGN_ID:--}" Reel.app
codesign --verify --strict Reel.app
lipo -archs Reel.app/Contents/MacOS/Reel

if [ -n "$NOTARY_PROFILE" ]; then
  ditto -c -k --keepParent Reel.app Reel-release.zip
  xcrun notarytool submit Reel-release.zip --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple Reel.app
  rm Reel-release.zip
  ditto -c -k --keepParent Reel.app Reel-release.zip
  spctl --assess --type execute --verbose Reel.app
else
  open Reel.app
fi
