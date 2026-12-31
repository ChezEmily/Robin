# 知更 · Robin

<img src="Resources/chez-emily-product.png" width="72" alt="Miel the cat asleep under a green awning">　**Chez Emily**

[简体中文](README.md) · English　|　[Illustrated guide](Docs/Guide.en.md) · [Release notes](Docs/ReleaseNotes.en.md)

🐦 Robin keeps Work and Life side by side on a small Mac desktop note. Meeting a friend for tea? Open Week to find a free afternoon.

## Which file do I need?

Download [`Robin-1.1.0-Source.zip`](https://github.com/ChezEmily/Robin/releases/download/v1.1.0/Robin-1.1.0-Source.zip). The helper inside builds the app on your Mac.

**Updating from 1.0.0?** Follow [chapter 12](Docs/Guide.en.md) to quit Robin and back up the whole `RobinDesktop` folder first. Robin 1.1.0 reuses your data and calendar settings.

You don’t need to write code, install the full Xcode app or pay for a developer membership.

At the top left of your screen, choose **Apple menu → About This Mac**. You’ll need **Apple silicon** and **macOS 14 or later**.

1. Check that you trust the source. Double-click the ZIP and open the `Robin` folder.
2. Double-click `Start Here.html` to read the illustrated guide offline.
3. Double-click `Build Robin.command` in the same folder. Leave Terminal open for a few minutes.
4. When the app is ready, Finder selects `Robin Desktop.app` in the `Build` folder.
5. Drag the app to Applications, then double-click to open it. If asked to replace an app, cancel and choose an empty folder.

Your Mac signs the app locally. Apple hasn’t notarized it. If you see a security alert or need Command Line Tools, read [chapter 1](Docs/Guide.en.md) first.

## Add your first plan

Both columns save on this Mac by default. You can start without an account or calendar access.

1. Click **+** at the top right of the note. Type “Tomorrow 14:00–15:00 Team meeting”.
2. Check that the meeting is set for tomorrow, 14:00–15:00. Click **Save**.

Choose **3 days** for a compact note or **7 days** for a wider view. Look for flags by deadlines and little cakes by birthdays.

![Sample seven-day note with today on the left and a row each for Work and Life](Docs/Images/notes-en.png)

Click **Week**. In this example, there’s a two-hour gap before the park run. Drag an event to move it or its top or bottom edge to resize it.

![Sample week with a design review ending at 3:30 pm and a park run at 5:30 pm](Docs/Images/week-en.png)

## A meeting every week?

Choose **New → Examples** or type “Every Wednesday 2–4 PM Team meeting for 8 weeks”. Open **Repeat** to check the dates before saving. For a one-time change, drag the block and choose **This Event Only**. You can also change **This and Future Events** or the **Entire Series**.

Try “Every Friday 5 PM submit report” for a repeating deadline or “Lunar 8/15 Mom’s birthday” to preview the next Gregorian date. For a lunar birthday in an external calendar, Robin adds the next five dates as separate one-day events and replenishes them while running and connected.

## Make it yours

Click the bird in the menu bar or right-click the note.

- **Note Columns…** lets you rename and recolor columns and assign items by keyword.
- **Dates & Holidays…** lets you show lunar dates, festivals, solar terms and days off in each view.
- **Back Up & Restore…** saves local items, columns and date preferences. Preview changes before restoring. Backups are unencrypted and exclude external calendar events.
- **Week & Note Appearance…** offers a solid background and 12 illustrations.
- **语言 / Language** lets you choose Simplified Chinese, English or the system language.
- Fancy a Santa hat? Download [`Christmas.robinskin`](https://github.com/ChezEmily/Robin/releases/download/v1.0.0/Christmas.robinskin) separately. Choose **Skins… → Import Skin…** and select the file. [Skin guide](Docs/Skins.md)

## Do I need to connect a calendar?

You can keep everything on this Mac. Want to save Work to iCloud and keep Life local?

Right-click the note and choose **Connect Mac Calendars…**. Click **Connect Mac Calendars** in the window, grant access and choose where each column saves.

**Saving, moving or deleting a linked event changes the original calendar.** Settings shows when Robin last read Mac Calendar. Your calendar provider handles sync between devices. This release was tested with simulated accounts. Try a separate test calendar first. See [chapter 7](Docs/Guide.en.md).

## Can I change the code?

Yes. **GPL-3.0-only** also allows commercial use and paid distribution.

- Share or sell modified versions under GPLv3. Keep the required copyright, attribution and license notices. Describe and date your changes.
- If you distribute a compiled app, provide recipients with the complete corresponding source as the license requires.

We suggest naming the person who maintains your version. Attribution doesn’t imply endorsement by Chez Emily.

Copyright © 2026 Chez Emily · [License](LICENSE) · [Copyright and changes](NOTICE.md) · [Brand guide](BRAND.md)

<details>
<summary>For developers · Build and test in Terminal</summary>

Run these commands in the extracted `Robin` folder. Building requires no third-party downloads. Packaging and release checks require Python 3.9 or later.

| Command | Purpose |
| --- | --- |
| `./build.sh` | Build and verify the local signature without installing or launching |
| `./verify.sh -j 4` | Test with temporary data, isolated preferences, simulated calendars and muted synthetic audio |
| `python3 Tools/package.py` | Write the source ZIP and SHA-256 checksum to `Build/Release/` |
| `./Tools/check-release.sh` | Extract, repack, compare, build and test in a fresh directory |

Window tests simulate keystrokes and clicks. Keep your Mac unlocked and leave the keyboard and mouse free. Tests don’t request calendar access.

</details>
