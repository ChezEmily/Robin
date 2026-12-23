#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
set -euo pipefail
cd "$(dirname "$0")"
t="$(mktemp -d /private/tmp/RobinTests.XXXXXXXX)"
echo "$t"
# Keep failed runs for diagnostics. Successful runs are disposable unless
# screenshots or the test executables were explicitly requested.
cleanup_test_run() {
  local result=$?
  if [[ "$result" == 0 && "${ROBIN_KEEP_TEST_OUTPUT:-0}" != 1 &&
        "$t" == /private/tmp/RobinTests.???????? && -d "$t" && ! -L "$t" ]]; then
    rm -rf -- "$t"
  fi
}
trap cleanup_test_run EXIT
./Tools/render-art.sh "$t"
cp Resources/chez-emily-product.png "$t/"
cp Resources/Info.plist "$t/RobinInfo.plist"
skins=(Sources/Skin*.swift)
pan=Sources/WeekPan.swift
swiftc "$@" -swift-version 5 -target arm64-apple-macosx14.0 -module-cache-path "$t/cache" \
  Sources/SkinPack.swift Tests/SkinPackTests.swift -o "$t/pack"
"$t/pack" --fixture "$t/sample.robinskin"
export ROBIN_TEST_SKIN_FILE="${ROBIN_TEST_SKIN_FILE:-$t/sample.robinskin}"
"$t/pack" "$ROBIN_TEST_SKIN_FILE"
options=(-swift-version 5 -target arm64-apple-macosx14.0 -module-cache-path "$t/cache" Sources/AppLanguage.swift)
swiftc "$@" "${options[@]}" Sources/{Store,EventClassification}.swift Tests/StoreTests.swift -o "$t/store"
"$t/store"
swiftc "$@" "${options[@]}" Sources/{Store,EventClassification}.swift Tests/ClassificationTests.swift -o "$t/classifier"
"$t/classifier"
swiftc "$@" "${options[@]}" Sources/ChineseDates.swift Tests/ChineseDatesTests.swift -o "$t/lunar"
"$t/lunar"
swiftc "$@" "${options[@]}" "${skins[@]}" Sources/{MemoAppearance,WeekBackground}.swift Tests/AppearanceTests.swift -o "$t/appearance"
"$t/appearance"
swiftc "$@" "${options[@]}" Sources/SkinTrack.swift Tests/SkinTrackTests.swift -o "$t/tracks"
"$t/tracks"
swiftc "$@" "${options[@]}" Sources/Skin{Track,Music}.swift Tests/SkinPlaybackTests.swift -o "$t/playback"
"$t/playback" "$t/tone.wav"
swiftc "$@" "${options[@]}" Sources/{Store,EventClassification,CalendarAccess,CalendarSync,MeetingNotice}.swift Tests/CalendarAccessTests.swift -o "$t/calendar"
"$t/calendar"
swiftc "$@" "${options[@]}" Sources/{Store,EventClassification,CalendarAccess,CalendarSync,MeetingNotice}.swift Tests/CalendarSyncTests.swift -o "$t/sync"
"$t/sync"
swiftc "$@" "${options[@]}" Sources/{Store,EventClassification,WeekLayout}.swift Tests/WeekLayoutTests.swift -o "$t/week"
"$t/week"
swiftc "$@" "${options[@]}" Sources/{Store,EventClassification,WeekLayout,WeekDrag}.swift Tests/WeekDragTests.swift -o "$t/drag"
"$t/drag"
swiftc "$@" "${options[@]}" Sources/PhraseTime.swift Tests/PhraseTimeTests.swift -o "$t/PhraseTime"
"$t/PhraseTime"
swiftc "$@" "${options[@]}" Sources/MeetingNotice.swift Tests/MeetingNoticeTests.swift -o "$t/MeetingNotice"
"$t/MeetingNotice"
swiftc "$@" "${options[@]}" Sources/{Store,EventClassification,MeetingNotice,PhraseTime,QuickEntry}.swift Tests/QuickEntryTests.swift -o "$t/QuickEntry"
"$t/QuickEntry"
swiftc "$@" "${options[@]}" "${skins[@]}" "$pan" Sources/{Application,Studio,Desktop,Timeline,Forms,ColumnSettings,CalendarSettings,Store,EventClassification,ChineseDates,CalendarAccess,CalendarSync,WeekLayout,WeekDrag,WeekDragInput,DeletionQueue,WeekView,WeekSidebar,WeekInspector,QuickEntry,PhraseTime,MeetingNotice,MeetingFields,RecognitionLabels,MemoAppearance,WeekBackground}.swift Tests/{DesktopTests,LocalModeTests,Showcase}.swift -o "$t/desktop"
if [[ "${ROBIN_SHOWCASE:-0}" == 1 ]]; then
  for lang in zh en; do
    mkdir "$t/showcase-$lang"
    "$t/desktop" "$t/showcase-$lang" "showcase-$lang"
  done
fi
mkdir "$t/connection"
"$t/desktop" "$t/connection" connection
mkdir "$t/local"
"$t/desktop" "$t/local" local-write
"$t/desktop" "$t/local" local-read
"$t/desktop" "$t" write
"$t/desktop" "$t" read
mkdir "$t/language"
"$t/desktop" "$t/language" language
mkdir "$t/context-menu"
"$t/desktop" "$t/context-menu" context-menu
mkdir "$t/horizontal"
"$t/desktop" "$t/horizontal" horizontal
mkdir "$t/stickers"
"$t/desktop" "$t/stickers" stickers
mkdir "$t/music"
"$t/desktop" "$t/music" music
mkdir "$t/keys"
"$t/desktop" "$t/keys" keys
mkdir "$t/undo"
"$t/desktop" "$t/undo" undo
mkdir "$t/seasonal"
"$t/desktop" "$t/seasonal" skins
swiftc "$@" "${options[@]}" "${skins[@]}" "$pan" Sources/{Store,EventClassification,ChineseDates,CalendarAccess,CalendarSync,Forms,ColumnSettings,WeekLayout,WeekDrag,WeekDragInput,DeletionQueue,WeekView,WeekSidebar,WeekInspector,QuickEntry,PhraseTime,MeetingNotice,MeetingFields,RecognitionLabels,MemoAppearance,WeekBackground}.swift Tests/WeekViewTests.swift -o "$t/preview"
"$t/preview" "$t"
