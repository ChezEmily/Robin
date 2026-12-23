# A little guide to Robin

[Home](../README.en.md) · [简体中文](Guide.zh-Hans.md) · [Release notes](ReleaseNotes.en.md)

🐦 Hi, I’m Robin. I’ll be in your Mac’s menu bar, with a little note on your desktop to keep the next few days in sight.

The schedules and accounts shown here are examples. Try **Robin Only** to start. Both columns work offline and keep your plans after a restart. Local items don’t sync to other devices.

## Open Robin for the first time

### Check your Mac

Choose **About This Mac** from the Apple menu at the top left. You’ll need [a Mac with Apple silicon](https://support.apple.com/en-us/116943) running macOS 14 or later. If you see an Intel processor, this edition won’t run on your Mac.

Robin 1.0.0 comes as a source archive without a prebuilt app. Double-click the included helper and your Mac turns those files into an app. **You don’t need to write code or join the Apple Developer Program.** Your Mac signs the app locally. Apple hasn’t notarized it.

### From a ZIP file to your first note

1. **Find your copy.** All you need to start is `Robin-1.0.0-Source.zip`. If you saved it from your browser, look under **Downloads** in the Finder sidebar. Check that you trust the source before opening it.
2. **Double-click the ZIP.** If your browser already unpacked it, skip straight to the `Robin` folder in Finder. Keep `Start Here.html` and `Build Robin.command` there with the other files. Double-click `Start Here.html` to read this guide offline in your browser.
3. **Build Robin.** Double-click `Build Robin.command` in the same folder. Terminal opens and your Mac builds the app. Leave the window open. The `[3/3]` step can take a few minutes. The helper doesn’t require `sudo` or ask for a password.
4. **Wait for Finder.** When you see “Build complete”, Finder selects `Build/Robin Desktop.app`. If Finder doesn’t appear, open the `Build` folder inside `Robin`. Press Return when prompted in Terminal. The helper won’t install or launch the app.
5. **Pick a spot for Robin.** Drag the selected app to Applications or a folder of your own, then double-click to open it. If Finder asks to replace an existing app, cancel and choose an empty folder.

Finder displays the name **Robin Desktop** in English and **知更** in Simplified Chinese. It may hide file extensions such as `.html`, `.command` or `.app`. To check the full name, select the file, press **⌘I** and look under **Name & Extension**.

To read this guide again, open the extracted `Robin` folder and double-click `Start Here.html`. Keep it with the `Docs` folder so the pictures stay in place.

### Save a plan on this Mac

Look for a little robin in your menu bar. Click it to open the menu. Right-clicking or Control-clicking the note opens the same menu. If you’ve hidden the note, click the bird to bring it back.

Fresh installs start in **Robin Only** mode. No calendar permission is needed. Click **+** at the top right of the note and type “Tomorrow 14:00–15:00 Team meeting”. If you’ve connected calendars before, choose **On This Mac** under **Save to**. Check the date and time, then click **Save**.

Robin follows your system language by default. Choose **语言 / Language** or click the globe in settings to switch between English, Simplified Chinese, and **System Default**.

### If something gets in the way

- **Apple Command Line Tools are missing.** Press Return to finish when prompted. Use **⌘ + Space** to find and open Terminal. Press **⌘N** for a new window, type `xcode-select --install`, and press Return. Follow Apple’s installer, then double-click `Build Robin.command` again. You’ll need an internet connection to download the tools. A full Xcode installation is optional. See [Apple’s installation guide](https://developer.apple.com/documentation/xcode/installing-the-command-line-tools/).
- **You see a Swift or SDK error.** Robin needs Apple Swift with support for the language features in this release, plus the macOS 14 SDK or later. Check **System Settings → General → Software Update** for compatible tool updates. Install the updates for Command Line Tools. If you already have Xcode, open it to finish setup, then try again.
- **A file is missing or the folder is read-only.** Use Finder to unzip a fresh copy into a folder where you can save files. Keep the helper with the other files. If you see “The build failed”, check free disk space and tool updates. Remove usernames and personal paths before sharing error messages.
- **macOS can’t verify the developer or check the software.** Pause and confirm the source and integrity of the file with the provider. If you’re unsure, don’t run it. Check [Apple’s guide to opening apps safely](https://support.apple.com/en-us/102445) for your alert. Keep macOS security protections on.
- **macOS says a file is damaged, will harm your Mac, or contains malware.** Stop using that copy and contact the provider. Don’t try to bypass the warning. If your organization restricts software on your Mac, ask your administrator.

## Find a spot for your note

Choose **3 days** at the top. Each row is a day, starting with today. Read across Work and Life for a design review at 2 pm and a run in the park at 5:30.

![Three-day note with Work and Life side by side and controls for days, Week, and adding an item at the top](Images/compact-en.png)

Click **7 days** to spread the week across your desktop. Spot the orange flag for “Send draft” and the pink cake for Grandma. The menu also offers **Expand to 7 Days** and **Collapse to 3 Days**.

![Seven-day note with Work and Life in separate rows, an orange flag for the deadline, and a birthday cake](Images/notes-en.png)

- **Move the note.** Choose **Unlock Position**, drag the month label, and release to lock it in place. The menu also offers **Keep on Top** and **Reset Position**.
- **See more.** Click a number like **+1** to expand the three-day note. In the seven-day view, click a count to see the full day.
- **Tuck the note away.** Click the crossed-out eye at the top right. Click the robin in the menu bar to bring it back.

## Type a plan in one line

1. Click **+** at the top right of the note to start a deadline in Week. You can also click a date to start there, or **+** in an empty cell to pick both day and column.
2. Type “Tomorrow 14:00–15:00 Team meeting” in the new item panel. Give Robin a moment to fill in the details, or click **Extract**.
3. Robin recognizes the time range as an event. Check that “Team meeting” is in Work for tomorrow from 2 to 3 pm, then click **Save**.

![Quick entry in Week with Team meeting in Work from 14:00 to 15:00 tomorrow](Images/quick-entry-en.png)

Use English or Chinese in either interface. Robin recognizes relative dates like “tomorrow”, weekdays, month names, and AM or PM.

| Type this | Look for |
| --- | --- |
| Grant report due tomorrow at 5 pm | A deadline tomorrow at 17:00 |
| 明晚七点半打羽毛球，两小时 | A badminton session tomorrow from 19:30 to 21:30 |

### Paste a meeting notice

Copy one meeting or lecture notice and click **Paste** in a new draft. Robin processes the text on your Mac to extract the title, date, time, location, meeting ID, and link. It recognizes some common English notice formats too.

Check the selected date or duration if the notice omits either. Review recurring plans and ambiguous times individually. If a warning appears, correct the details and select **I’ve checked the details**.

**Meeting links can include passcodes.** When you see **Syncs to calendar**, the new event will include the location, meeting ID, and full link. Anyone who can see the calendar may see that passcode. Check who has access, or choose **On This Mac** under **Save to**.

## Find a free hour in Week

Click **Week** on the note or choose **Open Week…** from the menu. Tea with a friend between the design review and the park run? Double-click an empty slot or drag across a stretch of time to add an event.

![Week with an all-day row at the top and a two-hour gap between Design review and Park run](Images/week-en.png)

- **Look ahead.** Show five to nine consecutive days and filter by column. Swipe sideways or drag a date heading horizontally. Click a heading for that day’s plans. Use **−** and **+** at the bottom to adjust row height.
- **Reschedule.** Click an item to view or edit it. Save or cancel drafts before dragging. Drag a block to move it. Pull the top or bottom of an event to adjust its start or end in 15-minute steps. All-day events move sideways.
- **Changed your mind?** Press **Esc** during a drag to cancel. **Letting go submits the change** and updates the original calendar for a linked item. Birthdays, anniversaries, and read-only events can’t be dragged.

### Pick the right kind of item

| For a plan like this | Choose |
| --- | --- |
| Send a draft by 3:30 | **Deadline** with a single due time. An orange flag marks it in Week. Saving it to a calendar creates a one-minute marker at the due time |
| Go for a run | **Event** with a start and end |
| Spend a few days away | Double-click the all-day row or select **All day** for an event. The end date counts too |
| Remember a special date | **Birthday** or **Anniversary**. These appear in pink in the second column and repeat yearly on the Gregorian calendar. February 29 appears only in leap years |

When you first save a birthday or anniversary to a calendar, the series starts with the next occurrence. **Edits and deletions affect the entire yearly series.** Lunar dates and holiday labels are there for reference. See the [release notes](ReleaseNotes.en.md) for the years covered.

## Find an item and check it off

Open **All Items…** to look beyond the next seven days. Switch between **Pending**, **Ended**, and **Done**. Search by title, column, or imported calendar. Can’t remember when you promised that draft? Try searching for “draft”.

![All Items with tabs for Pending, Ended, and Done, a search field, and a column filter](Images/library-en.png)

Once you’ve sent it, click the circle beside “Send draft” in the note or in **All Items**. To bring it back, click the circle again under **Done**. This works for deadlines and events you create in Robin. Completion stays local to Robin.

### Undo an accidental deletion

To delete an item in Week, save or cancel any draft, select an editable item, and press **Delete** or **Fn + Delete**. For a birthday or anniversary, Robin asks you to confirm deletion of the whole yearly series.

**You have 10 seconds for each deletion.** Click **Undo** at the bottom of Week, or right-click the note and choose **Undo Delete** with the item title. In Week or All Items, press **⌘Z** repeatedly to restore pending deletions, most recent first.

Robin submits each deletion when its timer runs out. Deleting a linked event removes it from its original calendar. If you quit with a deletion pending, Robin waits for it to finish.

## Give each column a name

Right-click the note and choose **Note Columns…**. Try renaming Work to Projects and Life to Personal. Pick a color for each. Your choices appear on the note, in Week, and in All Items.

![The first column is named Projects in lavender, and the second is Personal in mint](Images/columns-en.png)

Leave a name blank for the default in your language. **Reset** restores that column’s name and color. These changes never move items. Custom names stay as you typed them when you switch languages.

## Connect Mac calendars (optional)

You can skip this section if you keep everything on this Mac. To split things up, you could save Work to iCloud while keeping Life local.

**The screenshots and tests use simulated calendars.** We haven’t verified permissions, reading, writing or cross-device sync with real accounts. Saving, dragging or deleting a linked event changes its original calendar. To practice, keep **On This Mac** selected.

### Choose whether to grant access

1. Choose **Connect Mac Calendars…** from the menu. Opening this page doesn’t request permission. You can close it and keep using Robin offline.
2. Check that the calendars you want appear in the Calendar app on your Mac. If one is missing, click **Internet Accounts…** to add the account and turn on Calendars.
3. When you’re ready, click **Connect Mac Calendars** on the page and grant **Full Access** when macOS asks. If you previously declined, click **Open Calendar Privacy Settings**, adjust access, then return to Robin and click **Refresh**.

![The Calendars tab before connecting, with Robin Only above the Connect Mac Calendars and Internet Accounts buttons](Images/connect-en.png)

### Choose where to save and what to see

Both columns still save locally when you first connect, and no calendars are selected for display. To return here, choose **Calendars & Save Locations…** from the menu.

![Sample accounts with Work saved to Projects on iCloud and Life to Weekend on Google. The Family calendar is read-only](Images/calendars-en.png)

- **Where to Save New Items** sets a destination for each column. Here, Work goes to Projects on iCloud and Life goes to Weekend on Google. You can use the same calendar for both columns or choose **On This Mac** for either. Read-only calendars, subscriptions, and the system Birthdays calendar can’t be destinations.
- **Calendars to Show** controls what you see. For instance, you can check Family to see everyone’s plans even if you have read-only access. Turn on **Show invitations from others** if you like. Manual column choices take priority, then title rules, then the default on the right.
- **Save to** lets you make an exception for one new item. By default, Robin follows the draft’s current column, using the settings from when you opened the draft. Check the destination beside the save button before you click.

Unchecking a calendar stops importing its events and later changes. Items you created in Robin and your save destinations stay in place. Robin usually loads the past 30 days, today, the next 90 days, and dates you’re viewing. **All Items** searches only loaded data.

**Renaming, rescheduling, or deleting a linked event updates its original calendar.** Its account handles cross-device sync. Moving an item between columns or changing a default leaves it where you saved it. Local items stay local. Invitations, imported recurring events, and other protected events are read-only in Robin. Manage them in their original calendar.

### Disconnect or resolve a failed save

- **Disconnect** stops calendar access. Robin keeps your display choices, destinations, calendar events, and local records. To add items offline, choose **On This Mac** for the column or a new draft. To revoke system permission, go to **System Settings → Privacy & Security → Calendars**.
- If access changes or a calendar disappears, Robin won’t save elsewhere automatically. Keep the draft open, restore access, and refresh. You can choose another destination for a new item. To update an existing one, restore access to its original calendar.
- If Robin reports that the calendar was updated but the local copy wasn’t, refresh and check the original calendar before adding the item again.

## Choose a background for Week

Open **Week & Note Appearance…**. That little house in the snow is **Winter Cabin**. Click any of the twelve illustrations or choose **Solid blue-gray**. Robin remembers your choice.

![Appearance settings with a solid background, twelve illustrated choices, and the Notes Opacity slider](Images/appearance-en.png)

Try setting **Notes Opacity** to 86% as shown here to let a little of your desktop show through. Click **Reset** to make the note opaque again. Week stays opaque.

## Give Robin a Santa hat

All scheduling features work with the default appearance. The Christmas skin, `Christmas.robinskin`, comes separately. You can import and use the skin offline. There’s no in-app store.

### Import a skin

Click the robin in the menu bar or right-click the note and choose **Skins…**. You can also open the **Skins** tab in settings. Click **Import Skin…** and select `Christmas.robinskin`.

![The Skins tab before import, showing the Import Skin button under Default Appearance](Images/plain-en.png)

The little red hat appears as soon as the import finishes. Robin remembers your choice after a restart. For a dusting of snow, set **Snowfall** to **Light**. You can also choose **Heavy** or **Off**.

![The Christmas skin with a robin in a Santa hat, a string of lights, and nine stickers in the music settings](Images/skins-en.png)

### Pick a tune for the orange cat

The skin contains no music. The stickers start out silent, so you get to pick what the little pianist plays.

1. Under **Ornament Music**, select the orange cat, click **Choose Audio File…**, and pick an audio file downloaded to your Mac.
2. Set **Clicking ornaments** to **Music**. Click the cat at the edge of the window to play up to the first 15 seconds. Click again to stop.
3. Each of the nine stickers can have its own tune. Unassigned stickers stay silent. Keep the files where they are. **Clear Music** removes the assignment for that sticker and leaves your file intact.

### Put a skin away or remove it

Turn off the top switch to restore the default appearance and keep your skin settings. Turn it back on to use the same skin, or choose another under **Installed**.

To uninstall a skin, select it, click **Remove Skin…**, and confirm. Robin clears the installed copy and its settings. Your original skin file, audio files, and events stay intact. If Robin reports a duplicate skin ID, keep the installed skin if you’d like to preserve its settings. See the [skin guide](Skins.md) for details.

**Robin reports an existing file but the skin isn’t listed?** Choose **Open Data Folder** in Robin’s menu, then quit Robin. Open `Skins`. Back up only the named file elsewhere, then move it out of `Skins`. For a link, move only the link itself. Reopen Robin and import the original download. If you’re unsure, keep the existing files and use the default appearance.

## Keyboard shortcuts

| Keys | Action |
| --- | --- |
| ⌘N | Add an item in Week or All Items |
| ⌘← / ⌘→ | Move one day back or forward in Week |
| ⌘T | Return to today in Week |
| ⌘R | Refresh connected calendars in Week |
| Esc | Cancel a drag in progress |
| Delete / Fn + Delete | Delete the selected deadline or event in Week |
| ⌘Z | Undo the latest pending deletion in Week or All Items |

These shortcuts work in the relevant Robin window. While editing text, Delete and **⌘Z** apply to the text.

## Meet Miel

Psst. See that little curl of red fur under the striped awning? Click the robin in your menu bar and choose **About Robin…** to meet Miel, the shop cat at **Chez Emily**.

Miel has two things on the calendar today. Under Work, “Mind the shop.” Under Life, “Squeeze in a nap while minding the shop.” Robin has penciled in both.

![Miel with a neatly curled tail. The version and license are at the bottom of About Robin](Images/about-en.png)

### Want to teach your little bird a new trick?

You’re welcome to download Robin’s source code and make it your own. Maybe you’d like to give Robin a new color palette. If you keep your changes to yourself or use them only within your organization, you generally don’t need to publish them.

**Commercial use and sales are welcome. You can’t sell a modified Robin as closed-source software.** If you distribute a modified version, even for free, keep it under GPLv3, retain the required notices and mark your changes with the date. If you give someone a compiled app, make the complete corresponding source for that version available to them under the license.

Look for **1.0.0 (1)** at the bottom of the window. That’s the version followed by the build number, just above **Copyright © 2026 Chez Emily**. Click **GPL-3.0-only** for the full license and copyright notice. The source archive also includes `LICENSE`, `NOTICE.md` and `BRAND.md`. Keep the required attribution and copyright notices when sharing a copy. We recommend naming the maintainer of your version. Attribution doesn’t imply endorsement by Chez Emily.

## Back up, update or uninstall

### Make a backup first

1. From Robin’s menu, choose **Open Data Folder**. Leave the Finder window open and choose **Quit Robin**. Wait for the bird to disappear from the menu bar.
2. Return to Finder and [press ⌘↑ to go up one folder](https://support.apple.com/en-us/102650). Select `RobinDesktop` and press **⌘C**.
3. In a safe location outside the app and source folders, make an empty folder named for today’s date. Open it and press **⌘V**. Keep your backup private. It may contain meeting links.

Your main file is `deadlines.json` in `~/Library/Application Support/RobinDesktop/`. Later saves keep the previous copy as `deadlines.backup.json`.

Robin stores preferences such as column names, language and audio file locations separately in `local.chezemily.robin`. Copying the data folder leaves out these preferences, your calendar accounts and your audio files. Robin doesn’t add itself to your login items.

### Switch versions

**Robin 1.0.0 keeps its data and preferences separate from early test builds and the personal edition.** It won’t import those records automatically. To keep your old plans safe, open the data folder from the old app and make a separate backup.

1. Back up and quit the version you’re using. Unpack the new ZIP in an empty folder and follow the build steps in Chapter 1. Give each version its own folder and keep your old app and backup.
2. Open only one version at a time. Check **About Robin…**, your local plans and your calendar destinations. If records you expect to see are missing, quit and keep the originals and backup intact. Avoid adding duplicates or overwriting files.

### Uninstall Robin

Back up and quit as described above. Find your copy of `Robin Desktop.app` in Finder and drag just that app to the Trash. See [Apple’s instructions for removing an app](https://support.apple.com/en-us/102610).

Removing the app leaves your local records, preferences, and original calendar events in place. Keep the data folder if you might come back. To revoke calendar access, open **System Settings → Privacy & Security → Calendars**.

[License](../LICENSE) · [Copyright and changes](../NOTICE.md) · [Brand guide](../BRAND.md)
