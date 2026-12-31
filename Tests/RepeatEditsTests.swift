// SPDX-License-Identifier: GPL-3.0-only
import Foundation

// Pure snapshots only. No event store, account access or saved test events.
@main
struct RepeatEditsTests {
    private static let work = CalendarChoice(id: "work", title: "Work", account: "Test", writable: true)
    private static let weekly = RepeatRule(frequency: .weekly, weekdays: [2, 4], count: 5)

    private static func date(_ day: Int, _ hour: Int = 9, in c: Calendar = Calendar(identifier: .gregorian)) -> Date {
        c.date(from: DateComponents(year: 2027, month: 1, day: day, hour: hour))!
    }

    // Five slots on Jan 4, 6, 11, 13 and 18. Moved exceptions retain their original slot.
    private static func row(_ day: Int = 11, movedTo: Int? = nil, calendar: CalendarChoice = work,
                            ddl: Bool = false, allDay: Bool = false, cancelled: Bool = false,
                            declined: Bool = false, owner: Bool = true, zone: String? = nil) -> CalendarOccurrence {
        var c = Calendar(identifier: .gregorian)
        if let zone { c.timeZone = TimeZone(identifier: zone)! }
        let title = ddl ? "【DDL】Report" : "Review"
        let hour = allDay ? 0 : 9
        let first = date(4, hour, in: c)
        let slot = date(day, hour, in: c)
        let start = date(movedTo ?? day, hour, in: c)
        let detached = movedTo != nil
        func end(_ d: Date) -> Date {
            allDay ? c.date(byAdding: .day, value: 1, to: d)! : d.addingTimeInterval(ddl ? 60 : 3600)
        }
        let instance = RepeatInstance(date: slot, detached: detached, masterStart: detached ? nil : first,
            masterEnd: detached ? nil : end(first), masterTitle: detached ? nil : title,
            masterAllDay: detached ? nil : allDay, masterID: detached ? nil : "master", timeZone: zone)
        return CalendarOccurrence(calendar: calendar, uid: "series", occurrence: slot, title: title,
            start: start, end: end(start), allDay: allDay, cancelled: cancelled, declined: declined,
            organizedByMe: owner, eventID: detached ? "exception-\(day)" : "master", externalID: "series",
            isDetached: detached, hasRecurrenceRules: !detached, repeatRule: detached ? nil : weekly,
            repeatInstance: instance)
    }

    private static func item(_ row: CalendarOccurrence) -> DeadlineItem {
        CalendarOccurrence.visible([row], selected: [row.calendar.id], onlyMine: false).first!
    }

    private static func rejects(_ original: DeadlineItem, _ draft: DeadlineItem, _ scope: RepeatScope,
                                _ expected: CalendarWriteError, line: UInt = #line) {
        do {
            _ = try RepeatEditPlan(original, draft: draft, scope: scope)
            preconditionFailure("Unexpectedly accepted edit at line \(line)")
        } catch {
            precondition((error as? CalendarWriteError) == expected, "Wrong error at line \(line)")
        }
    }

    private static func permissions() {
        let valid = row()
        precondition(valid.editableRepeat && !valid.editable)
        precondition(CalendarOccurrence.editableIDs(in: [valid, valid]) == [valid.id])
        var readOnly = work, birthdays = work
        readOnly.writable = false
        birthdays.birthdaySource = true
        for denied in [row(calendar: readOnly), row(calendar: birthdays), row(cancelled: true),
                       row(declined: true), row(owner: false)] {
            precondition(!denied.editableRepeat)
            precondition(CalendarOccurrence.editableIDs(in: [valid, denied]).isEmpty)
        }
        let invalid: [(inout CalendarOccurrence) -> Void] = [
            { $0.hasAttendees = true }, { $0.hasRecurrenceRules = false }, { $0.repeatRule = nil },
            { $0.eventID = "" }, { $0.eventID = "other" }, { $0.isDetached = true },
            { $0.repeatInstance = nil }, { $0.repeatInstance = row(6).repeatInstance }
        ]
        for change in invalid {
            var denied = valid
            change(&denied)
            precondition(!denied.editableRepeat)
            precondition(CalendarOccurrence.editableIDs(in: [denied, valid]).isEmpty)
        }
        let original = item(valid)
        precondition(original.permits(.occurrence, changingTo: weekly))
        precondition(!original.permits(.occurrence, changingTo: nil))
        for scope in [RepeatScope.future, .series] {
            precondition(original.permits(scope, changingTo: nil))
            precondition(original.permits(scope, changingTo: RepeatRule(frequency: .daily)))
        }
        let corrupt: [(inout DeadlineItem) -> Void] = [
            { $0.source = nil }, { $0.special = .anniversary }, { $0.calendarLink?.lastSpecial = .birthday },
            { $0.repeatInstance = nil }, { $0.calendarLink = nil }, { $0.calendarLink?.eventID = "" }
        ]
        for change in corrupt {
            var denied = original
            change(&denied)
            for scope in [RepeatScope.occurrence, .future, .series] {
                precondition(!denied.permits(scope, changingTo: weekly))
            }
        }
        var draft = original
        draft.calendarLink?.calendarID = "personal"
        rejects(original, draft, .series, .changed)
        draft = original
        draft.id = UUID()
        rejects(original, draft, .future, .changed)
        draft = original
        draft.repeatInstance = row(13).repeatInstance
        rejects(original, draft, .occurrence, .changed)
    }

    private static func edits() throws {
        let original = item(row())
        var cached = DeadlineItem(title: "Review", due: date(4), end: date(4, 10))
        cached.calendarLink = item(row(4)).calendarLink
        cached.syncEnabled = true
        let remote = [item(row(6)), original, item(row(13))]
        precondition(CalendarMerge.visible(local: [cached], remote: remote) == remote)
        precondition(CalendarMerge.ingest(cached, from: remote) == cached)
        var draft = original
        draft.due = date(12, 15)
        draft.end = date(12, 17)
        let single = try RepeatEditPlan(original, draft: draft, scope: .occurrence)
        precondition(single.start == draft.due && single.end == draft.end && single.rule == nil)
        let series = try RepeatEditPlan(original, draft: draft, scope: .series)
        precondition(series.start == date(5, 15) && series.end == date(5, 17))
        precondition(series.rule == RepeatRule(frequency: .weekly, weekdays: [3, 5], count: 5))
        let future = try RepeatEditPlan(original, draft: draft, scope: .future)
        precondition(future.start == draft.due && future.end == draft.end)
        precondition(future.rule == RepeatRule(frequency: .weekly, weekdays: [3, 5], count: 3))
        let last = item(row(18))
        let final = try RepeatEditPlan(last, draft: last, scope: .future)
        precondition(final.start == last.due && final.rule == nil)

        draft.repeatRule = RepeatRule(frequency: .weekly, weekdays: [6], count: 8)
        rejects(original, draft, .occurrence, .changed)
        let friday = try RepeatEditPlan(original, draft: draft, scope: .future)
        precondition(friday.start == date(15, 15) && friday.end == date(15, 17) && friday.rule == draft.repeatRule)
        draft.repeatRule = nil
        let stop = try RepeatEditPlan(original, draft: draft, scope: .future)
        precondition(stop.start == draft.due && stop.rule == nil)
        draft.repeatRule = RepeatRule(frequency: .weekly, weekdays: [6], until: date(14))
        rejects(original, draft, .future, .recurrence)
        draft = original
        draft.end = draft.due
        rejects(original, draft, .series, .recurrence)

        let exception = row(13, movedTo: 8)
        let moved = item(exception)
        precondition(exception.editableRepeat && moved.permits(.occurrence, changingTo: nil))
        precondition(!moved.permits(.occurrence, changingTo: weekly))
        let one = try RepeatEditPlan(moved, draft: moved, scope: .occurrence)
        precondition(one.start == date(8) && one.rule == nil)
        rejects(moved, moved, .series, .changed)
        rejects(moved, moved, .future, .changed)

        // Jan 4/6 on alternate weeks shifted five days would start Jan 9
        // and resume Jan 18. A series edit must not silently skip Jan 11.
        var alternating = item(row(6))
        alternating.repeatRule?.interval = 2
        draft = alternating
        draft.due = date(11)
        draft.end = date(11, 10)
        rejects(alternating, draft, .series, .recurrence)
        let split = try RepeatEditPlan(alternating, draft: draft, scope: .future)
        precondition(split.start == date(11) && split.rule?.count == 4)
    }

    private static func deadlinesAndAllDay() throws {
        let ddl = item(row(ddl: true, zone: "America/Toronto"))
        precondition(ddl.title == "Report" && ddl.end == nil && ddl.displayDeadline)
        var renamed = ddl
        renamed.title = "Final"
        let template = CalendarDraft(renamed)
        precondition(template.free && template.title == "【DDL】Final")
        for scope in [RepeatScope.occurrence, .future, .series] {
            let change = try RepeatEditPlan(ddl, draft: renamed, scope: scope)
            precondition(change.calendar.timeZone.identifier == "America/Toronto")
            precondition(change.start == date(scope == .series ? 4 : 11, in: change.calendar))
            precondition(change.end.timeIntervalSince(change.start) == 60)
            precondition(change.rule?.count == (scope == .series ? 5 : scope == .future ? 3 : nil))
        }
        let all = item(row(allDay: true))
        var extended = all
        extended.end = date(13, 0)
        let change = try RepeatEditPlan(all, draft: extended, scope: .series)
        precondition(change.start == date(4, 0) && change.end == date(6, 0) && change.rule == weekly)
    }

    private static func deletions() {
        var selected = item(row())
        let earlier = item(row(6)), later = item(row(13))
        let earlierMovedLater = item(row(6, movedTo: 20)), laterMovedEarlier = item(row(13, movedTo: 8))
        let other = CalendarChoice(id: "other", title: "Other", account: "Test", writable: true)
        var unrelated = later
        unrelated.calendarLink?.externalID = "another-series"
        unrelated.calendarLink?.eventID = "another-master"
        for scope in [RepeatScope.occurrence, .future, .series] {
            selected.deletionScope = scope
            precondition(selected.deletionAffects(selected))
            precondition(!selected.deletionAffects(unrelated))
            precondition(!selected.deletionAffects(item(row(13, calendar: other))))
            for before in [earlier, earlierMovedLater] {
                precondition(selected.deletionAffects(before) == (scope == .series))
            }
            for after in [later, laterMovedEarlier] {
                precondition(selected.deletionAffects(after) == (scope != .occurrence))
            }
        }
    }

    @MainActor private static func undo() {
        let queue = DeletionQueue()
        precondition(queue.delay == .seconds(10))
        queue.commit = { _, _ in fatalError("Undo must not touch the calendar") }
        var first = item(row(4)), middle = item(row(11))
        let later = item(row(13)), exception = item(row(18, movedTo: 7))
        middle.deletionScope = .future
        first.deletionScope = .occurrence
        queue.enqueue(middle)
        precondition(!queue.contains(first) && queue.contains(later) && queue.contains(exception))
        queue.enqueue(first)
        precondition(queue.contains(first) && queue.pending.count == 2)
        precondition(queue.undoLatest() && !queue.contains(first) && queue.contains(later))
        precondition(queue.undoLatest() && !queue.contains(later) && !queue.contains(exception))
        middle.deletionScope = .series
        queue.enqueue(middle)
        precondition(queue.contains(first) && queue.contains(exception))
        precondition(queue.undoLatest() && queue.isEmpty && !queue.undoLatest())
    }

    @MainActor static func main() throws {
        permissions()
        try edits()
        try deadlinesAndAllDay()
        deletions()
        undo()
        print("PASS repeat editing, protected exceptions, scoped deletion and stacked undo")
    }
}
