// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import EventKit

/// Only a verified linked lunar series may extend its five-date horizon
/// automatically. All other writes require a user action.
enum CalendarWriteError: String, Error, LocalizedError {
    case unavailable = "目标日历不可用，请检查账户和日历的写入权限。"
    case missing = "原日历事件已移走或已删除。未新建副本，请先核对原日历。"
    case changed = "原日历事件已在别处更改。为避免覆盖，请先核对日历中的内容。"
    case recurrence = "请核对首次日期、重复星期和结束条件。若原系列已更改，请刷新日历后再试。"
    case duplicate = "目标日历已有同名、同时的事件。为避免重复，没有再新建。"
    case denied = "请允许「知更（Robin）」完全访问日历，再到「日历」刷新。"
    case failed = "请检查账户和连接，核对原日历后重试。"

    var displayName: String {
        switch self {
        case .unavailable: return L(rawValue, "Check that the account is connected and the destination calendar is writable.")
        case .missing: return L(rawValue, "The original event was moved or deleted. Check its calendar. No copy was created.")
        case .changed: return L(rawValue, "The event changed elsewhere. Review it in the original calendar before saving.")
        case .recurrence: return L(rawValue, "Check the first date, weekdays and end settings. Refresh if the original series changed.")
        case .duplicate: return L(rawValue, "An event with this title and time already exists in the selected calendar. No copy was created.")
        case .denied: return L(rawValue, "Allow Robin full calendar access, then refresh Calendars.")
        case .failed: return L(rawValue, "Check your account and connection. Review the original calendar before trying again.")
        }
    }

    var errorDescription: String? { displayName }

    static func localizedIssue(_ issue: String) -> String {
        Self(rawValue: issue)?.displayName ?? CalendarDeleteError(rawValue: issue)?.displayName ?? issue
    }
}

protocol CalendarWriting {
    func write(_ draft: DeadlineItem,
               completion: @escaping @MainActor (Result<MemoCalendarLink, CalendarWriteError>) -> Void)
}

/// Dates outside the current read window are normal. Only independent direct
/// lookups of a previously verified ID can hide an ordinary calendar row.
struct LinkedCalendarState {
    private var seen: [UUID: MemoCalendarLink] = [:]
    private var missing: [UUID: (link: MemoCalendarLink, date: Date)] = [:]
    static let delay: TimeInterval = 15
    var needsRecheck: Bool { !missing.isEmpty }
    mutating func retainChecks(for ids: Set<UUID>) {
        missing = missing.filter { ids.contains($0.key) }
    }

    mutating func observe(_ row: DeadlineItem, remote: [DeadlineItem]) -> DeadlineItem {
        guard row.origin == .linked, row.syncEnabled, row.syncIssue == nil, let link = row.calendarLink else { return row }
        var result = CalendarMerge.ingest(row, from: remote)
        if let current = result.calendarLink, remote.contains(where: { $0.calendarLink == current }) {
            seen[row.id] = current
            missing[row.id] = nil
            if row.calendarRemoved == true { result.calendarRemoved = false }
        } else if remote.contains(where: { $0.calendarLink.map(link.matches) == true }) {
            missing[row.id] = nil
        }
        return result
    }

    func needsLookup(_ row: DeadlineItem, visible: [MemoCalendarLink]) -> Bool {
        guard row.origin == .linked, row.syncEnabled, row.syncIssue == nil, row.special == nil, let link = row.calendarLink,
              row.targetID == link.calendarID, row.calendarRemoved != true,
              row.calendarRemoved == false || seen[row.id] == link,
              !link.eventID.isEmpty, link.externalID?.isEmpty == false else { return false }
        return !visible.contains(where: link.matches)
    }

    mutating func verify(_ row: DeadlineItem, absent: [MemoCalendarLink],
                         found: [DeadlineItem], now: Date) -> DeadlineItem {
        guard row.origin == .linked, let link = row.calendarLink, absent.contains(link),
              !found.contains(where: { $0.calendarLink.map(link.matches) == true }),
              row.calendarRemoved != true else {
            missing[row.id] = nil
            return observe(row, remote: found)
        }
        guard let first = missing[row.id], first.link == link else {
            missing[row.id] = (link, now)
            return row
        }
        guard now.timeIntervalSince(first.date) >= Self.delay else { return row }
        missing[row.id] = nil
        var hidden = row
        hidden.calendarRemoved = true
        return hidden
    }
}

/// A single pass checks the system calendar.
/// The caller must confirm the same snapshot again after a delay.
protocol CalendarReconciling {
    func checkLinked(_ links: [MemoCalendarLink],
                     completion: @escaping @MainActor ([MemoCalendarLink], [CalendarOccurrence]) -> Void)
}

enum CalendarLinkCheck {
    enum Lookup {
        case absent, uncertain, found(CalendarOccurrence)
    }

    // No time-window miss alone justifies removing a cached event. Look up
    // both the local and server IDs across the store, including other calendars.
    // Any collision, move or ID rebuild leaves the local copy in place.
    static func check(_ links: [MemoCalendarLink], authorized: () -> Bool,
                      sourceID: (String) -> String?, lookup: (_ link: MemoCalendarLink, _ uid: String) -> Lookup,
                      hasReplacement: (MemoCalendarLink) -> Bool) -> ([MemoCalendarLink], [CalendarOccurrence]) {
        guard authorized() else { return ([], []) }
        let byID = Dictionary(grouping: links, by: \.eventID)
        let byUID = Dictionary(grouping: links, by: \.externalID)
        var missing: [MemoCalendarLink] = []
        var found: [CalendarOccurrence] = []
        for link in links {
            guard authorized() else { return ([], []) }
            guard link.lastSpecial == nil, link.lastStart < link.lastEnd,
                  link.lastStart.timeIntervalSinceReferenceDate.isFinite,
                  link.lastEnd.timeIntervalSinceReferenceDate.isFinite,
                  let uid = link.externalID, uid != link.eventID,
                  [link.calendarID, link.eventID, uid].allSatisfy({
                      !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                  }),
                  byID[link.eventID]?.count == 1, byUID[uid]?.count == 1,
                  let source = sourceID(link.calendarID), !source.isEmpty else { continue }
            guard authorized() else { return ([], []) }
            let result = lookup(link, uid)
            guard authorized() else { return ([], []) }
            switch result {
            case .uncertain: continue
            case .absent:
                guard !hasReplacement(link) else { continue }
                guard authorized() else { return ([], []) }
                guard sourceID(link.calendarID) == source else { continue }
                missing.append(link)
            case .found(let event):
                guard event.editable, event.externalID == uid,
                      event.calendar.id == link.calendarID, event.calendar.sourceID == source,
                      sourceID(link.calendarID) == source else { continue }
                found.append(event)
            }
        }
        return authorized() ? (missing, found) : ([], [])
    }
}

extension SystemCalendarReader: CalendarReconciling {
    func checkLinked(_ links: [MemoCalendarLink],
                     completion: @escaping @MainActor ([MemoCalendarLink], [CalendarOccurrence]) -> Void) {
        queue.async {
            let checked = CalendarLinkCheck.check(links, authorized: { self.authorization == .fullAccess },
                sourceID: { id in
                    guard let calendar = self.store.calendar(withIdentifier: id),
                          let choice = Self.choice(for: calendar), choice.id == id,
                          choice.writable, !choice.sourceID.isEmpty,
                          let source = self.store.source(withIdentifier: choice.sourceID),
                          !source.isDelegate,
                          source.calendars(for: .event).contains(where: { $0.calendarIdentifier == id })
                    else { return nil }
                    return choice.sourceID
                }, lookup: { self.lookupLinked($0, uid: $1) },
                hasReplacement: { link in
                    guard let calendar = self.store.calendar(withIdentifier: link.calendarID) else { return true }
                    // A full resync can replace both identifiers. Never use an
                    // empty calendars array, which could query unselected sources.
                    let query = self.store.predicateForEvents(withStart: link.lastStart.addingTimeInterval(-60),
                        end: link.lastStart.addingTimeInterval(60), calendars: [calendar])
                    return self.store.events(matching: query).contains { event in
                        guard let start = event.startDate, let end = event.robinEnd else { return true }
                        return start == link.lastStart || end == link.lastEnd || event.title == link.lastTitle
                    }
                })
            DispatchQueue.main.async { completion(checked.0, checked.1) }
        }
    }

    private func lookupLinked(_ link: MemoCalendarLink, uid: String) -> CalendarLinkCheck.Lookup {
        let direct = store.calendarItem(withIdentifier: link.eventID)
        guard authorization == .fullAccess else { return .uncertain }
        let global = store.calendarItems(withExternalIdentifier: uid)
        guard authorization == .fullAccess else { return .uncertain }
        if direct == nil, global.isEmpty { return .absent }
        // A global UID can follow an event into an unselected calendar. Verify
        // ownership before refreshing it and again before reading its contents.
        guard global.count == 1, let event = global.first as? EKEvent,
              direct == nil || direct?.calendarItemIdentifier == event.calendarItemIdentifier,
              event.calendar?.calendarIdentifier == link.calendarID, event.refresh(),
              authorization == .fullAccess, let owner = event.calendar,
              owner.calendarIdentifier == link.calendarID, let choice = Self.choice(for: owner),
              let start = event.startDate, let end = event.robinEnd,
              !event.hasRecurrenceRules, !event.isDetached, !event.hasAttendees,
              event.organizer?.isCurrentUser != false, event.status != .canceled,
              event.calendarItemExternalIdentifier == uid else { return .uncertain }
        let row = CalendarOccurrence(calendar: choice, uid: uid, occurrence: nil,
            title: event.title ?? "", start: start, end: end, allDay: event.isAllDay,
            cancelled: false, declined: false, organizedByMe: event.organizer?.isCurrentUser,
            eventID: event.calendarItemIdentifier, externalID: uid,
            meeting: CalendarMeeting.read(location: event.location, notes: event.notes, url: event.url))
        return .found(row)
    }
}

enum CalendarDeleteError: String, Error, LocalizedError {
    case denied = "请在「日历」允许完全访问日历后重试。"
    case unavailable = "原日历不可写，请检查原账户及日历权限。"
    case changed = "原事件或关联信息已变化。请刷新日历，重新打开事项核对后再试。"
    case missing = "未找到原事件，可能已移动或删除。请先核对原日历。"
    case protected = "这条事项涉及邀请、参与人或无法确认的重复安排。请到原日历处理。"
    case failed = "日历未确认删除。请检查账号和连接，刷新后再试。"

    var displayName: String {
        switch self {
        case .denied: return L(rawValue, "Allow full access in Calendars and try again.")
        case .unavailable: return L(rawValue, "Robin can’t edit this calendar. Check the original account and calendar permissions.")
        case .changed: return L(rawValue, "The event or its link changed. Refresh Calendars and reopen the item to review it.")
        case .missing: return L(rawValue, "The event may have moved or been deleted. Check the original calendar first.")
        case .protected: return L(rawValue, "This event has guests, an invitation, or a recurrence Robin cannot verify. Manage it in the original calendar.")
        case .failed: return L(rawValue, "The calendar didn’t confirm deletion. Check your account and connection, then refresh and try again.")
        }
    }

    var errorDescription: String? { displayName }
}

protocol CalendarDeleting {
    func deleteLinked(_ item: DeadlineItem,
                      completion: @escaping @MainActor (Result<Void, CalendarDeleteError>) -> Void)
}

/// A saved association and a selected imported snapshot are distinct sources of
/// authority. A draft or the default calendar cannot supply a deletion target.
struct CalendarDeletion {
    let link: MemoCalendarLink
    private let imported: DeadlineItem?

    init(_ item: DeadlineItem) throws {
        guard !item.isExternal, let saved = item.calendarLink,
              !saved.calendarID.isEmpty, !saved.eventID.isEmpty,
              saved.calendarID == item.targetID, saved.lastSpecial == item.special,
              saved.lastStart < saved.lastEnd else { throw CalendarDeleteError.changed }
        if saved.lastSpecial != nil {
            guard item.allDay == true, saved.hasAnnualMarker else { throw CalendarDeleteError.protected }
        }
        link = saved
        imported = nil
    }

    init(imported item: DeadlineItem) throws {
        guard item.isExternal, item.targetID == nil, item.special == nil,
              let snapshot = item.calendarLink, snapshot.lastSpecial == nil,
              !snapshot.calendarID.isEmpty, !snapshot.eventID.isEmpty,
              snapshot.lastStart < snapshot.lastEnd, item.due == snapshot.lastStart,
              item.allDay == snapshot.lastAllDay else { throw CalendarDeleteError.changed }
        let point = !snapshot.lastAllDay && snapshot.lastTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            .hasPrefix("【DDL】") && snapshot.lastEnd.timeIntervalSince(snapshot.lastStart) == 60
        guard item.end == (point ? nil : snapshot.lastEnd) else { throw CalendarDeleteError.changed }
        link = snapshot
        imported = item
    }

    /// Validate the first occurrence from the original calendar. Never use
    /// the external identifier as an alternate lookup for a destructive action.
    func span(for event: CalendarOccurrence, rules: [EKRecurrenceRule]) throws -> EKSpan {
        guard event.calendar.canWrite else { throw CalendarDeleteError.unavailable }
        guard !event.cancelled else { throw CalendarDeleteError.missing }
        guard event.calendar.id == link.calendarID, event.eventID == link.eventID,
              link.externalID?.isEmpty != false || event.externalID == link.externalID,
              event.title == link.lastTitle, event.start == link.lastStart, event.end == link.lastEnd,
              event.allDay == link.lastAllDay else { throw CalendarDeleteError.changed }
        guard !event.isDetached, !event.hasAttendees, !event.declined, event.organizedByMe != false
        else { throw CalendarDeleteError.protected }
        if let imported {
            guard link.externalID == event.externalID, imported.meeting == event.meeting
            else { throw CalendarDeleteError.changed }
        }
        guard let span = link.mutationSpan(hasRecurrenceRules: event.hasRecurrenceRules,
                                           occurrence: event.occurrence, rules: rules)
        else { throw CalendarDeleteError.protected }
        return span
    }
}

extension MemoCalendarLink {
    fileprivate var hasAnnualMarker: Bool {
        guard let kind = lastSpecial, lastAllDay, lastTitle.hasPrefix("【\(kind.rawValue)】"),
              let day = Calendar(identifier: .gregorian).dateInterval(of: .day, for: lastStart)
        else { return false }
        return day.start == lastStart && day.end == lastEnd
    }

    // A matching first date and title don't guarantee the series is still
    // annual. Check the refreshed rules before either saving or deleting.
    func mutationSpan(hasRecurrenceRules: Bool, occurrence: Date?, rules: [EKRecurrenceRule]) -> EKSpan? {
        guard lastSpecial != nil else {
            return !hasRecurrenceRules && rules.isEmpty && occurrence == nil ? .thisEvent : nil
        }
        // Only a single, unbounded annual rule may be changed as a whole.
        // Reuse the import guard: YEARLY with BYMONTHDAY alone can designate
        // several dates every year, even if its first date matches exactly.
        guard hasAnnualMarker, hasRecurrenceRules, occurrence == lastStart,
              rules.count == 1, let rule = rules.first,
              RepeatRule(eventKit: rule, start: lastStart) == RepeatRule(frequency: .yearly)
        else { return nil }
        return .futureEvents
    }
}

extension SystemCalendarReader: CalendarDeleting {
    func deleteLinked(_ item: DeadlineItem,
                      completion: @escaping @MainActor (Result<Void, CalendarDeleteError>) -> Void) {
        queue.async {
            let result: Result<Void, CalendarDeleteError>
            do {
                try self.removeLinkedEvent(item)
                result = .success(())
            } catch {
                self.store.reset()
                result = .failure((error as? CalendarDeleteError) ?? .failed)
            }
            DispatchQueue.main.async { completion(result) }
        }
    }

    private func removeLinkedEvent(_ item: DeadlineItem) throws {
        guard authorization == .fullAccess else { throw CalendarDeleteError.denied }
        if item.repeatInstance != nil {
            try removeRepeating(item)
            return
        }
        if item.lunar != nil || item.lunarLinks != nil {
            try removeLunarEvents(item)
            return
        }
        let deletion = try item.isExternal ? CalendarDeletion(imported: item) : CalendarDeletion(item)
        let link = deletion.link
        guard let calendar = store.calendar(withIdentifier: link.calendarID),
              Self.choice(for: calendar)?.canWrite == true else { throw CalendarDeleteError.unavailable }
        // calendarItem(withIdentifier:) returns the first occurrence of a series.
        guard let event = store.calendarItem(withIdentifier: link.eventID) as? EKEvent else {
            throw CalendarDeleteError.missing
        }
        guard event.calendar?.calendarIdentifier == link.calendarID else { throw CalendarDeleteError.changed }
        guard event.refresh(), let owner = event.calendar else { throw CalendarDeleteError.missing }
        guard authorization == .fullAccess else { throw CalendarDeleteError.denied }
        guard owner.calendarIdentifier == link.calendarID else { throw CalendarDeleteError.changed }
        guard let choice = Self.choice(for: owner),
              let start = event.startDate, let end = event.robinEnd else { throw CalendarDeleteError.missing }
        let observed = CalendarOccurrence(calendar: choice, uid: event.calendarItemIdentifier,
            occurrence: event.hasRecurrenceRules || event.isDetached ? event.occurrenceDate : nil,
            title: event.title ?? "", start: start, end: end, allDay: event.isAllDay,
            cancelled: event.status == .canceled,
            declined: event.attendees?.contains { $0.isCurrentUser && $0.participantStatus == .declined } == true,
            organizedByMe: event.organizer?.isCurrentUser, eventID: event.calendarItemIdentifier,
            externalID: event.calendarItemExternalIdentifier, hasAttendees: event.hasAttendees,
            isDetached: event.isDetached, hasRecurrenceRules: event.hasRecurrenceRules,
            meeting: item.isExternal ? CalendarMeeting.read(location: event.location, notes: event.notes, url: event.url) : nil)
        let span = try deletion.span(for: observed, rules: event.recurrenceRules ?? [])
        guard authorization == .fullAccess else { throw CalendarDeleteError.denied }
        try store.remove(event, span: span, commit: true)
    }
}

extension MemoCalendarLink {
    // Either identifier is enough to flag a potential conflict during a
    // deletion. Do not use this broad test alone to authorize a change.
    func matches(_ other: MemoCalendarLink) -> Bool {
        guard calendarID == other.calendarID else { return false }
        if !eventID.isEmpty, eventID == other.eventID { return true }
        return externalID?.isEmpty == false && externalID == other.externalID
    }

    func hasSameContent(as other: MemoCalendarLink) -> Bool {
        lastTitle == other.lastTitle && lastStart == other.lastStart && lastEnd == other.lastEnd &&
        lastAllDay == other.lastAllDay && lastSpecial == other.lastSpecial
    }

    // Updating an imported event requires the exact original snapshot. A
    // relaxed match used for display deduplication is not sufficient here.
    func allowsImportedUpdate(_ observed: MemoCalendarLink) -> Bool {
        !eventID.isEmpty && lastSpecial == nil && self == observed
    }

    // A calendar may rebuild a device ID. Require the original server ID
    // whenever we have one, even if the title and dates happen to match.
    func allowsLinkedUpdate(_ observed: MemoCalendarLink) -> Bool {
        !eventID.isEmpty && !observed.eventID.isEmpty && matches(observed) &&
            (externalID?.isEmpty != false || externalID == observed.externalID) && hasSameContent(as: observed)
    }
}

enum CalendarMeeting {
    /// Keep fields suitable for the memo, never raw calendar notes. A remote
    /// conference URL can appear in the URL, location or notes field.
    static func read(location: String?, notes: String?, url: URL?) -> MeetingDetails? {
        let place = (location ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let isLink = place.contains("://")
        let containsSecret = place.range(of: #"密码|口令|pass(?:code|word)|\bpwd\b"#,
                                        options: [.regularExpression, .caseInsensitive]) != nil
        var result = MeetingDetails()
        if !isLink, !containsSecret, !place.contains(where: \.isNewline), place.count <= 240 {
            result.location = place
        }
        let text = [url?.absoluteString, isLink ? place : nil, notes.map { String($0.prefix(16_384)) }]
            .compactMap { $0 }.joined(separator: "\n")
        if text.range(of: #"zoom|腾讯会议|meeting\.tencent|voovmeeting|会议号|会议\s*ID|meeting\s*ID"#,
                      options: [.regularExpression, .caseInsensitive]) != nil {
            let notice = MeetingNotice.parse(text)
            if notice.warnings.isEmpty && (!notice.meetingID.isEmpty || !notice.meetingURL.isEmpty) {
                result.platform = notice.platform
                result.meetingID = notice.meetingID
                result.meetingURL = notice.meetingURL
            }
        }
        return result.isEmpty ? nil : result
    }
}

extension MeetingDetails {
    // Keep the link on a separate line so it remains tappable on a phone.
    var calendarNotes: String? {
        let number = meetingID.trimmingCharacters(in: .whitespacesAndNewlines)
        let link = meetingURL.trimmingCharacters(in: .whitespacesAndNewlines)
        var lines = [String]()
        if !number.isEmpty, number.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == " " || $0 == "-") }) {
            let prefix = ["Zoom", "腾讯会议"].contains(platform) ? platform + " · " : ""
            lines.append(prefix + "会议号 " + number)
        }
        if !link.isEmpty, !link.contains(where: \.isWhitespace),
           let url = URL(string: link), url.scheme?.lowercased() == "https",
           url.host != nil, url.user == nil, url.password == nil {
            lines.append(link)
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }
}

/// The calendar copy of a point deadline starts at the actual deadline.
/// New drafts include meeting details. Preserve the earlier privacy choice
/// of records created before meeting fields were synchronized by default.
struct CalendarDraft {
    let title: String
    let start: Date
    let end: Date
    let allDay: Bool
    let special: SpecialDay?
    let isDeadline: Bool
    let location: String?
    let notes: String?
    var free: Bool { isDeadline || special != nil }

    static func importedUpdate(_ original: DeadlineItem, changes: DeadlineItem) -> DeadlineItem? {
        let name = changes.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard original.isExternal, original.special == nil, changes.special == nil,
              let link = original.calendarLink, link.lastSpecial == nil,
              !link.eventID.isEmpty, !link.calendarID.isEmpty, !name.isEmpty,
              changes.due.timeIntervalSinceReferenceDate.isFinite,
              changes.end?.timeIntervalSinceReferenceDate.isFinite != false,
              changes.end.map({ $0 > changes.due }) ?? true,
              changes.allDay != true || changes.end != nil else { return nil }
        var item = original
        item.title = name
        item.repeatRule = changes.repeatRule
        item.due = changes.due
        item.end = changes.end
        item.allDay = changes.allDay == true ? true : nil
        item.syncEnabled = true
        item.targetID = link.calendarID
        return item
    }

    init(_ item: DeadlineItem, now: Date = Date()) {
        if item.syncEnabled, item.shareMeeting == true, !item.isExternal, !item.linked,
           let meeting = item.meeting {
            let place = meeting.location.trimmingCharacters(in: .whitespacesAndNewlines)
            location = place.isEmpty ? nil : place
            notes = meeting.calendarNotes
        } else {
            location = nil
            notes = nil
        }
        special = item.special
        isDeadline = !item.isPlan && item.special == nil
        allDay = item.allDay == true || special != nil
        let prefix = isDeadline ? "【DDL】" : item.special.map { "【\($0.rawValue)】" } ?? ""
        // The display title of a calendar event can be a trimmed label or a
        // fallback for an untitled event. Do not rename it during a time edit.
        if item.isExternal, let link = item.calendarLink {
            let prior = link.lastTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            let wasDeadline = prior.hasPrefix("【DDL】") && !link.lastAllDay &&
                link.lastEnd.timeIntervalSince(link.lastStart) == 60
            let name = CalendarDraft.untag(prior, prefix: wasDeadline ? "【DDL】" : "")
            let display = name.isEmpty ? "未命名行程" : name
            title = wasDeadline == isDeadline && display == item.title ? link.lastTitle : prefix + item.title
        } else {
            title = prefix + item.title
        }
        // Do not publish a birth year or backfill decades of occurrences. Keep
        // the series' original start when an already-linked record is edited.
        let firstYear = item.calendarLink.flatMap { Calendar(identifier: .gregorian).dateInterval(of: .year, for: $0.lastStart)?.start }
        let projected = item.occurrence(onOrAfter: firstYear ?? now)
        start = projected.due
        end = projected.end ?? projected.due.addingTimeInterval(60)
    }

    func snapshot(calendarID: String, eventID: String, externalID: String?) -> MemoCalendarLink {
        MemoCalendarLink(calendarID: calendarID, eventID: eventID, externalID: externalID,
                         lastTitle: title, lastStart: start, lastEnd: end,
                         lastAllDay: allDay, lastSpecial: special)
    }

    static func untag(_ title: String, prefix: String) -> String {
        guard title.hasPrefix(prefix), title.count > prefix.count else { return title }
        let stripped = String(title.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        return stripped.isEmpty ? title : stripped
    }
}

enum CalendarMerge {
    /// A local item retains its identity, column, and completion status when its
    /// calendar copy comes back. Unrelated events with identical names are left alone.
    static func visible(local: [DeadlineItem], remote: [DeadlineItem]) -> [DeadlineItem] {
        guard !remote.isEmpty else { return local }
        // If an ordinary event became a series elsewhere, show its read-only
        // occurrences instead of collapsing them into a single cached event.
        let series = remote.compactMap { $0.importedSeries == true ? $0.calendarLink : nil }
        let visibleLocal = local.filter { row in
            guard row.origin == .linked, let link = row.calendarLink, link.lastSpecial == nil else { return true }
            return !series.contains(where: link.matches)
        }
        let links = visibleLocal.filter { $0.origin == .linked }.flatMap(\.calendarLinks)
        return visibleLocal + remote.filter { item in
            guard let other = item.calendarLink else { return true }
            return !links.contains { $0.matches(other) }
        }
    }

    static func ingest(_ local: DeadlineItem, from events: [DeadlineItem]) -> DeadlineItem {
        guard local.origin == .linked, local.syncEnabled, local.syncIssue == nil,
              let link = local.calendarLink else { return local }
        if local.lunar != nil {
            for event in events {
                guard let other = event.calendarLink, let saved = local.calendarLinks.first(where: { $0.matches(other) }) else { continue }
                if !saved.matchesLunarContent(other) || event.importedSeries == true ||
                    (saved.externalID?.isEmpty == false && saved.externalID != other.externalID) {
                    var stale = local
                    stale.syncIssue = CalendarWriteError.changed.rawValue
                    return stale
                }
            }
            return local
        }
        // Do not silently rebind a local record to a different remote identity
        // before the user opens a delete confirmation. Instances of one series
        // share the same calendar item ID.
        let matches = events.filter { $0.calendarLink.map(link.matches) == true }
        guard link.lastSpecial != nil || !matches.contains(where: { $0.importedSeries == true }),
              let found = matches.first, var snapshot = found.calendarLink, !snapshot.eventID.isEmpty,
              matches.allSatisfy({ $0.calendarLink?.eventID == snapshot.eventID &&
                  (link.externalID?.isEmpty != false || $0.calendarLink?.externalID == link.externalID) })
        else { return local }
        var updated = local
        if let kind = local.special {
            // EventKit returns instances, not the master. Avoid moving the whole
            // series for a single detached occurrence or overwriting the birth year.
            var c = Calendar(identifier: .gregorian)
            c.timeZone = .current
            let parts: Set<Calendar.Component> = [.month,.day]
            guard snapshot.lastAllDay,
                  c.dateComponents(parts, from: snapshot.lastStart) == c.dateComponents(parts, from: link.lastStart)
            else { return local }
            // A longer all-day event cannot safely define this birthday.
            guard let day = c.dateInterval(of: .day, for: snapshot.lastStart),
                  day.start == snapshot.lastStart && day.end == snapshot.lastEnd else { return local }
            snapshot.lastStart = link.lastStart
            snapshot.lastEnd = link.lastEnd
            snapshot.lastSpecial = kind
            updated.title = CalendarDraft.untag(snapshot.lastTitle, prefix: "【\(kind.rawValue)】")
        } else {
            guard snapshot.lastStart < snapshot.lastEnd else { return local }
            // Keep the old intended duration intact until the user reviews
            // the possible 1.0 extra day. No implicit calendar corrections.
            if AllDayCandidate.isExtraDay(intended: link, observed: snapshot) { return local }
            updated.due = snapshot.lastStart
            // A phone edit may change an event's type. A one-minute DDL may
            // also be renamed without keeping its marker in the new title.
            let deadline = !snapshot.lastAllDay && snapshot.lastEnd.timeIntervalSince(snapshot.lastStart) == 60 &&
                (!local.isPlan || snapshot.lastTitle.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("【DDL】"))
            updated.title = deadline ? CalendarDraft.untag(snapshot.lastTitle.trimmingCharacters(in: .whitespacesAndNewlines),
                                                          prefix: "【DDL】") : snapshot.lastTitle
            updated.end = deadline ? nil : snapshot.lastEnd
            updated.allDay = snapshot.lastAllDay ? true : nil
            snapshot.lastSpecial = nil
        }
        // Older private details were never shared and must not be overwritten.
        if found.shareMeeting == true, local.shareMeeting == true || local.meeting == nil {
            updated.meeting = found.meeting
            if found.meeting != nil { updated.shareMeeting = true }
        }
        if snapshot.lastAllDay { snapshot.correctedAllDay = link.correctedAllDay }
        updated.calendarLink = snapshot
        return updated
    }
}

extension SystemCalendarReader: CalendarWriting {
    func write(_ draft: DeadlineItem,
               completion: @escaping @MainActor (Result<MemoCalendarLink, CalendarWriteError>) -> Void) {
        queue.async {
            let result: Result<MemoCalendarLink, CalendarWriteError>
            do { result = .success(try self.saveEvent(draft)) }
            catch {
                self.store.reset()
                result = .failure((error as? CalendarWriteError) ?? .failed)
            }
            DispatchQueue.main.async { completion(result) }
        }
    }

    private func saveEvent(_ item: DeadlineItem) throws -> MemoCalendarLink {
        guard authorization == .fullAccess else { throw CalendarWriteError.denied }
        guard item.lunar == nil, item.lunarLinks == nil, item.repeatInstance == nil,
              item.repeatRule == nil || item.special == nil else { throw CalendarWriteError.changed }
        guard item.syncEnabled, let target = item.targetID,
              let calendar = store.calendar(withIdentifier: target),
              calendar.allowsContentModifications, Self.choice(for: calendar)?.canWrite == true
        else { throw CalendarWriteError.unavailable }
        if item.isExternal {
            guard let link = item.calendarLink, !link.eventID.isEmpty,
                  link.lastSpecial == nil, item.special == nil else { throw CalendarWriteError.changed }
        }
        let plan = CalendarDraft(item)
        guard plan.start < plan.end else { throw CalendarWriteError.failed }
        let event: EKEvent
        let span: EKSpan
        if let link = item.calendarLink {
            guard target == link.calendarID, (link.lastSpecial != nil) == (plan.special != nil) else {
                throw CalendarWriteError.changed
            }
            let direct = store.calendarItem(withIdentifier: link.eventID) as? EKEvent
            var previous = direct
            if !item.isExternal, previous == nil, let external = link.externalID, !external.isEmpty {
                let matches = store.calendarItems(withExternalIdentifier: external)
                    .compactMap { $0 as? EKEvent }.filter { $0.calendar?.calendarIdentifier == target }
                if matches.count == 1 { previous = matches.first }
            }
            // Revalidate only the event the person explicitly chose to edit.
            // A calendar change may arrive while the form is open.
            guard let existing = previous, existing.calendar?.calendarIdentifier == target, existing.refresh(),
                  existing.calendar?.calendarIdentifier == target,
                  existing.status != .canceled else { throw CalendarWriteError.missing }
            guard !existing.isDetached, !existing.hasAttendees, existing.organizer?.isCurrentUser != false,
                  let checkedSpan = link.mutationSpan(hasRecurrenceRules: existing.hasRecurrenceRules,
                      occurrence: existing.hasRecurrenceRules ? existing.occurrenceDate : nil,
                      rules: existing.recurrenceRules ?? []),
                  let start = existing.startDate, let end = existing.robinEnd
            else { throw CalendarWriteError.changed }
            let observed = MemoCalendarLink(calendarID: target, eventID: existing.calendarItemIdentifier,
                externalID: existing.calendarItemExternalIdentifier, lastTitle: existing.title ?? "",
                lastStart: start, lastEnd: end, lastAllDay: existing.isAllDay, lastSpecial: link.lastSpecial)
            guard item.isExternal ? link.allowsImportedUpdate(observed) : link.allowsLinkedUpdate(observed)
            else { throw CalendarWriteError.changed }
            if item.repeatRule == nil, link.hasSameContent(as: plan.snapshot(calendarID: target, eventID: "", externalID: nil)) { return link }
            event = existing
            span = item.repeatRule == nil ? checkedSpan : .futureEvents
        } else {
            guard !item.isExternal else { throw CalendarWriteError.missing }
            // A previous save could have reached EventKit before the confirmation
            // was recorded locally. Never adopt or overwrite a lookalike event.
            let query = store.predicateForEvents(withStart: plan.start, end: plan.end, calendars: [calendar])
            if store.events(matching: query).contains(where: {
                $0.status != .canceled && $0.title == plan.title && $0.startDate == plan.start && $0.robinEnd == plan.end
            }) { throw CalendarWriteError.duplicate }
            event = EKEvent(eventStore: store)
            span = plan.special == nil && item.repeatRule == nil ? .thisEvent : .futureEvents
            event.calendar = calendar
            // Edits and drags never replace existing calendar notes or locations.
            if let location = plan.location { event.location = location }
            if let notes = plan.notes { event.notes = notes }
        }
        if item.calendarLink?.lastTitle != plan.title { event.title = plan.title }
        event.setRobinDates(start: plan.start, end: plan.end, allDay: plan.allDay)
        if let rule = item.repeatRule {
            var c = Calendar(identifier: .gregorian)
            if !plan.allDay, let zone = event.timeZone { c.timeZone = zone }
            guard let native = try? rule.eventKitRule(start: plan.start, allDay: plan.allDay, calendar: c)
            else { throw CalendarWriteError.recurrence }
            event.addRecurrenceRule(native)
            guard event.hasRecurrenceRules else { throw CalendarWriteError.recurrence }
        } else if plan.special != nil && item.calendarLink == nil {
            event.addRecurrenceRule(EKRecurrenceRule(recurrenceWith: .yearly, interval: 1, end: nil))
        }
        if !item.isExternal, plan.free, calendar.supportedEventAvailabilities.contains(.free) {
            event.availability = .free
        } else if !item.isExternal && !plan.free && calendar.supportedEventAvailabilities.contains(.busy) &&
                    (item.calendarLink == nil || item.calendarLink?.lastTitle.hasPrefix("【DDL】") == true) {
            event.availability = .busy
        }
        guard authorization == .fullAccess else { throw CalendarWriteError.denied }
        guard !plan.allDay || (event.isAllDay && event.startDate == plan.start && event.robinEnd == plan.end)
        else { throw CalendarWriteError.failed }
        try store.save(event, span: span, commit: true)
        var saved = plan.snapshot(calendarID: target, eventID: event.calendarItemIdentifier,
                                  externalID: event.calendarItemExternalIdentifier)
        if plan.allDay && !item.isExternal { saved.correctedAllDay = true }
        return saved
    }
}

// A historical check is limited to linked records from the local document.
// Even an exact match may be an intentional edit, so never write on a scan.
struct AllDayCandidate: Identifiable, Equatable {
    let item: DeadlineItem
    let observed: MemoCalendarLink
    var id: UUID { item.id }

    static func isExtraDay(intended: MemoCalendarLink, observed: MemoCalendarLink) -> Bool {
        let cal = Calendar(identifier: .gregorian)
        guard intended.correctedAllDay != true, intended.lunarTimeZone == nil,
              intended.lastAllDay, observed.lastAllDay,
              !intended.calendarID.isEmpty, intended.calendarID == observed.calendarID,
              !intended.eventID.isEmpty, intended.eventID == observed.eventID,
              intended.externalID == observed.externalID, intended.lastTitle == observed.lastTitle,
              intended.lastStart == observed.lastStart, intended.lastStart < intended.lastEnd,
              cal.startOfDay(for: intended.lastStart) == intended.lastStart,
              cal.startOfDay(for: intended.lastEnd) == intended.lastEnd,
              let day = cal.dateInterval(of: .day, for: intended.lastEnd) else { return false }
        return observed.lastEnd == day.end
    }

    static func canCheck(_ item: DeadlineItem) -> Bool {
        guard item.origin == .linked, item.syncEnabled, item.allDay == true, item.calendarRemoved != true,
              item.repeatRule == nil, item.lunar == nil, item.lunarLinks == nil,
              let link = item.calendarLink, link.lastAllDay, link.correctedAllDay != true,
              item.targetID == link.calendarID, link.lastSpecial == item.special,
              !link.lastTitle.isEmpty, link.lastStart < link.lastEnd else { return false }
        return item.special != nil ? link.hasAnnualMarker : item.due == link.lastStart && item.end == link.lastEnd
    }

    func mutationSpan(occurrence: Date?, rules: [EKRecurrenceRule], recurring: Bool) -> EKSpan? {
        guard Self.canCheck(item), let saved = item.calendarLink,
              Self.isExtraDay(intended: saved, observed: observed) else { return nil }
        return saved.mutationSpan(hasRecurrenceRules: recurring, occurrence: occurrence, rules: rules)
    }
}

protocol CalendarDayChecking {
    func checkDays(_ items: [DeadlineItem],
                   completion: @escaping @MainActor ([AllDayCandidate], Int) -> Void)
    func shortenExtraDay(_ candidate: AllDayCandidate,
                         completion: @escaping @MainActor (Result<Void, CalendarWriteError>) -> Void)
}

extension SystemCalendarReader: CalendarDayChecking {
    private func checkedDay(_ item: DeadlineItem) throws -> (EKEvent, AllDayCandidate?, EKSpan?) {
        guard authorization == .fullAccess, AllDayCandidate.canCheck(item), let link = item.calendarLink,
              let event = store.calendarItem(withIdentifier: link.eventID) as? EKEvent,
              event.calendar?.calendarIdentifier == link.calendarID, event.refresh(),
              authorization == .fullAccess, let owner = event.calendar, owner.calendarIdentifier == link.calendarID,
              Self.choice(for: owner)?.canWrite == true, event.calendarItemIdentifier == link.eventID,
              event.status != .canceled, !event.hasAttendees, event.organizer?.isCurrentUser != false,
              event.isAllDay, !event.isDetached, event.startDate == link.lastStart, let end = event.robinEnd,
              event.calendarItemExternalIdentifier == link.externalID, event.title == link.lastTitle
        else { throw CalendarWriteError.changed }
        guard end != link.lastEnd else { return (event, nil, nil) }
        var observed = link
        observed.lastEnd = end
        let found = AllDayCandidate(item: item, observed: observed)
        guard let span = found.mutationSpan(occurrence: event.hasRecurrenceRules ? event.occurrenceDate : nil,
                                           rules: event.recurrenceRules ?? [], recurring: event.hasRecurrenceRules)
        else { throw CalendarWriteError.changed }
        return (event, found, span)
    }

    func checkDays(_ items: [DeadlineItem],
                   completion: @escaping @MainActor ([AllDayCandidate], Int) -> Void) {
        queue.async {
            var candidates = [AllDayCandidate]()
            var skipped = 0
            for item in items {
                guard self.authorization == .fullAccess else { skipped += 1; break }
                do {
                    if let found = try self.checkedDay(item).1 { candidates.append(found) }
                } catch { skipped += 1 }
            }
            let result = (candidates, skipped)
            DispatchQueue.main.async { completion(result.0, result.1) }
        }
    }

    func shortenExtraDay(_ candidate: AllDayCandidate,
                         completion: @escaping @MainActor (Result<Void, CalendarWriteError>) -> Void) {
        queue.async {
            let result: Result<Void, CalendarWriteError>
            do {
                let (event, found, scope) = try self.checkedDay(candidate.item)
                guard found == candidate, let scope, let intended = candidate.item.calendarLink
                else { throw CalendarWriteError.changed }
                // Preserve DTSTART, title, recurrence, notes and all alarms.
                event.endDate = intended.lastEnd.addingTimeInterval(-1)
                guard event.isAllDay, event.startDate == intended.lastStart,
                      event.robinEnd == intended.lastEnd else { throw CalendarWriteError.failed }
                guard self.authorization == .fullAccess else { throw CalendarWriteError.denied }
                try self.store.save(event, span: scope, commit: true)
                result = .success(())
            } catch {
                self.store.reset()
                result = .failure((error as? CalendarWriteError) ?? .failed)
            }
            DispatchQueue.main.async { completion(result) }
        }
    }
}
