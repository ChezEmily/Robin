// SPDX-License-Identifier: GPL-3.0-only
import AppKit

/// Exercise the signed executable, including .app resources and normal AppKit
/// startup/shutdown. A check cannot select a data path or construct a reader.
@MainActor
enum IsolatedCheck {
    static func launch(_ app: NSApplication, arguments: [String]) {
        guard arguments.count == 4, ["write", "read"].contains(arguments[2]),
              let token = UUID(uuidString: arguments[3]) else { exit(64) }
        let writing = arguments[2] == "write"
        let suite = "local.chezemily.robin.test.bundle." + token.uuidString
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        let manager = FileManager.default
        if writing {
            do {
                try manager.createDirectory(at: directory, withIntermediateDirectories: false,
                                            attributes: [.posixPermissions: 0o700])
            } catch { exit(73) }
        } else {
            guard let values = try? directory.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey]),
                  values.isDirectory == true, values.isSymbolicLink != true,
                  manager.fileExists(atPath: directory.appendingPathComponent("deadlines.json").path)
            else { exit(66) }
        }
        let defaults = UserDefaults(suiteName: suite)!
        let access = CalendarAccess(defaults: defaults)
        let model = MemoApp(directory: directory, defaults: defaults, calendarAccess: access)
        app.delegate = model
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) {
            precondition(Bundle.main.executableURL?.lastPathComponent == "RobinDesktop")
            if Bundle.main.object(forInfoDictionaryKey: "RobinDistribution") as? Bool == true {
                precondition(Bundle.main.bundleIdentifier != "local.chezemily.robin")
                precondition(Bundle.main.bundleIdentifier == DeadlineStore.supportFolderName)
                precondition(DeadlineStore.supportFolderName != "RobinDesktop")
            } else {
                precondition(Bundle.main.bundleIdentifier == "local.chezemily.robin")
                precondition(DeadlineStore.supportFolderName == "RobinDesktop")
            }
            precondition(model.desktop.window.isVisible && access.localOnly && access.choices.isEmpty)
            precondition(WeekBackground.cabin.decode(thumbnail: true) != nil)
            precondition(!model.appearance.skins.enabled && model.appearance.skins.packs.isEmpty)
            precondition(!manager.fileExists(atPath: Bundle.main.resourceURL!.appendingPathComponent("Christmas").path))
            for relative in ["LICENSE", "NOTICE.md", "BRAND.md", "AppIcon.icns"] {
                precondition(manager.fileExists(atPath: Bundle.main.resourceURL!.appendingPathComponent(relative).path))
            }
            precondition(StudioAbout.mark?.isValid == true)
            let menu = model.statusMenu()
            menu.performActionForItem(at: menu.indexOfItem(withTitle: L("关于知更…", "About Robin…")))
            let about = app.windows.first { $0.isVisible && $0.title == L("关于知更", "About Robin") }!
            about.close()
            precondition(access.localOnly && !about.isVisible)
            let due = Date(timeIntervalSince1970: 1_900_000_000)
            if writing {
                precondition(model.store.items.isEmpty)
                let item = DeadlineItem(title: "Sample · Sketch", due: due)
                precondition(model.save(item))
                var change = item
                change.title = "Sample · Review"
                precondition(model.save(change))
                model.toggle(change)
            }
            let items = model.store.items
            precondition(items.count == 1 && items[0].isLocal && items[0].completedAt != nil)
            precondition(items[0].title == "Sample · Review" && items[0].due == due)
            precondition(defaults.object(forKey: "calendars.status") == nil)
            model.handle(.week)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) {
                precondition(app.windows.contains { $0.isVisible && $0 !== model.desktop.window && $0.frame.width > 700 })
                precondition(access.localOnly)
                defaults.removePersistentDomain(forName: suite)
                print(writing ? "PASS signed app startup, resources, local creation, edit and completion"
                              : "PASS signed app relaunch and exact local restore without a calendar reader")
                app.terminate(nil)
            }
        }
        withExtendedLifetime(model) { app.run() }
    }
}
