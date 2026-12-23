# Robin release notes

[Home](../README.en.md) · [User guide](Guide.en.md) · [简体中文](ReleaseNotes.zh-Hans.md)

## 知更 · Robin 1.0.0 (1)

**Chez Emily** · For Macs with Apple silicon and macOS 14 or later.

This version comes as a source archive with an optional skin available separately. There’s no prebuilt app. Your Mac builds and signs `Robin Desktop.app` locally. Apple hasn’t notarized it. You don’t need to write code or join the Apple Developer Program.

## What’s included

- With **desktop notes**, see three or seven days starting today in two columns. Week shows five to nine consecutive days, with column filters and drag controls for rescheduling or changing duration. Each deletion has its own ten-second undo period.
- Use **Simplified Chinese or English** and extract details from short phrases or a single meeting notice. View deadlines, timed and all-day events, birthdays, and anniversaries together.
- Both columns **save locally** by default. After connecting Mac calendars, choose a destination per column or override it for one new item. Select calendars for display independently. Changing columns or disconnecting leaves existing items in place.
- Choose **About Robin…** from the menu to see the Chez Emily cat logo, studio credit, version, and license. Look for the robin on the app icon and in your menu bar.
- Adjust the **appearance** by renaming and recoloring each column independently. Choose a solid background or one of twelve illustrations for Week. Import a separate skin offline, switch back to the default appearance, or remove a skin. Robin remembers your choice after restarting.

## Start with the source archive

Check that you trust the source of the ZIP, then double-click to unpack it. In the `Robin` folder, double-click `Start Here.html` to read the [illustrated guide](Guide.en.md) offline. Double-click `Build Robin.command` in the same folder to build the app. If you need Apple’s Command Line Tools, the first chapter walks you through installing them.

Finder selects `Build/Robin Desktop.app` when it’s ready. The name appears as **Robin Desktop** in English and **知更** in Simplified Chinese. Drag the app to Applications or a folder of your own and double-click to open it. If Finder asks to replace an existing app, cancel and choose an empty folder.

| File | Purpose |
| --- | --- |
| `Robin-1.0.0-Source.zip` | Standard source archive with a build helper and an offline illustrated guide |
| `Christmas.robinskin` | Optional Christmas skin, separate from the standard source archive |
| `Robin-Christmas-1.0.0-Source.zip` | Separate source archive for the Christmas skin. You can import the skin without this archive |

Choose **Skins… → Import Skin…** and select the file to activate it. Robin has no store integration. The skin contains no music. Each of the nine stickers can use its own local audio file and starts out silent.

## Known limitations and test coverage

- Calendar tests use simulated accounts. Screenshots use sample data. Access, reads, writes, cross-device sync, and permission retention after re-signing remain unverified with real accounts. Saving, dragging, or deleting events on a connected calendar makes real changes.
- Read-only calendars, subscriptions, and the system Birthdays calendar can’t serve as save destinations. Edit invitations and imported recurring events in their original calendars. Robin loads recent and upcoming events and the dates you’re viewing.
- Review extracted dates, durations, and locations before saving. Meeting links can contain passcodes. Check who can see a shared calendar before including a link.
- Birthdays and anniversaries repeat yearly on the Gregorian calendar. Lunar dates are for reference. The mainland China holiday and adjusted workday schedule covers 2025–2027. Robin estimates Qingming dates locally from the Sun’s position for 2025–2040. These estimates do not determine days off.
- Local data lives in `~/Library/Application Support/RobinDesktop/`. Preferences are stored separately in `local.chezemily.robin`. Robin 1.0.0 keeps both separate from early test builds and the personal edition. There’s no automatic migration. Back up first, as described in the last chapter of the [user guide](Guide.en.md).

## License and credits

Copyright © 2026 Chez Emily

Robin is licensed under **GPL-3.0-only**, which permits commercial use. If you distribute a modified version, keep it under GPLv3, retain the required copyright, attribution and license notices, and describe and date your changes. If you distribute a compiled app, provide the complete corresponding source as required by the license. Attribution doesn’t imply endorsement by Chez Emily. See the [license](../LICENSE), [copyright and change notice](../NOTICE.md) and [brand guide](../BRAND.md).
