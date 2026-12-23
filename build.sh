#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
set -euo pipefail
cd -P -- "$(dirname -- "$0")"
target="$PWD/Build/Robin Desktop.app"
check_destination() {
  [[ ! -L Build && ! -L "$target" ]] || exit 1
  if [[ -e "$target" ]]; then
    local contents="$target/Contents"
    [[ -d "$target" && ! -L "$contents" && ! -L "$contents/Info.plist" &&
       ! -L "$contents/MacOS" && ! -L "$contents/MacOS/RobinDesktop" &&
       -f "$contents/Info.plist" && -f "$contents/MacOS/RobinDesktop" && -x "$contents/MacOS/RobinDesktop" ]] || exit 1
    test "$(plutil -extract CFBundleIdentifier raw "$contents/Info.plist")" = local.chezemily.robin || exit 1
    test "$(plutil -extract CFBundleExecutable raw "$contents/Info.plist")" = RobinDesktop || exit 1
  fi
}
check_destination
mkdir -p Build
stage="$(mktemp -d "$PWD/Build/.RobinBuild.XXXXXXXX")"
output="$stage/Robin Desktop.app"
cache="$stage/cache"
cleanup() {
  if [[ -d "$stage/previous.app" && ! -e "$target" && ! -L "$target" ]]; then
    mv "$stage/previous.app" "$target" || return
  fi
  rm -rf -- "$stage"
}
trap cleanup EXIT
mkdir -p "$output/Contents/MacOS" "$output/Contents/Resources" "$cache"
export COPYFILE_DISABLE=1
plutil -lint Resources/Info.plist
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' Resources/Info.plist)" = local.chezemily.robin
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' Resources/Info.plist)" = RobinDesktop
permission=NSCalendarsFullAccessUsageDescription
test -n "$(plutil -extract "$permission" raw Resources/Info.plist)"
plutil -lint Resources/RobinDesktop.entitlements
test "$(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.personal-information.calendars' Resources/RobinDesktop.entitlements)" = true
cp Resources/Info.plist "$output/Contents/Info.plist"
cp LICENSE NOTICE.md BRAND.md Resources/chez-emily-product.png "$output/Contents/Resources/"
for locale in en zh-Hans; do
  plutil -lint "Resources/$locale.lproj/InfoPlist.strings"
  test -n "$(plutil -extract "$permission" raw "Resources/$locale.lproj/InfoPlist.strings")"
  mkdir -p "$output/Contents/Resources/$locale.lproj"
  cp "Resources/$locale.lproj/InfoPlist.strings" "$output/Contents/Resources/$locale.lproj/"
done
./Tools/render-art.sh "$output/Contents/Resources"
swiftc -target arm64-apple-macosx14.0 -swift-version 5 -O -whole-module-optimization -file-prefix-map "$PWD=." -debug-prefix-map "$PWD=." -module-cache-path "$cache" Sources/*.swift -o "$output/Contents/MacOS/RobinDesktop"
codesign --force --sign - --options runtime --entitlements Resources/RobinDesktop.entitlements --timestamp=none "$output"
codesign --verify --strict --verbose=2 "$output"
codesign -d --entitlements - --xml "$output" | plutil -convert xml1 -o - - |
  cmp - <(plutil -convert xml1 -o - Resources/RobinDesktop.entitlements)
# Publish only a complete fresh bundle. Never overlay a previous resource tree.
check_destination
if [[ -e "$target" ]]; then
  mv "$target" "$stage/previous.app"
fi
mv "$output" "$target"
echo "$target"
