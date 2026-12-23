// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Observation
import os

enum ItemArea: String, Codable, CaseIterable, Sendable {
    case work = "工作", life = "生活"

    // Raw values are persisted in preferences and calendar links.
    var defaultName: String { L(rawValue, self == .work ? "Work" : "Life") }
    var displayName: String { ColumnPreferences.name(for: self) ?? defaultName }
    var defaultColor: ColumnColor { self == .work ? .blue : .mint }
    var columnID: String { self == .work ? "work" : "life" }
}

enum ColumnColor: String, CaseIterable, Sendable {
    case blue, mint, lavender, lemon, aqua, lime, plum, sand
}

/// Display preferences only. The same two ItemArea values continue to identify
/// stored items, classifications, filters and calendar mappings after a rename.
enum ColumnPreferences {
    fileprivate struct Style: Equatable, Sendable {
        var name: String?
        var color: ColumnColor?
    }

    // Like AppLanguage, allow display values to be read on background queues
    // while tracking changes in SwiftUI without replacing the editor hierarchy.
    @Observable fileprivate final class State: Sendable {
        @ObservationIgnored private let storage = OSAllocatedUnfairLock(initialState: [ItemArea: Style]())
        var styles: [ItemArea: Style] {
            get {
                access(keyPath: \.styles)
                return storage.withLock { $0 }
            }
            set {
                guard storage.withLock({ $0 != newValue }) else { return }
                withMutation(keyPath: \.styles) { storage.withLock { $0 = newValue } }
            }
        }
    }

    private static let state = State()
    private static func key(_ area: ItemArea) -> String { "columns." + area.columnID }

    private static func normalized(_ name: String?) -> String? {
        guard let name else { return nil }
        let trimmed = name.components(separatedBy: .newlines).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func name(for area: ItemArea) -> String? { state.styles[area]?.name }
    static func color(for area: ItemArea) -> ColumnColor { state.styles[area]?.color ?? area.defaultColor }

    @MainActor static func load(from defaults: UserDefaults) {
        var styles: [ItemArea: Style] = [:]
        for area in ItemArea.allCases {
            let saved = defaults.dictionary(forKey: key(area))
            let name = normalized(saved?["name"] as? String)
            let color = (saved?["color"] as? String).flatMap(ColumnColor.init(rawValue:))
            styles[area] = Style(name: name, color: color)
        }
        state.styles = styles
    }

    @MainActor private static func save(_ style: Style, for area: ItemArea, defaults: UserDefaults) {
        var values: [String: String] = [:]
        values["name"] = style.name
        values["color"] = style.color?.rawValue
        if values.isEmpty { defaults.removeObject(forKey: key(area)) }
        else { defaults.set(values, forKey: key(area)) }
        state.styles[area] = style
    }

    @MainActor static func setName(_ name: String, for area: ItemArea, defaults: UserDefaults) {
        var style = state.styles[area] ?? Style()
        style.name = normalized(name)
        save(style, for: area, defaults: defaults)
    }

    @MainActor static func setColor(_ color: ColumnColor, for area: ItemArea, defaults: UserDefaults) {
        var style = state.styles[area] ?? Style()
        style.color = color == area.defaultColor ? nil : color
        save(style, for: area, defaults: defaults)
    }

    @MainActor static func reset(_ area: ItemArea, defaults: UserDefaults) {
        save(Style(), for: area, defaults: defaults)
    }
}

enum SpecialDay: String, Codable, CaseIterable {
    case birthday = "生日", anniversary = "纪念日"

    var displayName: String { L(rawValue, self == .birthday ? "Birthday" : "Anniversary") }
}

/// Only the fields shown in the draft. No raw invitation or passcode field.
struct MeetingDetails: Codable, Equatable {
    var location: String = ""
    var platform: String = ""
    var meetingID: String = ""
    var meetingURL: String = ""

    var isEmpty: Bool {
        [location, platform, meetingID, meetingURL].allSatisfy {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }
}

struct MemoCalendarLink: Codable, Equatable {
    var calendarID: String
    var eventID: String
    var externalID: String?
    var lastTitle: String
    var lastStart: Date
    var lastEnd: Date
    var lastAllDay: Bool
    var lastSpecial: SpecialDay?
}

struct DeadlineItem: Identifiable, Codable, Equatable {
    var id: UUID
    var title: String
    var due: Date {
        didSet {
            if special != nil, due != oldValue { specialTimeZone = TimeZone.current.identifier }
        }
    }
    var completedAt: Date?
    // The old due field is either a point or the start of a half-open interval.
    var end: Date?
    var source: String?
    // Only populated on imported occurrences, which never enter the saved document.
    var importedSeries: Bool?
    var allDay: Bool?
    // Both are absent from older files. Missing permission means local only.
    var meeting: MeetingDetails?
    var shareMeeting: Bool?
    // The version-1 file may not carry area or sync preferences. Reading it
    // must never opt pre-existing local entries into remote writes.
    private var savedArea: ItemArea?
    // A saved column is an explicit user choice, including in older documents.
    // A calendar default must stay distinct so a new title can match a rule.
    var fallbackArea: ItemArea?
    var manualArea: ItemArea? {
        get { savedArea }
        set { savedArea = newValue }
    }
    var suggestedArea: ItemArea {
        EventClassification.area(for: title) ?? fallbackArea ?? .work
    }
    var area: ItemArea {
        get { special == nil ? savedArea ?? suggestedArea : .life }
        set { savedArea = newValue }
    }
    // This label never turns a timed or one-off event into an annual series.
    var displaySpecial: SpecialDay? {
        if let special { return special }
        return savedArea != .work && EventClassification.forTitle(title).anniversary ? .anniversary : nil
    }
    var isPointReminder: Bool {
        guard isExternal, let link = calendarLink else { return false }
        return link.lastStart == link.lastEnd
    }
    var displayDeadline: Bool {
        displaySpecial == nil && ((!isPlan && !isPointReminder) ||
            (isExternal && EventClassification.forTitle(title).deadlineHint))
    }
    func onlyChangesClassification(from original: DeadlineItem) -> Bool {
        guard manualArea != original.manualArea || fallbackArea != original.fallbackArea else { return false }
        var before = original
        before.manualArea = manualArea
        before.fallbackArea = fallbackArea
        // The editor represents false as nil for all-day, and trims spaces
        // around a title. Those differences must not publish an area change.
        if (original.allDay == true) == (allDay == true) { before.allDay = allDay }
        if original.syncEnabled == syncEnabled { before.wantsSync = wantsSync }
        if title == original.title.trimmingCharacters(in: .whitespacesAndNewlines) { before.title = title }
        return before == self
    }
    private var specialTimeZone: String?
    var special: SpecialDay? {
        didSet {
            if special == nil { specialTimeZone = nil }
            else if specialTimeZone == nil { specialTimeZone = TimeZone.current.identifier }
        }
    }
    private var wantsSync: Bool?
    var syncEnabled: Bool {
        get { wantsSync ?? false }
        set { wantsSync = newValue }
    }
    var targetID: String?
    var syncIssue: String?
    var calendarLink: MemoCalendarLink?
    // A confirmed remote removal hides a cached row without discarding local
    // annotations. A later calendar restore can make the same row visible.
    // nil identifies pre-1.13 data that hasn't yet been verified this session.
    var calendarRemoved: Bool?
    var linked: Bool { calendarLink != nil }
    var isPlan: Bool { end != nil }
    var isExternal: Bool { source != nil }

    // Derive the origin from the saved record. In particular, an imported
    // occurrence can also have a link, and a missing link is not proof that
    // the item was created locally. No v1 document migration is necessary.
    enum Origin { case local, linked, external, unresolved }
    var origin: Origin {
        if isExternal { return .external }
        if let link = calendarLink {
            guard !link.calendarID.isEmpty, !link.eventID.isEmpty,
                  targetID == nil || targetID == link.calendarID else { return .unresolved }
            return .linked
        }
        if syncEnabled || targetID != nil || syncIssue != nil || calendarRemoved != nil || shareMeeting == true {
            return .unresolved
        }
        return .local
    }
    var isLocal: Bool { origin == .local }

    // Preserve the imported title for matching and edits. Only localize the
    // generated placeholder, never a user's identically named calendar event.
    var displayTitle: String {
        guard isExternal, title == "未命名行程",
              calendarLink?.lastTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true else { return title }
        return L(title, "Untitled Event")
    }
    func intersects(_ date: Date, until limit: Date) -> Bool {
        if let end { return due < limit && end > date }
        return due >= date && due < limit
    }

    // Interpret the original month/day where it was entered. This prevents a
    // timezone change from shifting birthdays or invalidating an existing file.
    var specialCalendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = specialTimeZone.flatMap(TimeZone.init(identifier:)) ?? .current
        return c
    }

    /// Project one local annual series into the visible date range. EventKit
    /// already supplies individual occurrences for events read from calendars.
    func occurrence(onOrAfter date: Date) -> DeadlineItem {
        guard special != nil, !isExternal, date.timeIntervalSinceReferenceDate.isFinite,
              due.timeIntervalSinceReferenceDate.isFinite else { return self }
        let original = specialCalendar.dateComponents([.year, .month, .day], from: due)
        guard let first = original.year, let month = original.month, let day = original.day else { return self }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let lower = calendar.startOfDay(for: date)
        let startYear = max(first, calendar.component(.year, from: lower))
        // 2096 -> 2104 is an eight-year leap-day gap. Invalid dates such as
        // February 29 in an ordinary year otherwise normalize into March.
        for year in startYear...(startYear + 8) {
            let components = DateComponents(year: year, month: month, day: day)
            guard let candidate = calendar.date(from: components),
                  calendar.date(candidate, matchesComponents: components),
                  let interval = calendar.dateInterval(of: .day, for: candidate),
                  interval.start >= lower else { continue }
            var projected = self
            projected.due = interval.start
            projected.end = interval.end
            projected.allDay = true
            return projected
        }
        return self
    }

    init(id: UUID = UUID(), title: String, due: Date, completedAt: Date? = nil, end: Date? = nil, source: String? = nil, allDay: Bool? = nil) {
        self.id = id
        self.title = title
        self.due = due
        self.completedAt = completedAt
        self.end = end
        self.source = source
        self.allDay = allDay
    }
}

/// A snapshot belongs to a single caller. Other instances must reopen after a conflict.
final class DeadlineStore {
    // Source builds start in their own directory. Rehearsals and signed builds
    // use their respective bundle identifiers for data and installed skins.
    static var supportFolderName: String {
        if Bundle.main.object(forInfoDictionaryKey: "RobinDistribution") as? Bool == true,
           let id = Bundle.main.bundleIdentifier { return id }
        return "RobinDesktop"
    }

    private struct Document: Codable {
        let version: Int
        let items: [DeadlineItem]
    }

    private struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
        init(_ message: String) { self.message = message }
    }

    let fileURL: URL
    private let backupURL: URL
    private(set) var items: [DeadlineItem] = []
    private var snapshot: Data?

    init(directory: URL? = nil) throws {
        let folder: URL
        do {
            let manager = FileManager.default
            if let directory {
                folder = directory
            } else {
                folder = try manager.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                         appropriateFor: nil, create: true)
                    .appendingPathComponent(Self.supportFolderName, isDirectory: true)
            }
            try manager.createDirectory(at: folder, withIntermediateDirectories: true,
                                        attributes: [.posixPermissions: 0o700])
        } catch {
            throw Failure(L("无法打开截止事项的数据目录。请检查文件权限和可用空间。", "Could not open Robin’s data folder. Check permissions and available space.") + "\n\(error.localizedDescription)")
        }
        fileURL = folder.appendingPathComponent("deadlines.json")
        backupURL = folder.appendingPathComponent("deadlines.backup.json")

        guard let data = try readCurrent() else { return }
        let document: Document
        do {
            document = try JSONDecoder().decode(Document.self, from: data)
        } catch {
            throw Failure(L("无法解析截止事项，已保留原文件。请检查文件和同目录下的备份。", "Could not read the data format. The original file is unchanged. Check it and the backup in the same folder.") + "\n\(fileURL.path)")
        }
        guard document.version == 1 else {
            throw Failure(L("无法打开此版本的数据，请使用兼容版本的应用。", "Open this data file with a compatible version of Robin.") + "\n\(fileURL.path)")
        }
        try Self.checkIDs(document.items)
        items = document.items
        snapshot = data
    }

    private static func checkIDs(_ items: [DeadlineItem]) throws {
        guard !items.contains(where: { $0.isExternal }) else {
            throw Failure(L("日历同步内容不能写入本地清单。", "Imported calendar events cannot be saved to the local list."))
        }
        for item in items {
            guard item.due.timeIntervalSinceReferenceDate.isFinite,
                  item.end?.timeIntervalSinceReferenceDate.isFinite != false else {
                throw Failure(L("事项日期无效，未覆盖原文件。", "An item has an invalid date. The original file is unchanged."))
            }
            if let end = item.end, end <= item.due {
                throw Failure(L("行程结束时间须晚于开始时间。", "The end time must be after the start time."))
            }
            if item.special != nil {
                guard item.allDay == true,
                      let day = item.specialCalendar.dateInterval(of: .day, for: item.due),
                      item.due == day.start, item.end == day.end else {
                    throw Failure(L("生日和纪念日需设为完整的一天。", "Birthdays and anniversaries must span one full day."))
                }
            }
        }
        guard Set(items.map(\.id)).count == items.count else {
            throw Failure(L("检测到重复的事项标识，未覆盖原文件。", "Found duplicate item IDs. The original file is unchanged."))
        }
    }

    private func readCurrent() throws -> Data? {
        do {
            return try Data(contentsOf: fileURL)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            guard !FileManager.default.fileExists(atPath: backupURL.path) else {
                throw Failure(L("找不到原数据文件。已保留备份，请检查后恢复。", "The original data file is missing. Check the backup before restoring it.") + "\n\(backupURL.path)")
            }
            return nil
        } catch {
            throw Failure(L("无法读取截止事项，请检查文件权限。", "Could not read your items. Check file permissions.") + "\n\(fileURL.path)\n\(error.localizedDescription)")
        }
    }

    // Check before requesting a calendar deletion and again under the file
    // lock when saving the result. A stale process must never initiate it.
    func verifyCurrentSnapshot() throws {
        guard try readCurrent() == snapshot else {
            throw Failure(L("数据已在其他地方修改。为保护已有事项，本次未保存，请重新打开应用。", "Another process changed your data. Reopen Robin before saving to avoid overwriting your items."))
        }
    }

    func save(_ items: [DeadlineItem]) throws {
        try Self.checkIDs(items)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data: Data
        do {
            data = try encoder.encode(Document(version: 1, items: items))
        } catch {
            throw Failure(L("无法保存截止事项，请检查日期和时间。", "Could not save your items. Check the dates and times."))
        }

        // Lock the stable directory, since atomic writes replace the file's inode.
        let directory = fileURL.deletingLastPathComponent()
        let fd = open(directory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else {
            throw Failure(L("无法访问数据目录，请检查文件权限。", "Could not access the data folder. Check file permissions.") + "\n\(directory.path)")
        }
        defer { close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            throw Failure(L("暂时无法锁定数据目录，请稍后重试。", "The data folder is busy. Try again in a moment.") + "\n\(directory.path)")
        }
        try verifyCurrentSnapshot()
        guard data != snapshot else { return }
        do {
            if let snapshot {
                try snapshot.write(to: backupURL, options: .atomic)
            }
            try data.write(to: fileURL, options: .atomic)
        } catch {
            throw Failure(L("保存失败，请检查文件权限和可用空间。", "Could not save your items. Check permissions and available space.") + "\n\(fileURL.path)\n\(error.localizedDescription)")
        }
        snapshot = data
        self.items = items
    }
}
