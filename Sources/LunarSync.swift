// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import EventKit

// EventKit's yearly rule repeats the same Gregorian month and day. A lunar
// anniversary is one local rule linked to separate, non-recurring all-day events.
protocol LunarCalendarWriting {
    func writeLunar(_ batch: LunarBatch,
                    completion: @escaping @MainActor (Result<[MemoCalendarLink], CalendarWriteError>) -> Void)
}

extension DeadlineItem {
    var calendarLinks: [MemoCalendarLink] {
        if let lunarLinks, !lunarLinks.isEmpty { return lunarLinks }
        return calendarLink.map { [$0] } ?? []
    }
}

extension MemoCalendarLink {
    func matchesLunarContent(_ other: MemoCalendarLink) -> Bool {
        guard matches(other), let interval = lunarInterval else { return false }
        return other.lastTitle == lastTitle && other.lastAllDay && interval.start == other.lastStart &&
            interval.end == other.lastEnd
    }
}

struct LunarBatch {
    static let horizon = 5
    struct Entry {
        var original: MemoCalendarLink?
        let snapshot: MemoCalendarLink
        var unchanged: Bool { original?.matchesLunarContent(snapshot) == true }
    }
    let calendarID: String
    let history: [MemoCalendarLink]
    let entries: [Entry]
    let meeting: MeetingDetails?
    let extending: Bool

    static func validatedLinks(_ item: DeadlineItem) throws -> [MemoCalendarLink] {
        let links = item.lunarLinks ?? []
        guard !item.isExternal, item.special != nil, item.lunar?.isValid == true, item.allDay == true,
              item.repeatRule == nil, item.repeatInstance == nil, item.calendarRemoved != true,
              item.calendarLink == links.first, let target = item.targetID, !target.isEmpty,
              links.isEmpty || links.count >= horizon,
              Set(links.map(\.eventID)).count == links.count else { throw CalendarWriteError.changed }
        var previous = Date.distantPast
        for link in links {
            guard link.calendarID == target, !link.eventID.isEmpty, link.lastAllDay,
                  let kind = link.lastSpecial, link.lastTitle.hasPrefix("【\(kind.rawValue)】"),
                  let interval = link.lunarInterval, interval.start > previous
            else { throw CalendarWriteError.changed }
            previous = interval.start
        }
        return links
    }

    static func needsExtension(_ item: DeadlineItem, now: Date) -> Bool {
        guard item.syncEnabled, item.linked, item.lunar != nil, item.calendarRemoved != true,
              let links = item.lunarLinks, links.count >= horizon else { return false }
        // A conflict must not turn into permission to create more events
        // just because the conflicting date has fallen into the past.
        if let issue = item.syncIssue {
            guard let failure = CalendarWriteError(rawValue: issue),
                  failure == .failed || failure == .denied || failure == .unavailable else { return false }
        }
        return links[links.count - horizon].lunarInterval.map { $0.end <= now } ?? false
    }

    init(_ item: DeadlineItem, now: Date, extending: Bool) throws {
        guard item.syncEnabled, let kind = item.special, let target = item.targetID,
              !item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              item.calendarRemoved != true else { throw CalendarWriteError.unavailable }
        let links = try Self.validatedLinks(item)
        if extending && !Self.needsExtension(item, now: now) { throw CalendarWriteError.changed }
        self.extending = extending
        calendarID = target
        meeting = item.shareMeeting == true ? item.meeting : nil
        history = Array(links.prefix { ($0.lunarInterval?.end ?? .distantFuture) <= now })
        var previous = Array(links.dropFirst(history.count))
        let dates = item.lunarOccurrences(onOrAfter: now, count: Self.horizon)
        guard dates.count == Self.horizon, previous.count <= dates.count else { throw CalendarWriteError.changed }
        let title = "【\(kind.rawValue)】" + item.title
        var planned: [Entry] = []
        for date in dates {
            guard let end = date.end else { throw CalendarWriteError.failed }
            let index = previous.firstIndex { $0.lunarInterval?.start == date.due }
            let old = index.map { previous.remove(at: $0) }
            let next = MemoCalendarLink(calendarID: target, eventID: old?.eventID ?? "",
                externalID: old?.externalID, lastTitle: title, lastStart: date.due, lastEnd: end,
                lastAllDay: true, lastSpecial: kind, lunarTimeZone: TimeZone.current.identifier)
            planned.append(Entry(original: old, snapshot: next))
        }
        // Reuse existing identities when the user changes the date. Never
        // repurpose a remote entry during an automatic horizon extension.
        for i in planned.indices where planned[i].original == nil && !previous.isEmpty {
            let old = previous.removeFirst()
            var snapshot = planned[i].snapshot
            snapshot.eventID = old.eventID
            snapshot.externalID = old.externalID
            planned[i] = Entry(original: old, snapshot: snapshot)
        }
        guard previous.isEmpty else { throw CalendarWriteError.changed }
        if extending {
            guard let tail = links.last?.lunarInterval, planned.allSatisfy({
                $0.original != nil ? $0.unchanged : $0.snapshot.lastStart >= tail.end
            }) else { throw CalendarWriteError.changed }
        }
        entries = planned
    }

    // Never mutate a lookalike, a detached/recurring event or an invitation.
    static func check(_ link: MemoCalendarLink, observed event: CalendarOccurrence) throws {
        guard event.calendar.canWrite else { throw CalendarDeleteError.unavailable }
        guard event.editable, event.allDay else { throw CalendarDeleteError.protected }
        guard event.calendar.id == link.calendarID, event.eventID == link.eventID,
              link.externalID?.isEmpty != false || event.externalID == link.externalID,
              event.title == link.lastTitle, let day = link.lunarInterval,
              day.start == event.start, day.end == event.end else { throw CalendarDeleteError.changed }
    }
}

extension SystemCalendarReader: LunarCalendarWriting {
    func writeLunar(_ batch: LunarBatch,
                    completion: @escaping @MainActor (Result<[MemoCalendarLink], CalendarWriteError>) -> Void) {
        queue.async {
            let result: Result<[MemoCalendarLink], CalendarWriteError>
            do { result = .success(try self.saveLunar(batch)) }
            catch {
                self.store.reset()
                result = .failure((error as? CalendarWriteError) ?? .failed)
            }
            DispatchQueue.main.async { completion(result) }
        }
    }

    private func saveLunar(_ batch: LunarBatch) throws -> [MemoCalendarLink] {
        guard authorization == .fullAccess else { throw CalendarWriteError.denied }
        guard let calendar = store.calendar(withIdentifier: batch.calendarID),
              Self.choice(for: calendar)?.canWrite == true else { throw CalendarWriteError.unavailable }
        var events = [EKEvent]()
        // Verify every affected event and check for duplicates before staging any changes.
        do {
            if batch.extending, batch.entries.allSatisfy({ $0.original == nil }), let latest = batch.history.last {
                _ = try checkedLunarEvent(latest)
            }
            for entry in batch.entries {
                let next = entry.snapshot
                let event: EKEvent
                if let previous = entry.original {
                    event = try checkedLunarEvent(previous)
                } else {
                    event = EKEvent(eventStore: store)
                    event.calendar = calendar
                }
                if !entry.unchanged {
                    let query = store.predicateForEvents(withStart: next.lastStart, end: next.lastEnd, calendars: [calendar])
                    if store.events(matching: query).contains(where: {
                        $0.status != .canceled && $0.isAllDay && $0.title == next.lastTitle &&
                        $0.startDate == next.lastStart && $0.calendarItemIdentifier != entry.original?.eventID
                    }) { throw CalendarWriteError.duplicate }
                }
                events.append(event)
            }
        } catch CalendarDeleteError.missing { throw CalendarWriteError.missing }
          catch is CalendarDeleteError { throw CalendarWriteError.changed }
        for (event, entry) in zip(events, batch.entries) where !entry.unchanged {
            let next = entry.snapshot
            event.title = next.lastTitle
            event.setRobinDates(start: next.lastStart, end: next.lastEnd, allDay: true)
            guard event.isAllDay, event.startDate == next.lastStart, event.robinEnd == next.lastEnd
            else { throw CalendarWriteError.failed }
            if entry.original == nil {
                if calendar.supportedEventAvailabilities.contains(.free) { event.availability = .free }
                if let meeting = batch.meeting {
                    if !meeting.location.isEmpty { event.location = meeting.location }
                    event.notes = meeting.calendarNotes
                }
            }
            guard authorization == .fullAccess else { throw CalendarWriteError.denied }
            try store.save(event, span: .thisEvent, commit: false)
        }
        guard authorization == .fullAccess else { throw CalendarWriteError.denied }
        try store.commit()
        return batch.history + zip(events, batch.entries).map { event, entry in
            var link = entry.snapshot
            link.eventID = event.calendarItemIdentifier
            link.externalID = event.calendarItemExternalIdentifier
            return link
        }
    }

    private func checkedLunarEvent(_ link: MemoCalendarLink) throws -> EKEvent {
        guard authorization == .fullAccess else { throw CalendarDeleteError.denied }
        guard let event = store.calendarItem(withIdentifier: link.eventID) as? EKEvent,
              event.calendar?.calendarIdentifier == link.calendarID, event.refresh(),
              event.calendar?.calendarIdentifier == link.calendarID, authorization == .fullAccess,
              let calendar = event.calendar, let choice = Self.choice(for: calendar),
              let start = event.startDate, let end = event.robinEnd else { throw CalendarDeleteError.missing }
        let observed = CalendarOccurrence(calendar: choice, uid: event.calendarItemIdentifier,
            occurrence: event.hasRecurrenceRules || event.isDetached ? event.occurrenceDate : nil,
            title: event.title ?? "", start: start, end: end, allDay: event.isAllDay, cancelled: event.status == .canceled,
            declined: false, organizedByMe: event.organizer?.isCurrentUser, eventID: event.calendarItemIdentifier,
            externalID: event.calendarItemExternalIdentifier, hasAttendees: event.hasAttendees,
            isDetached: event.isDetached, hasRecurrenceRules: event.hasRecurrenceRules)
        try LunarBatch.check(link, observed: observed)
        return event
    }

    func removeLunarEvents(_ item: DeadlineItem) throws {
        guard let links = try? LunarBatch.validatedLinks(item), !links.isEmpty else { throw CalendarDeleteError.changed }
        let events = try links.map(checkedLunarEvent)
        for event in events {
            guard authorization == .fullAccess else { throw CalendarDeleteError.denied }
            try store.remove(event, span: .thisEvent, commit: false)
        }
        guard authorization == .fullAccess else { throw CalendarDeleteError.denied }
        try store.commit()
    }
}
