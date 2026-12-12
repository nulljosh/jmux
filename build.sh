#!/bin/sh
# Build jmux.app and install it to ~/Applications.
set -e
cd "$(dirname "$0")"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
if [ -n "$UNIVERSAL" ]; then  # Apple Silicon + Intel, for releases
  ARCH="--arch arm64 --arch x86_64"
fi
swift build -c release $ARCH
BIN=$(swift build -c release $ARCH --show-bin-path)
APP=build/jmux.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/bin"
cp "$BIN/jmux" "$APP/Contents/MacOS/jmux"
cp "$BIN/jmuxd" "$APP/Contents/MacOS/jmuxd"
cp "$BIN/jmux-simhid" "$APP/Contents/MacOS/jmux-simhid"
mkdir -p "$APP/Contents/Resources/tmux-shim"
ln -sf ../../MacOS/jmuxd "$APP/Contents/Resources/tmux-shim/tmux"
cp bin/jmux "$APP/Contents/Resources/bin/jmux"
cp Resources/Info.plist "$APP/Contents/Info.plist"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"
cp -R Resources/themes "$APP/Contents/Resources/themes"
# SwiftTerm's resources (the Metal renderer's shaders), where it looks for them: Contents/Resources.
[ -d "$BIN/SwiftTerm_SwiftTerm.bundle" ] && cp -R "$BIN/SwiftTerm_SwiftTerm.bundle" "$APP/Contents/Resources/"
codesign --force --deep --sign - "$APP"
if [ "$1" = "install" ]; then
  mkdir -p "$HOME/Applications"
  rm -rf "$HOME/Applications/jmux.app"
  cp -R "$APP" "$HOME/Applications/jmux.app"
  mkdir -p "$HOME/.local/bin"
  ln -sf "$HOME/Applications/jmux.app/Contents/Resources/bin/jmux" "$HOME/.local/bin/jmux"
  echo "installed ~/Applications/jmux.app (+ ~/.local/bin/jmux)"
fi
