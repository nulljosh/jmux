#!/bin/sh
# scripts/package.sh: build and zip jmux.app for a GitHub release → build/jmux.zip
set -e
cd "$(dirname "$0")/.."
./build.sh
rm -f build/jmux.zip
ditto -c -k --sequesterRsrc --keepParent build/jmux.app build/jmux.zip
# A DMG with an Applications link, for people who'd rather drag it in.
STAGE=build/dmg; rm -rf "$STAGE" build/jmux.dmg; mkdir -p "$STAGE"
cp -R build/jmux.app "$STAGE/" && ln -s /Applications "$STAGE/Applications"
hdiutil create -quiet -volname jmux -srcfolder "$STAGE" -ov -format UDZO build/jmux.dmg
rm -rf "$STAGE"
ls -la build/jmux.zip build/jmux.dmg
