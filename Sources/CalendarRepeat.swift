// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import EventKit

protocol RepeatCalendarWriting {
    func editRepeating(_ original: DeadlineItem, draft: DeadlineItem, scope: RepeatScope,
                       completion: @escaping @MainActor (Result<MemoCalendarLink, CalendarWriteError>) -> Void)
}

extension DeadlineItem {
    func permits(_ scope: RepeatScope, changingTo rule: RepeatRule?) -> Bool {
        if localSeriesID != nil { return LocalSeries.permits(self, scope: scope, changingTo: rule) }
        guard isExternal, special == nil, let instance = repeatInstance,
              let link = calendarLink, link.lastSpecial == nil, !link.eventID.isEmpty else { return false }
        if scope == .occurrence { return rule == repeatRule && (instance.detached || repeatRule != nil) }
        return !instance.detached && repeatRule != nil && instance.masterID == link.eventID &&
            instance.masterStart != nil && instance.masterEnd != nil
    }

    func deletionAffects(_ other: DeadlineItem) -> Bool {
        if localSeriesID != nil { return LocalSeries.deletionAffects(self, other) }
        if id == other.id { return true }
        if let instance = repeatInstance {
            guard let scope = deletionScope, scope != .occurrence,
                  let link = calendarLink, let target = other.calendarLink, link.matches(target),
                  let candidate = other.repeatInstance else { return false }
            return scope == .series || candidate.date >= instance.date
        }
        return calendarLinks.contains { link in other.calendarLinks.contains(where: link.matches) }
    }
}

// The selected instance is the user's reference for a time change. For an
// entire series, apply the same civil-day shift at the original DTSTART.
struct RepeatEditPlan {
    let start: Date
    let end: Date
    let rule: RepeatRule?
    let calendar: Calendar

    init(_ original: DeadlineItem, draft: DeadlineItem, scope: RepeatScope) throws {
        guard original.permits(scope, changingTo: draft.repeatRule), let instance = original.repeatInstance,
              draft.id == original.id, draft.special == nil, draft.calendarLink == original.calendarLink,
              draft.repeatInstance == instance else { throw CalendarWriteError.changed }
        let plan = CalendarDraft(draft)
        guard plan.start < plan.end else { throw CalendarWriteError.recurrence }
        var c = Calendar(identifier: .gregorian)
        if !plan.allDay, let zone = instance.timeZone.flatMap(TimeZone.init(identifier:)) { c.timeZone = zone }
        calendar = c
        if scope == .occurrence {
            start = plan.start
            end = plan.end
            rule = nil // .thisEvent never replaces the recurrence rule
            return
        }
        guard let first = instance.masterStart, let old = original.repeatRule else { throw CalendarWriteError.changed }
        var proposed = plan.start
        if scope == .series {
            guard let shifted = RepeatRule.shiftedStart(of: first, from: original.due, to: proposed, calendar: c)
            else { throw CalendarWriteError.recurrence }
            proposed = shifted
        }
        var next = draft.repeatRule
        if next == old { next = old.shiftedWeekdays(from: original.due, to: plan.start, calendar: c) }
        if scope == .future, old.count != nil, next?.count == old.count {
            guard let remaining = old.remaining(from: first, including: instance.date, calendar: c)
            else { throw CalendarWriteError.recurrence }
            if remaining.count == 1 { next = nil } else { next?.count = remaining.count }
        }
        if let next {
            guard let aligned = next.firstStart(onOrAfter: proposed, calendar: c),
                  next.isValid(for: aligned, calendar: c) else { throw CalendarWriteError.recurrence }
            proposed = aligned
            if scope == .series, draft.repeatRule == old, plan.start != original.due,
               next.remaining(from: proposed, including: plan.start, calendar: c) == nil {
                throw CalendarWriteError.recurrence
            }
        }
        rule = next
        start = proposed
        if plan.allDay {
            guard let days = c.dateComponents([.day], from: plan.start, to: plan.end).day, days > 0,
                  let finish = c.date(byAdding: .day, value: days, to: proposed)
            else { throw CalendarWriteError.recurrence }
            end = finish
        } else {
            end = proposed.addingTimeInterval(plan.end.timeIntervalSince(plan.start))
        }
    }
}

// Cached for one EventKit queue operation only. No live EventKit object
// crosses the queue or survives a calendar refresh.
struct RepeatMaster {
    let event: EKEvent
    let rule: RepeatRule

    init?(_ event: EKEvent, for row: CalendarOccurrence) {
        guard event.calendar?.calendarIdentifier == row.calendar.id,
              event.calendarItemIdentifier == row.eventID, event.calendarItemExternalIdentifier == row.externalID,
              !event.isDetached, !event.hasAttendees, event.organizer?.isCurrentUser != false,
              event.status != .canceled, let start = event.startDate, let end = event.robinEnd, end > start,
              event.recurrenceRules?.count == 1, let raw = event.recurrenceRules?.first else { return nil }
        var c = Calendar(identifier: .gregorian)
        if !event.isAllDay, let zone = event.timeZone { c.timeZone = zone }
        guard let rule = RepeatRule(eventKit: raw, start: start, calendar: c) else { return nil }
        self.rule = rule
        self.event = event
    }
}

extension SystemCalendarReader: RepeatCalendarWriting {
    func describeRepeat(_ row: inout CalendarOccurrence, event: EKEvent, masters: inout [String: RepeatMaster]) {
        guard let date = row.occurrence, !row.eventID.isEmpty, !row.calendar.birthdaySource, !row.calendar.subscription,
              !row.cancelled, !row.declined, !row.hasAttendees, row.organizedByMe != false else { return }
        if row.isDetached {
            guard event.occurrenceDate != nil else { return }
            row.repeatInstance = RepeatInstance(date: date, detached: true, masterStart: nil, masterEnd: nil,
                masterTitle: nil, masterAllDay: nil, masterID: nil, timeZone: event.timeZone?.identifier)
            return
        }
        guard row.start == date, row.hasRecurrenceRules else { return }
        if masters[row.eventID] == nil, let root = store.calendarItem(withIdentifier: row.eventID) as? EKEvent,
           root.calendar?.calendarIdentifier == row.calendar.id, root.refresh(), authorization == .fullAccess {
            masters[row.eventID] = RepeatMaster(root, for: row)
        }
        guard let master = masters[row.eventID] else { return }
        let root = master.event
        guard root.calendar?.calendarIdentifier == row.calendar.id, root.calendarItemExternalIdentifier == row.externalID,
              root.startDate <= date, (root.title ?? "") == row.title, root.isAllDay == row.allDay else { return }
        row.repeatRule = master.rule
        row.repeatInstance = RepeatInstance(date: date, detached: false, masterStart: root.startDate,
            masterEnd: root.robinEnd, masterTitle: root.title ?? "", masterAllDay: root.isAllDay,
            masterID: root.calendarItemIdentifier, timeZone: root.timeZone?.identifier)
    }

    // Re-resolve by original occurrence with fresh metadata, even after the
    // undo period. Identifier-only lookup would return the first event.
    private func repeatTarget(_ original: DeadlineItem, scope: RepeatScope) throws -> EKEvent {
        guard authorization == .fullAccess else { throw CalendarWriteError.denied }
        guard original.permits(scope, changingTo: original.repeatRule), let link = original.calendarLink,
              let instance = original.repeatInstance else { throw CalendarWriteError.changed }
        guard let calendar = store.calendar(withIdentifier: link.calendarID),
              let choice = Self.choice(for: calendar), choice.canWrite else { throw CalendarWriteError.unavailable }
        let query = store.predicateForEvents(withStart: link.lastStart.addingTimeInterval(-1),
                                            end: link.lastStart.addingTimeInterval(1), calendars: [calendar])
        var masters = [String: RepeatMaster]()
        let matches = store.events(matching: query).filter { event in
            event.calendarItemIdentifier == link.eventID && (event.occurrenceDate ?? event.startDate) == instance.date
        }
        guard matches.count == 1, let event = matches.first,
              authorization == .fullAccess, let row = occurrence(event, calendar: choice, masters: &masters), row.editableRepeat,
              let current = CalendarOccurrence.visible([row], selected: [choice.id], onlyMine: false).first,
              current.id == original.id, current.calendarLink == link, current.repeatInstance == instance,
              current.repeatRule == original.repeatRule, current.meeting == original.meeting
        else { throw CalendarWriteError.changed }
        if scope == .series {
            guard let root = masters[link.eventID]?.event else { throw CalendarWriteError.changed }
            return root
        }
        return event
    }

    func removeRepeating(_ item: DeadlineItem) throws {
        guard let scope = item.deletionScope else { throw CalendarDeleteError.changed }
        let event: EKEvent
        do { event = try repeatTarget(item, scope: scope) }
        catch CalendarWriteError.denied { throw CalendarDeleteError.denied }
        catch CalendarWriteError.unavailable { throw CalendarDeleteError.unavailable }
        catch { throw CalendarDeleteError.changed }
        guard authorization == .fullAccess else { throw CalendarDeleteError.denied }
        try store.remove(event, span: scope == .occurrence ? .thisEvent : .futureEvents, commit: true)
    }

    func editRepeating(_ original: DeadlineItem, draft: DeadlineItem, scope: RepeatScope,
                       completion: @escaping @MainActor (Result<MemoCalendarLink, CalendarWriteError>) -> Void) {
        queue.async {
            let result: Result<MemoCalendarLink, CalendarWriteError>
            do {
                let change = try RepeatEditPlan(original, draft: draft, scope: scope)
                let event = try self.repeatTarget(original, scope: scope)
                let plan = CalendarDraft(draft)
                event.title = plan.title
                event.setRobinDates(start: change.start, end: change.end, allDay: plan.allDay)
                if scope != .occurrence {
                    if let rule = change.rule {
                        guard let native = try? rule.eventKitRule(start: change.start, allDay: plan.allDay, calendar: change.calendar)
                        else { throw CalendarWriteError.recurrence }
                        event.recurrenceRules = [native]
                    } else { event.recurrenceRules = nil }
                    guard event.hasRecurrenceRules == (change.rule != nil) else { throw CalendarWriteError.recurrence }
                }
                guard event.startDate == change.start, event.robinEnd == change.end, event.isAllDay == plan.allDay,
                      let calendarID = original.calendarLink?.calendarID else { throw CalendarWriteError.failed }
                guard self.authorization == .fullAccess else { throw CalendarWriteError.denied }
                try self.store.save(event, span: scope == .occurrence ? .thisEvent : .futureEvents, commit: true)
                result = .success(MemoCalendarLink(calendarID: calendarID, eventID: event.calendarItemIdentifier,
                    externalID: event.calendarItemExternalIdentifier, lastTitle: plan.title,
                    lastStart: change.start, lastEnd: change.end, lastAllDay: plan.allDay, lastSpecial: nil))
            } catch {
                self.store.reset()
                result = .failure((error as? CalendarWriteError) ?? .failed)
            }
            DispatchQueue.main.async { completion(result) }
        }
    }
}
