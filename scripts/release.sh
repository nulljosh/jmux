#!/bin/sh
# scripts/release.sh: build the version in Info.plist for both chips, notarize it and publish the GitHub release.
# Run it from a clean main that CI or ./qa.sh has passed.
set -e
cd "$(dirname "$0")/.."
[ -z "$(git status --porcelain)" ] || { echo "error: commit first" >&2; exit 1; }
V=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)
NOTES="docs/releases/$V.md"  # what people read on the release page, written by hand
[ -s "$NOTES" ] || { echo "error: write the release notes in $NOTES first" >&2; exit 1; }
python3 scripts/book.py --check
UNIVERSAL=1 ./build.sh
./scripts/notarize.sh
lipo -archs build/jmux.app/Contents/MacOS/jmux | grep -q x86_64
gh release create "v$V" build/jmux.zip build/jmux.dmg --title "v$V" --notes-file "$NOTES" --target "$(git rev-parse HEAD)" --latest
