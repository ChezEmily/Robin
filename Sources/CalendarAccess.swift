// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import Combine
import EventKit
import CryptoKit

// Robin uses an exclusive end. On modern macOS, EventKit
// includes the whole civil day containing an all-day end date (Apple TN3130).
// Translate only at the EventKit boundary, including reads used for identity
// checks. Calendar intervals keep 23- and 25-hour days intact.
extension EKEvent {
    var robinEnd: Date? {
        guard let end = endDate else { return nil }
        guard isAllDay else { return end }
        return Calendar(identifier: .gregorian).dateInterval(of: .day, for: end)?.end
    }

    func setRobinDates(start: Date, end: Date, allDay: Bool) {
        isAllDay = allDay
        startDate = start
        endDate = allDay ? end.addingTimeInterval(-1) : end
    }
}

/// Plain values only. All EventKit objects stay with the reader that fetched them.
struct CalendarChoice: Identifiable, Equatable {
    let id: String
    let title: String
    let account: String
    var writable = false
    var birthdaySource = false
    // Different accounts can share the same label ("Google" or "Gmail").
    var sourceID: String = ""
    var subscription = false

    var canWrite: Bool { writable && !birthdaySource && !subscription && !id.isEmpty }

    var displayName: String {
        let name = title.isEmpty ? L("未命名日历", "Untitled calendar") : title
        return account.isEmpty || account == name ? name : "\(name) · \(account)"
    }

    var defaultArea: ItemArea {
        let names = ["个人","私人","家庭","生活","亲友","家人","家事","生日","纪念日","birthday","anniversary","family","personal","home"]
        if birthdaySource { return .life }
        let label = title.lowercased()
        return !label.contains("@") && names.contains(where: label.contains) ? .life : .work
    }

}

struct CalendarOccurrence: Equatable {
    let calendar: CalendarChoice
    let uid: String
    let occurrence: Date?
    let title: String
    let start: Date
    let end: Date
    let allDay: Bool
    let cancelled: Bool
    let declined: Bool
    let organizedByMe: Bool?
    var eventID: String = ""
    var externalID: String?
    var hasAttendees = false
    var isDetached = false
    var hasRecurrenceRules = false
    var meeting: MeetingDetails?

    var repeatRule: RepeatRule?
    var repeatInstance: RepeatInstance?

    var editableRepeat: Bool {
        guard let instance = repeatInstance, let occurrence, occurrence == instance.date,
              end > start, calendar.canWrite, !eventID.isEmpty,
              !cancelled, !declined, organizedByMe != false, !hasAttendees,
              instance.detached == isDetached else { return false }
        return isDetached || (hasRecurrenceRules && repeatRule != nil &&
            instance.masterID == eventID && instance.masterStart != nil && instance.masterEnd != nil)
    }

    var editable: Bool {
        end > start && calendar.canWrite && !eventID.isEmpty &&
        !cancelled && !declined && organizedByMe != false && !hasAttendees &&
        !isDetached && !hasRecurrenceRules && occurrence == nil
    }

    // Two disjoint queries may return the same long event. Conflicting rows
    // with the same display ID must never grant edit access to one another.
    static func editableIDs(in events: [Self]) -> Set<UUID> {
        var seen = [UUID: Int]()
        var eligible = Set<UUID>()
        for (index, event) in events.enumerated() {
            let id = event.id
            if let first = seen[id] {
                if events[first] != event { eligible.remove(id) }
            } else {
                seen[id] = index
                if event.editable || event.editableRepeat { eligible.insert(id) }
            }
        }
        return eligible
    }

    // An external UID is shared across recurring instances. The original occurrence
    // stays fixed even if an instance moves.
    var id: UUID {
        let suffix = occurrence.map { String($0.timeIntervalSince1970) } ?? ""
        let data = SHA256.hash(data: Data("EventKit|\(calendar.id)|\(uid)|\(suffix)".utf8))
        var bytes = Array(data.prefix(16))
        bytes[6] = (bytes[6] & 0x0f) | 0x80
        bytes[8] = (bytes[8] & 0x3f) | 0x80
        return UUID(uuid: (bytes[0],bytes[1],bytes[2],bytes[3],bytes[4],bytes[5],bytes[6],bytes[7],
                           bytes[8],bytes[9],bytes[10],bytes[11],bytes[12],bytes[13],bytes[14],bytes[15]))
    }

    static func visible(_ events: [Self], selected: Set<String>, onlyMine: Bool) -> [DeadlineItem] {
        var seen = Set<UUID>()
        var results = [DeadlineItem]()
        for e in events {
            guard selected.contains(e.calendar.id), !e.declined, !e.cancelled,
                  !onlyMine || e.organizedByMe != false, e.end > e.start || (e.end == e.start && !e.allDay) else { continue }
            let id = e.id
            guard seen.insert(id).inserted else { continue }
            let title = e.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let deadline = title.hasPrefix("【DDL】") && !e.allDay && e.end.timeIntervalSince(e.start) == 60
            let birthday = e.calendar.birthdaySource || (e.allDay && (title.hasPrefix("【生日】") || title.hasSuffix("生日")))
            let anniversary = e.allDay && (title.hasPrefix("【纪念日】") || title.hasSuffix("纪念日"))
            let kind: SpecialDay? = birthday ? .birthday : (anniversary ? .anniversary : nil)
            let prefix = deadline ? "【DDL】" : kind.map { "【\($0.rawValue)】" } ?? ""
            let name = CalendarDraft.untag(title, prefix: prefix)
            var row = DeadlineItem(id: id, title: name.isEmpty ? "未命名行程" : name,
                                   due: e.start, end: deadline || e.end == e.start ? nil : e.end,
                                   source: e.calendar.title, allDay: e.allDay)
            row.importedSeries = e.hasRecurrenceRules || e.isDetached || e.occurrence != nil ? true : nil
            row.special = kind
            if kind == nil {
                row.repeatRule = e.repeatRule
                row.repeatInstance = e.repeatInstance
            }
            row.meeting = e.meeting
            row.shareMeeting = true
            row.fallbackArea = e.calendar.defaultArea
            row.calendarLink = MemoCalendarLink(calendarID: e.calendar.id, eventID: e.eventID,
                externalID: e.externalID, lastTitle: e.title, lastStart: e.start, lastEnd: e.end,
                lastAllDay: e.allDay, lastSpecial: kind)
            results.append(row)
        }
        return results.sorted { $0.due != $1.due ? $0.due < $1.due : $0.id.uuidString < $1.id.uuidString }
    }
}

/// Only the opaque IDs of Robin-created series are stored. Their titles,
/// occurrence dates and meeting links stay in the calendar.
struct CalendarSeriesID: Codable, Hashable {
    let calendarID: String
    let sourceID: String
    let eventID: String
    let externalID: String?

    func matches(calendar: CalendarChoice, event: String, uid: String?, detached: Bool) -> Bool {
        guard calendar.id == calendarID, calendar.sourceID == sourceID,
              !calendar.subscription, !calendar.birthdaySource,
              !eventID.isEmpty, !event.isEmpty else { return false }
        if externalID?.isEmpty == false && externalID != uid { return false }
        return eventID == event || (detached && externalID?.isEmpty == false && externalID == uid)
    }
}

protocol CalendarReading {
    var authorization: EKAuthorizationStatus { get }
    func read(windows: [DateInterval], selected: Set<String>, managed: Set<CalendarSeriesID>,
              then completion: @escaping @MainActor ([CalendarChoice], [CalendarOccurrence]) -> Void)
    func invalidateConnection()
    func request(_ completion: @escaping @MainActor (String?) -> Void)
    func read(windows: [DateInterval], selected: Set<String>,
              then completion: @escaping @MainActor ([CalendarChoice], [CalendarOccurrence]) -> Void)
}

extension CalendarReading {
    func invalidateConnection() {}
    func read(windows: [DateInterval], selected: Set<String>, managed: Set<CalendarSeriesID>,
              then completion: @escaping @MainActor ([CalendarChoice], [CalendarOccurrence]) -> Void) {
        read(windows: windows, selected: selected, then: completion)
    }
}

final class SystemCalendarReader: CalendarReading {
    // EventKit's matching query is synchronous. Serialize it off the UI thread.
    let queue = DispatchQueue(label: (Bundle.main.bundleIdentifier ?? "Robin") + ".calendar", qos: .userInitiated)
    lazy var store = EKEventStore()

    // Already queued operations can outlive the UI's reference to this
    // reader. Invalidate this instance only, even if the OS grant remains.
    private let stateLock = NSLock()
    private var connected = true
    func invalidateConnection() { stateLock.withLock { connected = false } }
    private var isConnected: Bool { stateLock.withLock { connected } }
    var authorization: EKAuthorizationStatus {
        isConnected ? EKEventStore.authorizationStatus(for: .event) : .restricted
    }

    func request(_ completion: @escaping @MainActor (String?) -> Void) {
        queue.async {
            guard self.isConnected else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            self.store.requestFullAccessToEvents { _, error in
                DispatchQueue.main.async { completion(error?.localizedDescription) }
            }
        }
    }

    static func choice(for c: EKCalendar) -> CalendarChoice? {
        let birthday = c.type == .birthday || c.source?.sourceType == .birthdays
        let subscription = c.isSubscribed || c.type == .subscription || c.source?.sourceType == .subscribed
        // ID and capabilities come from EventKit. Account names and calendar
        // titles are presentation only, including for CalDAV and local stores.
        guard !c.calendarIdentifier.isEmpty else { return nil }
        let title = c.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return CalendarChoice(id: c.calendarIdentifier, title: title,
                              account: c.source?.title ?? "",
                              writable: !birthday && !subscription && c.allowsContentModifications,
                              birthdaySource: birthday, sourceID: c.source?.sourceIdentifier ?? "",
                              subscription: subscription)
    }

    func occurrence(_ event: EKEvent, calendar: CalendarChoice, masters: inout [String: RepeatMaster]) -> CalendarOccurrence? {
        guard let calendarID = event.calendar?.calendarIdentifier, calendarID == calendar.id,
              let start = event.startDate, let end = event.robinEnd else { return nil }
        let ext = event.calendarItemExternalIdentifier
        let key = (ext?.isEmpty == false ? ext : nil) ?? "\(calendarID)|\(event.calendarItemIdentifier)"
        let occurrence = event.hasRecurrenceRules || event.isDetached ? (event.occurrenceDate ?? start) : nil
        var row = CalendarOccurrence(calendar: calendar, uid: key, occurrence: occurrence,
            title: event.title ?? "", start: start, end: end, allDay: event.isAllDay,
            cancelled: event.status == .canceled,
            declined: event.attendees?.contains { $0.isCurrentUser && $0.participantStatus == .declined } == true,
            organizedByMe: event.organizer?.isCurrentUser,
            eventID: event.calendarItemIdentifier, externalID: ext,
            hasAttendees: event.hasAttendees, isDetached: event.isDetached,
            hasRecurrenceRules: event.hasRecurrenceRules,
            meeting: CalendarMeeting.read(location: event.location, notes: event.notes, url: event.url))
        if occurrence != nil {
            describeRepeat(&row, event: event, masters: &masters)
        }
        return row
    }

    func read(windows: [DateInterval], selected: Set<String>,
              then completion: @escaping @MainActor ([CalendarChoice], [CalendarOccurrence]) -> Void) {
        read(windows: windows, selected: selected, managed: [], then: completion)
    }

    func read(windows: [DateInterval], selected: Set<String>, managed: Set<CalendarSeriesID>,
              then completion: @escaping @MainActor ([CalendarChoice], [CalendarOccurrence]) -> Void) {
        queue.async {
            guard self.authorization == .fullAccess else {
                DispatchQueue.main.async { completion([], []) }
                return
            }
            let sources = self.store.calendars(for: .event)
            let choices = sources.compactMap(Self.choice(for:))
                .sorted { ($0.account, $0.title, $0.id) < ($1.account, $1.title, $1.id) }
            let bySource = Dictionary(grouping: managed, by: \.calendarID)
            let enabledIDs = Set(choices.compactMap { choice in
                selected.contains(choice.id) || bySource[choice.id]?.contains(where: { $0.sourceID == choice.sourceID }) == true ? choice.id : nil
            })
            let chosen = sources.filter { enabledIDs.contains($0.calendarIdentifier) }
            let allowed = Dictionary(choices.filter { enabledIDs.contains($0.id) }.map { ($0.id, $0) },
                                     uniquingKeysWith: { first, _ in first })
            var events: [CalendarOccurrence] = []
            var masters = [String: RepeatMaster]()
            // An empty calendar predicate can mean “all calendars”. Never issue it.
            if !chosen.isEmpty {
                for span in windows {
                    guard self.isConnected else { break }
                    let query = self.store.predicateForEvents(withStart: span.start, end: span.end, calendars: chosen)
                    for event in self.store.events(matching: query) {
                        guard self.isConnected else { break }
                        guard let calendarID = event.calendar?.calendarIdentifier, let calendar = allowed[calendarID]
                        else { continue }
                        // In a hidden destination only inspect identities until a
                        // record is known to belong to a Robin-created series.
                        if !selected.contains(calendarID) {
                            guard bySource[calendarID]?.contains(where: { reference in
                                reference.matches(calendar: calendar, event: event.calendarItemIdentifier,
                                                  uid: event.calendarItemExternalIdentifier, detached: event.isDetached)
                            }) == true else { continue }
                        }
                        if let row = self.occurrence(event, calendar: calendar, masters: &masters) { events.append(row) }
                    }
                }
            }
            let snapshot = events
            DispatchQueue.main.async { completion(choices, snapshot) }
        }
    }
}

@MainActor
final class CalendarAccess: NSObject, ObservableObject {
    private let defaults: UserDefaults
    // A missing reader is an explicit choice. Losing permission on a connected
    // reader must never change the destination of a new or existing draft.
    private let readerFactory: (() -> CalendarReading)?
    @Published private var reader: CalendarReading?
    private var connection = 0
    private let connectedKey = "calendars.connected.v1"
    var localOnly: Bool { reader == nil }
    private let selectedKey = "calendars.selected.v1"
    private let invitesKey = "calendars.showInvitations"
    private let routesKey = "calendars.columnDestinations.v2"
    private let seriesKey = "calendars.managedSeries.v1"
    private var ownedSeries = Set<CalendarSeriesID>()
    private var visibleWindows = [DateInterval]()
    private var previousWindows = [DateInterval]()
    private var editableIDs = Set<UUID>()
    private var updating = Set<UUID>()
    private var queryTime = Date.distantPast
    private var revision = 0
    private var pendingRefresh: Task<Void, Never>?
    var didChange: (() -> Void)?
    var didFinishRead: (() -> Void)?
    var storedItems: () -> [DeadlineItem] = { [] }
    var dayRepairCompleted: ((DeadlineItem) -> Void)?
    var preventCalendarRepair: () -> Bool = { false }
    @Published private(set) var lastRead: Date?
    @Published private(set) var lastWriteIssue: String?
    @Published private(set) var dayCandidates = [AllDayCandidate]()
    @Published private(set) var dayCheckBusy = false
    @Published private(set) var dayCheckNote: String?
    private var dayCheckGeneration = 0
    private(set) var items = [DeadlineItem]()
    @Published private(set) var choices = [CalendarChoice]()
    @Published private(set) var selected: Set<String>
    @Published private(set) var onlyMine: Bool
    @Published private(set) var permission: EKAuthorizationStatus
    private enum Status: Equatable {
        case disconnected, requesting, unanswered, denied, notAuthorized, refreshing
        case empty, selectionNeeded, selectionMissing, loaded(Int, Int)

        var message: (zh: String, en: String) {
            switch self {
            case .disconnected: return ("日历未连接", "No calendars connected")
            case .requesting: return ("等待系统授权…", "Waiting for permission…")
            case .unanswered: return ("未收到授权结果，请重新允许访问", "No response. Allow access again.")
            case .denied: return ("系统未允许访问日历", "Calendar access denied")
            case .notAuthorized: return ("尚未授权读取日历", "Calendar access not granted")
            case .refreshing: return ("正在刷新日历…", "Refreshing calendars…")
            case .empty: return ("未找到可用日历", "No available calendars")
            case .selectionNeeded: return ("暂未勾选显示日历", "No calendars selected for display")
            case .selectionMissing: return ("找不到已选日历，请重新勾选", "Calendars unavailable. Select again.")
            case let .loaded(count, events):
                return ("已选 \(count) 个日历 · 当前读取 \(events) 项行程",
                        "\(count) selected · \(events) \(events == 1 ? "event" : "events")")
            }
        }
    }

    @Published private var status: Status = .disconnected {
        didSet {
            // Keep the existing diagnostic value independent of the current UI language.
            if status != oldValue { defaults.set(status.message.zh, forKey: "calendars.status") }
        }
    }
    var statusText: String {
        let message = status.message
        return L(message.zh, message.en)
    }
    var isRefreshing: Bool { status == .refreshing }
    @Published private(set) var requesting = false
    @Published private(set) var areas: [String:String]
    @Published private(set) var individualAreas: [String:String]
    enum SaveDestination: Hashable { case local, calendar(String), unavailable }

    // A missing entry means local. Never use an absent calendar, a renamed
    // column or an unavailable account as a reason to rewrite a stored route.
    @Published private var routes: [String: String]
    var targets: [CalendarChoice] {
        guard permission == .fullAccess else { return [] }
        return choices.filter(\.canWrite)
    }

    func route(for area: ItemArea) -> SaveDestination {
        guard let id = routes[area.columnID] else { return .local }
        return id.isEmpty ? .unavailable : .calendar(id)
    }

    @discardableResult
    func setRoute(_ route: SaveDestination, for area: ItemArea) -> Bool {
        switch route {
        case .local: routes.removeValue(forKey: area.columnID)
        case .calendar(let id):
            guard reader?.authorization == .fullAccess, targets.contains(where: { $0.id == id }) else { return false }
            routes[area.columnID] = id
        case .unavailable: return false
        }
        defaults.set(routes, forKey: routesKey)
        return true
    }

    func label(for id: String) -> String {
        guard let choice = choices.first(where: { $0.id == id }) else {
            return L("原日历不可用", "Calendar unavailable")
        }
        let name = choice.displayName
        let duplicates = choices.filter { $0.displayName == name }
        guard duplicates.count > 1, let index = duplicates.map(\.id).sorted().firstIndex(of: id) else { return name }
        return name + " (\(index + 1))"
    }

    // The stored row owns the route. Only a new, explicitly targeted draft
    // may create an event. Never retry a failed update as an insertion.
    func destination(for draft: DeadlineItem, replacing saved: DeadlineItem?) -> SaveDestination {
        guard !draft.isExternal, draft.calendarLink == saved?.calendarLink,
              draft.lunarLinks == saved?.lunarLinks, draft.lunar == nil || draft.special != nil,
              draft.repeatRule == nil || draft.special == nil,
              draft.calendarRemoved != true, saved?.calendarRemoved != true else { return .unavailable }
        if let saved {
            guard draft.id == saved.id else { return .unavailable }
            if saved.linked && (draft.lunar == nil) != (saved.lunar == nil) { return .unavailable }
            switch saved.origin {
            case .local: return draft.isLocal ? .local : .unavailable
            case .linked: guard draft.origin == .linked else { return .unavailable }
            case .external, .unresolved: return .unavailable
            }
        } else {
            if draft.isLocal { return .local }
            guard draft.syncEnabled, draft.syncIssue == nil, draft.calendarRemoved == nil else { return .unavailable }
        }
        guard let id = saved?.calendarLink?.calendarID ?? draft.targetID,
              reader?.authorization == .fullAccess,
              targets.contains(where: { $0.id == id }) else { return .unavailable }
        if let link = saved?.calendarLink, link.lastSpecial == nil {
            let matching = items.filter { $0.calendarLink.map(link.matches) == true }
            guard matching.count <= 1, matching.allSatisfy({ editableIDs.contains($0.id) }) else { return .unavailable }
        }
        return .calendar(id)
    }

    // Recheck the original target before starting the undo timer. The
    // calendar writer will validate the snapshot again when the timer expires.
    func canDeleteStored(_ item: DeadlineItem) -> Bool {
        switch destination(for: item, replacing: item) {
        case .local: return true
        case .unavailable: return false
        case .calendar:
            if item.lunar != nil || item.lunarLinks != nil {
                return (try? LunarBatch.validatedLinks(item))?.isEmpty == false && reader is CalendarDeleting
            }
            return (try? CalendarDeletion(item)) != nil && reader is CalendarDeleting
        }
    }

    func area(for choice: CalendarChoice) -> ItemArea {
        ItemArea(rawValue: areas[choice.id] ?? "") ?? choice.defaultArea
    }
    func setArea(_ area: ItemArea, for choice: CalendarChoice) {
        areas[choice.id] = area.rawValue
        defaults.set(areas, forKey: "calendars.areas")
        recategorize()
    }
    func move(_ item: DeadlineItem, to area: ItemArea?) {
        guard item.isExternal && item.special == nil else { return }
        individualAreas[item.id.uuidString] = area?.rawValue
        defaults.set(individualAreas, forKey: "calendars.eventAreas")
        recategorize()
    }
    func isHiddenTarget(_ id: String) -> Bool {
        !selected.contains(id) && targets.contains { $0.id == id }
    }

    func isOwnSeries(_ item: DeadlineItem) -> Bool {
        guard item.isExternal, let link = item.calendarLink,
              let calendar = choices.first(where: { $0.id == link.calendarID }) else { return false }
        return ownedSeries.contains { $0.matches(calendar: calendar, event: link.eventID,
                                                uid: link.externalID, detached: item.isRepeatException) }
    }

    private func updateManagedSeries(_ link: MemoCalendarLink, remove: Bool = false) {
        guard !link.eventID.isEmpty, let calendar = choices.first(where: { $0.id == link.calendarID }) else { return }
        ownedSeries = ownedSeries.filter { !($0.calendarID == calendar.id && $0.sourceID == calendar.sourceID &&
                                             $0.eventID == link.eventID) }
        if !remove {
            ownedSeries.insert(CalendarSeriesID(calendarID: calendar.id, sourceID: calendar.sourceID,
                                                eventID: link.eventID, externalID: link.externalID))
        }
        if let data = try? JSONEncoder().encode(ownedSeries) { defaults.set(data, forKey: seriesKey) }
    }

    private func areaKey(_ link: MemoCalendarLink) -> String {
        "repeat:\(link.calendarID):\(link.eventID)"
    }
    func rememberSeriesArea(_ area: ItemArea, for link: MemoCalendarLink) {
        guard !link.calendarID.isEmpty, !link.eventID.isEmpty else { return }
        individualAreas[areaKey(link)] = area.rawValue
        defaults.set(individualAreas, forKey: "calendars.eventAreas")
    }

    func refreshCompletions() { recategorize() }

    private func categorized(_ rows: [DeadlineItem]) -> [DeadlineItem] {
        let map = Dictionary(choices.map { ($0.id, area(for: $0)) }, uniquingKeysWith: { first, _ in first })
        return rows.map { event in
            var item = event
            item.fallbackArea = map[item.calendarLink?.calendarID ?? ""] ?? event.fallbackArea
            let series = item.repeatInstance == nil ? nil : item.calendarLink.flatMap { individualAreas[areaKey($0)] }
            item.manualArea = ItemArea(rawValue: individualAreas[item.id.uuidString] ?? series ?? "")
            if isOwnSeries(item) {
                item.managedOccurrence = true
                item.completedAt = defaults.object(forKey: "completion." + item.id.uuidString) as? Date
            }
            return item
        }
    }
    private func recategorize() { replace(categorized(items), editable: editableIDs) }

    func canEditImported(_ item: DeadlineItem) -> Bool {
        guard item.isExternal, reader?.authorization == .fullAccess, item.special == nil,
              let link = item.calendarLink, link.lastSpecial == nil,
              editableIDs.contains(item.id), !updating.contains(item.id),
              selected.contains(link.calendarID) || isOwnSeries(item), targets.contains(where: { $0.id == link.calendarID }) else { return false }
        return items.contains { $0.id == item.id && $0.calendarLink == link && $0.special == nil &&
            $0.repeatRule == item.repeatRule && $0.repeatInstance == item.repeatInstance &&
            $0.importedSeries == item.importedSeries && $0.meeting == item.meeting }

    }

    /// Called on an explicit editor save or completed schedule drag. The draft
    /// cannot choose another calendar, replace the identity, or create a copy.
    func updateImported(_ original: DeadlineItem, changes: DeadlineItem, scope: RepeatScope? = nil,
                      completion: @escaping @MainActor (Result<MemoCalendarLink, CalendarWriteError>) -> Void) {
        guard reader?.authorization == .fullAccess else { completion(.failure(.denied)); return }
        guard let link = original.calendarLink, targets.contains(where: { $0.id == link.calendarID }),
              let writer = reader as? CalendarWriting else { completion(.failure(.unavailable)); return }
        guard canEditImported(original) else { completion(.failure(.changed)); return }
        guard let update = CalendarDraft.importedUpdate(original, changes: changes) else {
            completion(.failure(.failed)); return
        }
        let repeatWriter = reader as? RepeatCalendarWriting
        if original.repeatInstance != nil {
            guard repeatWriter != nil, let scope, original.permits(scope, changingTo: update.repeatRule) else {
                completion(.failure(.changed)); return
            }
        } else if scope != nil || original.importedSeries == true { completion(.failure(.changed)); return }
        let owned = isOwnSeries(original)
        revision += 1
        updating.insert(original.id)
        let done: @MainActor (Result<MemoCalendarLink, CalendarWriteError>) -> Void = { [weak self] result in
            guard let self else { return }
            updating.remove(original.id)
            revision += 1
            switch result {
            case .success(let saved):
                guard saved.calendarID == link.calendarID, !saved.eventID.isEmpty else {
                    completion(.failure(.changed)); reload(); return
                }
                editableIDs.remove(original.id)
                lastWriteIssue = nil
                if owned {
                    updateManagedSeries(saved)
                    if scope == .series && saved.eventID != link.eventID { updateManagedSeries(link, remove: true) }
                    if saved.eventID != link.eventID { rememberSeriesArea(original.area, for: saved) }
                }
            case .failure(let issue): lastWriteIssue = issue.rawValue
            }
            reload()
            completion(result)
        }
        if let scope, let repeatWriter {
            repeatWriter.editRepeating(original, draft: update, scope: scope, completion: done)
        } else {
            writer.write(update, completion: done)
        }
    }

    func publishLinks(_ item: DeadlineItem, now: Date = Date(), extending: Bool = false,
                      completion: @escaping @MainActor (Result<[MemoCalendarLink], CalendarWriteError>) -> Void) {
        guard item.lunar != nil else {
            guard !extending, item.lunarLinks == nil else { completion(.failure(.changed)); return }
            publish(item) { completion($0.map { [$0] }) }
            return
        }
        guard reader?.authorization == .fullAccess else { completion(.failure(.denied)); return }
        guard let writer = reader as? LunarCalendarWriting, !updating.contains(item.id),
              targets.contains(where: { $0.id == item.targetID }) else { completion(.failure(.unavailable)); return }
        let batch: LunarBatch
        do { batch = try LunarBatch(item, now: now, extending: extending) }
        catch { completion(.failure((error as? CalendarWriteError) ?? .changed)); return }
        revision += 1
        updating.insert(item.id)
        writer.writeLunar(batch) { [weak self] outcome in
            guard let self, updating.remove(item.id) != nil else { return }
            revision += 1
            switch outcome {
            case .success(let links):
                guard links.count == batch.entries.count + batch.history.count,
                      Array(links.prefix(batch.history.count)) == batch.history,
                      Set(links.map(\.eventID)).count == links.count,
                      zip(links.dropFirst(batch.history.count), batch.entries).allSatisfy({ link, entry in
                          !link.eventID.isEmpty && link.calendarID == batch.calendarID && link.hasSameContent(as: entry.snapshot)
                      }) else { lastWriteIssue = CalendarWriteError.changed.rawValue; completion(.failure(.changed)); reload(); return }
                lastWriteIssue = nil
            case .failure(let issue): lastWriteIssue = issue.rawValue
            }
            completion(outcome)
            reload()
        }
    }

    func publish(_ item: DeadlineItem,
                 completion: @escaping @MainActor (Result<MemoCalendarLink, CalendarWriteError>) -> Void) {
        guard reader?.authorization == .fullAccess else { completion(.failure(.denied)); return }
        guard !item.isExternal, item.syncEnabled, item.calendarRemoved != true,
              item.lunar == nil, item.lunarLinks == nil, item.repeatInstance == nil,
              item.repeatRule == nil || item.special == nil,
              item.calendarLink == nil || item.origin == .linked, let target = item.targetID,
              targets.contains(where: { $0.id == target }),
              item.calendarLink == nil || item.calendarLink?.calendarID == target,
              let writer = reader as? CalendarWriting
        else { completion(.failure(.unavailable)); return }
        revision += 1
        writer.write(item) { [weak self] outcome in
            guard let self else { return }
            revision += 1
            switch outcome {
            case .success(let link):
                guard link.calendarID == target, !link.eventID.isEmpty else {
                    lastWriteIssue = CalendarWriteError.changed.rawValue
                    completion(.failure(.changed))
                    reload()
                    return
                }
                lastWriteIssue = nil
                if item.repeatRule != nil {
                    updateManagedSeries(link)
                    rememberSeriesArea(item.area, for: link)
                }
            case .failure(let issue): lastWriteIssue = issue.rawValue
            }
            completion(outcome)
            reload()
        }
    }

    // Always ask the original source. Never treat an empty week, a filter, or
    // a permission change as a deletion. Ignore callbacks from obsolete reads.
    func checkLinked(_ links: [MemoCalendarLink],
                     completion: @escaping @MainActor ([MemoCalendarLink], [DeadlineItem]) -> Void) {
        guard let reader, reader.authorization == .fullAccess, let lookup = reader as? CalendarReconciling else { return }
        let enabled = selected.intersection(targets.map(\.id))
        let candidates = links.filter { enabled.contains($0.calendarID) && $0.lastSpecial == nil }
        guard !candidates.isEmpty else { return }
        let stamp = revision
        lookup.checkLinked(candidates) { [weak self] missing, found in
            guard let self, revision == stamp, reader.authorization == .fullAccess else { return }
            let existing = CalendarOccurrence.visible(found, selected: enabled, onlyMine: onlyMine)
            completion(missing.filter(candidates.contains), categorized(existing))
        }
    }

    /// The original link, never the current category, determines which event
    /// can be removed. A missing event in the visible date range proves nothing.
    func deleteLinked(_ item: DeadlineItem,
                      completion: @escaping @MainActor (Result<Void, CalendarDeleteError>) -> Void) {
        guard reader?.authorization == .fullAccess else { completion(.failure(.denied)); return }
        if item.lunar != nil || item.lunarLinks != nil {
            guard let link = item.calendarLink, !updating.contains(item.id),
                  (try? LunarBatch.validatedLinks(item))?.isEmpty == false else {
                completion(.failure(.changed)); return
            }
            commitDeletion(item, link: link, completion: completion)
            return
        }
        guard let deletion = try? CalendarDeletion(item), !updating.contains(item.id) else {
            completion(.failure(.changed)); return
        }
        commitDeletion(item, link: deletion.link, completion: completion)
    }

    // Imported events have no saved local association. Require an exact,
    // unambiguous snapshot from the current set of editable imported events.
    func deleteImported(_ item: DeadlineItem,
                        completion: @escaping @MainActor (Result<Void, CalendarDeleteError>) -> Void) {
        guard reader?.authorization == .fullAccess else { completion(.failure(.denied)); return }
        if item.repeatInstance != nil {
            var expected = item
            expected.deletionScope = nil
            guard let scope = item.deletionScope, item.permits(scope, changingTo: item.repeatRule),
                  let link = item.calendarLink, canEditImported(item),
                  items.filter({ $0.id == item.id }) == [expected] else {
                completion(.failure(.changed)); return
            }
            commitDeletion(item, link: link, completion: completion)
            return
        }
        guard canEditImported(item), item.importedSeries != true, let deletion = try? CalendarDeletion(imported: item),
              items.filter({ $0.calendarLink.map(deletion.link.matches) == true }) == [item] else {
            completion(.failure(.changed)); return
        }
        commitDeletion(item, link: deletion.link, completion: completion)
    }

    private func commitDeletion(_ item: DeadlineItem, link: MemoCalendarLink,
                                completion: @escaping @MainActor (Result<Void, CalendarDeleteError>) -> Void) {
        guard targets.contains(where: { $0.id == link.calendarID && !$0.birthdaySource }),
              let writer = reader as? CalendarDeleting else { completion(.failure(.unavailable)); return }
        revision += 1
        updating.insert(item.id)
        writer.deleteLinked(item) { [weak self] result in
            guard let self, updating.remove(item.id) != nil else { return }
            // Reject reads started before the delete committed, including ones
            // started by EventKit's own change notification during the write.
            revision += 1
            if case .failure(let issue) = result { lastWriteIssue = issue.rawValue }
            if case .success = result {
                lastWriteIssue = nil
                if isOwnSeries(item) && (item.deletionScope == .series || item.repeatInstance == nil) {
                    updateManagedSeries(link, remove: true)
                }
                let remaining = items.filter { row in
                    if item.repeatInstance != nil { return !item.deletionAffects(row) }
                    guard let other = row.calendarLink else { return true }
                    return !item.calendarLinks.contains { $0.calendarID == other.calendarID && $0.eventID == other.eventID }
                }
                replace(remaining, editable: editableIDs.intersection(remaining.map(\.id)))
            }
            completion(result)
            reload()
        }
    }


    // Only the application entry point supplies a factory for EventKit.
    // Tests use an injected reader or factory, and cannot prompt the system.
    init(defaults: UserDefaults, reader injected: CalendarReading? = nil,
         readerFactory: (() -> CalendarReading)? = nil) {
        self.defaults = defaults
        self.readerFactory = readerFactory
        let reader = injected ?? (defaults.bool(forKey: connectedKey) ? readerFactory?() : nil)
        self.reader = reader
        selected = reader == nil ? [] : Set(defaults.stringArray(forKey: selectedKey) ?? [])
        onlyMine = !defaults.bool(forKey: invitesKey)
        areas = defaults.dictionary(forKey: "calendars.areas") as? [String:String] ?? [:]
        individualAreas = defaults.dictionary(forKey: "calendars.eventAreas") as? [String:String] ?? [:]
        routes = defaults.dictionary(forKey: routesKey) as? [String: String] ?? [:]
        permission = reader?.authorization ?? .restricted
        if let data = defaults.data(forKey: seriesKey),
           let references = try? JSONDecoder().decode(Set<CalendarSeriesID>.self, from: data) { ownedSeries = references }
        super.init()
        if !localOnly { observeChanges() }
    }

    // A stored opt-in can restore an existing grant but never requests a
    // new grant during startup. Only a user action calls connect or request.
    func connect() {
        guard localOnly, let readerFactory else { return }
        connection += 1
        reader = readerFactory()
        defaults.set(true, forKey: connectedKey)
        selected = Set(defaults.stringArray(forKey: selectedKey) ?? [])
        permission = reader?.authorization ?? .restricted
        observeChanges()
        request()
    }

    func disconnect() {
        guard !localOnly else { return }
        reader?.invalidateConnection()
        defaults.removeObject(forKey: connectedKey)
        connection += 1
        revision += 1
        pendingRefresh?.cancel()
        pendingRefresh = nil
        NotificationCenter.default.removeObserver(self)
        reader = nil
        requesting = false
        permission = .restricted
        choices = []
        selected = []
        previousWindows = []
        status = .disconnected
        lastRead = nil
        lastWriteIssue = nil
        resetDayCheck()
        replace([])
    }

    private func observeChanges() {
        for name in [Notification.Name.EKEventStoreChanged, NSApplication.didBecomeActiveNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(storeChanged), name: name, object: nil)
        }
    }

    @objc nonisolated private func storeChanged() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.pendingRefresh?.cancel()
            self.pendingRefresh = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
                self?.reload()
            }
        }
    }

    func request() {
        guard let reader, !requesting else { return }
        guard reader.authorization == .notDetermined || reader.authorization == .writeOnly else { reload(); return }
        let session = connection
        requesting = true
        status = .requesting
        reader.request { [weak self] _ in
            guard let self, session == connection else { return }
            requesting = false
            reload()
            if permission == .notDetermined { status = .unanswered }
        }
    }

    func setSelected(_ ids: Set<String>) {
        let newIDs = ids.intersection(choices.map(\.id))
        guard newIDs != selected else { return }
        selected = newIDs
        resetDayCheck()
        defaults.set(newIDs.sorted(), forKey: selectedKey)
        invalidate()
    }
    func setOnlyMine(_ value: Bool) {
        guard value != onlyMine else { return }
        onlyMine = value
        defaults.set(!value, forKey: invitesKey)
        invalidate()
    }

    private func invalidate() {
        // A disabled source must disappear immediately, even while a query is still running.
        revision += 1
        replace([])
        reload()
    }

    func refresh(start: Date, end: Date, weekStart: Date? = nil, weekDayCount: Int = 7,
                 retained: [DateInterval] = []) {
        // Keep the visible date range ready for an explicit connection.
        visibleWindows = end > start ? [DateInterval(start: start, end: end)] : []
        // Keep distant imported selections verifiable even if the user
        // navigates away or closes the window during the undo interval.
        visibleWindows.append(contentsOf: retained)
        if let weekStart {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = .autoupdatingCurrent
            let first = cal.startOfDay(for: weekStart)
            if let limit = cal.date(byAdding: .day, value: weekDayCount, to: first), limit > first {
                visibleWindows.append(DateInterval(start: first, end: limit))
            }
        }
        load(force: false)
    }
    func reload() { load(force: true) }

    private func replace(_ newItems: [DeadlineItem], editable: Set<UUID> = []) {
        guard newItems != items || editable != editableIDs else { return }
        items = newItems
        editableIDs = editable
        didChange?()
    }

    // Keep disjoint weeks disjoint. Never fetch the intervening decades when
    // the widget and calendar are paging independently. Merge touching windows
    // and cap each EventKit predicate well below its four-year cutoff.
    static func readWindows(_ ranges: [DateInterval]) -> [DateInterval] {
        var merged = [DateInterval]()
        for span in ranges.sorted(by: { $0.start < $1.start }) {
            if let previous = merged.last, span.start <= previous.end {
                merged[merged.count - 1] = DateInterval(start: previous.start, end: max(previous.end, span.end))
            } else {
                merged.append(span)
            }
        }
        var queries = [DateInterval]()
        for span in merged {
            var cursor = span.start
            while cursor < span.end {
                let end = min(cursor.addingTimeInterval(365 * 86400), span.end)
                guard end > cursor else { break }
                queries.append(DateInterval(start: cursor, end: end))
                cursor = end
            }
        }
        return queries
    }

    private func load(force: Bool) {
        guard let reader else { return }
        let auth = reader.authorization
        if permission != auth { permission = auth }
        guard auth == .fullAccess else {
            resetDayCheck()
            lastRead = nil
            revision += 1
            previousWindows = []
            if !choices.isEmpty { choices = [] }
            if !requesting {
                let nextStatus: Status = auth == .denied || auth == .restricted ? .denied : .notAuthorized
                if status != nextStatus && (force || status != .unanswered) {
                    status = nextStatus
                }
            }
            replace([])
            return
        }

        let cal = Calendar.autoupdatingCurrent
        let day = cal.startOfDay(for: Date())
        let base = DateInterval(start: cal.date(byAdding: .day, value: -30, to: day)!,
                                end: cal.date(byAdding: .day, value: 91, to: day)!)
        let windows = Self.readWindows([base] + visibleWindows)
        guard force || windows != previousWindows || Date().timeIntervalSince(queryTime) >= 300 else { return }
        previousWindows = windows
        queryTime = Date()
        revision += 1
        let stamp = revision
        status = .refreshing
        reader.read(windows: windows, selected: selected, managed: ownedSeries) { [weak self] options, events in
            guard let self, revision == stamp else { return }
            guard reader.authorization == .fullAccess else { reload(); return }
            // Do not infer visibility or a default destination from account
            // labels. Reject duplicate IDs instead of choosing an arbitrary one.
            let counts = Dictionary(grouping: options, by: \.id)
            let options = options.filter { !$0.id.isEmpty && counts[$0.id]?.count == 1 }
            if choices != options { choices = options }
            let enabled = selected.intersection(options.map(\.id))
            let granted = Dictionary(uniqueKeysWithValues: options.map { ($0.id, $0) })
            let permitted = events.filter { row in
                guard granted[row.calendar.id] == row.calendar else { return false }
                return enabled.contains(row.calendar.id) || self.ownedSeries.contains {
                    $0.matches(calendar: row.calendar, event: row.eventID, uid: row.externalID, detached: row.isDetached)
                }
            }
            let output = CalendarOccurrence.visible(permitted, selected: Set(granted.keys), onlyMine: onlyMine)
            lastRead = Date()
            if enabled.isEmpty {
                status = options.isEmpty ? .empty : (selected.isEmpty ? .selectionNeeded : .selectionMissing)
            } else {
                status = .loaded(enabled.count, output.count)
            }
            let eligible = CalendarOccurrence.editableIDs(in: permitted)
            replace(categorized(output), editable: eligible.intersection(output.map(\.id)))
            didFinishRead?()
        }
    }
}

extension CalendarAccess {
    private func resetDayCheck() {
        dayCheckGeneration += 1
        dayCandidates.removeAll()
        dayCheckBusy = false
        dayCheckNote = nil
    }

    private func legacyRows() -> [DeadlineItem] {
        let rows = storedItems()
        let enabled = selected.intersection(targets.map(\.id))
        let byID = Dictionary(grouping: rows.flatMap(\.calendarLinks), by: \.eventID)
        return rows.filter { item in
            guard let link = item.calendarLink, enabled.contains(link.calendarID),
                  byID[link.eventID]?.count == 1, !updating.contains(item.id)
            else { return false }
            return AllDayCandidate.canCheck(item)
        }
    }

    func scanOlderAllDayItems() {
        guard !dayCheckBusy, reader?.authorization == .fullAccess,
              let checker = reader as? CalendarDayChecking else { return }
        resetDayCheck()
        let rows = legacyRows()
        guard !rows.isEmpty else {
            dayCheckNote = L("已显示日历中没有可检查的旧版全天记录。", "No older Robin all-day items to check in the calendars shown.")
            return
        }
        dayCheckBusy = true
        let generation = dayCheckGeneration
        checker.checkDays(rows) { [weak self] results, skipped in
            guard let self, generation == dayCheckGeneration else { return }
            dayCheckBusy = false
            guard reader?.authorization == .fullAccess else { resetDayCheck(); return }
            let eligible = legacyRows()
            dayCandidates = results.filter { eligible.contains($0.item) }
            let count = dayCandidates.count
            dayCheckNote = L("已核对 \(rows.count - skipped) 项，疑似多一天 \(count) 项，跳过 \(skipped) 项。未更改日历。",
                             "Checked \(rows.count - skipped). Possible extra day in \(count). Skipped \(skipped). No changes made.")
        }
    }

    // Only a confirmed individual row can enter this path. Recheck its
    // stored identity, connection, target and live event before any change.
    func confirmDayRepair(_ candidate: AllDayCandidate) {
        guard !dayCheckBusy, dayCandidates.contains(candidate), !preventCalendarRepair(),
              reader?.authorization == .fullAccess, let checker = reader as? CalendarDayChecking,
              let link = candidate.item.calendarLink,
              AllDayCandidate.isExtraDay(intended: link, observed: candidate.observed),
              legacyRows().contains(candidate.item) else {
            dayCheckNote = L("事项已变动或正在编辑，请稍后重新检查。", "This item changed or is being edited. Run the check again.")
            return
        }
        let generation = dayCheckGeneration
        dayCheckBusy = true
        updating.insert(candidate.id)
        revision += 1
        checker.shortenExtraDay(candidate) { [weak self] result in
            guard let self else { return }
            guard updating.remove(candidate.id) != nil else { return }
            revision += 1
            // A calendar selection change can retire the review UI after the
            // repair has committed. Mark the exact saved row even in that case.
            if case .success = result { dayRepairCompleted?(candidate.item) }
            guard generation == dayCheckGeneration else { reload(); return }
            dayCheckBusy = false
            switch result {
            case .success:
                dayCandidates.removeAll { $0.id == candidate.id }
                lastWriteIssue = nil
                dayCheckNote = L("已向系统日历提交此项修正。请核对日期。", "This correction was submitted to Calendar. Check the resulting dates.")
            case .failure(let issue):
                lastWriteIssue = issue.rawValue
                dayCheckNote = issue.displayName
            }
            reload()
        }
    }
}
