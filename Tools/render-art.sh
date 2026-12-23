#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
set -euo pipefail
cd "$(dirname "$0")/.."
output="${1:?expected absolute resource directory}"
[[ "$output" == /* && -d "$output" && ! -L "$output" ]]
tool="$(mktemp -d "${TMPDIR:-/tmp}/RobinArt.XXXXXXXX")"
trap 'rm -rf -- "$tool"' EXIT
swiftc -swift-version 5 -target arm64-apple-macosx14.0 -module-cache-path "$tool/cache" \
  Tools/ReleaseArt/{Drawing,Backgrounds,Brand,main}.swift -o "$tool/generate"
"$tool/generate" "$output"
for file in WeekBackgrounds/{A..F}{1,2}.png AppIcon.icns Robin{Visible,Hidden}{,@2x}.png; do
  test -s "$output/$file"
done
