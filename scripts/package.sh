#!/bin/sh
# scripts/package.sh: build and zip jmux.app for a GitHub release → build/jmux.zip
set -e
cd "$(dirname "$0")/.."
./build.sh
rm -f build/jmux.zip
ditto -c -k --sequesterRsrc --keepParent build/jmux.app build/jmux.zip
ls -la build/jmux.zip
