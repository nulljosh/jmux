#!/bin/sh
# Build jmux.app and install it to ~/Applications.
set -e
cd "$(dirname "$0")"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
if [ -n "$UNIVERSAL" ]; then  # Apple Silicon + Intel, for releases
  ARCH="--arch arm64 --arch x86_64"
fi
# Without Apple's Metal compiler (xcodebuild -downloadComponent MetalToolchain) SwiftTerm's shaders
# can't be compiled, so copy them as source for this build and put its package file back afterwards.
ST=.build/checkouts/SwiftTerm/Package.swift
if ! xcrun metal --version >/dev/null 2>&1; then
  echo "note: no Metal compiler, so SwiftTerm's shaders are copied uncompiled" >&2
  swift package resolve
  cp -p "$ST" .build/SwiftTerm.Package.swift
  trap 'mv -f .build/SwiftTerm.Package.swift "$ST"' EXIT
  chmod u+w "$ST"
  sed -i '' '/Shaders\.metal/s/\.process(/.copy(/' "$ST"
fi
swift build -c release $ARCH
BIN=$(swift build -c release $ARCH --show-bin-path)
if [ -f .build/SwiftTerm.Package.swift ]; then mv -f .build/SwiftTerm.Package.swift "$ST"; trap - EXIT; fi
APP=build/jmux.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/bin"
cp "$BIN/jmux" "$APP/Contents/MacOS/jmux"
cp "$BIN/jmuxd" "$APP/Contents/MacOS/jmuxd"
cp "$BIN/jmux-simhid" "$APP/Contents/MacOS/jmux-simhid"
cp "$BIN/jmux-ax" "$APP/Contents/MacOS/jmux-ax"
mkdir -p "$APP/Contents/Resources/tmux-shim"
ln -sf ../../MacOS/jmuxd "$APP/Contents/Resources/tmux-shim/tmux"
cp bin/jmux "$APP/Contents/Resources/bin/jmux"
cp Resources/Info.plist "$APP/Contents/Info.plist"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"
cp -R Resources/themes "$APP/Contents/Resources/themes"
# SwiftTerm's resources (the Metal renderer's shaders), where it looks for them: Contents/Resources.
[ -d "$BIN/SwiftTerm_SwiftTerm.bundle" ] && cp -R "$BIN/SwiftTerm_SwiftTerm.bundle" "$APP/Contents/Resources/"
# Signed with jmux's own certificate when it's here, so macOS keeps the Accessibility and Screen
# Recording permissions across updates (an ad-hoc signature changes with every build, and they reset).
# JMUX_SIGN_P12 (default ~/.local/share/jmux/signing.p12) and its password in JMUX_SIGN_PASS or signing.pass.
P12="${JMUX_SIGN_P12:-$HOME/.local/share/jmux/signing.p12}"
if [ -f "$P12" ]; then
  PASS="${JMUX_SIGN_PASS:-$(cat "${P12%.p12}.pass" 2>/dev/null)}"
  KC="$(mktemp -d)/jmux-sign.keychain-db"
  OLD=$(security list-keychains -d user | tr -d '"' | xargs)
  # codesign only finds identities in keychains on the search list: add a throwaway one, then put the list back.
  trap 'security list-keychains -d user -s $OLD; security delete-keychain "$KC" 2>/dev/null' EXIT
  security create-keychain -p jmux "$KC"
  security set-keychain-settings "$KC"
  security unlock-keychain -p jmux "$KC"
  security import "$P12" -k "$KC" -P "$PASS" -T /usr/bin/codesign >/dev/null
  security set-key-partition-list -S apple-tool:,apple: -s -k jmux "$KC" >/dev/null
  security list-keychains -d user -s $OLD "$KC"
  ID=$(security find-identity -p codesigning "$KC" | awk '/"jmux Signing"/ {print $2; exit}')
  codesign --force --deep --sign "$ID" "$APP"
  security list-keychains -d user -s $OLD; security delete-keychain "$KC"; trap - EXIT
else
  echo "note: no signing certificate, so an ad-hoc signature (Accessibility resets with each build)" >&2
  codesign --force --deep --sign - "$APP"
fi
if [ "$1" = "install" ]; then
  mkdir -p "$HOME/Applications"
  rm -rf "$HOME/Applications/jmux.app"
  cp -R "$APP" "$HOME/Applications/jmux.app"
  mkdir -p "$HOME/.local/bin"
  ln -sf "$HOME/Applications/jmux.app/Contents/Resources/bin/jmux" "$HOME/.local/bin/jmux"
  echo "installed ~/Applications/jmux.app (+ ~/.local/bin/jmux)"
fi
