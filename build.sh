#!/bin/zsh
# Builds Spickzettel.app into ./build.
#   ./build.sh            build only
#   ./build.sh --install  also copy it to ~/Applications and start it
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release

if [[ ! -f Resources/AppIcon.icns ]]; then
  swift Scripts/make-icon.swift build/AppIcon.iconset >/dev/null
  iconutil -c icns build/AppIcon.iconset -o Resources/AppIcon.icns
fi

APP=build/Spickzettel.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Spickzettel "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
cp Resources/AppIcon.icns Resources/example.keymap Resources/example-layout.dtsi "$APP/Contents/Resources/"
cp -R Resources/*.lproj "$APP/Contents/Resources/"
codesign --force --sign - "$APP" >/dev/null
echo "Built $APP"

if [[ "${1:-}" == "--install" ]]; then
  mkdir -p ~/Applications
  pkill -x Spickzettel 2>/dev/null && sleep 0.5 || true
  rm -rf ~/Applications/Spickzettel.app
  cp -R "$APP" ~/Applications/
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f ~/Applications/Spickzettel.app
  open ~/Applications/Spickzettel.app
  echo "Installed ~/Applications/Spickzettel.app"
fi
