// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import EventKit

// No real store or permission calls. Use throwaway defaults and an injected reader.
private final class TestCalendarReader: CalendarReading, CalendarWriting, CalendarDeleting, CalendarReconciling {
    private var permission: EKAuthorizationStatus = .notDetermined
    private(set) var permissionChecks = 0
    var authorization: EKAuthorizationStatus {
        get { permissionChecks += 1; return permission }
        set { permission = newValue }
    }
    var seriesEdits = [RepeatScope]()
    var scans = [[DeadlineItem]]()
    var repairs = [AllDayCandidate]()
    var lunarBatches = [LunarBatch]()
    var scanReply: (@MainActor ([AllDayCandidate], Int) -> Void)?
    var repairReply: (@MainActor (Result<Void, CalendarWriteError>) -> Void)?
    var lunarReply: (@MainActor (Result<[MemoCalendarLink], CalendarWriteError>) -> Void)?
    var requests = 0
    var requestReply: (@MainActor (String?) -> Void)?
    var options = [CalendarChoice]()
    var events = [CalendarOccurrence]()
    var selections = [Set<String>]()
    var intervals = [DateInterval]()
    var callbacks = [@MainActor ([CalendarChoice], [CalendarOccurrence]) -> Void]()
    var writes = [DeadlineItem]()
    var writeReply: (@MainActor (Result<MemoCalendarLink, CalendarWriteError>) -> Void)?
    var lookup: (@MainActor ([MemoCalendarLink], [CalendarOccurrence]) -> Void)?
    func checkLinked(_ links: [MemoCalendarLink],
                     completion: @escaping @MainActor ([MemoCalendarLink], [CalendarOccurrence]) -> Void) {
        lookup = completion
    }
    var deletes: [DeadlineItem] = []
    var deleteReply: (@MainActor (Result<Void, CalendarDeleteError>) -> Void)?
    func deleteLinked(_ item: DeadlineItem,
                      completion: @escaping @MainActor (Result<Void, CalendarDeleteError>) -> Void) {
        deletes.append(item)
        deleteReply = completion
    }
    func request(_ completion: @escaping @MainActor (String?) -> Void) {
        requests += 1
        requestReply = completion
    }
    func read(windows: [DateInterval], selected: Set<String>,
              then completion: @escaping @MainActor ([CalendarChoice], [CalendarOccurrence]) -> Void) {
        selections.append(selected)
        intervals = windows
        callbacks.append(completion)
    }
    @MainActor func complete() { callbacks.removeFirst()(options, events) }
    func write(_ draft: DeadlineItem,
               completion: @escaping @MainActor (Result<MemoCalendarLink, CalendarWriteError>) -> Void) {
        writes.append(draft)
        writeReply = completion
    }
}

@main
struct CalendarAccessTests {
    @MainActor static func main() {
        testManagedSeries()
        testReviewConsent()
        testLunarSubmission()
        testSaveDestinations()
        testExplicitPublication()
        testConnectionLifecycle()
        testLatePermission()
        let suite = "local.chezemily.robin.test.calendar.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let reader = TestCalendarReader()
        let access = CalendarAccess(defaults: defaults, reader: reader)
        let now = Date()
        let next = now.addingTimeInterval(7 * 86400)
        var changes = 0
        access.didChange = { [weak access] in
            changes += 1
            access?.refresh(start: now, end: next)
        }
        access.refresh(start: now, end: next)
        precondition(reader.requests == 0 && reader.selections.isEmpty)
        access.request()
        precondition(reader.requests == 1)
        precondition(access.requesting)
        access.reload()
        access.request()
        precondition(reader.requests == 1 && reader.selections.isEmpty)
        precondition(defaults.string(forKey: "calendars.status") == "等待系统授权…")
        reader.authorization = .fullAccess
        let mine = CalendarChoice(id: "1", title: "个人", account: "Home")
        let other = CalendarChoice(id: "2", title: "公共", account: "Team")
        reader.options = [mine, other]
        func event(_ name: String, _ cal: CalendarChoice = mine, at time: Date? = nil,
                   title: String = "行程", allDay: Bool = false, byMe: Bool? = nil,
                   cancelled: Bool = false, declined: Bool = false) -> CalendarOccurrence {
            CalendarOccurrence(calendar: cal, uid: name, occurrence: time, title: title, start: time ?? now,
                               end: (time ?? now).addingTimeInterval(2 * 86400), allDay: allDay,
                               cancelled: cancelled, declined: declined, organizedByMe: byMe)
        }
        let one = event("series", at: now)
        let two = event("series", at: next)
        precondition(one.id != two.id)
        let shared = event("series", other, at: now)
        precondition(one.id != shared.id)
        let birthdaySource = CalendarChoice(id:"family", title:"生日", account:"本机", birthdaySource:true)
        let imported = CalendarOccurrence.visible([event("bday", birthdaySource, title:"亲友", allDay:true)],
                                                   selected: ["family"], onlyMine:true)
        precondition(imported.first?.special == .birthday && imported.first?.area == .life)
        precondition(access.targets.isEmpty)
        precondition(event("series", at: now, title: "重命名").id == one.id)
        reader.events = [one, two, one, event("allday", allDay: true),
                         event("other-account", other), event("invited", byMe: false),
                         event("removed", cancelled: true), event("ignored", declined: true)]
        reader.requestReply?(nil)
        precondition(!access.requesting)
        precondition(reader.selections == [[]] && access.items.isEmpty)
        reader.complete()
        precondition(access.choices.count == 2 && changes == 0)
        access.setSelected(["1", "missing"])
        precondition(reader.selections.last == ["1"])
        reader.complete()
        let initial = access.items
        precondition(changes == 1 && initial.count == 3)
        precondition(initial.filter { $0.allDay == true }.count == 1)
        precondition(initial.allSatisfy { $0.end! > $0.due && $0.source == "个人" })
        access.reload()
        reader.complete()
        precondition(changes == 1 && reader.callbacks.isEmpty)
        access.setOnlyMine(false)
        reader.complete()
        precondition(access.items.count == 4)
        let second = CalendarAccess(defaults: defaults, reader: reader)
        precondition(!second.onlyMine && second.selected == ["1"])
        access.reload()
        access.setSelected([])
        precondition(access.items.isEmpty)
        reader.complete()  // stale response
        precondition(access.items.isEmpty)
        reader.complete()
        precondition(access.items.isEmpty)
        access.setSelected(["1"])
        reader.complete()
        precondition(access.items.count == 4)
        access.refresh(start: now.addingTimeInterval(5 * 365 * 86400), end: next.addingTimeInterval(5 * 365 * 86400))
        precondition(reader.intervals.count == 2)
        precondition(reader.intervals.allSatisfy { $0.duration / 86400 < 125 })
        reader.authorization = .denied
        access.reload()
        reader.complete()
        precondition(access.items.isEmpty && access.choices.isEmpty && reader.requests == 1)
        testNewItemRoutes()
        testLocalClassification()
        testIndependentWindows()
        testImportedEdits()
        testLinkedDeletion()
        testImportedDeletion()
        testStaleLookup()
        print("PASS simulated permission, calendar selection, metadata filters, recurrence, all-day, stale callbacks, revocation")
    }

    @MainActor static func testSaveDestinations() {
        let suite = "local.chezemily.robin.test.destinations.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let original = CalendarChoice(id: "a", title: "A", account: "Mock", writable: true)
        let other = CalendarChoice(id: "b", title: "B", account: "Mock", writable: true)
        defaults.set([original.id, other.id], forKey: "calendars.selected.v1")
        defaults.set(other.id, forKey: "calendars.destination")
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let local = DeadlineItem(title: "Review", due: start)
        var change = local
        change.due.addTimeInterval(120)
        change.manualArea = .life
        var pending = change
        pending.syncEnabled = true
        pending.targetID = original.id
        var linked = pending
        linked.calendarLink = CalendarDraft(linked).snapshot(calendarID: original.id, eventID: "event", externalID: nil)
        var imported = linked
        imported.source = original.title

        // An old target in preferences must not connect a calendar on startup.
        let offline = CalendarAccess(defaults: defaults, readerFactory: { fatalError("Unexpected calendar setup") })
        precondition(offline.localOnly && offline.permission == .restricted)
        offline.didFinishRead = { fatalError("Unexpected calendar read") }
        offline.refresh(start: start, end: start.addingTimeInterval(86400), weekStart: start)
        offline.reload()
        offline.checkLinked([linked.calendarLink!]) { _, _ in fatalError("Unexpected link lookup") }
        precondition(offline.items.isEmpty && offline.choices.isEmpty && !offline.requesting && !offline.isRefreshing)
        precondition(offline.targets.isEmpty && offline.route(for: .work) == .local)
        precondition(offline.canDeleteStored(local) && !offline.canDeleteStored(linked))
        precondition(defaults.object(forKey: "calendars.status") == nil)
        precondition(offline.destination(for: local, replacing: nil) == .local)
        precondition(offline.destination(for: change, replacing: local) == .local)
        for row in [pending, linked, imported] {
            precondition(offline.destination(for: row, replacing: nil) == .unavailable)
            precondition(offline.destination(for: change, replacing: row) == .unavailable)
            precondition(offline.destination(for: row, replacing: row) == .unavailable)
        }
        print("PASS disconnected launch, local-only creation and editing, no permission or calendar queries")

        let reader = TestCalendarReader()
        reader.authorization = .fullAccess
        reader.options = [original, other]
        let connected = CalendarAccess(defaults: defaults, reader: reader)
        connected.reload()
        reader.complete()
        precondition(!connected.localOnly && connected.setRoute(.calendar(other.id), for: .life))
        precondition(connected.destination(for: local, replacing: nil) == .local)
        precondition(connected.destination(for: pending, replacing: nil) == .calendar(original.id))
        precondition(connected.destination(for: pending, replacing: pending) == .unavailable)
        precondition(connected.destination(for: pending, replacing: local) == .unavailable)
        precondition(connected.destination(for: pending, replacing: linked) == .unavailable)
        precondition(connected.destination(for: imported, replacing: imported) == .unavailable)
        var revised = linked
        revised.title = "Update"
        revised.manualArea = .work
        precondition(connected.destination(for: revised, replacing: linked) == .calendar(original.id))
        var invalid = revised
        invalid.targetID = other.id
        precondition(connected.destination(for: invalid, replacing: linked) == .unavailable)
        invalid = revised
        invalid.calendarLink?.eventID = "replacement"
        precondition(connected.destination(for: invalid, replacing: linked) == .unavailable)
        invalid = revised
        invalid.calendarRemoved = true
        precondition(connected.destination(for: revised, replacing: invalid) == .unavailable)
        reader.options[0].writable = false
        connected.reload()
        reader.complete()
        precondition(connected.destination(for: revised, replacing: linked) == .unavailable)
        reader.options[0].writable = true
        connected.reload()
        reader.complete()
        reader.authorization = .denied // Revoked while the editor and cached choices are still open.
        let checks = reader.permissionChecks
        precondition(connected.destination(for: change, replacing: local) == .local)
        precondition(reader.permissionChecks == checks)
        precondition(connected.destination(for: revised, replacing: linked) == .unavailable)
        precondition(connected.destination(for: pending, replacing: nil) == .unavailable)
        precondition(reader.selections.count == 3 && reader.requests == 0 && reader.lookup == nil)
        precondition(reader.writes.isEmpty && reader.deletes.isEmpty)
        print("PASS original destination, missing links, read-only and revoked access, no implicit conversion or writes")
    }

    @MainActor static func testExplicitPublication() {
        let suite = "local.chezemily.robin.test.publish.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let reader = TestCalendarReader()
        reader.authorization = .fullAccess
        let visible = CalendarChoice(id: "a", title: "Team", account: "iCloud", writable: true)
        let hidden = CalendarChoice(id: "b", title: "Team", account: "Exchange", writable: true)
        let readOnly = CalendarChoice(id: "c", title: "Team", account: "Google")
        reader.options = [visible, hidden, readOnly]
        defaults.set([visible.id], forKey: "calendars.selected.v1")
        let access = CalendarAccess(defaults: defaults, reader: reader)
        access.reload()
        reader.complete()
        precondition(access.setRoute(.calendar(visible.id), for: .work))
        var draft = DeadlineItem(title: "Team sync", due: Date(timeIntervalSince1970: 1_800_000_000))
        func rejected(_ item: DeadlineItem) {
            let count = reader.writes.count
            var refused = false
            access.publish(item) { if case .failure = $0 { refused = true } }
            precondition(refused && reader.writes.count == count)
        }
        rejected(draft)
        draft.syncEnabled = true
        rejected(draft)
        draft.targetID = readOnly.id
        rejected(draft)
        draft.targetID = hidden.id
        var saved: MemoCalendarLink?
        access.publish(draft) { if case .success(let link) = $0 { saved = link } }
        precondition(reader.writes == [draft] && saved == nil)
        let snapshot = CalendarDraft(draft).snapshot(calendarID: hidden.id, eventID: "event", externalID: nil)
        reader.writeReply?(.success(snapshot))
        reader.complete()
        precondition(saved == snapshot && access.selected == [visible.id])
        draft.calendarLink = snapshot
        draft.targetID = visible.id
        rejected(draft)
        draft.targetID = hidden.id
        reader.authorization = .denied
        rejected(draft)
        precondition(reader.writes.count == 1 && access.route(for: .work) == .calendar(visible.id))
        print("PASS explicit write to hidden calendar, no rerouting to visible default or read-only targets")
    }

    @MainActor static func testStaleLookup() {
        let suite = "local.chezemily.robin.test.calendar.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let reader = TestCalendarReader()
        let source = CalendarChoice(id: "work", title: "工作", account: "Google", writable: true)
        reader.authorization = .fullAccess
        reader.options = [source]
        let access = CalendarAccess(defaults: defaults, reader: reader)
        let now = Date()
        let link = MemoCalendarLink(calendarID: source.id, eventID: "mac", externalID: "server",
            lastTitle: "会议", lastStart: now, lastEnd: now.addingTimeInterval(3600),
            lastAllDay: false, lastSpecial: nil)
        var reads = 0
        access.reload()
        reader.complete()
        access.didFinishRead = { reads += 1 }
        access.setSelected([source.id])
        reader.complete()
        access.checkLinked([link]) { _, _ in fatalError("Dropped source cannot delete a cached event") }
        access.setSelected([])
        reader.lookup?([link], [])
        reader.complete()
        reader.lookup = nil
        access.checkLinked([link]) { _, _ in fatalError("Disabled source must not be queried") }
        precondition(reader.lookup == nil)
        access.setSelected([source.id])
        reader.complete()
        access.checkLinked([link]) { _, _ in fatalError("Old callback must be discarded") }
        access.reload()
        reader.lookup?([link], [])
        reader.complete()
        var verified = false
        access.checkLinked([link]) { absent, found in verified = absent == [link] && found.isEmpty }
        reader.lookup?([link], [])
        precondition(reads == 4 && verified && reader.writes.isEmpty && reader.deletes.isEmpty)
        print("PASS every successful read reconciles, disabled calendar and stale checks cannot hide records")
    }

    @MainActor static func testLinkedDeletion() {
        let suite = "local.chezemily.robin.test.calendar.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let original = CalendarChoice(id: "old", title: "原日历", account: "Google", writable: true)
        let other = CalendarChoice(id: "new", title: "新日历", account: "Google", writable: true)
        defaults.set([original.id, other.id], forKey: "calendars.selected.v1")
        let reader = TestCalendarReader()
        reader.options = [original, other]
        reader.authorization = .fullAccess
        let now = Date()
        func event(_ source: CalendarChoice, _ id: String) -> CalendarOccurrence {
            CalendarOccurrence(calendar: source, uid: id, occurrence: nil, title: "体检",
                start: now, end: now.addingTimeInterval(3600), allDay: false, cancelled: false, declined: false,
                organizedByMe: true, eventID: id, externalID: id)
        }
        reader.events = [event(original, "same"), event(original, "different"), event(other, "same")]
        let access = CalendarAccess(defaults: defaults, reader: reader)
        access.reload()
        reader.complete()
        precondition(access.setRoute(.calendar(other.id), for: .life))
        let imported = access.items.first { $0.id == reader.events[0].id }!
        var local = DeadlineItem(title: imported.title, due: imported.due, end: imported.end)
        local.calendarLink = imported.calendarLink
        local.targetID = original.id
        local.syncEnabled = false
        func rejected(_ row: DeadlineItem, _ error: CalendarDeleteError) {
            let count = reader.deletes.count
            var finished = false
            access.deleteLinked(row) {
                guard case .failure(let issue) = $0, issue == error else { fatalError("Expected refused deletion") }
                finished = true
            }
            precondition(finished && reader.deletes.count == count)
        }
        rejected(imported, .changed)
        var inconsistent = local
        inconsistent.targetID = other.id
        rejected(inconsistent, .changed)
        inconsistent.calendarLink = nil
        rejected(inconsistent, .changed)
        reader.authorization = .denied
        rejected(local, .denied)
        reader.authorization = .fullAccess
        access.setSelected([other.id])
        reader.complete()
        precondition(access.canDeleteStored(local)) // Hidden, still writable at the original destination.
        reader.options[0].writable = false
        access.reload()
        reader.complete()
        precondition(!access.canDeleteStored(local))
        rejected(local, .unavailable)
        reader.options[0].writable = true
        access.setSelected([original.id, other.id])
        reader.complete()
        var failures = 0
        for error in [CalendarDeleteError.denied, .unavailable, .protected, .failed, .changed, .missing] {
            access.deleteLinked(local) {
                guard case .failure(let reason) = $0, error == reason else { fatalError("Lost error") }
                failures += 1
            }
            rejected(local, .changed)
            reader.deleteReply?(.failure(error))
            reader.complete()
            precondition(access.items.contains(imported) && access.items.count == 3)
        }
        precondition(failures == 6 && reader.writes.isEmpty)
        var removed = false
        access.reload()
        access.deleteLinked(local) {
            guard case .success = $0 else { fatalError("Expected success") }
            removed = true
        }
        access.reload()
        precondition(!removed && access.items.count == 3)
        reader.deleteReply?(.success(()))
        precondition(removed && access.items.count == 2 && !access.items.contains(imported))
        // An old query finishing late cannot put the deleted item back.
        reader.complete()
        reader.complete()
        precondition(access.items.count == 2 && !access.items.contains(imported))
        reader.events.removeFirst()
        reader.complete()
        precondition(access.items.count == 2 && reader.deletes.count == 7)
        precondition(reader.deletes.allSatisfy { $0 == local } && reader.writes.isEmpty)
        print("PASS linked deletion, paused sync, duplicate guard, failures, stale reads and calendar isolation")
    }

    @MainActor static func testImportedDeletion() {
        let suite = "local.chezemily.robin.test.calendar.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = CalendarChoice(id: "a", title: "工作", account: "Google", writable: true)
        let second = CalendarChoice(id: "b", title: "工作", account: "Google", writable: true)
        defaults.set([first.id, second.id], forKey: "calendars.selected.v1")
        let reader = TestCalendarReader()
        reader.authorization = .fullAccess
        reader.options = [first, second]
        let access = CalendarAccess(defaults: defaults, reader: reader)
        let start = Date()
        func event(_ calendar: CalendarChoice, _ uid: String, _ id: String) -> CalendarOccurrence {
            CalendarOccurrence(calendar: calendar, uid: uid, occurrence: nil, title: "组会",
                start: start, end: start.addingTimeInterval(3600), allDay: false, cancelled: false,
                declined: false, organizedByMe: true, eventID: id, externalID: uid)
        }
        func load(_ events: [CalendarOccurrence]) {
            reader.events = events
            access.reload()
            reader.complete()
        }
        func refused(_ row: DeadlineItem, _ reason: CalendarDeleteError = .changed) {
            let count = reader.deletes.count
            var finished = false
            access.deleteImported(row) {
                guard case .failure(let error) = $0, error == reason else { fatalError("Unsafe removal") }
                finished = true
            }
            precondition(finished && reader.deletes.count == count)
        }
        let source = event(first, "uid", "mac")
        let sameTitle = event(first, "other", "other")
        let otherCalendar = event(second, "uid", "mac")
        let rows = [source, source, sameTitle, otherCalendar]
        load(rows)
        precondition(access.setRoute(.calendar(second.id), for: .work))
        let selected = access.items.first { $0.id == source.id }!
        precondition(access.canEditImported(selected) && selected.targetID == nil)
        var draft = selected
        draft.title += "修改"
        refused(draft)
        reader.authorization = .denied
        refused(selected, .denied)
        reader.authorization = .fullAccess
        var changed = source
        changed.meeting = MeetingDetails(location: "新地址")
        load([changed])
        refused(selected)
        var invitation = source
        invitation.hasAttendees = true
        load([invitation, source])
        refused(selected)
        load([source, event(first, "uid", "other")])
        refused(selected)
        load([source, event(first, "different", "mac")])
        refused(selected)
        load(rows)
        var failed = false
        access.deleteImported(selected) {
            guard case .failure(.missing) = $0 else { fatalError("Unexpected result") }
            failed = true
        }
        refused(selected)
        reader.deleteReply?(.failure(.missing))
        precondition(failed && access.items.contains(selected))
        reader.complete()
        var removed = false
        access.deleteImported(selected) {
            guard case .success = $0 else { fatalError("Expected deletion") }
            removed = true
        }
        access.reload()
        reader.deleteReply?(.success(()))
        reader.complete() // stale read still contains the deleted row
        precondition(removed && Set(access.items.map(\.id)) == [sameTitle.id, otherCalendar.id])
        reader.events = [sameTitle, otherCalendar]
        reader.complete()
        refused(selected)
        precondition(reader.deletes == [selected, selected] && reader.writes.isEmpty)
        print("PASS imported deletion requires one editable snapshot, rejects conflicts and preserves other calendars")
    }

    @MainActor static func testConnectionLifecycle() {
        let suite = "local.chezemily.robin.test.connection.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let reader = TestCalendarReader()
        let cloud = CalendarChoice(id: "a", title: "工作", account: "iCloud", writable: true)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let end = start.addingTimeInterval(3600)
        reader.options = [cloud]
        reader.events = [CalendarOccurrence(calendar: cloud, uid: "event", occurrence: nil,
            title: "Team sync", start: start, end: end, allDay: false,
            cancelled: false, declined: false, organizedByMe: true, eventID: "event")]
        var opens = 0
        func makeAccess() -> CalendarAccess {
            CalendarAccess(defaults: defaults, readerFactory: { opens += 1; return reader })
        }
        var access = makeAccess()
        access.refresh(start: start, end: end)
        access.reload()
        precondition(access.localOnly && opens == 0 && reader.permissionChecks == 0)
        precondition(reader.requests == 0 && reader.selections.isEmpty)
        access.connect()
        precondition(opens == 1 && reader.requests == 1 && access.requesting)
        reader.requestReply?(nil) // A request with no authorization result can be retried.
        precondition(!access.requesting && reader.selections.isEmpty)
        access.request()
        precondition(reader.requests == 2)
        reader.authorization = .denied
        reader.requestReply?(nil)
        access.reload()
        precondition(reader.requests == 2 && reader.selections.isEmpty && !access.requesting)
        reader.authorization = .fullAccess
        access.reload()
        reader.complete()
        precondition(access.choices == [cloud] && access.selected.isEmpty && access.items.isEmpty)
        access.setSelected([cloud.id])
        reader.complete()
        precondition(access.items.count == 1 && access.setRoute(.calendar(cloud.id), for: .work))
        var draft = DeadlineItem(title: "Review", due: start, end: end)
        draft.syncEnabled = true
        draft.targetID = cloud.id
        var linked = draft
        linked.calendarLink = CalendarDraft(draft).snapshot(calendarID: cloud.id, eventID: "event", externalID: nil)
        precondition(access.destination(for: draft, replacing: nil) == .calendar(cloud.id))
        precondition(access.canDeleteStored(linked))

        // Access can be revoked outside the app. A stale read must not restore the old rows.
        access.reload()
        reader.authorization = .denied
        reader.complete()
        precondition(access.items.isEmpty && access.choices.isEmpty && access.targets.isEmpty)
        precondition(access.route(for: .work) == .calendar(cloud.id))
        precondition(access.destination(for: draft, replacing: nil) == .unavailable)
        precondition(!access.canDeleteStored(linked) && reader.requests == 2)
        reader.authorization = .fullAccess
        access.reload()
        reader.complete()
        precondition(access.items.count == 1 && access.canDeleteStored(linked))

        // Disconnect with a read and a link verification in flight.
        access.reload()
        access.checkLinked([linked.calendarLink!]) { _, _ in fatalError("Late lookup after disconnect") }
        precondition(reader.lookup != nil)
        access.disconnect()
        reader.complete()
        reader.lookup?([linked.calendarLink!], [])
        precondition(access.localOnly && access.items.isEmpty && access.choices.isEmpty)
        let reads = reader.selections.count, checks = reader.permissionChecks
        access.reload()
        access.refresh(start: start, end: end)
        access.publish(draft) { if case .success = $0 { fatalError("Disconnected write") } }
        access.deleteLinked(linked) { if case .success = $0 { fatalError("Disconnected deletion") } }
        precondition(reader.writes.isEmpty && reader.deletes.isEmpty && reader.selections.count == reads)
        precondition(reader.permissionChecks == checks && reader.requests == 2)
        access = makeAccess()
        precondition(access.localOnly && opens == 1 && reader.permissionChecks == checks)
        precondition(access.route(for: .work) == .calendar(cloud.id) && access.route(for: .life) == .local)
        precondition(access.destination(for: draft, replacing: nil) == .unavailable)
        precondition(access.destination(for: linked, replacing: linked) == .unavailable)
        access.connect()
        reader.complete()
        precondition(opens == 2 && reader.requests == 2 && access.selected == [cloud.id])
        precondition(access.items.count == 1 && access.canDeleteStored(linked))
        precondition(access.destination(for: draft, replacing: nil) == .calendar(cloud.id))
        reader.authorization = .notDetermined
        access = makeAccess()
        access.reload()
        precondition(opens == 3 && reader.requests == 2 && reader.callbacks.isEmpty)
        precondition(access.items.isEmpty && access.route(for: .work) == .calendar(cloud.id))
        precondition(access.destination(for: draft, replacing: nil) == .unavailable)
        print("PASS explicit connection, retry, revocation, disconnect, stale reads, restart and restored selection")
    }

    @MainActor static func testLatePermission() {
        let suite = "local.chezemily.robin.test.latePermission.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let reader = TestCalendarReader()
        let access = CalendarAccess(defaults: defaults, readerFactory: { reader })
        access.connect()
        precondition(access.requesting && reader.requests == 1)
        access.disconnect()
        reader.authorization = .fullAccess
        reader.requestReply?(nil)
        precondition(access.localOnly && !access.requesting && reader.selections.isEmpty)
        print("PASS a late permission result cannot reopen a disconnected calendar")
    }

    @MainActor static func testNewItemRoutes() {
        let suite = "local.chezemily.robin.test.routes.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let reader = TestCalendarReader()
        reader.authorization = .fullAccess
        let cloud = CalendarChoice(id: "a", title: "工作", account: "iCloud", writable: true, sourceID: "one")
        let shared = CalendarChoice(id: "b", title: "工作", account: "Google", writable: true, sourceID: "two")
        let other = CalendarChoice(id: "c", title: "生活", account: "Google", writable: true, sourceID: "two")
        let sameName = CalendarChoice(id: "d", title: "工作", account: "iCloud", writable: true, sourceID: "three")
        let onMac = CalendarChoice(id: "e", title: "节假日安排", account: "On My Mac", writable: true)
        let main = CalendarChoice(id: "f", title: "calendar-demo@example.invalid", account: "Google", writable: true, sourceID: "two")
        let blocked = [
            CalendarChoice(id: "ro", title: "只读", account: "Team"),
            CalendarChoice(id: "sub", title: "Holidays in China", account: "Team", writable: true, subscription: true),
            CalendarChoice(id: "birth", title: "生日", account: "Contacts", writable: true, birthdaySource: true)
        ]
        let writable = [cloud, shared, other, sameName, onMac, main]
        reader.options = writable + blocked
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        reader.events = reader.options.map {
            CalendarOccurrence(calendar: $0, uid: "event", occurrence: nil, title: "Review",
                start: start, end: start.addingTimeInterval(3600), allDay: false, cancelled: false,
                declined: false, organizedByMe: true, eventID: "event")
        }
        func reopen() -> CalendarAccess {
            let result = CalendarAccess(defaults: defaults, reader: reader)
            result.reload()
            reader.complete()
            return result
        }
        func draft(_ id: String) -> DeadlineItem {
            var item = DeadlineItem(title: "Review", due: start)
            item.syncEnabled = true
            item.targetID = id
            return item
        }
        var access = reopen()
        precondition(access.selected.isEmpty && access.items.isEmpty && reader.selections == [[]])
        precondition(Set(access.choices.map(\.id)) == Set(reader.options.map(\.id)))
        precondition(Set(access.targets.map(\.id)) == Set(writable.map(\.id)))
        precondition(access.route(for: .work) == .local && access.route(for: .life) == .local)
        let label = access.label(for: cloud.id)
        precondition(label != access.label(for: sameName.id))
        for choice in writable {
            precondition(access.destination(for: draft(choice.id), replacing: nil) == .calendar(choice.id))
        }
        for id in blocked.map(\.id) + ["missing", ""] {
            precondition(!access.setRoute(.calendar(id), for: .work))
            precondition(access.destination(for: draft(id), replacing: nil) == .unavailable)
        }
        precondition(!access.setRoute(.unavailable, for: .life))
        precondition(access.route(for: .work) == .local && access.route(for: .life) == .local)
        print("PASS opt-in visibility, no automatic account or title matching, distinct labels and writable targets")

        // All four modes: local-only, mixed in either direction, one shared
        // calendar, or separate destinations across unrelated accounts.
        let routes: [CalendarAccess.SaveDestination] = [.local, .calendar(cloud.id), .calendar(shared.id)]
        for work in routes {
            for life in routes {
                precondition(access.setRoute(work, for: .work))
                precondition(access.setRoute(life, for: .life))
                access = reopen()
                precondition(access.route(for: .work) == work && access.route(for: .life) == life)
                precondition(access.selected.isEmpty && access.items.isEmpty)
            }
        }
        precondition(access.setRoute(.calendar(cloud.id), for: .work))
        precondition(access.setRoute(.calendar(shared.id), for: .life))
        // A new item can explicitly override a column default, even if the chosen
        // destination is currently hidden. Renaming a column never changes the ID.
        let local = DeadlineItem(title: "Review", due: start)
        precondition(access.destination(for: local, replacing: nil) == .local)
        precondition(access.destination(for: draft(onMac.id), replacing: nil) == .calendar(onMac.id))
        ColumnPreferences.load(from: defaults)
        ColumnPreferences.setName(shared.id, for: .work, defaults: defaults)
        ColumnPreferences.setName(cloud.title, for: .life, defaults: defaults)
        defer { for area in ItemArea.allCases { ColumnPreferences.reset(area, defaults: defaults) } }
        let visible = Set(blocked.map(\.id) + [other.id])
        access.setSelected(visible)
        reader.complete()
        access.setArea(.life, for: other)
        let original = access.items.first { $0.calendarLink?.calendarID == other.id }!
        access.move(original, to: .work)
        access = reopen()
        precondition(access.selected == visible && access.items.count == visible.count)
        precondition(access.route(for: .work) == .calendar(cloud.id) && access.route(for: .life) == .calendar(shared.id))
        precondition(access.area(for: other) == .life)
        precondition(access.items.first { $0.id == original.id }?.manualArea == .work)
        precondition(access.items.filter(access.canEditImported).map(\.id) == [original.id])
        precondition(Set(access.targets.map(\.id)) == Set(writable.map(\.id)))
        precondition(reader.writes.isEmpty && reader.requests == 0)
        print("PASS local, mixed, shared and cross-account routes persist independently of display and classification")

        // Neither a same-name replacement nor a read-only calendar may
        // redirect a draft. Restore it only when the saved ID becomes writable.
        let originalOptions = reader.options
        var readOnly = cloud
        readOnly.writable = false
        for replacement in [[], [readOnly], [cloud, readOnly]] {
            reader.options = originalOptions.filter { $0.id != cloud.id } + replacement
            access = reopen()
            precondition(access.route(for: .work) == .calendar(cloud.id))
            precondition(access.destination(for: draft(cloud.id), replacing: nil) == .unavailable)
            precondition(access.destination(for: draft(shared.id), replacing: nil) == .calendar(shared.id))
            precondition(!access.setRoute(.calendar("missing"), for: .work))
        }
        reader.options = originalOptions.reversed()
        access = reopen()
        precondition(access.label(for: cloud.id) == label)
        precondition(access.route(for: .work) == .calendar(cloud.id))
        precondition(access.destination(for: draft(cloud.id), replacing: nil) == .calendar(cloud.id))
        precondition(access.selected == visible && reader.writes.isEmpty && reader.deletes.isEmpty)
        print("PASS unavailable routes retain their IDs across restart, name collisions and calendar reordering")
    }

    @MainActor static func testLocalClassification() {
        let suite = "local.chezemily.robin.test.calendar.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let reader = TestCalendarReader()
        reader.authorization = .fullAccess
        let work = CalendarChoice(id: "work", title: "工作", account: "Google", writable: true)
        let personal = CalendarChoice(id: "home", title: "个人", account: "iCloud")
        reader.options = [work, personal]
        defaults.set([work.id, personal.id], forKey: "calendars.selected.v1")
        let now = Date()
        func event(_ id: String, _ title: String, source: CalendarChoice = work,
                   occurrence: Date? = nil, duration: TimeInterval = 3600, allDay: Bool = false) -> CalendarOccurrence {
            let start = occurrence ?? (allDay ? Calendar.current.startOfDay(for: now) : now)
            return CalendarOccurrence(calendar: source, uid: id, occurrence: occurrence, title: title,
                start: start, end: start.addingTimeInterval(duration), allDay: allDay,
                cancelled: false, declined: false, organizedByMe: true, eventID: id, externalID: "external-\(id)")
        }
        let first = event("series", "通勤", occurrence: now)
        let next = event("series", "通勤", occurrence: now.addingTimeInterval(7 * 86400))
        let conference = event("trip", "学术会议返程高铁", source: personal)
        let unknown = event("name", "示例甲", source: personal)
        let emoji = event("symbol", "💍❤️")
        let reminder = event("ticket", "音乐剧购票提醒", duration: 0)
        let review = event("review", "审稿due", source: personal, duration: 86400, allDay: true)
        reader.events = [first, next, conference, unknown, emoji, reminder, review]

        func reopen() -> CalendarAccess {
            let result = CalendarAccess(defaults: defaults, reader: reader)
            result.reload()
            reader.complete()
            precondition(result.items.count == reader.events.count)
            return result
        }
        var access = reopen()
        func row(_ source: CalendarOccurrence) -> DeadlineItem {
            guard let item = access.items.first(where: { $0.id == source.id }) else { fatalError(source.uid) }
            return item
        }
        precondition(row(first).area == .life && row(next).area == .life && row(conference).area == .work)
        precondition(row(unknown).area == .life && row(unknown).manualArea == nil)
        access.setArea(.work, for: personal)
        precondition(row(unknown).area == .work)
        access.setArea(.life, for: personal)
        precondition(row(conference).area == .work)

        // A label must never convert an ordinary timed event to a recurring all-day event.
        let symbol = row(emoji)
        precondition(symbol.area == .life && symbol.displaySpecial == .anniversary && symbol.special == nil)
        precondition(symbol.due == emoji.start && symbol.end == emoji.end && symbol.allDay == false)
        precondition(symbol.calendarLink == MemoCalendarLink(calendarID: work.id, eventID: emoji.eventID,
            externalID: emoji.externalID, lastTitle: emoji.title, lastStart: emoji.start, lastEnd: emoji.end,
            lastAllDay: false, lastSpecial: nil))
        let point = row(reminder)
        precondition(point.isPointReminder && point.area == .life && !point.displayDeadline)
        precondition(point.due == reminder.start && point.end == nil && !access.canEditImported(point))
        let deadline = row(review)
        precondition(deadline.area == .work && deadline.displayDeadline && deadline.isPlan)
        precondition(deadline.allDay == true && deadline.end == review.end && deadline.calendarLink?.lastTitle == review.title)

        access.move(row(first), to: .work)
        access.move(row(conference), to: .life)
        access.move(symbol, to: .work)
        access.reload()
        reader.complete()
        precondition(row(first).area == .work && row(next).area == .life && row(conference).area == .life)
        access = reopen()
        precondition(row(first).manualArea == .work && row(next).manualArea == nil && row(next).area == .life)
        precondition(row(conference).manualArea == .life && row(conference).area == .life)
        precondition(row(emoji).displaySpecial == nil && row(emoji).onlyChangesClassification(from: symbol))
        for source in [first, conference, emoji] { access.move(row(source), to: nil) }
        access = reopen()
        precondition(row(first).area == .life && row(conference).area == .work && row(emoji) == symbol)
        precondition(access.individualAreas.isEmpty && reader.writes.isEmpty && reader.requests == 0)
        print("PASS source fallback, per-occurrence overrides, restart, automatic reset and read-only display labels")
    }

    @MainActor static func testIndependentWindows() {
        let suite = "local.chezemily.robin.test.calendar.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let reader = TestCalendarReader()
        reader.authorization = .fullAccess
        let source = CalendarChoice(id: "a", title: "模拟日历", account: "测试")
        reader.options = [source]
        defaults.set(["a"], forKey: "calendars.selected.v1")
        let access = CalendarAccess(defaults: defaults, reader: reader)
        let cal = Calendar(identifier: .gregorian)
        let today = cal.startOfDay(for: Date())
        func offset(_ days: Int, from date: Date) -> Date { cal.date(byAdding: .day, value: days, to: date)! }
        let noteStart = offset(-2600, from: today), noteEnd = offset(7, from: noteStart)
        let future = offset(2600, from: today)
        access.refresh(start: noteStart, end: noteEnd, weekStart: future.addingTimeInterval(1234))
        precondition(reader.intervals.count == 3)
        precondition(reader.intervals.first == DateInterval(start: noteStart, end: noteEnd))
        precondition(reader.intervals.last == DateInterval(start: future, end: offset(7, from: future)))
        precondition(reader.intervals.allSatisfy { $0.duration <= 122 * 86400 })
        // Switch weeks before the stale first request completes. Adjacent weeks
        // coalesce, and repeated copies of a long event must appear only once.
        access.refresh(start: noteStart, end: noteEnd, weekStart: noteEnd)
        precondition(reader.intervals.count == 2)
        precondition(reader.intervals.first == DateInterval(start: noteStart, end: offset(7, from: noteEnd)))
        let event = CalendarOccurrence(calendar: source, uid:"sample", occurrence:nil, title:"跨周行程",
            start: noteStart, end: today, allDay:true, cancelled:false, declined:false, organizedByMe:nil)
        reader.events = [event, event]
        reader.complete()
        precondition(access.items.isEmpty)
        reader.complete()
        precondition(access.items.count == 1)
        access.refresh(start: noteStart, end: noteEnd)
        precondition(reader.intervals.first?.end == noteEnd)
        reader.complete()
        for n in 5...9 {
            access.refresh(start: noteStart, end: noteEnd, weekStart: future, weekDayCount: n)
            precondition(reader.intervals.last == DateInterval(start: future, end: offset(n, from: future)))
            precondition(reader.intervals.first == DateInterval(start: noteStart, end: noteEnd))
            reader.complete()
        }
        access.refresh(start: today, end: offset(7, from: today), weekStart: today)
        precondition(reader.intervals.count == 1)
        reader.complete()
        let pieces = CalendarAccess.readWindows([DateInterval(start: noteStart, end: future)])
        precondition(pieces.first?.start == noteStart && pieces.last?.end == future)
        precondition(pieces.allSatisfy { $0.duration <= 365 * 86400 })
        precondition(zip(pieces, pieces.dropFirst()).allSatisfy { $0.end == $1.start })
        print("PASS independent week and widget windows, deduplication, stale reads and bounded queries")
    }

    @MainActor static func testImportedEdits() {
        let suite = "local.chezemily.robin.test.calendar.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let reader = TestCalendarReader()
        reader.authorization = .fullAccess
        let source = CalendarChoice(id:"team", title:"项目", account:"iCloud", writable:true)
        let other = CalendarChoice(id:"readonly", title:"其他", account:"测试")
        reader.options = [source, other]
        defaults.set([source.id, other.id], forKey:"calendars.selected.v1")
        let access = CalendarAccess(defaults: defaults, reader: reader)
        let start = Date(), end = start.addingTimeInterval(3600)
        func event(_ uid: String, calendar: CalendarChoice = source, title: String? = nil, allDay: Bool = false,
                   byMe: Bool? = nil, occurrence: Date? = nil) -> CalendarOccurrence {
            CalendarOccurrence(calendar:calendar, uid:uid, occurrence:occurrence, title:title ?? uid,
                               start:start, end:end, allDay:allDay, cancelled:false, declined:false,
                               organizedByMe:byMe, eventID:uid, externalID:"external-\(uid)")
        }
        let ordinary = event("ordinary", title: "  项目会议  ")
        var guests = event("guests", byMe:true)
        guests.hasAttendees = true
        var recurring = event("recurring")
        recurring.hasRecurrenceRules = true
        var detached = event("detached")
        detached.isDetached = true
        let unsafe = [guests, recurring, detached, event("read", calendar:other),
                      event("other", byMe:false), event("occurrence", occurrence:start),
                      event("生日", allDay:true), event("纪念日", allDay:true)]
        reader.events = [ordinary] + unsafe
        access.setOnlyMine(false)
        reader.complete()
        let original = access.items.first(where: { $0.id == ordinary.id })!
        precondition(original.title == "项目会议" && original.calendarLink?.lastTitle == ordinary.title)
        precondition(access.items.filter { access.canEditImported($0) } == [original])
        var edit = DeadlineItem(title:"调整会议", due:end, end:end.addingTimeInterval(5400))
        edit.targetID = "wrong"
        edit.calendarLink = access.items.first(where: { $0.id == guests.id })?.calendarLink
        for blocked in access.items where blocked.id != original.id {
            access.updateImported(blocked, changes:edit) { if case .success = $0 { fatalError("protected event") } }
        }
        precondition(reader.writes.isEmpty)
        var finished = false
        access.updateImported(original, changes: edit) {
            if case .success = $0 { finished = true }
        }
        precondition(!finished && reader.writes.count == 1)
        let outgoing = reader.writes[0]
        precondition(outgoing.isExternal && outgoing.calendarLink == original.calendarLink)
        precondition(outgoing.id == original.id && outgoing.targetID == source.id)
        precondition(outgoing.title == edit.title && outgoing.due == edit.due && outgoing.end == edit.end)
        precondition(!access.canEditImported(original))
        access.updateImported(original, changes: edit) { if case .success = $0 { fatalError("double save") } }
        precondition(reader.writes.count == 1)
        reader.writeReply?(.success(CalendarDraft(outgoing).snapshot(calendarID:source.id,
            eventID:ordinary.eventID, externalID:ordinary.externalID)))
        precondition(finished && reader.callbacks.count == 1)
        reader.events = [event("ordinary", title: "日历已更改")]
        reader.complete()
        precondition(!access.canEditImported(original))
        access.updateImported(original, changes: edit) {
            guard case .failure(.changed) = $0 else { fatalError("stale editor") }
        }
        let current = access.items[0]
        precondition(access.canEditImported(current))
        access.setSelected([other.id])
        precondition(!access.canEditImported(current))
        access.updateImported(current, changes:edit) {
            guard case .failure = $0 else { fatalError("Stale imported edit after deselection") }
        }
        reader.authorization = .denied
        access.updateImported(current, changes:edit) {
            guard case .failure(.denied) = $0 else { fatalError("revoked calendar access") }
        }
        precondition(reader.writes.count == 1)
        print("PASS ordinary imported event updates only, fixed source, protected events, concurrent and stale saves")
    }
}

extension TestCalendarReader: RepeatCalendarWriting, CalendarDayChecking, LunarCalendarWriting {
    func editRepeating(_ original: DeadlineItem, draft: DeadlineItem, scope: RepeatScope,
                       completion: @escaping @MainActor (Result<MemoCalendarLink, CalendarWriteError>) -> Void) {
        seriesEdits.append(scope)
        writeReply = completion
    }
    func checkDays(_ items: [DeadlineItem],
                   completion: @escaping @MainActor ([AllDayCandidate], Int) -> Void) {
        scans.append(items)
        scanReply = completion
    }
    func shortenExtraDay(_ candidate: AllDayCandidate,
                         completion: @escaping @MainActor (Result<Void, CalendarWriteError>) -> Void) {
        repairs.append(candidate)
        repairReply = completion
    }
    func writeLunar(_ batch: LunarBatch,
                    completion: @escaping @MainActor (Result<[MemoCalendarLink], CalendarWriteError>) -> Void) {
        lunarBatches.append(batch)
        lunarReply = completion
    }
}

extension CalendarAccessTests {
    @MainActor private static func testManagedSeries() {
        for name in ["iCloud", "On My Mac", "Google"] {
            let suite = "local.chezemily.robin.test.series.\(UUID())"
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            let reader = TestCalendarReader()
            reader.authorization = .fullAccess
            let calendar = CalendarChoice(id: "hidden", title: "Example", account: name, writable: true, sourceID: "first")
            reader.options = [calendar]
            let access = CalendarAccess(defaults: defaults, reader: reader)
            access.reload()
            reader.complete()
            precondition(access.lastRead != nil && access.isHiddenTarget(calendar.id))
            let now = Date(timeIntervalSince1970: 1_800_000_000)
            var draft = DeadlineItem(title: "Report", due: now)
            draft.syncEnabled = true
            draft.targetID = calendar.id
            let rule = RepeatRule(frequency: .weekly, count: 4)
            draft.repeatRule = rule
            draft.area = .life
            let root = CalendarDraft(draft).snapshot(calendarID: calendar.id, eventID: "root", externalID: "remote")
            var written = false
            access.publishLinks(draft) { written = (try? $0.get()) == [root] }
            precondition(!written && reader.writes.count == 1)
            reader.writeReply?(.success(root))
            precondition(written && access.selected.isEmpty)
            func occurrence(_ days: Int, id: String = "root", uid: String = "remote") -> CalendarOccurrence {
                let start = Calendar.current.date(byAdding: .day, value: days, to: now)!
                let instance = RepeatInstance(date: start, detached: false, masterStart: now, masterEnd: root.lastEnd,
                                              masterTitle: root.lastTitle, masterAllDay: false, masterID: id, timeZone: nil)
                return CalendarOccurrence(calendar: calendar, uid: uid, occurrence: start, title: root.lastTitle,
                    start: start, end: start.addingTimeInterval(60), allDay: false, cancelled: false, declined: false,
                    organizedByMe: true, eventID: id, externalID: uid, hasRecurrenceRules: true,
                    repeatRule: rule, repeatInstance: instance)
            }
            reader.events = [occurrence(0), occurrence(7), occurrence(14), occurrence(21),
                             occurrence(14, id: "wrong"), occurrence(7, uid: "wrong")]
            reader.complete()
            precondition(access.items.count == 4 && access.items.allSatisfy { access.isOwnSeries($0) && $0.area == .life })
            precondition(access.items.allSatisfy { access.canEditImported($0) && $0.managedOccurrence == true })
            let second = access.items[1]
            defaults.set(now, forKey: "completion." + second.id.uuidString)
            access.refreshCompletions()
            precondition(access.items.filter { $0.completedAt != nil }.map(\.id) == [second.id])
            let afterRestart = CalendarAccess(defaults: defaults, reader: reader)
            afterRestart.reload()
            reader.complete()
            precondition(afterRestart.items == access.items && reader.writes.count == 1)
            let current = access.items[1]
            var edited = current
            edited.title = "Change"
            access.updateImported(current, changes: edited) {
                guard case .failure(.changed) = $0 else { fatalError("Expected scope") }
            }
            precondition(reader.seriesEdits.isEmpty)
            access.updateImported(current, changes: edited, scope: .future) {
                guard case .failure(.changed) = $0 else { fatalError("Expected stale series guard") }
            }
            precondition(reader.seriesEdits == [.future] && reader.writes.count == 1)
            reader.writeReply?(.failure(.changed))
            reader.complete()
            precondition(access.lastWriteIssue == CalendarWriteError.changed.rawValue)
            var deletion = current
            deletion.deletionScope = .future
            access.deleteImported(deletion) { if case .failure = $0 { fatalError("Expected scoped deletion") } }
            precondition(reader.deletes.count == 1 && reader.deletes.first?.deletionScope == .future)
            reader.deleteReply?(.success(()))
            precondition(access.items.count == 1 && access.items[0].due == now)
            reader.events = [occurrence(0)]
            reader.complete()
            var differentSource = calendar
            differentSource.sourceID = "other"
            reader.options = [differentSource]
            access.reload()
            reader.complete()
            precondition(access.items.isEmpty && access.lastWriteIssue == nil)
            access.disconnect()
            precondition(access.lastRead == nil && access.items.isEmpty)
        }
        print("PASS owned-only hidden calendar series, per-instance completion, restart, scope, stale and source guards")
    }

    @MainActor private static func testReviewConsent() {
        let suite = "local.chezemily.robin.test.review.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let calendar = CalendarChoice(id: "visible", title: "Example", account: "Mac", writable: true)
        let reader = TestCalendarReader()
        reader.authorization = .fullAccess
        reader.options = [calendar]
        let access = CalendarAccess(defaults: defaults, reader: reader)
        access.reload()
        reader.complete()
        let cal = Calendar(identifier: .gregorian)
        let day = cal.dateInterval(of: .day, for: Date())!
        var row = DeadlineItem(title: "All day", due: day.start, end: day.end, allDay: true)
        row.syncEnabled = true
        row.targetID = calendar.id
        var observed = CalendarDraft(row).snapshot(calendarID: calendar.id, eventID: "event", externalID: "outside")
        row.calendarLink = observed
        observed.lastEnd = cal.dateInterval(of: .day, for: day.end)!.end
        let candidate = AllDayCandidate(item: row, observed: observed)
        var repaired = [DeadlineItem]()
        access.dayRepairCompleted = { repaired.append($0) }
        access.storedItems = { [row] in [row] }
        access.scanOlderAllDayItems()
        precondition(reader.scans.isEmpty)
        access.setSelected([calendar.id])
        reader.complete()
        access.confirmDayRepair(candidate)
        precondition(reader.repairs.isEmpty && reader.writes.isEmpty)
        access.scanOlderAllDayItems()
        precondition(access.dayCheckBusy && reader.scans == [[row]])
        reader.scanReply?([candidate], 0)
        precondition(access.dayCandidates == [candidate] && reader.repairs.isEmpty && !access.dayCheckBusy)
        access.preventCalendarRepair = { true }
        access.confirmDayRepair(candidate)
        precondition(reader.repairs.isEmpty)
        access.preventCalendarRepair = { false }
        access.storedItems = { [] }
        access.confirmDayRepair(candidate)
        precondition(reader.repairs.isEmpty)
        access.storedItems = { [row] in [row] }
        access.confirmDayRepair(candidate)
        precondition(reader.repairs == [candidate] && reader.writes.isEmpty && reader.deletes.isEmpty)
        precondition(repaired.isEmpty)
        reader.repairReply?(.success(()))
        precondition(repaired == [row])
        reader.complete()
        precondition(access.dayCandidates.isEmpty && !access.dayCheckBusy)
        access.scanOlderAllDayItems()
        access.disconnect()
        reader.scanReply?([candidate], 0)
        precondition(access.dayCandidates.isEmpty && !access.dayCheckBusy && reader.repairs.count == 1)
        print("PASS legacy review ignores hidden calendars, never writes on scan, requires one confirmed current record")
    }

    @MainActor private static func testLunarSubmission() {
        let suite = "local.chezemily.robin.test.lunar.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let reader = TestCalendarReader()
        let target = CalendarChoice(id: "life", title: "Example", account: "iCloud", writable: true)
        reader.options = [target]
        reader.authorization = .fullAccess
        let access = CalendarAccess(defaults: defaults, reader: reader)
        access.reload()
        reader.complete()
        let day = Calendar(identifier: .gregorian).dateInterval(of: .day, for: Date())!
        var item = DeadlineItem(title: "Birthday", due: day.start, end: day.end, allDay: true)
        item.special = .birthday
        item.lunar = LunarBirthday(month: 8, day: 15)
        item.targetID = target.id
        item.syncEnabled = true
        var received = [MemoCalendarLink]()
        var ok = false
        access.publishLinks(item) { received = try! $0.get(); ok = true }
        precondition(reader.writes.isEmpty && reader.lunarBatches.count == 1 && !ok)
        let links = reader.lunarBatches[0].entries.enumerated().map { index, entry -> MemoCalendarLink in
            var link = entry.snapshot
            link.eventID = "day\(index)"
            return link
        }
        reader.lunarReply?(.success(links))
        reader.complete()
        precondition(ok && received == links && links.count == 5)
        item.lunarLinks = links
        item.calendarLink = links[0]
        precondition(access.canDeleteStored(item))
        access.deleteLinked(item) { if case .failure = $0 { fatalError("Expected linked batch") } }
        precondition(reader.deletes.first?.calendarLinks == links)
        reader.deleteReply?(.success(()))
        reader.complete()
        print("PASS hidden iCloud lunar batch submission and deletion keep all five original IDs")
    }
}
