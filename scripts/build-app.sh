#!/bin/zsh
# Builds Nibble.app: SwiftPM compiles the code, actool compiles the asset catalog (named
# colors, menu-bar glyph) and the Icon Composer app icon, then the bundle is ad-hoc signed.
# Needs Xcode (actool); `xcode-select -p` must point at Xcode.app.
set -e
cd "$(dirname "$0")/.."
CONFIG=${CONFIG:-debug}
swift build -c $CONFIG --product Nibble
BIN=$(swift build -c $CONFIG --show-bin-path)/Nibble
OUTDIR=$PWD/${OUT:-build}   # absolute: actool resolves relative paths elsewhere
APP=$OUTDIR/Nibble.app
rm -rf "$APP"
mkdir -p $APP/Contents/MacOS $APP/Contents/Resources
cp $BIN $APP/Contents/MacOS/Nibble
cp Resources/Info.plist $APP/Contents/Info.plist
cp -R Resources/Fonts $APP/Contents/Resources/Fonts   # bundled editor font + its license (OFL)
# BUNDLE_ID gives test builds their own identity (so automation never targets an installed Nibble).
[[ -n $BUNDLE_ID ]] && /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $BUNDLE_ID" $APP/Contents/Info.plist
PARTIAL=$OUTDIR/actool-partial.plist
xcrun actool $PWD/Resources/AppIcon.icon $PWD/Resources/Assets.xcassets \
  --compile $APP/Contents/Resources \
  --platform macosx --minimum-deployment-target 26.0 --target-device mac \
  --app-icon AppIcon --include-all-app-icons \
  --output-partial-info-plist $PARTIAL \
  --enable-on-demand-resources NO \
  --output-format human-readable-text --errors --warnings >$OUTDIR/actool.log || { cat $OUTDIR/actool.log; exit 1; }
grep -E "error|warning" $OUTDIR/actool.log && exit 1
# Merge CFBundleIconName / CFBundleIconFile from actool into the bundle's Info.plist.
for key in CFBundleIconName CFBundleIconFile; do
  val=$(/usr/libexec/PlistBuddy -c "Print :$key" $PARTIAL)
  /usr/libexec/PlistBuddy -c "Delete :$key" $APP/Contents/Info.plist >/dev/null 2>&1 || true
  /usr/libexec/PlistBuddy -c "Add :$key string $val" $APP/Contents/Info.plist
done
# Hardened runtime: other programs can't inject code into Nibble and use its access to your files.
# SIGN_ID="Developer ID Application: …" signs a build for other people (it also needs notarizing).
SIGN_ID=${SIGN_ID:--}
[[ $SIGN_ID == - ]] && STAMP=(--timestamp=none) || STAMP=(--timestamp)
codesign --force --options runtime $STAMP --sign "$SIGN_ID" $APP
echo "$APP"
