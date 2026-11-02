#!/bin/zsh
# Builds Jot.app from the SwiftPM executable (no Xcode required) and ad-hoc signs it.
set -e
cd "$(dirname "$0")/.."
CONFIG=${CONFIG:-debug}
swift build -c $CONFIG --product Jot
BIN=$(swift build -c $CONFIG --show-bin-path)/Jot
APP=${OUT:-build}/Jot.app
rm -rf "$APP"
mkdir -p ${OUT:-build}; mkdir -p $APP/Contents/MacOS $APP/Contents/Resources
cp $BIN $APP/Contents/MacOS/Jot
cp Resources/Info.plist $APP/Contents/Info.plist
codesign --force --sign - $APP >/dev/null 2>&1
echo "$PWD/$APP"
