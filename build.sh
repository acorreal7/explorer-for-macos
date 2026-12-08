#!/bin/zsh
# Builds Explorer and packages Explorer.app.
# Usage: ./build.sh            -> leaves the app in ./build/Explorer.app
#        ./build.sh --install  -> also copies it to ~/Applications
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release

APP=build/Explorer.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Explorer "$APP/Contents/MacOS/Explorer"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp /System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/OpenFolderIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --deep --sign - "$APP" >/dev/null
echo "Done: $(pwd)/$APP"

if [[ "${1:-}" == "--install" ]]; then
  mkdir -p "$HOME/Applications"
  rm -rf "$HOME/Applications/Explorer.app"
  cp -R "$APP" "$HOME/Applications/"
  echo "Installed to $HOME/Applications/Explorer.app"
fi
