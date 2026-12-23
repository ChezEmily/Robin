# 知更 · Robin

<img src="Resources/chez-emily-product.png" width="72" alt="Miel, the Chez Emily cat asleep under a green awning">　**Chez Emily**

[简体中文](README.md) · English　|　[New to Robin? Start here](Docs/Guide.en.md) · [Release notes](Docs/ReleaseNotes.en.md)

🐦 Meet Robin, a little bird that perches in your Mac’s menu bar. A desktop note keeps the next few days in sight. Open Week and you can see the spaces in between, too. You’ve got two whole hours between the design review and a run in the park.

## Get started

**Robin 1.0.0 (1)** runs on Macs with Apple silicon and macOS 14 or later. Your Mac builds the app from one ZIP file. You don’t need coding experience, a full Xcode installation, or an Apple Developer Program membership.

1. Check that `Robin-1.0.0-Source.zip` came from a trusted source. Double-click to unpack it and open the `Robin` folder.
2. Double-click `Start Here.html` to read the [illustrated guide](Docs/Guide.en.md) offline in your browser. When you’re ready, double-click `Build Robin.command` in the same folder. Leave Terminal open until the build finishes.
3. Finder selects `Build/Robin Desktop.app`. Drag **Robin Desktop** to Applications or a folder of your own, then double-click to open it. If Finder asks to replace an app, cancel and choose an empty folder.

The ZIP contains source code and a build helper. There’s no prebuilt app. Your Mac signs the app locally, and Apple hasn’t notarized it. If you need Apple’s Command Line Tools or see a macOS security alert, start with the [first chapter of the guide](Docs/Guide.en.md).

![Sample week with a design review ending at 3:30 pm, a park run at 5:30, and Grandma’s birthday](Docs/Images/week-en.png)

Both columns save to this Mac by default. You can start without an account or calendar access. Click **+** at the top right of the note and type “Tomorrow 14:00–15:00 Team meeting”. Check the date and time, then click **Save**.

## A week at a glance

Short on desk space? Choose **3 days** for a compact vertical note. Switch to **7 days** to see the weekend too. Look for the orange flag beside the draft deadline and a little pink cake for Grandma.

![A sample seven-day note with Work and Life in separate rows and today on the left](Docs/Images/notes-en.png)

Click the robin in the menu bar or right-click the note to open the menu. Robin follows your system language by default. Switch languages under **语言 / Language**.

- Choose **Open Week…** to see five to nine consecutive days, filter by column, or drag an event to reschedule it.
- Under **Note Columns…**, give Work and Life names and colors of your own.
- Use **Connect Mac Calendars…** to save work events to a writable calendar while keeping personal plans local. Choose calendars to display separately. Changing a default leaves existing items in place. Saving, rescheduling, or deleting a calendar event changes the original calendar.

## A change of scenery

Pick a pine forest, a sailboat, or a snowy cabin under **Week & Note Appearance…**. There are twelve illustrations plus a solid blue-gray background.

For a robin in a Santa hat, get the optional Christmas skin (`Christmas.robinskin`) separately and choose **Skins… → Import Skin…**. It works offline. Stickers start out silent. Pick a tune from your Mac for the little orange cat at the piano and turn on music to hear it play. See the [skin guide](Docs/Skins.md).

The [illustrated guide](Docs/Guide.en.md) walks you through quick entry, undoing deletions, calendar permissions, skins, and local backups. See the [release notes](Docs/ReleaseNotes.en.md) for known limitations and test coverage.

## Build and test from Terminal

You can skip this section for everyday use. To build or test manually, run these commands from the source root. Building requires no third-party downloads. Packaging and release checks also require Python 3.9 or later.

| Command | Purpose |
| --- | --- |
| `./build.sh` | Build the locally signed app and verify its signature without installing or launching it |
| `./verify.sh -j 4` | Run regression tests with temporary data, isolated preferences, simulated calendars, and muted synthetic audio |
| `python3 Tools/package.py` | Package the source files and write the ZIP and SHA-256 checksum to `Build/Release/` |
| `./Tools/check-release.sh` | Extract the source in a fresh directory, repack it, compare archives, rebuild, and run checks |

Window tests briefly take focus and simulate keystrokes and clicks. Leave the desktop free while they run. Tests don’t request calendar access. Reads, writes, and cross-device sync with real accounts remain unverified.

## License and credits

Copyright © 2026 Chez Emily

Robin uses the **GNU General Public License, version 3 only** (`GPL-3.0-only`). You may use and modify it commercially and charge for copies. If you share or sell a modified version, keep it under GPLv3, retain the required copyright, attribution and license notices, and describe and date your changes. If you distribute a compiled app, make the complete corresponding source available to recipients under the license.

If you make your own version, we recommend naming its maintainer. Attribution doesn’t imply endorsement by Chez Emily. See the [brand guide](BRAND.md), [license](LICENSE) and [copyright and change notice](NOTICE.md). The app’s **License & Copyright…** menu item also opens the license and copyright information.
