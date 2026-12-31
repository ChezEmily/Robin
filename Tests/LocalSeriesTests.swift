// SPDX-License-Identifier: GPL-3.0-only
import Foundation

@main struct LocalSeriesTests {
    static let calendar = Calendar(identifier: .gregorian)
    static func at(_ d: Int, _ h: Int = 9, _ m: Int = 1, _ y: Int = 2027,
                   calendar c: Calendar = calendar) -> Date {
        c.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }
    static let term = DateInterval(start: at(1,0), end: at(1,0,3))
    static let weekly = RepeatRule(frequency: .weekly, weekdays: [2,4], count: 8)
    static func lesson() -> DeadlineItem {
        var row = DeadlineItem(title: "Class", due: at(4), end: at(4,11))
        row.repeatRule = weekly
        row.localSeriesTimeZone = calendar.timeZone.identifier
        return row
    }
    static func expand(_ items: [DeadlineItem]) -> [DeadlineItem] {
        LocalSeries.visible(items, windows: [term])
    }
    static func fails(_ body: () throws -> Void) {
        do {
            try body()
            preconditionFailure("Invalid series operation accepted")
        } catch is LocalSeries.Failure {
        } catch { preconditionFailure(error.localizedDescription) }
    }

    static func cursors() {
        let shown = weekly.preview(from: at(2), limit: 3)
        precondition(shown.dates == [at(4),at(6),at(11)] && shown.last == at(27))
        let monFri = RepeatRule(frequency: .weekly, weekdays: [2,3,4,5,6], until: at(9,0))
        let school = monFri.preview(from: at(1), limit: 10)
        precondition(school.dates == [1,4,5,6,7,8].map { at($0) } && school.last == at(8))
        let everyOther = RepeatRule(frequency: .weekly, interval: 2, weekdays: [1,2,4])
        let interval = everyOther.preview(from: at(6), limit: 5)
        precondition(interval.dates == [6,10,18,20,24].map { at($0) } && interval.last == nil)
        let month = RepeatRule(frequency: .monthly, count: 5).preview(from: at(31), limit: 6)
        precondition(month.dates == [1,3,5,7,8].map { at(31,9,$0) } && month.last == at(31,9,8))
        let feb29 = RepeatRule(frequency: .yearly, count: 3).preview(from: at(29,7,2,2096), limit: 3)
        precondition(feb29.dates == [2096,2104,2108].map { at(29,7,2,$0) })
        let until = RepeatRule(frequency: .monthly, until: at(15,0,3)).preview(from: at(31), limit: 3)
        precondition(until.last == at(31) && until.dates.count == 1)
        let far = RepeatRule(frequency: .daily, interval: 2, until: at(6,0,12,2200))
        let last = far.preview(from: at(4), limit: 0)
        precondition(last.dates.isEmpty && [at(5,9,12,2200), at(6,9,12,2200)].contains(last.last!))
        var old = DeadlineItem(title: "Water plants", due: at(1,9,1,1902))
        old.repeatRule = RepeatRule(frequency: .daily)
        let distant = DateInterval(start: at(3,9,1,2200), end: at(5,9,1,2200))
        let few = LocalSeries.visible([old], windows: [distant, distant])
        precondition(few.map(\.due) == [at(3,9,1,2200),at(4,9,1,2200)])
        let crossing = DateInterval(start: at(6,10), end: at(6,12))
        let overlap = LocalSeries.visible([lesson()], windows: [crossing, crossing])
        precondition(overlap.count == 1 && overlap[0].due == at(6))
        var overnight = lesson()
        overnight.due = at(4,23)
        overnight.end = at(5,1)
        let nextDay = DateInterval(start: at(7,0), end: at(7,1))
        precondition(LocalSeries.visible([overnight], windows: [nextDay]).first?.due == at(6,23))
        let later = DateInterval(start: at(7,1), end: at(7,2))
        precondition(LocalSeries.visible([overnight], windows: [later]).isEmpty)
        let unrelated = DeadlineItem(title: "Ordinary", due: at(15))
        var imported = lesson()
        imported.source = "Read only"
        precondition(LocalSeries.visible([unrelated, lesson(), imported], windows: []) == [unrelated, imported])
    }

    static func library() throws {
        var master = lesson()
        master.completedAt = at(4,12)
        let rows = expand([master])
        precondition(rows.filter { $0.completedAt != nil }.map(\.id) == [rows[0].id])
        let before = DateInterval(start: at(1,0,1,2025), end: at(10,0,1,2025))
        let after = DateInterval(start: at(1,0,1,2029), end: at(10,0,1,2029))
        func outside(_ items: [DeadlineItem], _ range: DateInterval) -> [DeadlineItem] {
            LocalSeries.library(items, windows: [range], now: range.start)
        }
        precondition(outside([master], before) == [rows[0]])
        precondition(outside([master], after) == [rows[7]])
        precondition(outside([master], term) == rows)
        let remaining = try LocalSeries.changing([master], original: rows[0], changes: nil, scope: .occurrence)
        precondition(outside(remaining, before) == [rows[1]])
        let shortened = try LocalSeries.changing(remaining, original: rows[7], changes: nil, scope: .occurrence)
        precondition(outside(shortened, after) == [rows[6]])
        var moved = rows[4]
        moved.due = at(1)
        moved.end = at(1,11)
        let updated = try LocalSeries.changing(shortened, original: rows[4], changes: moved, scope: .occurrence)
        let listed = outside(updated, before)
        precondition(listed.count == 1 && listed[0].due == moved.due && listed[0].id == moved.id)
        precondition(LocalSeries.current(listed[0], in: updated))
        let empty = try LocalSeries.changing(remaining, original: rows[1], changes: nil, scope: .future)
        precondition(outside(empty, before).isEmpty && outside(empty, after).isEmpty)
        var eternal = DeadlineItem(title: "Daily", due: at(1,9,1,1902))
        eternal.repeatRule = RepeatRule(frequency: .daily)
        let annual = DeadlineItem(title: "One-off", due: at(8))
        let result = LocalSeries.library([eternal, annual], windows: [], now: at(25,9,7,9050))
        precondition(result.count == 2 && result[0] == annual && result[1].due == at(25,9,7,9050))
        print("PASS library locates out-of-window series, skips deletions, retains first completion and respects moved dates")
    }

    static func edits() throws {
        let master = lesson()
        let original = expand([master])
        precondition(LocalSeries.valid(master) && original.count == 8 && Set(original.map(\.id)).count == 8)
        precondition(original.allSatisfy { $0.localSeriesID == master.id && LocalSeries.current($0, in: [master]) })
        let first = original[0]
        var moved = first
        moved.due = at(6,14,2)
        moved.end = at(6,16,2)
        moved.title = "Make-up class"
        moved.manualArea = .life
        moved.meeting = MeetingDetails(location: "Studio")
        let updated = try LocalSeries.changing([master], original: first, changes: moved, scope: .occurrence)
        let feb = LocalSeries.visible(updated, windows: [DateInterval(start: at(6,1,2), end: at(6,18,2))])
        precondition(feb.count == 1 && feb[0].isRepeatException && feb[0].id == first.id)
        precondition(feb[0].area == .life && feb[0].meeting == moved.meeting)
        precondition(expand(updated).filter { $0.id != first.id } == Array(original.dropFirst()))
        precondition(!LocalSeries.current(first, in: updated) && LocalSeries.current(original[1], in: updated))
        precondition(!LocalSeries.permits(feb[0], scope: .future, changingTo: weekly))
        let complete = try LocalSeries.toggle(updated, item: feb[0])
        let readBack = try JSONDecoder().decode([DeadlineItem].self, from: JSONEncoder().encode(complete))
        let done = expand(readBack)
        precondition(readBack.count == 1 && done.filter { $0.completedAt != nil }.map(\.id) == [first.id])
        precondition(done.last?.meeting == moved.meeting)
        let restored = try LocalSeries.toggle(readBack, item: done.last!)
        precondition(restored == updated)
        var pending = original[2]
        pending.deletionScope = .future
        precondition(!LocalSeries.deletionAffects(pending, feb[0]))
        precondition(LocalSeries.deletionAffects(pending, original[7]))
        let remaining = try LocalSeries.changing(restored, original: pending, changes: nil, scope: .future)
        precondition(expand(remaining).map(\.id) == [original[1].id,first.id])
        let removed = try LocalSeries.changing(remaining, original: expand(remaining)[1], changes: nil, scope: .occurrence)
        precondition(expand(removed).count == 1 && LocalSeries.valid(removed[0]))
        let gone = try LocalSeries.changing(removed, original: expand(removed)[0], changes: nil, scope: .series)
        precondition(gone.isEmpty)
        var ddl = master
        ddl.end = nil
        let ddls = expand([ddl])
        let checked = try LocalSeries.toggle([ddl], item: ddls[3])
        let after = expand(checked)
        precondition(checked.count == 1 && checked[0].completedAt == nil)
        precondition(after[3].completedAt != nil && after[4].completedAt == nil && after[4].end == nil)
        precondition(!after[3].isRepeatException)
        let undone = try LocalSeries.toggle(checked, item: after[3])
        precondition(undone == [ddl])
    }

    static func splitAndMove() throws {
        let master = lesson()
        let original = expand([master])
        let row = original[3]
        let completed = try LocalSeries.toggle([master], item: original[4])
        let excluded = try LocalSeries.changing(completed, original: original[5], changes: nil, scope: .occurrence)
        var moved = row
        moved.due = at(14,14)
        moved.end = at(14,15)
        moved.title = "Rescheduled"
        let split = try LocalSeries.changing(excluded, original: row, changes: moved, scope: .future)
        precondition(split.count == 2 && split[0].id == master.id && split[1].id != master.id)
        precondition(split[1].repeatRule == RepeatRule(frequency: .weekly, weekdays: [3,5], count: 5))
        let edited = expand(split)
        precondition(edited.count == 7 && edited.prefix(3).map(\.id) == original.prefix(3).map(\.id))
        precondition(edited[3].due == at(14,14) && edited[3].end == at(14,15) && edited[3].title == moved.title)
        precondition(edited[4].completedAt != nil && edited[4].due == at(19,14))
        precondition(edited[5].due == at(26,14))
        let all = try LocalSeries.changing(excluded, original: row, changes: moved, scope: .series)
        let shifted = expand(all)
        precondition(all.count == 1 && shifted.count == 7 && shifted.first?.due == at(5,14))
        precondition(shifted[4].completedAt != nil && shifted.last?.due == at(28,14))
        let final = try LocalSeries.changing([master], original: original[7], changes: original[7], scope: .future)
        precondition(final.count == 2 && final[1].repeatRule == nil && expand(final).count == 8)
        var stopped = row
        stopped.repeatRule = nil
        let result = try LocalSeries.changing([master], original: row, changes: stopped, scope: .future)
        precondition(result.count == 2 && expand(result).count == 4 && result[1].due == row.due)
        let single = try LocalSeries.changing([master], original: row, changes: stopped, scope: .series)
        precondition(single.count == 1 && single[0].repeatRule == nil && single[0].due == master.due)
        var daily = row
        daily.repeatRule = RepeatRule(frequency: .daily, count: 3)
        let newPattern = try LocalSeries.changing([master], original: row, changes: daily, scope: .future)
        precondition(expand(newPattern).map(\.due) == [4,6,11,13,14,15].map { at($0) })
    }

    static func daylight() throws {
        var eastern = Calendar(identifier: .gregorian)
        eastern.timeZone = TimeZone(identifier: "America/Toronto")!
        var timed = DeadlineItem(title: "Overnight job", due: at(13,2,3,calendar:eastern))
        timed.localSeriesTimeZone = eastern.timeZone.identifier
        timed.repeatRule = RepeatRule(frequency: .daily, count: 3)
        let march = DateInterval(start: at(10,0,3),end: at(20,0,3))
        let timedRows = LocalSeries.visible([timed], windows: [march])
        precondition(timedRows.map(\.due) == [13,15,16].map { at($0,2,3,calendar:eastern) })
        for (day, month) in [(14,3), (7,11)] {
            let start = at(day-1,0,month,calendar:eastern)
            var allDay = DeadlineItem(title: "Event", due: start, end: at(day,0,month,calendar:eastern), allDay: true)
            allDay.localSeriesTimeZone = eastern.timeZone.identifier
            allDay.repeatRule = RepeatRule(frequency: .daily, count: 3)
            let window = DateInterval(start: at(day-2,0,month), end: at(day+3,0,month))
            let values = LocalSeries.visible([allDay], windows: [window])
            precondition(values.count == 3 && values[1].due == at(day,0,month) && values[1].end == at(day+1,0,month))
            var longer = values[1]
            longer.end = at(day+2,0,month)
            let change = try LocalSeries.changing([allDay], original: values[1], changes: longer, scope: .series)
            let revised = LocalSeries.visible(change, windows: [window])
            precondition(revised.count == 3 && revised[0].end == at(day+1,0,month))
            precondition(revised[1].end == at(day+2,0,month) && revised[2].end == at(day+3,0,month))
        }
    }

    static func safeguards() throws {
        var master = lesson()
        let original = expand([master])
        var replacement = original[2]
        replacement.repeatRule = nil
        fails { _ = try LocalSeries.changing([master], original: original[2], changes: replacement, scope: .occurrence) }
        replacement = original[2]
        replacement.targetID = "unexpected"
        fails { _ = try LocalSeries.changing([master], original: original[2], changes: replacement, scope: .series) }
        var stale = original[2]
        stale.title = "unrelated"
        fails { _ = try LocalSeries.toggle([master], item: stale) }
        fails { _ = try LocalSeries.changing([master], original: stale, changes: nil, scope: .series) }
        master.repeatExceptions = [LocalException(slot: at(5), deleted: true)]
        precondition(!LocalSeries.valid(master))
        master.repeatExceptions = [LocalException(slot: at(6), deleted: true),LocalException(slot: at(6), deleted: true)]
        precondition(!LocalSeries.valid(master))
        precondition(!LocalSeries.valid(original[1]))
        master = lesson()
        master.repeatRule?.interval = 2
        let alternating = expand([master])
        var shifted = alternating[1]
        shifted.due = at(11)
        shifted.end = at(11,11)
        fails { _ = try LocalSeries.changing([master], original: alternating[1], changes: shifted, scope: .series) }
    }

    static func main() throws {
        cursors()
        try library()
        try edits()
        try splitAndMove()
        try daylight()
        try safeguards()
        print("PASS local repeat previews, bounded windows, independent completion, exceptions, edits, deletion, DST and stale updates")
    }
}
