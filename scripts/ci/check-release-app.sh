#!/bin/bash
# Checks a built Release Masthead.app for settings that would get a TestFlight upload refused
# or held up. Works on the iOS app and the macOS app.
# Usage: scripts/ci/check-release-app.sh path/to/Masthead.app
set -euo pipefail
cd "$(dirname "$0")/../.."

APP="${1:?usage: check-release-app.sh path/to/Masthead.app}"
if [ -f "$APP/Contents/Info.plist" ]; then
  platform=macOS; PLIST="$APP/Contents/Info.plist"; RESOURCES="$APP/Contents/Resources"
elif [ -f "$APP/Info.plist" ]; then
  platform=iOS; PLIST="$APP/Info.plist"; RESOURCES="$APP"
else
  echo "No Info.plist in $APP" >&2; exit 1
fi

failures=0
fail() { echo "FAIL ($platform): $1" >&2; failures=$((failures + 1)); }
json() { plutil -extract "$1" json -o - "$PLIST" 2> /dev/null || true; }
raw() { plutil -extract "$1" raw -o - "$PLIST" 2> /dev/null || true; }

[ "$(raw CFBundleIdentifier)" = "com.tomarra.masthead" ] || fail "CFBundleIdentifier is '$(raw CFBundleIdentifier)'"
wanted=$(sed -n 's/^[[:space:]]*MARKETING_VERSION: "\(.*\)"$/\1/p' project.yml)
[ "$(raw CFBundleShortVersionString)" = "$wanted" ] ||
  fail "CFBundleShortVersionString is '$(raw CFBundleShortVersionString)', project.yml says '$wanted'"
[ "$(raw ITSAppUsesNonExemptEncryption)" = "false" ] || fail "ITSAppUsesNonExemptEncryption isn't false"
# iOS nests the icon name under CFBundleIcons; macOS keeps it at the top level.
if [ "$platform" = iOS ]; then icon_key=CFBundleIcons.CFBundlePrimaryIcon.CFBundleIconName; else icon_key=CFBundleIconName; fi
[ "$(raw "$icon_key")" = "AppIcon" ] || fail "No app icon ($icon_key)"
[ -f "$RESOURCES/Assets.car" ] || fail "No compiled asset catalog (Assets.car)"
plutil -lint -s "$RESOURCES/PrivacyInfo.xcprivacy" > /dev/null 2>&1 || fail "PrivacyInfo.xcprivacy is missing or invalid"
# The required-reason APIs the app uses (UserDefaults, file timestamps) must keep their declarations.
privacy=$(plutil -convert xml1 -o - "$RESOURCES/PrivacyInfo.xcprivacy" 2> /dev/null || true)
for reason in CA92.1 C617.1; do
  grep -q "<string>$reason</string>" <<< "$privacy" ||
    fail "PrivacyInfo.xcprivacy doesn't declare required reason $reason"
done
if [ "$platform" = iOS ]; then
  [ "$(json UIDeviceFamily)" = "[1,2]" ] || fail "UIDeviceFamily is '$(json UIDeviceFamily)', expected [1,2] (iPhone and iPad)"
else
  [ -n "$(raw LSApplicationCategoryType)" ] || fail "LSApplicationCategoryType is missing"
fi

[ "$failures" -eq 0 ] || exit 1
echo "Release app checks passed ($platform)."
