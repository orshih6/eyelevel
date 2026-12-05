#!/bin/sh
# Builds EyeLevel.app and installs it to ~/Applications.
set -eu
cd "$(dirname "$0")"
swift build -c release
APP=build/EyeLevel.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/EyeLevel "$APP/Contents/MacOS/EyeLevel"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - --identifier app.pagecare.eyelevel "$APP"
if [ "${1:-}" = "--install" ]; then
  pkill -x EyeLevel 2>/dev/null || true
  # `open` fails (-600) while the old copy is still quitting.
  for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -x EyeLevel >/dev/null || break; sleep 0.5; done
  mkdir -p "$HOME/Applications"
  rm -rf "$HOME/Applications/EyeLevel.app"
  cp -R "$APP" "$HOME/Applications/"
  open "$HOME/Applications/EyeLevel.app"
  echo "installed: $HOME/Applications/EyeLevel.app"
else
  echo "built: $APP  (./build.sh --install to install and start it)"
fi
