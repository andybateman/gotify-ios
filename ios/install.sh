#!/bin/sh
# Builds the app and puts it on your iPhone: ./install.sh <device id, from `xcrun devicectl list devices`>
# The build number is the date and time, so Settings can settle any "is this the new one?" argument.
set -eu
cd "$(dirname "$0")"
device=${1:?"which iPhone? Run: xcrun devicectl list devices"}
out=${BUILD_DIR:-build}
xcodegen -q
xcodebuild -quiet -project Gotify.xcodeproj -scheme Gotify -configuration Debug \
  -destination 'generic/platform=iOS' -derivedDataPath "$out" -allowProvisioningUpdates \
  CURRENT_PROJECT_VERSION="$(date +%Y%m%d.%H%M)" build
app="$out/Build/Products/Debug-iphoneos/Gotify.app"
plutil -extract CFBundleShortVersionString raw "$app/Info.plist"
plutil -extract CFBundleVersion raw "$app/Info.plist"
xcrun devicectl device install app --device "$device" --timeout 60 "$app"
