#!/bin/sh
# Build vmux.app and install it to ~/Applications.
set -e
cd "$(dirname "$0")"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
swift build -c release
APP=build/vmux.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/bin"
cp .build/release/vmux "$APP/Contents/MacOS/vmux"
cp bin/vmux "$APP/Contents/Resources/bin/vmux"
cp Resources/Info.plist "$APP/Contents/Info.plist"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"
codesign --force --deep --sign - "$APP"
if [ "$1" = "install" ]; then
  mkdir -p "$HOME/Applications"
  rm -rf "$HOME/Applications/vmux.app"
  cp -R "$APP" "$HOME/Applications/vmux.app"
  mkdir -p "$HOME/.local/bin"
  ln -sf "$HOME/Applications/vmux.app/Contents/Resources/bin/vmux" "$HOME/.local/bin/vmux"
  echo "installed ~/Applications/vmux.app (+ ~/.local/bin/vmux)"
fi
