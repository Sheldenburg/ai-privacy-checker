#!/bin/bash
# Builds dist/AI Privacy Checker.app for this Mac, with the command-line tool inside it.
#   SIGN_ID    signing identity (default: your Apple Development certificate, or ad hoc without one)
#   BUNDLE_ID  app identifier    VERSION  version number    UNIVERSAL=1  also build for Intel Macs
set -euo pipefail
cd "$(dirname "$0")/.."
BUNDLE_ID="${BUNDLE_ID:-local.ai-privacy-checker}"
VERSION="${VERSION:-0.2.0}"
APP="dist/AI Privacy Checker.app"

if [ "${UNIVERSAL:-}" = 1 ]; then
  swift build -c release --triple arm64-apple-macosx14.0 --scratch-path .build/arm64 & ARM=$!
  swift build -c release --triple x86_64-apple-macosx14.0 --scratch-path .build/x86_64 & INTEL=$!
  wait $ARM; wait $INTEL
else
  swift build -c release
fi
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
for b in AIPrivacyApp aiprivacy; do
  if [ "${UNIVERSAL:-}" = 1 ]; then
    lipo -create .build/arm64/release/$b .build/x86_64/release/$b -output "$APP/Contents/MacOS/$b"
  else
    cp ".build/release/$b" "$APP/Contents/MacOS/"
  fi
done
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
<key>CFBundleName</key><string>AI Privacy Checker</string>
<key>CFBundleExecutable</key><string>AIPrivacyApp</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$VERSION</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
P
# macOS ties Full Disk Access to the signature. A certificate keeps the grant across rebuilds; ad hoc loses it.
if [ -z "${SIGN_ID:-}" ]; then
  SIGN_ID=$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')
  SIGN_ID="${SIGN_ID:--}"
fi
STAMP=(); [ "${RELEASE:-}" = 1 ] && STAMP=(--timestamp)
codesign --force --options runtime ${STAMP[@]+"${STAMP[@]}"} --identifier "$BUNDLE_ID.cli" --sign "$SIGN_ID" "$APP/Contents/MacOS/aiprivacy"
codesign --force --options runtime ${STAMP[@]+"${STAMP[@]}"} --sign "$SIGN_ID" "$APP"
echo "Built $APP ($BUNDLE_ID $VERSION)"
