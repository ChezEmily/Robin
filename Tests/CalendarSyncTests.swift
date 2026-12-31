// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import EventKit

// Synthetic objects only. EKEvent needs a store for its initializer.
// No permission request, calendar read or write is made by these tests.
@main
struct CalendarSyncTests {
    private static let syntheticStore = EKEventStore()

    private static func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ minute: Int = 0) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        return cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: minute))!
    }

    private static func remote(_ link: MemoCalendarLink) -> DeadlineItem {
        var event = DeadlineItem(title: link.lastTitle, due: link.lastStart, end: link.lastEnd,
                                 source: "模拟日历", allDay: link.lastAllDay)
        event.calendarLink = link
        return event
    }

    static func main() {
        testEventKitBoundaries()
        testExtraDayCandidates()
        testLunarBatch()
        testDeadlineAndMerge()
        testIntervals()
        testAnnualSeries()
        testMutationSpan()
        testImportedUpdate()
        testMeetingDetails()
        testLinkedDeletion()
        testImportedDeletion()
        testRemoteChecks()
        testPhoneEdits()
        testCachedPresence()
        print("PASS calendar drafts, scoped deduplication, remote edits, annual events and local opt-out")
    }

    private static func checkAllDay(_ start: Date, _ end: Date, yearly: Bool = false) {
        let event = EKEvent(eventStore: syntheticStore)
        event.setRobinDates(start: start, end: end, allDay: true)
        if yearly {
            event.addRecurrenceRule(EKRecurrenceRule(recurrenceWith: .yearly, interval: 1, end: nil))
        }
        // Check EventKit's own fields as well as the round-trip. A matching
        // pair of faulty conversions could otherwise hide an extra day.
        precondition(event.isAllDay && event.startDate == start)
        precondition(event.endDate == end.addingTimeInterval(-1))
        precondition(event.robinEnd == end)
    }

    private static func testEventKitBoundaries() {
        let first = date(2027, 6, 18), next = date(2027, 6, 19)
        checkAllDay(first, next)
        checkAllDay(first, next, yearly: true)
        checkAllDay(first, date(2027, 6, 20))
        checkAllDay(date(2027, 12, 30), date(2028, 1, 2))
        // These days last 23 and 25 hours respectively in North America.
        checkAllDay(date(2027, 3, 14), date(2027, 3, 15))
        checkAllDay(date(2027, 11, 7), date(2027, 11, 8))

        // Reproduce the original direct write and verify that a real two-day
        // event is not silently shortened by the read conversion.
        let event = EKEvent(eventStore: syntheticStore)
        event.isAllDay = true
        event.startDate = first
        event.endDate = next
        precondition(event.endDate == date(2027, 6, 20).addingTimeInterval(-1))
        precondition(event.robinEnd == date(2027, 6, 20))
        event.setRobinDates(start: first, end: next, allDay: true)
        precondition(event.endDate == next.addingTimeInterval(-1) && event.robinEnd == next)

        // A timed event ending at midnight must keep its exact end, even
        // when converting an existing all-day event to a timed one.
        let evening = date(2027, 6, 18, 21, 30)
        event.setRobinDates(start: evening, end: next, allDay: false)
        precondition(!event.isAllDay && event.startDate == evening)
        precondition(event.endDate == next && event.robinEnd == next)
        let late = next.addingTimeInterval(-1)
        event.setRobinDates(start: evening, end: late, allDay: false)
        precondition(event.endDate == late && event.robinEnd == late)
        print("PASS unsaved EventKit all-day boundaries, yearly and multi-day spans, DST and timed midnight")
    }

    private static func testLunarBatch() {
        let cal = Calendar(identifier: .gregorian)
        let base = date(2026, 1, 1)
        var row = DeadlineItem(title: "示例生日", due: base, end: date(2026, 1, 2), allDay: true)
        row.special = .birthday
        row.lunar = LunarBirthday(month: 8, day: 15)
        row.syncEnabled = true
        row.targetID = "life"
        let a = try! LunarBatch(row, now: base, extending: false)
        precondition(a.entries.count == 5 && a.entries.allSatisfy { $0.original == nil && $0.snapshot.lastAllDay })
        let links = a.entries.enumerated().map { i, entry -> MemoCalendarLink in
            var link = entry.snapshot
            link.eventID = "event\(i)"
            link.externalID = "server\(i)"
            return link
        }
        precondition(links[0].lastStart == date(2026, 9, 25) && links[1].lastStart == date(2027, 9, 15))
        precondition(links.allSatisfy { LunarBirthday(date: $0.lastStart) == row.lunar })
        for link in links {
            precondition(cal.dateInterval(of: .day, for: link.lastStart)?.end == link.lastEnd)
            checkAllDay(link.lastStart, link.lastEnd)
        }
        row.lunarLinks = links
        row.calendarLink = links.first
        precondition(!LunarBatch.needsExtension(row, now: date(2026, 9, 25, 23)))
        precondition(LunarBatch.needsExtension(row, now: date(2026, 9, 26)))
        let b = try! LunarBatch(row, now: date(2026, 9, 26), extending: true)
        precondition(b.history == [links.first!] && b.entries.prefix(4).allSatisfy(\.unchanged))
        precondition(b.entries.last!.original == nil && cal.component(.year, from: b.entries.last!.snapshot.lastStart) == 2031)
        var change = row
        change.title = "新名字"
        change.lunar = LunarBirthday(month: 9, day: 9)
        let edit = try! LunarBatch(change, now: base, extending: false)
        precondition(edit.entries.map { $0.original! } == links)
        precondition(edit.entries.allSatisfy { !$0.unchanged && $0.snapshot.lastTitle == "【生日】新名字" })
        precondition((try? LunarBatch(change, now: date(2026, 9, 26), extending: true)) == nil)
        var history = row
        history.lunar = LunarBirthday(month: 1, day: 1)
        history.title = "新名字"
        if Date() >= links[0].lastEnd {
            let old = history.occurrence(onOrAfter: base)
            precondition(old.due == links[0].lastStart && old.title == row.title)
        }
        var duplicate = row
        duplicate.lunarLinks![1] = links[0]
        precondition((try? LunarBatch.validatedLinks(duplicate)) == nil)
        var incomplete = row
        incomplete.lunarLinks?.removeLast()
        precondition((try? LunarBatch.validatedLinks(incomplete)) == nil)
        var wrong = row
        wrong.targetID = "work"
        precondition((try? LunarBatch.validatedLinks(wrong)) == nil)
        let incoming = links.map(remote)
        precondition(CalendarMerge.visible(local: [row], remote: incoming) == [row])
        precondition(CalendarMerge.ingest(row, from: incoming) == row)
        var edited = incoming[2]
        edited.calendarLink?.lastTitle = "Phone edit"
        let flagged = CalendarMerge.ingest(row, from: [edited])
        precondition(flagged.lunar == row.lunar && flagged.title == row.title && flagged.syncIssue != nil)
        precondition(!LunarBatch.needsExtension(flagged, now: date(2031, 1, 1)))
        var temporarilyUnavailable = row
        temporarilyUnavailable.syncIssue = CalendarWriteError.unavailable.rawValue
        precondition(LunarBatch.needsExtension(temporarilyUnavailable, now: date(2031, 1, 1)))
        let source = CalendarChoice(id: "life", title: "生活", account: "Google", writable: true)
        var event = CalendarOccurrence(calendar: source, uid: "event0", occurrence: nil, title: links[0].lastTitle,
            start: links[0].lastStart, end: links[0].lastEnd, allDay: true, cancelled: false, declined: false,
            organizedByMe: true, eventID: "event0", externalID: "server0")
        try! LunarBatch.check(links[0], observed: event)
        event.hasAttendees = true
        precondition((try? LunarBatch.check(links[0], observed: event)) == nil)
        event.hasAttendees = false
        event.hasRecurrenceRules = true
        precondition((try? LunarBatch.check(links[0], observed: event)) == nil)
        event.hasRecurrenceRules = false
        event.eventID = "lookalike"
        precondition((try? LunarBatch.check(links[0], observed: event)) == nil)
        print("PASS 5 lunar dates, annual renewal, editing, deduplication, history and protected deletes")
    }

    private static func testExtraDayCandidates() {
        let start = date(2027, 6, 18), end = date(2027, 6, 19)
        let link = MemoCalendarLink(calendarID: "test", eventID: "unique", externalID: "uid",
                                    lastTitle: "All day", lastStart: start, lastEnd: end,
                                    lastAllDay: true, lastSpecial: nil)
        var original = DeadlineItem(title: "All day", due: start, end: end, allDay: true)
        original.syncEnabled = true
        original.calendarLink = link
        original.targetID = link.calendarID
        var old = link
        old.lastEnd = date(2027, 6, 20)
        precondition(AllDayCandidate.canCheck(original))
        let candidate = AllDayCandidate(item: original, observed: old)
        precondition(candidate.mutationSpan(occurrence: nil, rules: [], recurring: false) == .thisEvent)
        let yearly = EKRecurrenceRule(recurrenceWith: .yearly, interval: 1, end: nil)
        precondition(candidate.mutationSpan(occurrence: start, rules: [yearly], recurring: true) == nil)
        precondition(CalendarMerge.ingest(original, from: [remote(old)]) == original)
        for invalidate in [
            { (l: inout MemoCalendarLink) in l.lastTitle = "Renamed" },
            { $0.calendarID = "another" }, { $0.externalID = "another" }, { $0.eventID = "another" },
            { $0.lastEnd = date(2027,6,21) }, { $0.lastStart = date(2027,6,19) }, { $0.lastAllDay = false }
        ] as [(inout MemoCalendarLink) -> Void] {
            var wrong = old
            invalidate(&wrong)
            precondition(!AllDayCandidate.isExtraDay(intended: link, observed: wrong))
        }
        var corrected = original
        corrected.calendarLink?.correctedAllDay = true
        precondition(!AllDayCandidate.canCheck(corrected))
        precondition(CalendarMerge.ingest(corrected, from: [remote(old)]).end == old.lastEnd)
        var annual = original
        annual.special = .birthday
        annual.calendarLink?.lastSpecial = .birthday
        annual.calendarLink?.lastTitle = "【生日】Example"
        old.lastSpecial = .birthday
        old.lastTitle = "【生日】Example"
        let birthday = AllDayCandidate(item: annual, observed: old)
        precondition(birthday.mutationSpan(occurrence: start, rules: [yearly], recurring: true) == .futureEvents)
        precondition(birthday.mutationSpan(occurrence: nil, rules: [], recurring: false) == nil)
        precondition(birthday.mutationSpan(occurrence: start, rules: [yearly,yearly], recurring: true) == nil)
        print("PASS optional legacy all-day review, exact IDs, date guards, annual and intentional extensions")
    }

    // The title and first date can stay unchanged when another device changes
    // the recurrence. Exercise the same decision used by edits and deletions.
    private static func testMutationSpan() {
        let first = date(2027, 9, 6)
        let link = MemoCalendarLink(calendarID: "demo", eventID: "series", externalID: "sample",
            lastTitle: "【生日】示例", lastStart: first, lastEnd: date(2027, 9, 7),
            lastAllDay: true, lastSpecial: .birthday)
        func yearly(month: Int, day: Int) -> EKRecurrenceRule {
            EKRecurrenceRule(recurrenceWith: .yearly, interval: 1, daysOfTheWeek: nil,
                daysOfTheMonth: [NSNumber(value: day)], monthsOfTheYear: [NSNumber(value: month)],
                weeksOfTheYear: nil, daysOfTheYear: nil, setPositions: nil, end: nil)
        }
        let simple = EKRecurrenceRule(recurrenceWith: .yearly, interval: 1, end: nil)
        let monthly = EKRecurrenceRule(recurrenceWith: .monthly, interval: 1, end: nil)
        let limited = EKRecurrenceRule(recurrenceWith: .yearly, interval: 1, end: EKRecurrenceEnd(occurrenceCount: 2))
        func span(_ rules: [EKRecurrenceRule], on snapshot: MemoCalendarLink = link) -> EKSpan? {
            snapshot.mutationSpan(hasRecurrenceRules: true, occurrence: first, rules: rules)
        }
        precondition(span([simple]) == .futureEvents)
        precondition(span([yearly(month: 9, day: 6)]) == .futureEvents)
        let multipleMonths = EKRecurrenceRule(recurrenceWith: .yearly, interval: 1, daysOfTheWeek: nil,
            daysOfTheMonth: [6], monthsOfTheYear: nil, weeksOfTheYear: nil,
            daysOfTheYear: nil, setPositions: nil, end: nil)
        precondition(span([multipleMonths]) == nil, "An unconstrained day of each month is not a simple birthday")
        for rules in [[], [monthly], [limited], [simple, simple], [yearly(month: 10, day: 6)],
                      [yearly(month: 9, day: 7)]] {
            precondition(span(rules) == nil)
        }
        precondition(link.mutationSpan(hasRecurrenceRules: true, occurrence: nil, rules: [simple]) == nil)
        precondition(link.mutationSpan(hasRecurrenceRules: true, occurrence: date(2028, 9, 6), rules: [simple]) == nil)
        var changed = link
        changed.lastEnd = date(2027, 9, 8)
        precondition(span([simple], on: changed) == nil)
        changed = link
        changed.lastTitle = "示例"
        precondition(span([simple], on: changed) == nil)
        changed.lastSpecial = nil
        precondition(span([simple], on: changed) == nil)
        precondition(changed.mutationSpan(hasRecurrenceRules: false, occurrence: nil, rules: [simple]) == nil)
        precondition(changed.mutationSpan(hasRecurrenceRules: false, occurrence: nil, rules: []) == .thisEvent)
        print("PASS shared edit and deletion guard for changed recurrence, first occurrence and annual marker")
    }

    private static func testCachedPresence() {
        let initial = date(2027, 1, 10, 9)
        let source = MemoCalendarLink(calendarID: "life", eventID: "mac", externalID: "google",
            lastTitle: "运动", lastStart: initial, lastEnd: initial.addingTimeInterval(3600),
            lastAllDay: false, lastSpecial: nil)
        var row = DeadlineItem(title: "运动", due: initial, end: source.lastEnd)
        row.syncEnabled = true
        row.area = .life
        row.targetID = source.calendarID
        row.calendarLink = source
        var state = LinkedCalendarState()
        precondition(!state.needsLookup(row, visible: [])) // untouched legacy cache
        _ = state.observe(row, remote: [remote(source)])
        precondition(state.needsLookup(row, visible: []))
        row.calendarRemoved = false
        state = LinkedCalendarState()
        precondition(!state.needsLookup(row, visible: [source]))
        precondition(state.needsLookup(row, visible: []))
        let first = state.verify(row, absent: [source], found: [], now: initial)
        precondition(first == row && state.needsRecheck)
        let soon = state.verify(row, absent: [source], found: [], now: initial.addingTimeInterval(1))
        precondition(soon == row)
        // An uncertain lookup, a changed source or a reappearing event resets the timer.
        let later = initial.addingTimeInterval(30)
        precondition(state.verify(row, absent: [], found: [], now: later) == row && !state.needsRecheck)
        precondition(state.verify(row, absent: [source], found: [], now: later) == row)
        state.retainChecks(for: [])
        precondition(!state.needsRecheck)
        precondition(state.verify(row, absent: [source], found: [], now: later) == row)
        let hidden = state.verify(row, absent: [source], found: [], now: later.addingTimeInterval(20))
        precondition(hidden.calendarRemoved == true && hidden.title == row.title && hidden.calendarLink == source)
        precondition(!state.needsLookup(hidden, visible: []))
        precondition(state.observe(hidden, remote: [remote(source)]) == row)
        var changed = source
        changed.lastStart = date(2027, 11, 1, 8)
        changed.lastEnd = changed.lastStart.addingTimeInterval(7200)
        let distant = state.verify(row, absent: [], found: [remote(changed)], now: later)
        precondition(distant.due == changed.lastStart && distant.end == changed.lastEnd && distant.area == .life)
        print("PASS two independent checks before hiding, recovery, old data isolation and long-range moves")
    }

    private static func testRemoteChecks() {
        let start = date(2027, 1, 8, 9)
        let saved = MemoCalendarLink(calendarID: "work", eventID: "device-event", externalID: "server-event",
                                     lastTitle: "读书会", lastStart: start, lastEnd: start.addingTimeInterval(3600),
                                     lastAllDay: false, lastSpecial: nil)
        let calendar = CalendarChoice(id: "work", title: "工作", account: "Google", writable: true, sourceID: "one")
        func moved(_ source: CalendarChoice) -> CalendarOccurrence {
            CalendarOccurrence(calendar: source, uid: "server-event", occurrence: nil, title: "下半年读书会",
                start: date(2027, 10, 1, 10), end: date(2027, 10, 1, 11), allDay: false, cancelled: false,
                declined: false, organizedByMe: true, eventID: "rebuilt-id", externalID: "server-event")
        }
        typealias Checked = ([MemoCalendarLink], [CalendarOccurrence])
        func check(_ links: [MemoCalendarLink], _ lookup: CalendarLinkCheck.Lookup, nearby: Bool = false,
                   source: String? = "one", allowed: Bool = true) -> Checked {
            CalendarLinkCheck.check(links, authorized: { allowed }, sourceID: { _ in source },
                lookup: { link, uid in
                    precondition(link.calendarID == "work" && link.eventID == "device-event" && uid == "server-event")
                    return lookup
                }, hasReplacement: { _ in nearby })
        }
        func unchanged(_ results: Checked, line: UInt = #line) {
            precondition(results.0.isEmpty && results.1.isEmpty, line: line)
        }
        precondition(check([saved], .absent).0 == [saved])
        unchanged(check([saved], .uncertain))
        unchanged(check([saved, saved], .absent))
        unchanged(check([saved], .absent, nearby: true))
        unchanged(check([saved], .absent, source: nil))
        unchanged(check([saved], .absent, allowed: false))
        for mutate in [
            { (s: inout MemoCalendarLink) in s.externalID = nil },
            { $0.externalID = $0.eventID }, { $0.externalID = " " }, { $0.eventID = "" },
            { $0.calendarID = "" }, { $0.lastSpecial = .birthday }, { $0.lastSpecial = .anniversary },
            { $0.lastEnd = $0.lastStart }
        ] as [(inout MemoCalendarLink) -> Void] {
            var invalid = saved
            mutate(&invalid)
            unchanged(check([invalid], .absent))
        }
        // Disconnect during any store query. No later query should run, and
        // the first row's provisional result must not escape the aborted read.
        var second = saved
        second.eventID = "second-device-event"
        second.externalID = "second-server-event"
        var third = saved
        third.eventID = "third-device-event"
        third.externalID = "third-server-event"
        for stopAt in ["source", "lookup", "replacement", "recheck"] {
            var auth = true
            var calls = 0
            func query(_ stage: String) {
                precondition(auth)
                calls += 1
                if calls > 4 && stage == stopAt { auth = false }
            }
            let revoked = CalendarLinkCheck.check([saved, second, third], authorized: { auth },
                sourceID: { _ in query(calls % 4 == 0 ? "source" : "recheck"); return "one" },
                lookup: { _, _ in query("lookup"); return .absent },
                hasReplacement: { _ in query("replacement"); return false })
            precondition(!auth)
            unchanged(revoked)
        }
        var origin = "one"
        let replaced = CalendarLinkCheck.check([saved], authorized: { true }, sourceID: { _ in origin },
            lookup: { _, _ in origin = "two"; return .absent }, hasReplacement: { _ in false })
        unchanged(replaced)
        let later = moved(calendar)
        let found = check([saved], .found(later))
        precondition(found.0.isEmpty && found.1.count == 1 && found.1[0].start == later.start)
        let different = CalendarChoice(id: "life", title: "生活", account: "Google", writable: true, sourceID: "one")
        unchanged(check([saved], .found(moved(different))))
        unchanged(check([saved], .found(later), source: "two"))
        for mutate in [
            { (e: inout CalendarOccurrence) in e.hasAttendees = true },
            { $0.isDetached = true }, { $0.hasRecurrenceRules = true }, { $0.externalID = "other" },
            { $0.eventID = "" }
        ] as [(inout CalendarOccurrence) -> Void] {
            var protected = later
            mutate(&protected)
            unchanged(check([saved], .found(protected)))
        }
        print("PASS direct link checks, distant reschedule, missing identifiers, moves, repeated events and source loss")
    }

    private static func testPhoneEdits() {
        let now = date(2027, 2, 22, 18)
        var local = DeadlineItem(title: "交初稿", due: now)
        local.syncEnabled = true
        local.targetID = "work"
        let original = CalendarDraft(local).snapshot(calendarID: "work", eventID: "one", externalID: "ext")
        local.calendarLink = original
        var phone = original
        phone.lastTitle = "改稿"
        let renamed = CalendarMerge.ingest(local, from: [remote(phone)])
        precondition(renamed.displayDeadline && renamed.title == "改稿")
        phone.lastEnd = now.addingTimeInterval(3600)
        let plan = CalendarMerge.ingest(renamed, from: [remote(phone)])
        precondition(plan.isPlan && plan.end == phone.lastEnd && !plan.displayDeadline)
        phone.lastEnd = now.addingTimeInterval(60)
        let short = CalendarMerge.ingest(plan, from: [remote(phone)])
        precondition(short.isPlan)
        phone.lastTitle = "【DDL】定稿"
        let point = CalendarMerge.ingest(short, from: [remote(phone)])
        precondition(point.displayDeadline && point.title == "定稿" && point.end == nil)
        let room = CalendarMeeting.read(location: " B002 ", notes: "其他私人备注", url: nil)
        precondition(room == MeetingDetails(location: "B002"))
        let invite = "https://meeting.tencent.com/dm/Example"
        let newDetails = CalendarMeeting.read(location: "B003", notes: "腾讯会议 · 会议号 000000001\n密码 000000",
                                              url: URL(string: invite))
        precondition(newDetails == MeetingDetails(location: "B003", platform: "腾讯会议",
                                                  meetingID: "000000001", meetingURL: invite))
        let zoom = "https://example-2.zoom.us/j/000000001?pwd=Example"
        precondition(CalendarMeeting.read(location: zoom, notes: nil, url: nil)?.meetingURL == zoom)
        precondition(CalendarMeeting.read(location: nil, notes: "会议密码：000000，私人备注", url: nil) == nil)
        precondition(CalendarMeeting.read(location: nil, notes: nil, url: URL(string: "https://zoom.us.example.org/j/000000001")) == nil)
        var update = remote(original)
        update.shareMeeting = true
        update.meeting = newDetails
        let withDetails = CalendarMerge.ingest(local, from: [update])
        precondition(withDetails.meeting == newDetails && withDetails.shareMeeting == true)
        local.meeting = room
        precondition(CalendarMerge.ingest(local, from: [update]).meeting == room)
        update.meeting = nil
        precondition(CalendarMerge.ingest(withDetails, from: [update]).meeting == nil)
        print("PASS phone edits to duration, DDL marker, meeting details and preserved historical private fields")
    }

    private static func testLinkedDeletion() {
        let start = date(2027, 5, 3, 12)
        var item = DeadlineItem(title: "课题讨论", due: start, end: start.addingTimeInterval(3600))
        item.targetID = "work"
        item.syncEnabled = true
        let saved = CalendarDraft(item).snapshot(calendarID: "work", eventID: "one", externalID: "abc")
        item.calendarLink = saved
        func observed(_ link: MemoCalendarLink, recurring: Bool = false, writable: Bool = true,
                      cancelled: Bool = false, owner: Bool? = nil, declined: Bool = false) -> CalendarOccurrence {
            let calendar = CalendarChoice(id: link.calendarID, title: "示例", account: "Google", writable: writable)
            return CalendarOccurrence(calendar: calendar, uid: "abc", occurrence: recurring ? link.lastStart : nil,
                title: link.lastTitle, start: link.lastStart, end: link.lastEnd, allDay: link.lastAllDay,
                cancelled: cancelled, declined: declined, organizedByMe: owner, eventID: link.eventID,
                externalID: link.externalID, hasRecurrenceRules: recurring)
        }
        func check(_ local: DeadlineItem, _ current: CalendarOccurrence, rules: [EKRecurrenceRule] = [],
                   _ expected: Result<EKSpan, CalendarDeleteError>, line: UInt = #line) {
            do {
                let span = try CalendarDeletion(local).span(for: current, rules: rules)
                precondition(expected == .success(span), "Unexpected delete allowed", line: line)
            } catch let error as CalendarDeleteError {
                precondition(expected == .failure(error), "Unexpected rejection \(error)", line: line)
            } catch { fatalError("Unexpected error \(error)", line: line) }
        }
        let event = observed(saved)
        check(item, event, .success(.thisEvent))
        var paused = item
        paused.syncEnabled = false
        paused.title = "仅改本机标题"
        check(paused, event, .success(.thisEvent))
        var point = DeadlineItem(title: "交材料", due: start)
        point.calendarLink = CalendarDraft(point).snapshot(calendarID: "work", eventID: "point", externalID: nil)
        point.targetID = "work"
        check(point, observed(point.calendarLink!), .success(.thisEvent))
        var later = observed(point.calendarLink!)
        later.externalID = "server assigned later"
        check(point, later, .success(.thisEvent))
        for mutate in [
            { (s: inout DeadlineItem) in s.targetID = "life" },
            { $0.targetID = nil }, { $0.source = "只读" }, { $0.calendarLink = nil },
            { $0.calendarLink?.eventID = "" }, { $0.calendarLink?.calendarID = ""; $0.targetID = "" },
            { $0.special = .anniversary }
        ] as [(inout DeadlineItem) -> Void] {
            var invalid = item
            mutate(&invalid)
            check(invalid, event, .failure(.changed))
        }
        for mutate in [
            { (s: inout MemoCalendarLink) in s.eventID = "two" },
            { $0.calendarID = "home" }, { $0.externalID = "conflict" }, { $0.externalID = nil },
            { $0.lastTitle += "!" }, { $0.lastStart = start.addingTimeInterval(1) },
            { $0.lastEnd = start.addingTimeInterval(7200) }, { $0.lastAllDay = true }
        ] as [(inout MemoCalendarLink) -> Void] {
            var different = saved
            mutate(&different)
            check(item, observed(different), .failure(.changed))
        }
        check(item, observed(saved, writable: false), .failure(.unavailable))
        check(item, observed(saved, cancelled: true), .failure(.missing))
        check(item, observed(saved, owner: false), .failure(.protected))
        check(item, observed(saved, declined: true), .failure(.protected))
        var invited = event
        invited.hasAttendees = true
        check(item, invited, .failure(.protected))
        var detached = event
        detached.isDetached = true
        check(item, detached, .failure(.protected))
        check(item, observed(saved, recurring: true), .failure(.protected))
        print("PASS exact linked deletion only, paused sync, identity and snapshot conflicts, protected invitations")

        let annualRule = EKRecurrenceRule(recurrenceWith: .yearly, interval: 1, end: nil)
        let monthly = EKRecurrenceRule(recurrenceWith: .monthly, interval: 1, end: nil)
        let everyOther = EKRecurrenceRule(recurrenceWith: .yearly, interval: 2, end: nil)
        let limited = EKRecurrenceRule(recurrenceWith: .yearly, interval: 1, end: EKRecurrenceEnd(occurrenceCount: 3))
        check(item, event, rules: [annualRule], .failure(.protected))
        for kind in [SpecialDay.birthday, .anniversary] {
            var annual = DeadlineItem(title: "示例", due: date(1996, 9, 6), end: date(1996, 9, 7), allDay: true)
            annual.special = kind
            annual.targetID = "life"
            let first = CalendarDraft(annual, now: start).snapshot(calendarID: "life", eventID: "series", externalID: "uid")
            annual.calendarLink = first
            let firstOccurrence = observed(first, recurring: true)
            check(annual, firstOccurrence, rules: [annualRule], .success(.futureEvents))
            for rules in [[], [annualRule, annualRule], [monthly], [everyOther], [limited]] {
                check(annual, firstOccurrence, rules: rules, .failure(.protected))
            }
            check(annual, observed(first), rules: [annualRule], .failure(.protected))
            var next = first
            next.lastStart = date(2028, 9, 6)
            next.lastEnd = date(2028, 9, 7)
            check(annual, observed(next, recurring: true), rules: [annualRule], .failure(.changed))
            annual.calendarLink?.lastTitle = "普通重复安排"
            check(annual, firstOccurrence, rules: [annualRule], .failure(.protected))
        }
        print("PASS explicit full-series deletion only for original simple annual birthdays and anniversaries")
    }

    private static func testImportedDeletion() {
        let start = date(2027, 5, 3, 12)
        let calendar = CalendarChoice(id: "life", title: "生活", account: "Google", writable: true)
        let source = CalendarOccurrence(calendar: calendar, uid: "remote", occurrence: nil, title: "球赛",
            start: start, end: start.addingTimeInterval(7200), allDay: false, cancelled: false,
            declined: false, organizedByMe: nil, eventID: "mac", externalID: "remote")
        func selected(_ event: CalendarOccurrence) -> DeadlineItem {
            CalendarOccurrence.visible([event], selected: [calendar.id], onlyMine: true).first!
        }
        let original = selected(source)
        precondition((try? CalendarDeletion(original)) == nil)
        let deletion = try! CalendarDeletion(imported: original)
        precondition((try? deletion.span(for: source, rules: [])) == .thisEvent)
        let moved = CalendarOccurrence(calendar: CalendarChoice(id: "elsewhere", title: "生活", account: "Google", writable: true),
            uid: source.uid, occurrence: nil, title: source.title, start: source.start, end: source.end,
            allDay: false, cancelled: false, declined: false, organizedByMe: nil,
            eventID: source.eventID, externalID: source.externalID)
        precondition((try? deletion.span(for: moved, rules: [])) == nil)
        for mutate in [
            { (e: inout CalendarOccurrence) in e.externalID = "other" },
            { $0.eventID = "different" }, { $0.externalID = nil }, { $0.hasAttendees = true },
            { $0.hasRecurrenceRules = true }, { $0.isDetached = true },
            { $0.meeting = MeetingDetails(location: "新地址") }
        ] as [(inout CalendarOccurrence) -> Void] {
            var current = source
            mutate(&current)
            precondition((try? deletion.span(for: current, rules: [])) == nil)
        }
        let yearly = EKRecurrenceRule(recurrenceWith: .yearly, interval: 1, end: nil)
        precondition((try? deletion.span(for: source, rules: [yearly])) == nil)
        let point = CalendarOccurrence(calendar: calendar, uid: "point", occurrence: nil, title: "【DDL】 报名",
            start: start, end: start.addingTimeInterval(60), allDay: false, cancelled: false,
            declined: false, organizedByMe: nil, eventID: "point")
        precondition((try? CalendarDeletion(imported: selected(point)).span(for: point, rules: [])) == .thisEvent)
        let annual = CalendarOccurrence(calendar: calendar, uid: source.uid, occurrence: start,
            title: "【生日】朋友", start: start, end: start.addingTimeInterval(86400), allDay: true,
            cancelled: false, declined: false, organizedByMe: true, eventID: "series", hasRecurrenceRules: true)
        precondition((try? CalendarDeletion(imported: selected(annual))) == nil)
        print("PASS imported plans and DDL use only .thisEvent with exact identity, no attendees or series")
    }

    private static func testMeetingDetails() {
        let start = date(2027, 1, 3, 10)
        var plan = DeadlineItem(title: "论文讨论", due: start, end: start.addingTimeInterval(3600))
        let link = "https://zoom.us/j/00000000004?pwd=Example%2Bvalue&lang=zh"
        let details = MeetingDetails(location: " 学术报告厅 ", platform: "Zoom",
                                     meetingID: "000 0000 0004", meetingURL: link)
        plan.meeting = details
        plan.targetID = "work"
        plan.syncEnabled = true
        func expectPrivate(_ item: DeadlineItem) {
            let draft = CalendarDraft(item)
            precondition(draft.location == nil && draft.notes == nil)
        }
        expectPrivate(plan)
        plan.shareMeeting = false
        expectPrivate(plan)
        plan.shareMeeting = true
        plan.syncEnabled = false
        expectPrivate(plan)
        plan.syncEnabled = true
        let shared = CalendarDraft(plan)
        precondition(shared.title == "论文讨论" && shared.location == "学术报告厅")
        precondition(shared.notes == "Zoom · 会议号 000 0000 0004\n" + link)
        var variant = plan
        variant.meeting = MeetingDetails(platform: "腾讯会议", meetingID: "000-000-001",
                                         meetingURL: "https://meeting.tencent.com/dm/example")
        precondition(CalendarDraft(variant).location == nil)
        precondition(CalendarDraft(variant).notes == "腾讯会议 · 会议号 000-000-001\nhttps://meeting.tencent.com/dm/example")
        variant.meeting = MeetingDetails(location: "会议室")
        precondition(CalendarDraft(variant).notes == nil && CalendarDraft(variant).location == "会议室")
        variant.meeting = MeetingDetails(meetingURL: link)
        precondition(CalendarDraft(variant).notes == link)
        variant.meeting = MeetingDetails(meetingID: "000000001\n密码 0000", meetingURL: "https://zoom.us/j/0\nOther text")
        expectPrivate(variant)
        variant.meeting = MeetingDetails()
        expectPrivate(variant)

        var snapshot = shared.snapshot(calendarID: "work", eventID: "existing", externalID: nil)
        plan.calendarLink = snapshot
        expectPrivate(plan)
        var renamed = plan
        renamed.title = "改期"
        expectPrivate(renamed)
        let fromCalendar = remote(snapshot)
        let changed = CalendarDraft.importedUpdate(fromCalendar, changes: renamed)!
        precondition(changed.meeting == nil && changed.shareMeeting == nil)
        expectPrivate(changed)
        snapshot.lastTitle = "新标题"
        snapshot.lastStart = start.addingTimeInterval(900)
        let merged = CalendarMerge.ingest(plan, from: [remote(snapshot)])
        precondition(merged.title == snapshot.lastTitle && merged.due == snapshot.lastStart)
        precondition(merged.meeting == details && merged.shareMeeting == true)
        expectPrivate(merged)
        print("PASS opt-in meeting metadata on creation only, preserved across remote updates")
    }

    private static func testImportedUpdate() {
        let first = date(2027, 1, 3, 11)
        let link = MemoCalendarLink(calendarID:"main", eventID:"event", externalID:"uid", lastTitle:"原计划",
                                    lastStart:first, lastEnd:first.addingTimeInterval(3600), lastAllDay:false,
                                    lastSpecial:nil)
        let original = remote(link)
        for title in ["", "  有空格  ", "【DDL】  保留空格"] {
            var snapshot = link
            snapshot.lastTitle = title
            if title.hasPrefix("【DDL】") { snapshot.lastEnd = first.addingTimeInterval(60) }
            var source = remote(snapshot)
            source.title = title.isEmpty ? "未命名行程" : title.hasPrefix("【DDL】") ? "保留空格" : "有空格"
            if title.hasPrefix("【DDL】") { source.end = nil }
            var later = source
            later.due = first.addingTimeInterval(900)
            later.end = later.end?.addingTimeInterval(900)
            let moved = CalendarDraft.importedUpdate(source, changes: later)!
            precondition(CalendarDraft(moved).title == title, "A time edit must preserve the original calendar title")
        }
        precondition(link.allowsImportedUpdate(link))
        for change in [
            { (s: inout MemoCalendarLink) in s.eventID = "different" },
            { $0.externalID = "new" }, { $0.calendarID = "other" }, { $0.lastTitle = "改名" },
            { $0.lastAllDay = true }, { $0.lastSpecial = .birthday },
            { $0.lastStart = first.addingTimeInterval(60) }, { $0.lastEnd = first.addingTimeInterval(7200) }
        ] as [(inout MemoCalendarLink) -> Void] {
            var changed = link
            change(&changed)
            precondition(!link.allowsImportedUpdate(changed))
        }
        var changes = DeadlineItem(title:" 新截止时间 ", due:date(2027, 1, 5, 13, 30))
        let result = CalendarDraft.importedUpdate(original, changes:changes)!
        let outbound = CalendarDraft(result)
        precondition(result.isExternal && result.targetID == link.calendarID && result.calendarLink == link)
        precondition(outbound.title == "【DDL】新截止时间" && outbound.start == changes.due)
        precondition(outbound.end == changes.due.addingTimeInterval(60))
        changes.allDay = true
        precondition(CalendarDraft.importedUpdate(original, changes:changes) == nil)
        changes.due = date(2027, 1, 3)
        changes.end = date(2027, 1, 4)
        let allDay = CalendarDraft(CalendarDraft.importedUpdate(original, changes:changes)!)
        precondition(allDay.allDay && allDay.end == changes.end && !allDay.isDeadline)
        changes.end = changes.due
        precondition(CalendarDraft.importedUpdate(original, changes:changes) == nil)
        changes.end = date(2027, 1, 4)
        changes.special = .anniversary
        precondition(CalendarDraft.importedUpdate(original, changes:changes) == nil)
        changes.special = nil
        changes.title = "   "
        precondition(CalendarDraft.importedUpdate(original, changes:changes) == nil)
        var missing = original
        missing.calendarLink = nil
        precondition(CalendarDraft.importedUpdate(missing, changes:original) == nil)
        missing = original
        missing.source = nil
        precondition(CalendarDraft.importedUpdate(missing, changes:original) == nil)
        print("PASS calendar draft sanitization, DDL mapping, exact identity and conflict checks")
    }

    private static func testDeadlineAndMerge() {
        let point = date(2026, 12, 31, 23, 59)
        var local = DeadlineItem(title: "提交定稿", due: point)
        local.area = .life
        local.syncEnabled = true
        local.targetID = "personal"
        let draft = CalendarDraft(local)
        precondition(draft.title == "【DDL】提交定稿" && draft.isDeadline && draft.free && !draft.allDay)
        precondition(draft.start == point && draft.end == date(2027, 1, 1) && local.end == nil)
        precondition(CalendarDraft.untag("【DDL】  ", prefix: "【DDL】") == "【DDL】  ")
        precondition(CalendarDraft.untag("讨论【DDL】", prefix: "【DDL】") == "讨论【DDL】")
        let link = draft.snapshot(calendarID: "personal", eventID: "one", externalID: "uid")
        local.calendarLink = link
        local.completedAt = point
        let copy = remote(link)
        precondition(CalendarMerge.visible(local: [local], remote: [copy]) == [local])
        precondition(CalendarMerge.ingest(local, from: [copy]) == local)

        // A different app turned the original one-off event into a series.
        // Keep both read-only instances and leave the saved snapshot untouched.
        let calendar = CalendarChoice(id: "personal", title: "My schedule", account: "iCloud", writable: true)
        let occurrences = [0.0, 86400.0].map { offset in
            let start = point.addingTimeInterval(offset)
            return CalendarOccurrence(calendar: calendar, uid: "uid", occurrence: start, title: "Daily",
                                      start: start, end: start.addingTimeInterval(1800), allDay: false,
                                      cancelled: false, declined: false, organizedByMe: true,
                                      eventID: "one", externalID: "uid", hasRecurrenceRules: true)
        }
        let series = CalendarOccurrence.visible(occurrences, selected: [calendar.id], onlyMine: true)
        precondition(series.count == 2 && CalendarOccurrence.editableIDs(in: occurrences).isEmpty)
        precondition(CalendarMerge.ingest(local, from: series) == local)
        precondition(CalendarMerge.visible(local: [local], remote: series) == series)
        print("PASS a converted recurring event stays read-only without overwriting or hiding its occurrences")

        // Neither a matching name and time nor a shared UID across calendars suffices.
        var otherCalendar = link
        otherCalendar.calendarID = "office"
        var lookalike = link
        lookalike.eventID = "two"
        lookalike.externalID = "another"
        precondition(!link.matches(otherCalendar) && !link.matches(lookalike))
        precondition(link.hasSameContent(as: lookalike))
        let sameTime = remote(lookalike)
        let elsewhere = remote(otherCalendar)
        let unrelated = DeadlineItem(title: local.title, due: point, source: "其他日历")
        let merged = CalendarMerge.visible(local: [local], remote: [elsewhere, copy, sameTime, unrelated])
        precondition(merged == [local, elsewhere, sameTime, unrelated])
        var empty = link
        empty.eventID = ""
        empty.externalID = nil
        precondition(!empty.matches(empty))
        empty.externalID = ""
        precondition(!empty.matches(empty))

        // Local event identifiers can change when a calendar resynchronizes.
        var edit = link
        edit.eventID = "replacement"
        edit.lastTitle = "【DDL】更新稿"
        edit.lastStart = date(2027, 1, 2, 18)
        edit.lastEnd = edit.lastStart.addingTimeInterval(60)
        precondition(link.matches(edit) && !link.hasSameContent(as: edit))
        let changed = remote(edit)
        // A valid association can survive a device-side ID change. A broken
        // association must not claim the event merely because its UID matches.
        var broken = local
        broken.calendarLink?.eventID = ""
        var wrongTarget = local
        wrongTarget.targetID = "other"
        for row in [broken, wrongTarget] {
            var state = LinkedCalendarState()
            precondition(row.origin == .unresolved)
            precondition(CalendarMerge.ingest(row, from: [changed]) == row)
            precondition(CalendarMerge.visible(local: [row], remote: [changed]) == [row, changed])
            precondition(state.observe(row, remote: [changed]) == row)
            precondition(!state.needsLookup(row, visible: []))
            precondition(state.verify(row, absent: [row.calendarLink!], found: [], now: point) == row)
            precondition(!state.needsRecheck)
        }
        print("PASS incomplete links cannot hide, adopt or overwrite a matching imported event")
        var reused = link
        reused.externalID = "different-uid"
        precondition(link.matches(reused) && !link.allowsLinkedUpdate(reused))
        var rename = link
        rename.lastTitle = "【DDL】不确定的更改"
        precondition(CalendarMerge.ingest(local, from: [remote(rename), remote(reused)]) == local)
        reused.externalID = nil
        precondition(!link.allowsLinkedUpdate(reused))
        reused.externalID = link.externalID
        reused.eventID = "new-device-id"
        precondition(link.allowsLinkedUpdate(reused) && !link.allowsImportedUpdate(reused))
        reused.eventID = link.eventID
        reused.externalID = "different-uid"
        reused.lastTitle = "另一个事件"
        precondition(CalendarMerge.ingest(local, from: [remote(reused)]) == local)
        precondition(CalendarMerge.ingest(local, from: [copy, changed]) == local)
        let current = CalendarMerge.ingest(local, from: [elsewhere, changed])
        precondition(current.id == local.id && current.title == "更新稿" && current.due == edit.lastStart)
        precondition(current.completedAt == point && current.area == .life && !current.isPlan)
        precondition(current.calendarLink == edit && !current.isExternal && current.targetID == local.targetID)
        precondition(CalendarMerge.ingest(current, from: [changed]) == current)
        precondition(CalendarMerge.ingest(local, from: []) == local)
        precondition(CalendarMerge.ingest(local, from: [elsewhere, sameTime]) == local)
        var paused = local
        paused.syncEnabled = false
        precondition(CalendarMerge.ingest(paused, from: [changed]) == paused)
        paused.syncEnabled = true
        paused.syncIssue = "待确认"
        precondition(CalendarMerge.ingest(paused, from: [changed]) == paused)
    }

    private static func testIntervals() {
        var plan = DeadlineItem(title: "跨年聚会", due: date(2026, 12, 31, 21), end: date(2027, 1, 1, 1))
        plan.syncEnabled = true
        let draft = CalendarDraft(plan)
        precondition(!draft.free && !draft.allDay && !draft.isDeadline && draft.special == nil)
        precondition(draft.title == plan.title && draft.start == plan.due && draft.end == plan.end)
        let link = draft.snapshot(calendarID: "home", eventID: "party", externalID: nil)
        plan.calendarLink = link
        var proposed = link
        proposed.lastTitle = "新年旅行"
        proposed.lastStart = date(2027, 1, 1)
        proposed.lastEnd = date(2027, 1, 3)
        proposed.lastAllDay = true
        precondition(proposed.matches(link))
        let updated = CalendarMerge.ingest(plan, from: [remote(proposed)])
        precondition(updated.title == "新年旅行" && updated.allDay == true && updated.isPlan)
        let holiday = CalendarDraft(updated)
        precondition(holiday.allDay && holiday.start == date(2027, 1, 1) && holiday.end == date(2027, 1, 3))
        precondition(CalendarMerge.ingest(updated, from: [remote(link)]) == plan)
    }

    private static func testAnnualSeries() {
        let now = date(2026, 12, 31, 16)
        var original = DeadlineItem(title: "朋友", due: date(1996, 1, 1), end: date(1996, 1, 2), allDay: true)
        original.special = .birthday
        original.syncEnabled = true
        let first = CalendarDraft(original, now: now)
        precondition(first.title == "【生日】朋友" && first.allDay && first.free && !first.isDeadline)
        precondition(first.start == date(2027, 1, 1) && first.end == date(2027, 1, 2))
        let link = first.snapshot(calendarID: "home", eventID: "annual", externalID: "series")
        original.calendarLink = link
        let later = CalendarDraft(original, now: date(2029, 5, 1))
        precondition(later.start == first.start && later.end == first.end)
        var next = link
        next.lastTitle = "【生日】示例乙"
        next.lastStart = date(2028, 1, 1)
        next.lastEnd = date(2028, 1, 2)
        let renamed = CalendarMerge.ingest(original, from: [remote(next)])
        precondition(renamed.title == "示例乙" && renamed.special == .birthday && renamed.area == .life)
        precondition(renamed.due == original.due && renamed.end == original.end)
        precondition(renamed.calendarLink?.lastStart == first.start && renamed.calendarLink?.lastEnd == first.end)
        precondition(CalendarMerge.visible(local: [renamed], remote: [remote(link), remote(next)]) == [renamed])
        next.lastStart = date(2028, 1, 3)
        next.lastEnd = date(2028, 1, 4)
        precondition(CalendarMerge.ingest(original, from: [remote(next)]) == original)

        var leapDay = DeadlineItem(title: "相识", due: date(2000, 2, 29), end: date(2000, 3, 1), allDay: true)
        leapDay.special = .anniversary
        let leap = CalendarDraft(leapDay, now: now)
        precondition(leap.title == "【纪念日】相识" && leap.special == .anniversary)
        precondition(leap.start == date(2028, 2, 29) && leap.end == date(2028, 3, 1))
        leapDay.calendarLink = leap.snapshot(calendarID: "home", eventID: "anniversary", externalID: nil)
        leapDay.due = date(2000, 2, 28)
        leapDay.end = date(2000, 2, 29)
        let movedEarlier = CalendarDraft(leapDay, now: now)
        precondition(movedEarlier.start == date(2028, 2, 28) && movedEarlier.end == date(2028, 2, 29))
    }
}
