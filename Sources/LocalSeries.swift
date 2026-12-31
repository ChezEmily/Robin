// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CryptoKit

/// Sparse per-occurrence data. No calendar identifiers or nested master records.
struct LocalException: Codable, Equatable {
    var slot: Date
    var completedAt: Date?
    var deleted = false
    var change: Content?

    struct Content: Codable, Equatable {
        var title: String
        var due: Date
        var end: Date?
        var allDay: Bool?
        var meeting: MeetingDetails?
        var manualArea: ItemArea?
        var fallbackArea: ItemArea?

        init(_ item: DeadlineItem) {
            title = item.title
            due = item.due
            end = item.end
            allDay = item.allDay
            meeting = item.meeting
            manualArea = item.manualArea
            fallbackArea = item.fallbackArea
        }

        func apply(to item: inout DeadlineItem) {
            item.title = title
            item.due = due
            item.end = end
            item.allDay = allDay
            item.meeting = meeting
            item.manualArea = manualArea
            item.fallbackArea = fallbackArea
        }
    }
}

enum LocalSeries {
    enum Failure: LocalizedError {
        case changed, invalid, invalidShift
        var errorDescription: String? {
            switch self {
            case .changed:
                return L("这次日程已有改动，请重新打开。", "This occurrence changed. Reopen it to review.")
            case .invalid:
                return L("请检查重复规则、开始日期和结束时间。", "Check the repeat rule, start date and end time.")
            case .invalidShift:
                return L("新日期与整组的重复规律不一致。请选择「仅此次」或调整重复设置。", "The new date does not fit the series. Choose This Event Only or adjust the repeat rule.")
            }
        }
    }

    static func permits(_ item: DeadlineItem, scope: RepeatScope, changingTo rule: RepeatRule?) -> Bool {
        guard item.isLocal, item.localSeriesID != nil, let instance = item.repeatInstance,
              item.repeatRule != nil, item.special == nil else { return false }
        if scope == .occurrence { return rule == item.repeatRule }
        return !instance.detached
    }

    static func deletionAffects(_ item: DeadlineItem, _ other: DeadlineItem) -> Bool {
        if item.id == other.id { return true }
        guard let master = item.localSeriesID, other.localSeriesID == master,
              let from = item.repeatInstance?.date, let date = other.repeatInstance?.date else { return false }
        return item.deletionScope == .series || (item.deletionScope == .future && date >= from)
    }

    private static func calendar(_ item: DeadlineItem) -> Calendar {
        var result = Calendar(identifier: .gregorian)
        if let zone = item.localSeriesTimeZone.flatMap(TimeZone.init(identifier:)) { result.timeZone = zone }
        return result
    }

    private static func validContent(_ content: LocalException.Content, in c: Calendar) -> Bool {
        guard !content.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              LocalSlots.supported(content.due) else { return false }
        guard let end = content.end else { return content.allDay != true }
        guard end > content.due, LocalSlots.supported(end) else { return false }
        return content.allDay != true || (c.startOfDay(for: content.due) == content.due && c.startOfDay(for: end) == end)
    }

    static func valid(_ item: DeadlineItem) -> Bool {
        guard item.localSeriesID == nil, item.repeatInstance == nil, item.deletionScope == nil else { return false }
        guard let rule = item.repeatRule else { return item.repeatExceptions == nil }
        let c = calendar(item)
        guard item.isLocal, item.special == nil, item.lunar == nil, item.lunarLinks == nil,
              item.localSeriesTimeZone.map({ TimeZone(identifier: $0) != nil }) ?? true,
              validContent(.init(item), in: c), item.completedAt.map(LocalSlots.supported) ?? true,
              let slots = LocalSlots(rule, start: item.due, cal: c),
              slots.counted?.count == rule.count else { return false }
        var seen = Set<Date>()
        for exception in item.repeatExceptions ?? [] {
            guard seen.insert(exception.slot).inserted, slots.contains(exception.slot),
                  exception.completedAt.map(LocalSlots.supported) ?? true,
                  !exception.deleted || (exception.completedAt == nil && exception.change == nil),
                  exception.change.map({ validContent($0, in: c) }) ?? true else { return false }
        }
        return true
    }

    private static func identity(master: UUID, slot: Date) -> UUID {
        // Use the scheduled instant, never the current (possibly moved) time.
        let input = "Robin.local.\(master.uuidString).\(slot.timeIntervalSinceReferenceDate.bitPattern)"
        var b = Array(SHA256.hash(data: Data(input.utf8)).prefix(16))
        b[6] = 0x80 | (b[6] & 0x0f)
        b[8] = 0x80 | (b[8] & 0x3f)
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7],
                           b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }

    private static func civilDate(_ date: Date, from source: Calendar, to target: Calendar) -> Date? {
        if source.timeZone == target.timeZone { return date }
        let components = source.dateComponents([.year, .month, .day], from: date)
        return target.date(from: components)
    }

    // All-day slots float with the viewer. Their storage keys retain the
    // original time zone, including when the computer travels abroad.
    private static func translateAllDay(_ item: inout DeadlineItem, from source: Calendar, to target: Calendar) {
        guard item.allDay == true, let end = item.end, source.timeZone != target.timeZone,
              let start = civilDate(item.due, from: source, to: target),
              let finish = civilDate(end, from: source, to: target) else { return }
        item.due = start
        item.end = finish
    }

    @discardableResult
    private static func move(_ item: inout DeadlineItem, to slot: Date, in c: Calendar) -> Bool {
        if let end = item.end {
            if item.allDay == true {
                guard let days = c.dateComponents([.day], from: item.due, to: end).day,
                      let next = c.date(byAdding: .day, value: days, to: slot) else { return false }
                item.end = next
            } else {
                item.end = slot.addingTimeInterval(end.timeIntervalSince(item.due))
            }
        }
        item.due = slot
        return true
    }

    private static func project(_ master: DeadlineItem, at slot: Date, exception: LocalException?,
                                in c: Calendar) -> DeadlineItem? {
        guard exception?.deleted != true else { return nil }
        var row = master
        row.repeatExceptions = nil
        if let change = exception?.change {
            change.apply(to: &row)
        } else if !move(&row, to: slot, in: c) { return nil }
        translateAllDay(&row, from: c, to: Calendar(identifier: .gregorian))
        row.completedAt = exception?.completedAt ?? (slot == master.due ? master.completedAt : nil)
        row.id = identity(master: master.id, slot: slot)
        row.localSeriesID = master.id
        row.repeatInstance = RepeatInstance(date: slot, detached: exception?.change != nil, masterStart: master.due,
            masterEnd: master.end, masterTitle: master.title, masterAllDay: master.allDay == true,
            masterID: master.id.uuidString, timeZone: c.timeZone.identifier)
        return row
    }

    /// Project just the requested intervals. A moved occurrence may originate
    /// outside every window, so sparse overrides are also considered directly.
    static func visible(_ items: [DeadlineItem], windows: [DateInterval]) -> [DeadlineItem] {
        let windows = windows.filter { $0.start < $0.end }
        var result = [DeadlineItem]()
        for master in items {
            guard master.isLocal, master.localSeriesID == nil, let rule = master.repeatRule else {
                result.append(master)
                continue
            }
            let c = calendar(master)
            let padding: TimeInterval = master.allDay == true ? 3 * 86400 : 0
            guard let latest = windows.map(\.end).max(),
                  let slots = LocalSlots(rule, start: master.due, cal: c, maxDate: latest.addingTimeInterval(padding)) else { continue }
            let duration = master.end?.timeIntervalSince(master.due) ?? 0
            let exceptions = Dictionary((master.repeatExceptions ?? []).map { ($0.slot, $0) },
                                        uniquingKeysWith: { first, _ in first })
            var seen = Set<Date>()
            var occurrences = [DeadlineItem]()
            func add(_ slot: Date) {
                guard seen.insert(slot).inserted,
                      let row = project(master, at: slot, exception: exceptions[slot], in: c),
                      windows.contains(where: { row.intersects($0.start, until: $0.end) }) else { return }
                occurrences.append(row)
            }
            for window in windows {
                slots.visit(from: window.start.addingTimeInterval(-duration - padding),
                            through: window.end.addingTimeInterval(padding)) { slot in
                    add(slot)
                    return true
                }
            }
            for entry in exceptions.values where entry.change != nil { add(entry.slot) }
            occurrences.sort {
                if $0.due != $1.due { return $0.due < $1.due }
                return ($0.repeatInstance?.date ?? $0.due) < ($1.repeatInstance?.date ?? $1.due)
            }
            result.append(contentsOf: occurrences)
        }
        return result
    }

    /// All Items needs an editable occurrence even when a series starts after,
    /// or ended before, the note and week windows. Seek from today instead of
    /// enumerating every day between the first and last occurrence.
    static func library(_ items: [DeadlineItem], windows: [DateInterval], now: Date = Date()) -> [DeadlineItem] {
        var rows = visible(items, windows: windows)
        let represented = Set(rows.compactMap(\.localSeriesID))
        let viewer = Calendar(identifier: .gregorian)
        let today = viewer.startOfDay(for: now)
        for master in items where master.isLocal && master.localSeriesID == nil && !represented.contains(master.id) {
            guard let rule = master.repeatRule else { continue }
            let c = calendar(master)
            guard let slots = LocalSlots(rule, start: master.due, cal: c) else { continue }
            let split = master.allDay == true ? civilDate(today, from: viewer, to: c) ?? today : today
            let entries = Dictionary((master.repeatExceptions ?? []).map { ($0.slot, $0) },
                                     uniquingKeysWith: { first, _ in first })
            var next: DeadlineItem?
            var previous: DeadlineItem?
            func consider(_ row: DeadlineItem) {
                if row.due >= today {
                    if next.map({ row.due < $0.due }) ?? true { next = row }
                } else if previous.map({ row.due > $0.due }) ?? true { previous = row }
            }
            // A detached instance can move across either side of the split.
            for entry in master.repeatExceptions ?? [] where entry.change != nil {
                if let row = project(master, at: entry.slot, exception: entry, in: c) { consider(row) }
            }
            func seek(_ slot: Date) -> Bool {
                let entry = entries[slot]
                guard entry?.change == nil, let row = project(master, at: slot, exception: entry, in: c) else {
                    return true
                }
                consider(row)
                return false
            }
            slots.visit(from: split, seek)
            if next == nil { slots.visit(through: split, backwards: true, seek) }
            if let row = next ?? previous { rows.append(row) }
        }
        return rows
    }

    static func current(_ item: DeadlineItem, in items: [DeadlineItem]) -> Bool {
        var snapshot = item
        snapshot.deletionScope = nil
        guard let id = item.localSeriesID else { return items.contains(snapshot) }
        guard let master = items.first(where: { $0.id == id }), master.isLocal,
              let rule = master.repeatRule, let slot = item.repeatInstance?.date else { return false }
        let c = calendar(master)
        guard let slots = LocalSlots(rule, start: master.due, cal: c), slots.contains(slot) else { return false }
        let exception = master.repeatExceptions?.first { $0.slot == slot }
        return project(master, at: slot, exception: exception, in: c) == snapshot
    }

    /// Completion on a pre-existing one-off applies to its first occurrence only.
    private static func exceptions(_ master: DeadlineItem) -> [LocalException] {
        var entries = master.repeatExceptions ?? []
        if let stamp = master.completedAt, !entries.contains(where: { $0.slot == master.due }) {
            entries.append(LocalException(slot: master.due, completedAt: stamp))
        }
        return entries
    }

    private static func set(_ entries: [LocalException], on master: inout DeadlineItem) {
        master.completedAt = nil
        master.repeatExceptions = entries.isEmpty ? nil : entries.sorted { $0.slot < $1.slot }
    }

    private static func replace(_ entry: LocalException, on master: inout DeadlineItem) {
        var entries = exceptions(master).filter { $0.slot != entry.slot }
        if entry.change != nil || entry.completedAt != nil || entry.deleted { entries.append(entry) }
        set(entries, on: &master)
    }

    static func toggle(_ items: [DeadlineItem], item: DeadlineItem) throws -> [DeadlineItem] {
        guard current(item, in: items), item.isLocal, let slot = item.repeatInstance?.date,
              let index = items.firstIndex(where: { $0.id == item.localSeriesID }) else { throw Failure.changed }
        var result = items
        var exception = result[index].repeatExceptions?.first { $0.slot == slot } ?? LocalException(slot: slot)
        exception.completedAt = item.completedAt == nil ? Date() : nil
        replace(exception, on: &result[index])
        return result
    }

    private static func shifted(_ first: Date, from selected: Date, to proposed: Date, in c: Calendar) throws -> Date {
        guard proposed != selected else { return first }
        guard let offset = c.dateComponents([.day], from: c.startOfDay(for: selected),
                                             to: c.startOfDay(for: proposed)).day,
              let anchor = c.date(byAdding: .day, value: offset, to: first) else { throw Failure.invalidShift }
        var fields = c.dateComponents([.year, .month, .day], from: anchor)
        let clock = c.dateComponents([.hour, .minute, .second], from: proposed)
        fields.hour = clock.hour
        fields.minute = clock.minute
        fields.second = clock.second
        guard let date = c.date(from: fields), c.date(date, matchesComponents: fields) else { throw Failure.invalidShift }
        return date
    }

    /// Preserve the positions of sparse exceptions when the pattern changes.
    /// Exclusions consume their original slots, as do completed occurrences.
    private static func remap(_ entries: [LocalException], from first: Date, old: LocalSlots,
                              new: LocalSlots) -> [LocalException] {
        guard let last = entries.map(\.slot).max() else { return [] }
        if first == new.start && old.rule.frequency == new.rule.frequency &&
            old.rule.interval == new.rule.interval && old.rule.weekdays == new.rule.weekdays {
            return entries.filter { new.contains($0.slot) }
        }
        let pending = Dictionary(uniqueKeysWithValues: entries.map { ($0.slot, $0) })
        var byIndex = [Int: LocalException]()
        var ordinal = 0
        old.visit(from: first, through: last) { slot in
            if let exception = pending[slot] { byIndex[ordinal] = exception }
            ordinal += 1
            return byIndex.count < pending.count
        }
        var result = [LocalException]()
        ordinal = 0
        new.visit { slot in
            if var exception = byIndex[ordinal] {
                exception.slot = slot
                result.append(exception)
            }
            ordinal += 1
            return result.count < byIndex.count
        }
        return result
    }

    private static func replacement(_ master: DeadlineItem, old: LocalSlots, split: Date,
                                    draft: DeadlineItem, scope: RepeatScope) throws -> DeadlineItem {
        let c = old.cal
        var item = master
        LocalException.Content(draft).apply(to: &item)
        let first = scope == .series ? master.due : split
        if first > master.due { item.id = UUID() }
        var anchor = scope == .series ? try shifted(first, from: split, to: draft.due, in: c) : draft.due
        var next: RepeatRule?
        if var rule = draft.repeatRule {
            if rule == old.rule, !rule.weekdays.isEmpty {
                let delta = c.component(.weekday, from: draft.due) - c.component(.weekday, from: split)
                rule.weekdays = rule.weekdays.map { ($0 - 1 + delta + 7) % 7 + 1 }.sorted()
            }
            // A newly picked last day is a civil date in the editor's zone.
            // Keep the existing bound unchanged across travel and renames.
            if let until = rule.until, until != old.rule.until {
                guard let day = civilDate(until, from: Calendar(identifier: .gregorian), to: c) else { throw Failure.invalid }
                rule.until = c.startOfDay(for: day)
            }
            var lastOccurrence = false
            if scope == .future, rule.count == old.rule.count, let dates = old.counted {
                guard let index = dates.firstIndex(of: split) else { throw Failure.changed }
                rule.count = dates.count - index
                lastOccurrence = rule.count == 1
            }
            guard let aligned = rule.firstStart(onOrAfter: anchor, calendar: c) else { throw Failure.invalid }
            anchor = aligned
            if !lastOccurrence { next = rule }
        }
        guard move(&item, to: anchor, in: c) else { throw Failure.invalid }
        let retained = exceptions(master).filter { $0.slot >= first }
        item.repeatRule = next
        if let next {
            guard let slots = LocalSlots(next, start: anchor, cal: c) else { throw Failure.invalid }
            // A multi-week shift over a week boundary can put the chosen
            // occurrence outside the resulting pattern. Never accept it silently.
            if scope == .series, draft.repeatRule == old.rule, !slots.contains(draft.due) {
                throw Failure.invalidShift
            }
            set(remap(retained, from: first, old: old, new: slots), on: &item)
        } else {
            item.localSeriesTimeZone = nil
            item.repeatExceptions = nil
            item.completedAt = retained.first(where: { $0.slot == first })?.completedAt
            translateAllDay(&item, from: c, to: Calendar(identifier: .gregorian))
        }
        guard valid(item) else { throw Failure.invalid }
        return item
    }

    static func changing(_ items: [DeadlineItem], original: DeadlineItem,
                         changes: DeadlineItem?, scope: RepeatScope) throws -> [DeadlineItem] {
        let requested = changes == nil ? original.repeatRule : changes?.repeatRule
        guard permits(original, scope: scope, changingTo: requested),
              current(original, in: items), let slot = original.repeatInstance?.date,
              let index = items.firstIndex(where: { $0.id == original.localSeriesID }),
              let rule = items[index].repeatRule else { throw Failure.changed }
        let master = items[index]
        let c = calendar(master)
        guard let old = LocalSlots(rule, start: master.due, cal: c) else { throw Failure.invalid }
        var updated = items
        var draft = changes
        if var value = changes {
            guard value.isLocal, value.id == original.id, value.localSeriesID == master.id,
                  value.repeatInstance == original.repeatInstance, value.special == nil,
                  value.lunar == nil, value.lunarLinks == nil else { throw Failure.changed }
            translateAllDay(&value, from: Calendar(identifier: .gregorian), to: c)
            guard validContent(.init(value), in: c) else { throw Failure.invalid }
            draft = value
        }
        if scope == .occurrence {
            var exception = LocalException(slot: slot)
            if let draft {
                exception.completedAt = original.completedAt
                var normal = master
                guard move(&normal, to: slot, in: c) else { throw Failure.invalid }
                let value = LocalException.Content(draft)
                if value != LocalException.Content(normal) { exception.change = value }
            } else { exception.deleted = true }
            replace(exception, on: &updated[index])
            return updated
        }
        // The earlier half keeps its UUID and exceptions, even when only one
        // slot remains. Cutting the rule does not remove a pending undo target.
        if scope == .future && slot > master.due {
            var prefix = master
            var prior = rule
            prior.count = nil
            guard let last = c.date(byAdding: .day, value: -1, to: c.startOfDay(for: slot)) else { throw Failure.invalid }
            prior.until = last
            prefix.repeatRule = prior
            set(exceptions(master).filter { $0.slot < slot }, on: &prefix)
            guard valid(prefix) else { throw Failure.invalid }
            updated[index] = prefix
            if let draft {
                let tail = try replacement(master, old: old, split: slot, draft: draft, scope: scope)
                updated.insert(tail, at: index + 1)
            }
        } else if let draft {
            updated[index] = try replacement(master, old: old, split: slot, draft: draft, scope: scope)
        } else { updated.remove(at: index) }
        return updated
    }
}

/// A rule cursor visits calendar periods near the requested range. It never
/// builds a list of all occurrences of an open-ended series. A counted rule
/// is bounded by the editor's 730-occurrence limit.
private struct LocalSlots {
    let start: Date
    let rule: RepeatRule
    let cal: Calendar
    private let step: Int
    private let offsets: [Int]
    private let unit: Calendar.Component
    private let clock: DateComponents
    private let day: Int
    private let upper: Date
    private(set) var counted: [Date]?

    // Keep arithmetic inside the four-digit civil calendar used by the editor.
    static let ceiling = Date(timeIntervalSince1970: 253_402_214_400)
    static func supported(_ date: Date) -> Bool {
        date.timeIntervalSince1970 > -62_135_510_400 && date < ceiling
    }

    init?(_ rule: RepeatRule, start: Date, cal: Calendar, maxDate: Date? = nil) {
        guard Self.supported(start), rule.until.map(Self.supported) ?? true,
              rule.isValid(for: start, calendar: cal),
              rule.firstStart(onOrAfter: start, calendar: cal) == start else { return nil }
        self.start = start
        self.rule = rule
        self.cal = cal
        self.clock = cal.dateComponents([.hour, .minute, .second], from: start)
        self.day = cal.component(.day, from: start)
        self.upper = min(maxDate ?? Self.ceiling,
            rule.until.flatMap { cal.dateInterval(of: .day, for: $0)?.end.addingTimeInterval(-0.00001) } ?? Self.ceiling)
        switch rule.frequency {
        case .daily: unit = .day
        case .weekly: unit = .day
        case .monthly: unit = .month
        case .yearly: unit = .year
        }
        step = rule.interval * (rule.frequency == .weekly ? 7 : 1)
        if !rule.weekdays.isEmpty {
            // Monday starts each interval, even if DTSTART falls midweek.
            let index = (cal.component(.weekday, from: start) + 5) % 7
            offsets = rule.weekdays.map { ($0 + 5) % 7 - index }.sorted()
        } else { offsets = [0] }
        if let count = rule.count {
            var dates = [Date]()
            visit { date in
                dates.append(date)
                return dates.count < count
            }
            counted = dates
        }
    }

    private func cycle(_ date: Date) -> Int {
        let distance: Int
        switch unit {
        case .month:
            let y = cal.component(.year, from: date) - cal.component(.year, from: start)
            distance = 12 * y + cal.component(.month, from: date) - cal.component(.month, from: start)
        case .year:
            distance = cal.component(.year, from: date) - cal.component(.year, from: start)
        default:
            distance = cal.dateComponents([.day], from: cal.startOfDay(for: start),
                                          to: cal.startOfDay(for: date)).day ?? 0
        }
        return distance / step
    }

    private func candidate(_ index: Int) -> Date? {
        if index == 0 { return start }
        guard index > 0, let date = cal.date(byAdding: unit, value: index, to: start),
              Self.supported(date),
              // Do not silently turn a 31st or leap day into another date.
              unit == .day || cal.component(.day, from: date) == day,
              // Missing civil times in the spring DST transition consume no slot.
              cal.dateComponents([.hour, .minute, .second], from: date) == clock else { return nil }
        return date
    }

    func visit(from low: Date? = nil, through high: Date? = nil, backwards: Bool = false,
               _ body: (Date) -> Bool) {
        let lower = max(low ?? start, start), higher = min(high ?? upper, upper)
        guard lower <= higher else { return }
        if let counted {
            for date in backwards ? Array(counted.reversed()) : counted where lower <= date && date <= higher {
                if !body(date) { return }
            }
            return
        }
        let first = max(cycle(lower) - 1, 0), last = cycle(higher) + 1
        let sorted = backwards ? Array(offsets.reversed()) : offsets
        for period in stride(from: backwards ? last : first, through: backwards ? first : last,
                             by: backwards ? -1 : 1) {
            for offset in sorted {
                guard let date = candidate(period * step + offset), lower <= date, date <= higher else { continue }
                if !body(date) { return }
            }
        }
    }

    func contains(_ date: Date) -> Bool {
        if let counted { return counted.contains(date) }
        var found = false
        visit(from: date, through: date) { _ in found = true; return false }
        return found
    }
}

extension RepeatRule {
    func preview(from start: Date, limit: Int) -> (dates: [Date], last: Date?) {
        let c = Calendar(identifier: .gregorian)
        guard let first = firstStart(onOrAfter: start, calendar: c),
              let slots = LocalSlots(self, start: first, cal: c) else { return ([], nil) }
        var dates = [Date]()
        if limit > 0 {
            slots.visit { date in
                dates.append(date)
                return dates.count < min(limit, 730)
            }
        }
        var last: Date?
        if count != nil || until != nil {
            slots.visit(backwards: true) { date in last = date; return false }
        }
        return (dates, last)
    }
}
