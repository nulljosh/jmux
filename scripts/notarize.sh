#!/bin/sh
# scripts/notarize.sh [app]: sign jmux.app with the Developer ID certificate, have Apple notarize it, and leave
# build/jmux.zip and build/jmux.dmg ready to upload. Without this macOS refuses to open a downloaded copy.
# Needs the certificate in the login keychain and a signed-in `asc` (or NOTARY_PROFILE for notarytool).
set -e
cd "$(dirname "$0")/.."
APP=${1:-build/jmux.app}
ID=${JMUX_DEVELOPER_ID:-$(security find-identity -v -p codesigning | awk -F'"' '/Developer ID Application/ {print $2; exit}')}
[ -n "$ID" ] || { echo "error: no Developer ID Application certificate" >&2; exit 1; }
sign() { codesign --force --timestamp --options runtime --sign "$ID" "$@"; }
notarize() {
  if [ -n "$NOTARY_PROFILE" ]; then xcrun notarytool submit "$1" --keychain-profile "$NOTARY_PROFILE" --wait
  else asc notarization submit --file "$1" --wait; fi
}
# Inside out: the helpers, then the app around them.
for b in jmuxd jmux-simhid jmux-ax; do sign --entitlements Resources/jmux.entitlements "$APP/Contents/MacOS/$b"; done
sign --entitlements Resources/jmux.entitlements "$APP"
codesign --verify --deep --strict "$APP"
mkdir -p build; rm -f build/jmux.zip build/jmux.dmg
ditto -c -k --sequesterRsrc --keepParent "$APP" build/jmux.zip
notarize build/jmux.zip
xcrun stapler staple "$APP"
rm -f build/jmux.zip; ditto -c -k --sequesterRsrc --keepParent "$APP" build/jmux.zip
STAGE=$(mktemp -d); ditto "$APP" "$STAGE/jmux.app"; ln -s /Applications "$STAGE/Applications"
hdiutil create -quiet -volname jmux -srcfolder "$STAGE" -ov -format UDZO build/jmux.dmg; rm -rf "$STAGE"
codesign --force --timestamp --sign "$ID" build/jmux.dmg
notarize build/jmux.dmg
xcrun stapler staple build/jmux.dmg
spctl -a -vv -t exec "$APP"
spctl -a -vv -t open --context context:primary-signature build/jmux.dmg
