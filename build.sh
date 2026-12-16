#!/bin/zsh
# Builds Dial.app next to this script.
# If Icon/nts-logo.svg exists (kept out of git), it becomes the app and menu bar icon;
# otherwise the app gets the default bars icon and the menu bar shows "NTS" in system type.
set -e
cd "${0:A:h}"
APP=Dial.app

# App icon, generated each build
rm -rf Icon/Dial.iconset
if [[ -f Icon/nts-logo.svg ]]; then
  swift Icon/make-icon.swift Icon Icon/nts-logo.svg >/dev/null
else
  swift Icon/make-icon.swift Icon >/dev/null
fi
iconutil -c icns Icon/Dial.iconset -o Icon/Dial.icns

rm -rf $APP
mkdir -p $APP/Contents/MacOS $APP/Contents/Resources
swiftc -O -parse-as-library -swift-version 5 -target arm64-apple-macos14.0 \
  Sources/main.swift -o $APP/Contents/MacOS/Dial
cp Info.plist $APP/Contents/Info.plist
cp Icon/Dial.icns $APP/Contents/Resources/Dial.icns
[[ -f Icon/nts-logo.svg ]] && cp Icon/nts-logo.svg $APP/Contents/Resources/nts-logo.svg
codesign --force --sign - $APP
echo "Built $PWD/$APP"
