#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
set -euo pipefail
cd "$(dirname "$0")/.."
app="$PWD/Build/Robin Desktop.app"
[[ ! -L Build && ! -L "$app" && ! -L "$app/Contents" && ! -L "$app/Contents/Info.plist" &&
   ! -L "$app/Contents/MacOS" && ! -L "$app/Contents/MacOS/RobinDesktop" ]] || exit 1
test "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" = local.chezemily.robin
test "$(plutil -extract CFBundleExecutable raw "$app/Contents/Info.plist")" = RobinDesktop
codesign --verify --strict --verbose=2 "$app"
root="$(mktemp -d /private/tmp/RobinBundle.XXXXXXXX)"
trap 'rm -rf -- "$root"' EXIT
mkdir "$root/home" "$root/tmp"
token="$(uuidgen)"
for phase in write read; do
  HOME="$root/home" CFFIXED_USER_HOME="$root/home" TMPDIR="$root/tmp/" \
    "$app/Contents/MacOS/RobinDesktop" --isolated-check "$phase" "$token"
done
