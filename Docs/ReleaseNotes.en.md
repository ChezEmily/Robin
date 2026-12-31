# Robin release notes

[Home](../README.en.md) · [Illustrated guide](Guide.en.md) · [简体中文](ReleaseNotes.zh-Hans.md)

## Robin 1.1.0 (101)

**Chez Emily** · Mac with Apple silicon · macOS 14 or later

### Which download do I need?

| I want to… | File to download |
| --- | --- |
| Use Robin | [`Robin-1.1.0-Source.zip`](https://github.com/ChezEmily/Robin/releases/download/v1.1.0/Robin-1.1.0-Source.zip) |
| Add Christmas decorations (optional) | [`Christmas.robinskin`](https://github.com/ChezEmily/Robin/releases/download/v1.0.0/Christmas.robinskin) |
| Edit the Christmas skin (optional) | [`Robin-Christmas-1.0.0-Source.zip`](https://github.com/ChezEmily/Robin/releases/download/v1.0.0/Robin-Christmas-1.0.0-Source.zip) |

If you trust the source, unzip the first file. Open the `Robin` folder, double-click `Start Here.html` and follow [chapter 1](Guide.en.md).

`Build Robin.command` builds and signs Robin on your Mac. Apple hasn’t notarized it. No coding or paid developer membership required.

### What’s new in 1.1.0?

- **Repeating events and deadlines.** Try “Every Wednesday 2–4 PM Team meeting for 8 weeks”. Pick several weekdays, set an interval, choose an end date or count, and preview the dates.
- **Individual changes.** When available, edit or delete one occurrence, this and future events, or the whole series. Completion is per occurrence on this Mac. Each deletion has a 10-second undo window. Press **⌘Z** repeatedly to undo several.
- **Lunar birthdays and anniversaries.** Preview the next Gregorian date. Robin writes the next five dates to an external calendar as separate one-day events. It replenishes them while running and connected, pausing on conflicts.
- **Dates & Holidays.** Choose where to see lunar dates, 15 traditional festivals, 24 solar terms, public holidays and make-up workdays across Notes, Week and the mini calendar.
- **Column keywords.** Set rules for each column. Manual choices take priority. Existing items stay in their original calendars.
- **Calendar status.** See the available accounts, hidden save destinations and the last time Robin read Mac Calendar.
- **Local backup and restore.** Preview the changes. Robin takes a safety copy before restoring and keeps local-only additions by default.

### Updating and fixing all-day events

Before upgrading from 1.0.0, follow [chapter 12](Guide.en.md) to quit Robin and back up the entire `RobinDesktop` folder. Robin 1.1.0 reuses that data. Once you save repeating or lunar rules, older builds may be unable to read the new file. Keep your pre-update copy.

This release fixes a bug that could add an extra day to all-day events. In **Calendars & Save Locations… → Older all-day items**, run a read-only check of eligible linked records. Compare the intended and current dates before confirming any change to the original calendar.

### Calendars are optional

Both columns save in Robin on this Mac by default. Grant access to choose a writable calendar for each column, or just one new item.

Robin works with On My Mac, iCloud and Google calendars set up on your Mac.

- Choose which calendars appear. Switching columns, changing defaults or disconnecting leaves existing items in place.
- **Saving, moving or deleting a linked event changes the original calendar.**
- Meeting links can include passcodes. Check who can see them before sharing.
- You can’t save to read-only, subscribed or system birthday calendars.
- Robin can edit some imported series. Check invitations, read-only items and complex recurrence rules in the original calendar.
- Deleting a linked birthday or anniversary affects the entire series, including past dates. Check the confirmation carefully.

**Screenshots and tests use sample data.** We haven’t tested real calendar access, edits, cross-device sync or permissions after re-signing the app.

### Use the Christmas skin offline

Choose **Skins… → Import Skin…** and select `Christmas.robinskin`. You can turn it off or remove it. Robin remembers your choice after you quit.

All nine stickers start silent. You can choose a local audio file for each. No music is included.

### Dates and storage

- Lunar day 30 falls back to day 29 in a short month. A missing leap month falls back to its regular month.
- Solar terms use Beijing dates for 1901–2100. Mainland China holiday and make-up workday schedules cover 2025–2027. Check official notices for days off.
- Local records are in `~/Library/Application Support/RobinDesktop/`. Preferences are in `local.chezemily.robin`.
- In-app backups include local items, their repeat rules, exceptions and completion, plus column and date preferences. They exclude linked calendar events, accounts and skins. Keep the files private. They’re unencrypted and can include meeting links.

### License and credits

Copyright © 2026 Chez Emily · **GPL-3.0-only** · Modification and commercial use welcome

- Distribute modified versions under GPLv3. Keep the required copyright, attribution and license notices. Describe and date your changes.
- Provide complete corresponding source for compiled copies as required by the license. Attribution doesn’t imply endorsement by Chez Emily.

[License](../LICENSE) · [Copyright and changes](../NOTICE.md) · [Brand guide](../BRAND.md)
