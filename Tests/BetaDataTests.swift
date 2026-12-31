// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// All storage and preferences are isolated. Never opens a calendar store.
@main @MainActor struct BetaDataTests {
    private static let calendar = Calendar(identifier: .gregorian)
    private static func date(_ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2027, month: month, day: day, hour: hour))!
    }
    private static func rejects(_ expected: LocalBackup.Issue? = nil, line: UInt = #line,
                                _ attempt: () throws -> Void) {
        do {
            try attempt()
            preconditionFailure("Unexpectedly accepted data at line \(line)")
        } catch {
            if let expected {
                precondition((error as? LocalBackup.Issue) == expected, "Wrong error at line \(line)")
            }
        }
    }

    private static func rules(_ defaults: UserDefaults) throws {
        ColumnRules.load(defaults)
        ColumnPreferences.load(from: defaults)
        let words = ColumnRules.split(" 跑步，R&D、r&d；CS101\n跑步,ＣＳ１０１;; ")
        precondition(words == ["跑步", "R&D", "CS101"])
        let rules = ColumnRules(first: words, second: ["跑步课", "组会", "C++"])
        precondition(rules.issue == nil)
        var item = DeadlineItem(title: "跑步", due: date(1,4))
        item.fallbackArea = .life
        precondition(item.area == .life)
        rules.save(defaults)
        precondition(item.area == .work && item.suggestedArea == .work)
        item.manualArea = .life
        precondition(item.area == .life && item.suggestedArea == .work)
        item.manualArea = nil
        item.title = "上午跑步课"
        precondition(item.area == .life) // longer keyword first
        item.title = "组会"
        precondition(item.area == .life && EventClassification.forTitle(item.title).suggestedArea == .work)
        item.title = "通勤"
        item.fallbackArea = .work
        precondition(item.area == .life)
        item.title = "Unknown"
        precondition(item.area == .work)
        precondition(ColumnRules.match("ＣＳ１０１实验") == .work)
        precondition(ColumnRules.match("abcCS101") == nil)
        precondition(ColumnRules.match("C++ exam") == .life && ColumnRules.match("CCCC") == nil)
        precondition(ColumnRules.match("R&D: notes") == .work)
        ColumnPreferences.setName("  Research  ", for: .work, defaults: defaults)
        ColumnPreferences.setColor(.lavender, for: .work, defaults: defaults)
        ColumnPreferences.setName("Teaching", for: .life, defaults: defaults)
        precondition(ItemArea.work.displayName == "Research" && ItemArea.work.columnID == "work")
        precondition(ColumnRules.match("跑步") == .work)
        for bad in [
            ColumnRules(first: ["lab"], second: ["ＬＡＢ"]),
            ColumnRules(first: [String(repeating: "x", count: 65)]),
            ColumnRules(second: ["  "]),
            ColumnRules(first: (0...100).map { "term\($0)" })
        ] {
            precondition(bad.issue != nil)
            bad.save(defaults)
            precondition(ColumnRules.current == rules)
        }
        ColumnRules.load(defaults)
        precondition(ColumnRules.current == rules)
        print("PASS custom keyword boundaries, normalization, validation, precedence and independent column names")
    }

    private static func dates(_ defaults: UserDefaults) {
        let summer = date(8,8,12)
        let holiday = date(1,1,12)
        let work = date(2,14,12)
        let none = DateOptions(lunar: false, festivals: false, terms: false, holidays: false, shifts: false)
        for bit in 0..<32 {
            let value = DateOptions(lunar: bit & 1 != 0, festivals: bit & 2 != 0, terms: bit & 4 != 0,
                                    holidays: bit & 8 != 0, shifts: bit & 16 != 0)
            let overlap = ChineseDay(summer, timeZone: calendar.timeZone, options: value)
            let jan = ChineseDay(holiday, timeZone: calendar.timeZone, options: value)
            let feb = ChineseDay(work, timeZone: calendar.timeZone, options: value)
            precondition(!overlap.lunar.isEmpty == value.lunar)
            precondition(overlap.detail.contains("七夕") == value.festivals)
            precondition((overlap.solarTerm == "立秋") == value.terms)
            precondition((jan.holiday == "元旦") == value.holidays)
            precondition(jan.isRest == value.shifts && feb.isWork == value.shifts)
        }
        let surfaces: [DateOptions.Surface] = [.note,.week,.month]
        for bit in 0..<8 {
            let value = DateOptions(note: bit & 1 != 0, week: bit & 2 != 0, month: bit & 4 != 0)
            value.save(defaults)
            DateOptions.load(defaults)
            precondition(DateOptions.current == value)
            for (index, surface) in surfaces.enumerated() {
                let on = bit & (1 << index) != 0
                precondition(value.forSurface(surface) == (on ? value : none))
                let day = ChineseDay(summer, on: surface)
                precondition(day.hasOccasion == on && !day.detail.isEmpty == on)
                precondition(!ChineseDay(holiday, on: surface).shiftLabel.isEmpty == on)
            }
        }
        defaults.set(Data([0xff,0x00]), forKey: DateOptions.key)
        DateOptions.load(defaults)
        precondition(DateOptions.current == DateOptions())
        DateOptions(lunar: false, terms: false, month: false).save(defaults)
        print("PASS all 32 date-category combinations and all 8 note, week and mini-month visibility combinations")
    }

    private static func linkedItem() -> DeadlineItem {
        var row = DeadlineItem(title: "Linked only", due: date(1,12,12), end: date(1,12,13))
        row.targetID = "calendar-placeholder"
        row.syncEnabled = true
        row.manualArea = .life
        row.completedAt = date(1,12,15)
        row.calendarLink = MemoCalendarLink(calendarID: row.targetID!, eventID: "event-placeholder",
            externalID: "external-placeholder", lastTitle: row.title, lastStart: row.due,
            lastEnd: row.end!, lastAllDay: false, lastSpecial: nil)
        return row
    }

    private static func series() throws -> DeadlineItem {
        var master = DeadlineItem(title: "Weekly lab", due: date(1,4,9), end: date(1,4,11))
        master.localSeriesTimeZone = calendar.timeZone.identifier
        master.repeatRule = RepeatRule(frequency: .weekly, weekdays: [2,4], count: 8)
        master.meeting = MeetingDetails(location: "Test room")
        let jan = DateInterval(start: date(1,1), end: date(2,1))
        let rows = LocalSeries.visible([master], windows: [jan])
        let completed = try LocalSeries.toggle([master], item: rows[0])
        var change = rows[1]
        change.title = "Lab rescheduled"
        change.due = date(1,7,15)
        change.end = date(1,7,16)
        let edited = try LocalSeries.changing(completed, original: rows[1], changes: change, scope: .occurrence)
        let removed = try LocalSeries.changing(edited, original: rows[2], changes: nil, scope: .occurrence)
        precondition(removed.count == 1 && removed[0].repeatExceptions?.count == 3)
        return removed[0]
    }

    private struct LegacyFile: Codable {
        let version: Int
        let items: [DeadlineItem]
    }

    private static func backups(_ defaults: UserDefaults, directory: URL) throws {
        let fm = FileManager.default
        let old = DeadlineItem(title: "Legacy", due: date(1,3,10))
        let linked = linkedItem()
        let legacy = try JSONEncoder().encode(LegacyFile(version: 1, items: [old, linked]))
        let db = directory.appendingPathComponent("deadlines.json")
        try legacy.write(to: db)
        let store = try DeadlineStore(directory: directory)
        precondition(store.items == [old, linked])
        let migration = try LocalBackup.preview(legacy, against: [])
        precondition(migration.items == [old] && migration.ignored == 1 && migration.preferences == nil)
        let local = try series()
        var lunar = DeadlineItem(title: "Birthday", due: date(9,15), end: date(9,16), allDay: true)
        lunar.special = .birthday
        lunar.lunar = LunarBirthday(month: 8, day: 15)
        var unresolved = DeadlineItem(title: "Unresolved", due: date(1,2))
        unresolved.targetID = "unresolved-placeholder"
        let original = [old, linked, local, lunar, unresolved]
        try store.save(original)
        let reopened = try DeadlineStore(directory: directory)
        precondition(reopened.items == original)
        let saved = try Data(contentsOf: db)
        let document = try JSONDecoder().decode(LegacyFile.self, from: saved)
        precondition(document.version == 2 && document.items == original)
        let jan = DateInterval(start: date(1,1), end: date(2,1))
        let events = LocalSeries.visible([document.items[2]], windows: [jan])
        precondition(events.count == 7 && events[0].completedAt != nil &&
                     events[1].due == date(1,7,15) && events[2].due == date(1,13,9))
        let path = try LocalBackup.write(reopened)
        let attributes = try fm.attributesOfItem(atPath: path.path)
        precondition((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        let data = try Data(contentsOf: path)
        let text = String(decoding: data, as: UTF8.self)
        precondition(!text.contains("Linked only") && !text.contains("-placeholder") && !text.contains("Unresolved"))
        let outgoing = try LocalBackup.preview(data, against: original)
        precondition(outgoing.items == [old, local, lunar] && outgoing.unchanged == 3 && outgoing.missing == 0)
        let settings = LocalBackup.Preferences.capture()
        precondition(outgoing.preferences == settings && outgoing.created != nil)
        defaults.set("keep-this-route", forKey: "calendar-test")
        ColumnPreferences.reset(.work, defaults: defaults)
        ColumnPreferences.reset(.life, defaults: defaults)
        ColumnRules().save(defaults)
        DateOptions().save(defaults)
        precondition(LocalBackup.Preferences.capture() != settings)
        outgoing.preferences!.apply(defaults)
        ColumnPreferences.load(from: defaults)
        ColumnRules.load(defaults)
        DateOptions.load(defaults)
        precondition(LocalBackup.Preferences.capture() == settings && defaults.string(forKey: "calendar-test") == "keep-this-route")
        var revised = old
        revised.title = "Edited locally"
        let extra = DeadlineItem(title: "New local", due: date(3,5))
        let now = [linked, revised, extra, local, unresolved]
        try reopened.save(now)
        let preview = try LocalBackup.preview(data, against: now)
        precondition(preview.changed == 1 && preview.missing == 1 && preview.added == 1 && preview.unchanged == 1)
        rejects(.changed) { _ = try preview.result(current: now + [lunar], replace: false) }
        rejects(.changed) { _ = try preview.result(current: original, replace: true) }
        let merged = try preview.result(current: now, replace: false)
        let replaced = try preview.result(current: now, replace: true)
        precondition(merged == [linked, extra, unresolved, old, local, lunar])
        precondition(replaced == [linked, unresolved, old, local, lunar])
        let safeguard = try LocalBackup.write(reopened, automatic: true)
        precondition(safeguard.lastPathComponent.hasPrefix("Before-Restore-") && path != safeguard)
        let before = try LocalBackup.preview(Data(contentsOf: safeguard), against: now)
        precondition(before.items == [revised, extra, local])
        try reopened.save(replaced)
        let restored = try DeadlineStore(directory: directory)
        precondition(restored.items == replaced && restored.items.first?.calendarLink == linked.calendarLink)
        let previewAgain = try LocalBackup.preview(data, against: restored.items)
        precondition(previewAgain.unchanged == 3 && previewAgain.changed == 0 && previewAgain.added == 0)
        rejects { _ = try LocalBackup.write(store) } // stale disk snapshot
        print("PASS v1 ingestion, repeat exceptions and lunar persistence, portable settings, protected links, stale previews and restore snapshots")

        var conflicting = old
        conflicting.id = linked.id
        let collision = try LocalBackup.encode([conflicting], preferences: settings)
        rejects(.conflict) { _ = try LocalBackup.preview(collision, against: replaced) }
        let onlyExternal = try JSONEncoder().encode(LegacyFile(version: 1, items: [linked]))
        rejects(.empty) { _ = try LocalBackup.preview(onlyExternal, against: replaced) }
        rejects(.invalid) { _ = try LocalBackup.preview(Data("bad json".utf8), against: replaced) }
        let unknownVersion = try JSONEncoder().encode(LegacyFile(version: 99, items: [old]))
        rejects(.invalid) { _ = try LocalBackup.preview(unknownVersion, against: replaced) }
        let forged = Data(text.replacingOccurrences(of: LocalBackup.format, with: "unknown-product").utf8)
        rejects(.invalid) { _ = try LocalBackup.preview(forged, against: replaced) }
        var damaged = local
        damaged.repeatExceptions?.append(LocalException(slot: date(2,2), deleted: true))
        var blank = old
        blank.title = " \n"
        var incomplete = old
        incomplete.allDay = true
        for rows in [[conflicting, linked], [blank], [incomplete]] {
            let malformed = try JSONEncoder().encode(LegacyFile(version: 1, items: rows))
            rejects(.invalid) { _ = try LocalBackup.preview(malformed, against: []) }
        }
        for rows in [[old, old], [damaged], [events[0]]] {
            let bad = try JSONEncoder().encode(LegacyFile(version: 2, items: rows))
            rejects { _ = try LocalBackup.preview(bad, against: replaced) }
        }
        var badPrefs = settings
        badPrefs.rules = ColumnRules(first: ["same"], second: ["SAME"])
        rejects(.invalid) { _ = try LocalBackup.encode([old], preferences: badPrefs) }
        let stable = try DeadlineStore(directory: directory)
        precondition(stable.items == replaced)
        print("PASS corrupt data, unsupported versions, duplicate and conflicting IDs, projected instances and invalid preferences rejected")
    }

    static func main() throws {
        let suite = "RobinBetaDataTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: false)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: temporary)
        }
        try rules(defaults)
        dates(defaults)
        try backups(defaults, directory: temporary)
    }
}
