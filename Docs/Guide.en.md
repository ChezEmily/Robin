# A little guide to Robin

[Home](../README.en.md) · [简体中文](Guide.zh-Hans.md) · [Release notes](ReleaseNotes.en.md)

🐦 Hi, I’m Robin. Give me a corner of your desktop and I’ll keep the next few days of work and life in sight.

Start with **Robin Only**. Both columns work offline and keep your plans on this Mac after a restart. No calendar access or syncing.

The pictures use sample plans and accounts.

## 1. Open Robin for the first time

Choose **Apple menu → About This Mac**. You need [Apple silicon](https://support.apple.com/en-us/116943) and **macOS 14 or later**. Intel Macs aren’t supported.

Download [`Robin-1.1.0-Source.zip`](https://github.com/ChezEmily/Robin/releases/download/v1.1.0/Robin-1.1.0-Source.zip). It contains the code and a helper that builds the app on your Mac. You don’t need to code or pay for a developer membership.

**Check that you trust the download.** Your Mac signs the app locally. Apple hasn’t notarized it.

**Already using 1.0.0?** Follow chapter 12 to quit Robin and back up the entire data folder first. The two versions share a data location.

### From download to desktop

1. In **Finder → Downloads**, double-click the ZIP. Already unzipped? Open the `Robin` folder.
2. Double-click `Build Robin.command` inside. Terminal opens. The helper doesn’t need your password.
3. Keep Terminal open at `[3/3]`. Wait a few minutes for “Build complete”.
4. Finder selects **Robin Desktop**. If it doesn’t, open `Build` inside `Robin` and find `Robin Desktop.app`.
5. Drag the app to Applications or your own folder, then double-click it. If asked to replace an app, cancel and pick an empty folder.

Look for the bird at the top of your screen. Click it to open the menu. You can also right-click or Control-click the note. Choose **语言 / Language** to switch languages.

For this guide offline, double-click `Start Here.html` in `Robin`. Keep the folder together so the pictures in `Docs` stay with it.

### If something gets in the way

**Missing Apple Command Line Tools**

1. In Terminal, press **⌘N** for a new window. To find Terminal, press **⌘ + Space** and search for it.
2. Copy `xcode-select --install`, paste it in the new window and press Return.
3. Go online, follow [Apple’s installer](https://developer.apple.com/documentation/xcode/installing-the-command-line-tools/), then double-click `Build Robin.command` again. You don’t need the full Xcode app.

**File or build problems**

- **File name cut short?** Select it and press **⌘I**. Check **Name & Extension**. In Chinese, Finder calls the app **知更**.
- **Missing files or read-only folder?** Unzip the whole archive in a new folder where you can save files. Keep the helper inside.
- **Tool update, Swift or SDK error?** Update Command Line Tools in **System Settings → General → Software Update**. If you have Xcode, open it to finish setup.
- **Build failed?** Check free disk space and tool updates. Hide usernames and personal paths before sharing errors.

**Security alerts**

- **Unverified developer?** Pause. Confirm the source and file with the provider. Follow [Apple’s safety guidance](https://support.apple.com/en-us/102445) and keep security protections on.
- **Damaged file, harm or malware warning?** Don’t run the file or bypass the warning. Contact the provider. On a managed Mac, ask your administrator.

## 2. Find a spot for your note

Click **3 days** at the top. Each row shows a day, starting with today. Work and Life sit side by side.

![Three-day note. Today’s design review starts at 2 pm and the park run at 5:30 pm](Images/compact-en.png)

Click **7 days** to spread the week across the screen. Work and Life get a row each.

![Seven-day note. An orange flag marks the draft deadline and a pink cake marks Grandma’s birthday](Images/notes-en.png)

- **Move** the note. Right-click, choose **Unlock Position**, drag the month and release to lock. The menu also has **Keep on Top** and **Reset Position**.
- **See more.** Click a count like **+1**. It expands three days to seven. In seven-day view, it shows the full day.
- **Hide** the note with the crossed-out eye. Click the bird in your menu bar to bring it back.

## 3. Type a plan in one line

1. Click **+** at the top right of the note. **New Item** opens in Week.
2. Type **Tomorrow 14:00–15:00 Team meeting** in the top field. Wait a moment or click **Extract**.
3. Check the Work column and tomorrow’s time, **2–3 pm**. Already connected a calendar? Choose **Save to → On This Mac** for practice.
4. Click **Save** and look under tomorrow on the note.

![The draft before saving. Robin filled in Team meeting and both times](Images/quick-entry-en.png)

Click a date on the note to start there. For a specific date and column, click **+** in an empty cell.

You can type in English or Chinese. Check the details before saving.

| Try typing | Look for |
| --- | --- |
| Grant report due tomorrow at 5 pm | A deadline tomorrow at 17:00 |
| 明晚七点半打羽毛球，两小时 | Badminton tomorrow from 19:30 to 21:30 |
| Every Wednesday 2–4 PM Team meeting for 8 weeks | Eight weekly meetings, 14:00–16:00 |
| Every Friday 5 PM submit report | A deadline every Friday at 17:00 |
| Lunar 8/15 Mom’s birthday | A birthday that repeats each lunar year |

You can also choose **Examples** beside the empty field. Choosing a sample opens an editable draft. Check the details before clicking **Save**.

### Paste a meeting notice

1. Copy one meeting or lecture notice. Click **Paste** in a new draft. Robin looks for times, location, meeting ID and link on your Mac.
2. Check the date and duration. For repeating events, check the dates and count under **Repeat**. If a warning appears, fix the details and select **I’ve checked the details**.

**Links may contain passcodes.** Choose **On This Mac** for privacy. With **Syncs to calendar**, others may see the location, meeting ID and full link.

## 4. Find a free hour in Week

Click **Week** on the note. Double-click an empty slot or drag across a stretch of time to add an event.

![Week. Two hours between Design review and Park run leave time for tea](Images/week-en.png)

- **Browse.** Swipe sideways or drag the date headings. Click a date for that day’s plans.
- **Adjust the view.** Show five to nine days or filter by column. The **−** and **+** at the bottom change row height.
- **Reschedule.** Save or cancel any draft first. Drag a block to move it, or its top or bottom edge to adjust times in 15-minute steps. All-day events move sideways.

For a single event, releasing the block saves the change, including to a linked calendar. Repeating events also ask which dates to change. Press **Esc** first to cancel. Birthdays, anniversaries and read-only events can’t be dragged.

### Which type should I choose?

| Plan | Choose |
| --- | --- |
| Send a draft by 3:30 | **Deadline** and one due time. In a calendar, it appears as a one-minute event at that time |
| Go for a run | **Event** with a start and end |
| Take a trip | **Event → All day**. Include the last day |
| Remember a special date | **Birthday** or **Anniversary**. Look for pink in the second column |

### Set up a repeating event or deadline

1. Choose **Event** or **Deadline**, set the first date and time, then click **Repeat**.
2. Pick daily, weekdays, weekly, every two weeks, monthly or yearly. For Mondays and Wednesdays, choose **Custom**, repeat every 1 week and select both days. Weekdays always means Monday to Friday, regardless of holidays or make-up days.
3. Choose no end, an end date (inclusive) or a total count including the first event. Check the preview, click **Done**, verify the destination and click **Save**.

When you move, edit or delete an occurrence, choose the scope carefully. **This Event Only** leaves other dates alone. **This and Future Events** starts with the selected occurrence. **Entire Series** includes past dates. Options vary when you change the rule, edit an exception or work with an external series.

### Remember a lunar birthday

1. Choose **Birthday** or **Anniversary**, then **Gregorian** or **Lunar**. Gregorian February 29 only appears in leap years.
2. For lunar dates, pick the month and day. Select the leap month if needed. Day 30 falls back to day 29 in a short month. If the selected leap month is missing that year, Robin uses its regular month.
3. Check the next Gregorian date. On this Mac, Robin keeps a single rule. If you save to a calendar, expand **Dates to save** to review the next five dates. Each becomes a separate one-day event.

Robin replenishes the upcoming dates while it’s running and connected. It pauses on conflicts. To switch between Gregorian and lunar dates after linking, create a new item and check for duplicates. **Deleting a linked birthday or anniversary affects the entire series, including past dates.**

### Choose which dates to highlight

Right-click the note and choose **Dates & Holidays…**. Toggle lunar dates, 15 traditional festivals, 24 solar terms, public holidays and make-up workdays. Choose Notes, Week or the mini calendar. The labels stay in Robin without creating events. Solar terms use Beijing dates for 1901–2100. Mainland China holiday and make-up workday schedules cover 2025–2027.

## 5. Find, finish or restore an item

When is that draft due? Right-click the note, choose **All Items…** and search for “draft”. You can also search by column or imported calendar name.

![All Items. Switch between Pending, Ended and Done at the top](Images/library-en.png)

Click the circle beside an item on the note or in the list. To bring it back, click it again under **Done**.

You can check off deadlines and events created in Robin. Each occurrence can be completed separately. Completion stays on this Mac.

### Deleted something by mistake?

**You have 10 seconds per item.** Click **Undo** at the bottom of Week, or right-click the note and choose **Undo Delete** with the item’s title.

Deleted several? In Week or All Items, press **⌘Z** repeatedly to restore pending deletions, newest first.

- **To delete**, save or cancel any draft in Week. Select an editable item and press **Delete** or **Fn + Delete**. For special dates, confirm deletion of the entire series.
- **When time runs out**, Robin also removes linked items from their original calendars. If you quit, Robin waits for pending deletions to finish.

## 6. Name the columns and set keyword rules

Right-click the note and choose **Note Columns…**. Type a name and pick a color. The note, Week and All Items update together.

![Projects in lavender for the first column and Personal in mint for the second](Images/columns-en.png)

- Leave a name blank to follow the current language. Custom names stay as typed.
- **Reset** restores the column’s name and color. Your plans stay in place.

Want reports in the first column and runs in the second? Under **Automatic column rules**, enter “report, review” in the first field and “run, gym” in the second. Choose **Apply Rules**. Use each keyword in only one column.

Manual choices come first. Robin then tries the longest matching keyword in the title, its built-in rules and the source calendar. Birthdays and anniversaries always use the second column. Rules can change the displayed column of existing items without moving them between calendars. New items default to the column’s destination, so check where they’ll go before saving.

## 7. Connect Mac calendars (optional)

Keeping everything on this Mac? You can skip this chapter.

**Tests used simulated accounts.** We haven’t verified permissions, reads, writes or sync across devices with real accounts.

Saving, dragging or deleting a linked item changes its original calendar. Try a separate test calendar first. Add, edit and delete one sample and check each change on your other device.

### 1. Allow access

1. Right-click the note and choose **Connect Mac Calendars…**. Opening settings won’t request permission.
2. Look for your calendar in the Mac Calendar app. Missing? Click **Internet Accounts…** in Robin, add the account and turn on Calendars.
3. Click **Connect Mac Calendars** on the page. Allow **Full Access** when prompted.

![Before connecting. Close this window to keep using Robin offline](Images/connect-en.png)

### 2. Choose where each column saves

At first, both columns still save locally and no calendars are selected for display. Return here via **Calendars & Save Locations…**.

![Sample accounts. Work saves to Projects on iCloud, Life to Weekend on Google](Images/calendars-en.png)

Under **Where to Save New Items**, choose for each column. Both can use the same location.

| Choice | Where the item goes |
| --- | --- |
| **On This Mac** in Robin | Only in Robin. Nothing is added to Apple Calendar |
| A local calendar in Apple Calendar | The selected calendar on this Mac |
| An iCloud or Google calendar | The selected account’s calendar. That account handles syncing |

Choose a calendar you can write to. Read-only calendars, subscriptions and the system Birthdays calendar can’t receive new items.

- **Calendars to Show** controls what you see. Unchecking a calendar hides the events shown from it. Your save locations and items created in Robin stay put.
- **Save to** overrides the default for one new item. Robin otherwise uses your current column’s settings from when you opened the draft. Check the destination beside Save.

Changing columns or defaults won’t move existing items.

### Check the connection

Open **Calendars & Save Locations…** to see available accounts, the last read time and any write issues. **Last read** tells you when Robin read Mac Calendar. Your calendar account handles sync to other devices. A hidden calendar can still receive new items, so check the destination for each column.

### Did an all-day event get an extra day?

Select the calendar under **Calendars to Show**. Under **Older all-day items**, click **Check dates**. This read-only check covers eligible items linked to Robin in the selected writable calendars. Click **Review…** to compare dates. Confirm each correction individually and leave intentional extensions alone.

### Can’t find or edit an event?

- **Invitations.** Turn on **Show invitations from others**. You can edit some imported series directly. Check invitations, read-only events and complex recurrence rules in the original calendar.
- **Older plans.** Open the date in Week. Search covers loaded data only, usually the past 30 days, today, the next 90 days and dates in view.
- **Unexpected column.** Robin uses your manual choice first, then title rules, then the default beside the calendar.

### Save problems and disconnecting

- **Previously denied access?** Click **Open Calendar Privacy Settings**, allow access and click **Refresh** in Robin.
- **Calendar unavailable?** Keep the draft open, restore access and refresh. You can choose another location for new items. Robin won’t switch automatically.
- **Calendar saved but local copy out of date?** Refresh and check the original before adding it again.
- **Disconnect** hides events read from calendars and stops calendar access. Calendars and column settings stay intact. Choose **On This Mac** to add items offline.
- **Revoke access** in **System Settings → Privacy & Security → Calendars**.

## 8. Choose a background for Week

Right-click the note and choose **Week & Note Appearance…**. Pick one of 12 illustrations or **Solid blue-gray**. Robin remembers your choice.

![Winter Cabin in Week. The slider below controls the note’s opacity](Images/appearance-en.png)

Try **Notes Opacity** at 86% to let your desktop peek through. Click **Reset** for a solid note. Week stays opaque.

## 9. Give Robin a Santa hat

All scheduling features work without skins. For a little holiday cheer, download [`Christmas.robinskin`](https://github.com/ChezEmily/Robin/releases/download/v1.0.0/Christmas.robinskin) separately. You can use it offline without the skin’s source code.

1. Right-click the note and choose **Skins… → Import Skin…**.
2. Select `Christmas.robinskin`. The skin appears right away and stays after a restart.

![Default Appearance. Click Import Skin to choose the file you downloaded](Images/plain-en.png)

Want some snow? Set **Snowfall** to **Light** or **Heavy**.

![Robin in a red hat. Each of the nine stickers below can have its own music](Images/skins-en.png)

### Pick a tune for the orange cat

The skin comes without music. Stickers start out silent.

1. Under **Ornament Music**, click the cat, then **Choose Audio File…**. Pick a file already on your Mac.
2. Set **Clicking ornaments** to **Music**. Click the cat at the window edge to play up to the first 15 seconds. Click again to stop.

Keep the file where it is. **Clear Music** removes the sticker’s selection and leaves your file intact.

### Return to the default appearance

- **Temporarily.** Turn off the top switch. Your settings will be there when you turn it back on.
- **Remove a skin.** Select it, click **Remove Skin…** and confirm. Robin clears the installed copy and its settings. Your original download, music and plans stay put.
- **Already installed?** Keep the current skin to preserve its settings. See the [skin guide](Skins.md) before replacing it.

**File already exists but the skin isn’t listed?**

1. Choose **Open Data Folder** in Robin’s menu, then quit Robin.
2. Open `Skins`. Back up only the named file elsewhere, then move it out. For a link, move just the link.
3. Reopen Robin and import the original download. If unsure, leave the files alone and use the default appearance.

## 10. Keyboard shortcuts

⌘ is the Command key. While editing text, Delete and Undo apply to the text.

| Keys | Action |
| --- | --- |
| ⌘N | Add an item in Week or All Items |
| ⌘← / ⌘→ | Browse one day at a time in Week |
| ⌘T | Return to today in Week |
| ⌘R | Refresh connected calendars in Week |
| Esc | Cancel a drag before releasing |
| Delete / Fn + Delete | Delete the selected editable item in Week |
| ⌘Z | Undo the latest pending deletion in Week or All Items |

## 11. Meet Miel

Click the bird in your menu bar and choose **About Robin…**. Curled up under the striped awning is Miel, the shop cat at Chez Emily.

Under Work, Miel wrote “Mind the shop.” Under Life, “Sneak in a nap while minding the shop.” Shh. Robin’s got both.

![Miel’s tail curls into a tiny loop. The version and license appear below](Images/about-en.png)

### Want to teach Robin a new trick?

Download the source code and make it your own. Click **GPL-3.0-only** for the license and copyright notice.

- Changes for personal or internal use generally don’t have to be published.
- Commercial use and sales are allowed. **You can’t distribute a modified Robin as closed-source software.** Keep it under GPL version 3 only. Retain required notices and describe and date your changes.
- When sharing a compiled app, provide its complete corresponding source as the license requires. Credit doesn’t imply endorsement by Chez Emily.

## 12. Back up, update or uninstall

### Back up and restore in 1.1.0

1. Right-click the note. Choose **Back Up & Restore… → Back Up Now**, then **Show in Finder**. Copy the file somewhere safe. The original is in `RobinDesktop/Backups/`.
2. To restore, click **Choose Backup…**. Pick a Robin backup or a copy of `deadlines.json` from 1.0.0. Review the new, changed, identical and skipped records. If available, choose whether to restore your columns and date preferences.
3. Matching items use the backup versions. Robin keeps extra items on this Mac unless you explicitly choose to remove them. Click **Restore…** and confirm. Robin first saves a safety copy of your current local data with a name beginning with `Before-Restore-`.

Backups include local items, their repeat rules, individual changes and completion, plus column and date preferences. They exclude external events, accounts and skins. Restoring affects local items only. It can’t bring back deleted calendar events. Files are unencrypted and may contain meeting links. Keep them private.

### Back up the whole folder before updating (including 1.0.0)

1. Click the bird and choose **Open Data Folder**. Leave Finder open. Choose **Quit Robin** and wait for the bird to disappear.
2. In Finder, [press ⌘↑ to go up one folder](https://support.apple.com/en-us/102650). Select the entire `RobinDesktop` folder and press **⌘C**.
3. Somewhere safe outside the app and source folders, create a folder named for today’s date. Open it and press **⌘V**.

Keep the folder private. It can contain links to calendar events and meetings. Preferences are in `local.chezemily.robin`. Calendar accounts and personal music are stored separately.

Inside the folder, `deadlines.json` holds your plans. Later saves keep the previous version in `deadlines.backup.json`.

### Switch versions

Robin 1.1.0 uses the same `~/Library/Application Support/RobinDesktop/` folder as 1.0.0. No import is usually needed. Once you save repeating or lunar rules, older builds may be unable to read the new data. Keep your pre-update copy. Data from early test builds and the personal edition stays separate.

1. Back up and quit the old app. Unzip the new version in an empty folder. Follow Chapter 1 and keep the old app and backup.
2. Open one version at a time. Check **About Robin…**, your plans and your calendar destinations. macOS may ask you to grant access again.
3. Missing records? Quit and keep the originals and backup intact. Avoid adding duplicates or overwriting files.

### Uninstall

Back up and quit. In Finder, drag only `Robin Desktop.app` to the Trash. See [Apple’s removal instructions](https://support.apple.com/en-us/102610).

Local records, preferences and calendar events remain. To revoke calendar access, see Chapter 7.

[License](../LICENSE) · [Copyright and changes](../NOTICE.md) · [Brand guide](../BRAND.md)
