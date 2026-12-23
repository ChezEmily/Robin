// SPDX-License-Identifier: GPL-3.0-only
import Foundation

@main
struct StoreTests {
    @MainActor static func main() throws {
        let fm = FileManager.default
        precondition(DeadlineStore.supportFolderName == "RobinDesktop")
        let temp = fm.temporaryDirectory.appendingPathComponent("RobinStoreTests-\(UUID())", isDirectory: true)
        try fm.createDirectory(at: temp, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: temp) }
        let directory = temp.appendingPathComponent("normal")
        let store = try DeadlineStore(directory: directory)
        let backup = directory.appendingPathComponent("deadlines.backup.json")
        precondition(store.items.isEmpty)

        var first = DeadlineItem(title: "提交会议摘要", due: Date(timeIntervalSince1970: 1_800_000_000))
        let second = DeadlineItem(title: "核对论文图表", due: first.due.addingTimeInterval(60))
        try store.save([first, second])
        let initial = try Data(contentsOf: store.fileURL)
        let stale = try DeadlineStore(directory: directory)
        precondition(stale.items == [first, second])
        precondition(stale.items[1].due.timeIntervalSince(stale.items[0].due) == 60)

        let lock = open(directory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        precondition(lock >= 0 && flock(lock, LOCK_EX | LOCK_NB) == 0)
        expectError { try store.save([]) }
        close(lock)
        precondition(store.items == [first, second])

        first.title = "提交修改后的摘要"
        first.due.addTimeInterval(13 * 60)
        try store.save([first, second])
        let previous = try Data(contentsOf: backup)
        precondition(previous == initial)
        let edited = try DeadlineStore(directory: directory)
        precondition(edited.items == [first, second])
        try edited.verifyCurrentSnapshot()
        expectError { try stale.verifyCurrentSnapshot() }
        expectError { try stale.save([]) }
        precondition(stale.items != store.items)

        first.completedAt = Date()
        try store.save([first, second])
        let completed = try DeadlineStore(directory: directory)
        precondition(completed.items == [first, second])
        try store.save([second])
        let deleted = try DeadlineStore(directory: directory)
        precondition(deleted.items == [second])
        let valid = try Data(contentsOf: store.fileURL)
        expectError { try store.save([second, second]) }
        let unchanged = try Data(contentsOf: store.fileURL)
        precondition(unchanged == valid && store.items == [second])

        var doc = try JSONSerialization.jsonObject(with: valid) as! [String: Any]
        let entries = doc["items"] as! [Any]
        doc["items"] = entries + entries
        try JSONSerialization.data(withJSONObject: doc).write(to: store.fileURL, options: .atomic)
        expectError { _ = try DeadlineStore(directory: directory) }

        let broken = Data("bad json".utf8)
        try broken.write(to: store.fileURL, options: .atomic)
        expectError { _ = try DeadlineStore(directory: directory) }
        expectError { try store.save([]) }
        let stillBroken = try Data(contentsOf: store.fileURL)
        precondition(stillBroken == broken && store.items == [second])
        try fm.removeItem(at: store.fileURL)
        expectError { _ = try DeadlineStore(directory: directory) }

        let blocked = temp.appendingPathComponent("blocked")
        let failing = try DeadlineStore(directory: blocked)
        try failing.save([second])
        try fm.createDirectory(at: blocked.appendingPathComponent("deadlines.backup.json"),
                               withIntermediateDirectories: false)
        expectError { try failing.save([]) }
        let original = try DeadlineStore(directory: blocked)
        precondition(failing.items == [second] && original.items == [second])
        expectError { _ = try DeadlineStore(directory: original.fileURL) }
        let migration = temp.appendingPathComponent("migration")
        try fm.createDirectory(at:migration, withIntermediateDirectories:true)
        let oldFile = migration.appendingPathComponent("deadlines.json")
        let legacy = Data(#"{"version":1,"items":[{"id":"00000000-0000-4000-8000-000000000001","title":"旧截止事项","due":817000000}]}"#.utf8)
        try legacy.write(to:oldFile)
        let mixed = try DeadlineStore(directory:migration)
        precondition(mixed.items.count == 1 && !mixed.items[0].isPlan && mixed.items[0].title == "旧截止事项")
        precondition(mixed.items[0].area == .work && mixed.items[0].isLocal)
        precondition(mixed.items[0].special == nil && mixed.items[0].targetID == nil && mixed.items[0].syncIssue == nil)
        precondition(mixed.items[0].meeting == nil && mixed.items[0].shareMeeting == nil)
        let start = Date(timeIntervalSinceReferenceDate:817300000)
        let trip = DeadlineItem(title:"跨日",due:start,end:start.addingTimeInterval(90000))
        try mixed.save(mixed.items + [trip])
        let again = try DeadlineStore(directory:migration)
        precondition(again.items.count == 2 && again.items.last == trip)
        let saved = try Data(contentsOf: migration.appendingPathComponent("deadlines.backup.json"))
        precondition(saved == legacy)
        expectError { try mixed.save([DeadlineItem(title:"无效",due:start,end:start)]) }
        expectError { try mixed.save([DeadlineItem(title:"外部",due:start,end:start.addingTimeInterval(900),source:"Google")]) }
        let unaffected = try DeadlineStore(directory:migration)
        precondition(unaffected.items == again.items)
        try testMeetingDetails(directory: temp.appendingPathComponent("meeting"))
        try testAnnualDays(directory: temp.appendingPathComponent("annual"))
        try testOrigins(directory: temp.appendingPathComponent("origins"))
        try testColumnPreferences(directory: temp.appendingPathComponent("columns"))
        print("PASS — previous format, overnight plans, start/end validation and isolation")
        print("PASS — add, one-minute spacing, edit, complete, delete, backup, conflict, duplicate IDs, corruption and I/O failures")
    }

    static func testOrigins(directory: URL) throws {
        let start = Date(timeIntervalSinceReferenceDate: 817300000)
        let end = start.addingTimeInterval(3600)
        var plan = DeadlineItem(title: "Team meeting", due: start, end: end)
        plan.meeting = MeetingDetails(location: "Room 3")
        plan.shareMeeting = false
        plan.completedAt = end
        var linked = DeadlineItem(title: "Dentist", due: start, end: end)
        linked.calendarLink = MemoCalendarLink(calendarID: "c", eventID: "e", lastTitle: linked.title,
            lastStart: start, lastEnd: end, lastAllDay: false)
        linked.syncEnabled = false

        // Even one surviving calendar field can disqualify a record from local saving.
        let markers: [(inout DeadlineItem) -> Void] = [
            { $0.syncEnabled = true }, { $0.targetID = "c" }, { $0.syncIssue = "unavailable" },
            { $0.calendarRemoved = false }, { $0.calendarRemoved = true }, { $0.shareMeeting = true },
            { $0.calendarLink = linked.calendarLink; $0.calendarLink?.eventID = "" },
            { $0.calendarLink = linked.calendarLink; $0.calendarLink?.calendarID = "" },
            { $0.calendarLink = linked.calendarLink; $0.targetID = "other" }
        ]
        let unresolved = markers.map { apply in
            var row = DeadlineItem(title: "Review", due: start)
            apply(&row)
            return row
        }
        let store = try DeadlineStore(directory: directory)
        try store.save([plan, linked] + unresolved)
        var imported = linked
        imported.source = "Calendar"
        precondition(imported.origin == .external)
        expectError { try store.save([imported]) }
        let reopened = try DeadlineStore(directory: directory)
        precondition(reopened.items == [plan, linked] + unresolved)
        precondition(reopened.items[0].isLocal && reopened.items[1].origin == .linked)
        precondition(reopened.items.dropFirst(2).allSatisfy { $0.origin == .unresolved })
        print("PASS local plans, legacy links, incomplete links and imported events stay distinct after restart")
    }

    @MainActor static func testColumnPreferences(directory: URL) throws {
        let suite = "local.chezemily.robin.test.columns.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        let empty = UserDefaults(suiteName: suite + ".empty")!
        defer {
            defaults.removePersistentDomain(forName: suite)
            empty.removePersistentDomain(forName: suite + ".empty")
        }
        AppLanguage.load(from: defaults)
        precondition(AppLanguage.current == .system)
        AppLanguage.select(.english, defaults: defaults)
        ColumnPreferences.load(from: defaults)
        precondition(ItemArea.allCases.map(\.displayName) == ["Work", "Life"])
        precondition(ItemArea.allCases.map(ColumnPreferences.color(for:)) == [.blue, .mint])
        let store = try DeadlineStore(directory: directory)
        var row = DeadlineItem(title: "Team sync", due: Date(timeIntervalSince1970: 1_800_000_000))
        row.manualArea = .life
        try store.save([row])
        let before = try Data(contentsOf: store.fileURL)

        ColumnPreferences.setName("  Design\nStudio  ", for: .work, defaults: defaults)
        ColumnPreferences.setColor(.plum, for: .work, defaults: defaults)
        ColumnPreferences.setColor(.lemon, for: .life, defaults: defaults)
        // Even a custom name matching a default is a literal, never a localization key.
        ColumnPreferences.setName("Life", for: .life, defaults: defaults)
        AppLanguage.select(.chinese, defaults: defaults)
        ColumnPreferences.load(from: empty)
        precondition(ItemArea.allCases.map(\.displayName) == ["工作", "生活"])
        ColumnPreferences.load(from: UserDefaults(suiteName: suite)!)
        precondition(ItemArea.allCases.map(\.displayName) == ["Design Studio", "Life"])
        precondition(ItemArea.allCases.map(ColumnPreferences.color(for:)) == [.plum, .lemon])
        let reopened = try DeadlineStore(directory: directory)
        let after = try Data(contentsOf: reopened.fileURL)
        precondition(before == after && reopened.items == [row] && reopened.items[0].area == .life)
        ColumnPreferences.reset(.work, defaults: defaults)
        ColumnPreferences.setName(" \n\t", for: .life, defaults: defaults)
        ColumnPreferences.load(from: defaults)
        precondition(ItemArea.allCases.map(\.displayName) == ["工作", "生活"])
        precondition(ItemArea.allCases.map(ColumnPreferences.color(for:)) == [.blue, .lemon])
        AppLanguage.select(.english, defaults: defaults)
        ColumnPreferences.reset(.life, defaults: defaults)
        ColumnPreferences.load(from: defaults)
        precondition(ItemArea.allCases.map(\.displayName) == ["Work", "Life"])
        precondition(ItemArea.allCases.map(ColumnPreferences.color(for:)) == [.blue, .mint])
        print("PASS per-column names and colors, language changes, preference isolation and localized reset")
    }

    static func testMeetingDetails(directory: URL) throws {
        precondition(MeetingDetails().isEmpty)
        precondition(MeetingDetails(location: " \n", meetingURL: "\t").isEmpty)
        let meeting = MeetingDetails(location: "学术报告厅", platform: "Zoom",
                                     meetingID: "00000000004", meetingURL: "https://zoom.us/j/00000000004")
        precondition(!meeting.isEmpty)
        let start = Date(timeIntervalSinceReferenceDate: 817300000)
        var plan = DeadlineItem(title: "读书会", due: start, end: start.addingTimeInterval(3600))
        plan.meeting = meeting
        var online = DeadlineItem(title: "课题讨论", due: start, end: start.addingTimeInterval(5400))
        online.meeting = MeetingDetails(platform: "腾讯会议", meetingID: "000000001")
        online.shareMeeting = true
        online.syncEnabled = true
        online.targetID = "work"
        let store = try DeadlineStore(directory: directory)
        try store.save([plan, online])
        let reloaded = try DeadlineStore(directory: directory)
        precondition(reloaded.items == [plan, online])
        precondition(reloaded.items[0].meeting == meeting && reloaded.items[0].shareMeeting == nil)
        precondition(reloaded.items[1].shareMeeting == true && reloaded.items[1].meeting?.meetingID == "000000001")
        var moved = online
        moved.manualArea = .life
        precondition(moved.onlyChangesClassification(from: online))
        print("PASS meeting details and per-item sharing choices survive restart")
    }

    static func testAnnualDays(directory: URL) throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
            calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
        }
        let store = try DeadlineStore(directory: directory)
        var birthday = DeadlineItem(title: "朋友", due: date(2004, 2, 29), end: date(2004, 3, 1), allDay: true)
        birthday.special = .birthday
        birthday.area = .work
        precondition(birthday.area == .life)
        precondition(birthday.occurrence(onOrAfter: date(1999, 1, 1)) == birthday)
        let today = birthday.occurrence(onOrAfter: date(2028, 2, 29, 22))
        precondition(today.id == birthday.id && today.due == date(2028, 2, 29) && today.end == date(2028, 3, 1))
        precondition(birthday.occurrence(onOrAfter: date(2029, 2, 28)).due == date(2032, 2, 29))
        precondition(birthday.occurrence(onOrAfter: date(2096, 3, 1)).due == date(2104, 2, 29))
        precondition(birthday.due == date(2004, 2, 29))
        var anniversary = DeadlineItem(title: "纪念日", due: date(2025, 12, 31), end: date(2026, 1, 1), allDay: true)
        anniversary.special = .anniversary
        anniversary.syncEnabled = true
        anniversary.targetID = "home"
        anniversary.syncIssue = "待重试"
        anniversary.calendarLink = MemoCalendarLink(calendarID: "home", eventID: "event",
            externalID: "uid", lastTitle: anniversary.title, lastStart: anniversary.due,
            lastEnd: anniversary.end!, lastAllDay: true, lastSpecial: .anniversary)
        let projected = anniversary.occurrence(onOrAfter: date(2026, 1, 1))
        precondition(projected.due == date(2026, 12, 31) && projected.end == date(2027, 1, 1))
        precondition(projected.linked && projected.calendarLink == anniversary.calendarLink)
        var visit = DeadlineItem(title: "散步", due: date(2024, 8, 1, 18), end: date(2024, 8, 1, 19))
        visit.area = .life
        precondition(visit.occurrence(onOrAfter: date(2035, 1, 1)) == visit)
        try store.save([birthday, anniversary, visit])
        let reloaded = try DeadlineStore(directory: directory)
        precondition(reloaded.items == [birthday, anniversary, visit])
        precondition(reloaded.items[1].linked && reloaded.items[1].syncEnabled && reloaded.items[2].area == .life)
        var invalid = birthday
        invalid.allDay = false
        expectError { try store.save([invalid]) }
        invalid.allDay = true
        invalid.end = date(2004, 3, 2)
        expectError { try store.save([invalid]) }
        invalid.end = nil
        expectError { try store.save([invalid]) }
        invalid = anniversary
        invalid.source = "Google"
        precondition(invalid.occurrence(onOrAfter: date(2030, 1, 1)) == invalid)
        expectError { try store.save([invalid]) }
        let unaffected = try DeadlineStore(directory: directory)
        precondition(unaffected.items == reloaded.items)
        print("PASS — annual days, leap years, calendar links, legacy opt-out and validation")
    }

    static func expectError(_ action: () throws -> Void) {
        do {
            try action()
            fatalError("Expected the operation to fail")
        } catch {
            print("Expected failure:", error.localizedDescription.components(separatedBy: "\n")[0])
        }
    }
}
