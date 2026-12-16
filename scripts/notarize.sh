#!/bin/sh
# scripts/notarize.sh [app]: sign jmux.app with the Developer ID certificate, have Apple notarize it, and leave
# build/jmux.zip and build/jmux.dmg ready to upload. Without this macOS refuses to open a downloaded copy.
# Needs the certificate in the login keychain (or devid.p12 and devid.p12.pass in ~/.appstoreconnect/devid) and a signed-in `asc` (or NOTARY_PROFILE for notarytool).
set -e
cd "$(dirname "$0")/.."
APP=${1:-build/jmux.app}
find_id() { security find-identity -v -p codesigning "$@" | awk '/Developer ID Application/ {print $2; exit}'; }
ID=${JMUX_DEVELOPER_ID:-$(find_id)}
CERT=${JMUX_DEVID_DIR:-$HOME/.appstoreconnect/devid}
if [ -z "$ID" ] && [ -f "$CERT/devid.p12" ]; then
  # The certificate is a file, not in the login keychain: sign from a throwaway keychain, gone when this ends.
  WORK=$(mktemp -d); KC=""; KP=$(uuidgen)
  BEFORE=$(security list-keychains -d user | tr -d '" ')
  # shellcheck disable=SC2086 # one path per word
  cleanup() { security list-keychains -d user -s $BEFORE; [ -z "$KC" ] || security delete-keychain "$KC" 2>/dev/null || true; rm -rf "${WORK:?}"; }
  trap cleanup EXIT; trap 'exit 130' INT TERM
  # On macOS 13 more than half of new keychains can't find Apple's chain, and a bad one stays bad. So check the
  # certificate, try each keychain on a small file, and give macOS a moment before making another.
  n=0
  until [ -n "$ID" ] && cp /bin/ls "$WORK/try" && codesign --force -s "$ID" "$WORK/try" 2>/dev/null; do
    n=$((n + 1)); [ $n -le 15 ] || { echo "error: codesign can't use the certificate in $CERT" >&2; exit 1; }
    [ $n = 1 ] || sleep 15
    security list-keychains -d user -s $BEFORE; [ -z "$KC" ] || security delete-keychain "$KC" 2>/dev/null || true
    KC="$WORK/sign$n.keychain-db"
    security create-keychain -p "$KP" "$KC"; security unlock-keychain -p "$KP" "$KC"; security set-keychain-settings "$KC"
    security import "$CERT/devid.p12" -k "$KC" -P "$(cat "$CERT/devid.p12.pass")" -T /usr/bin/codesign >/dev/null
    security set-key-partition-list -S apple-tool:,apple: -s -k "$KP" "$KC" >/dev/null
    security list-keychains -d user -s "$KC" $BEFORE
    [ ! -f "$CERT/g2.pem" ] || security verify-cert -c "$CERT/devid.pem" -c "$CERT/g2.pem" -p codeSign >/dev/null 2>&1 || true
    ID=$(find_id "$KC")
  done
  echo "signing keychain ready after $n"
fi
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
