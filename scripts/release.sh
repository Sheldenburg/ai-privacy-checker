#!/bin/bash
# Builds, signs and notarizes a disk image that opens without warnings on other Macs.
#   BUNDLE_ID=com.yourdomain.aiprivacychecker VERSION=0.2.0 ./scripts/release.sh
# One-time setup:
#   1. Xcode > Settings > Accounts > Manage Certificates > + > Developer ID Application
#   2. xcrun notarytool store-credentials ai-privacy-checker
set -euo pipefail
cd "$(dirname "$0")/.."
PROFILE="${NOTARY_PROFILE:-ai-privacy-checker}"
: "${BUNDLE_ID:?Set BUNDLE_ID to an identifier you own, such as com.yourdomain.aiprivacychecker}"
export BUNDLE_ID VERSION="${VERSION:-0.2.0}" UNIVERSAL=1 RELEASE=1
SIGN_ID=$(security find-identity -v -p codesigning | awk '/Developer ID Application/ {print $2; exit}')
[ -n "$SIGN_ID" ] || { echo "No Developer ID Application certificate found. See the setup steps at the top of this script." >&2; exit 1; }
export SIGN_ID
xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null 2>&1 || { echo "No working notary credentials called $PROFILE. Run: xcrun notarytool store-credentials $PROFILE" >&2; exit 1; }

swift test
./scripts/build-app.sh
APP="dist/AI Privacy Checker.app"; DMG="dist/AI-Privacy-Checker-$VERSION.dmg"
STAGE=$(mktemp -d); trap 'rm -rf "$STAGE"' EXIT
cp -R "$APP" "$STAGE/"; ln -s /Applications "$STAGE/Applications"
hdiutil create -quiet -ov -volname "AI Privacy Checker" -srcfolder "$STAGE" -format UDZO "$DMG"
codesign --force --timestamp --sign "$SIGN_ID" "$DMG"
xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$DMG"
spctl --assess --type open --context context:primary-signature --verbose "$DMG"
echo "Ready to share: $DMG"
