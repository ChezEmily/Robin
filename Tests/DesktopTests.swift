// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import SwiftUI
import EventKit
import AVFoundation

// A memory-only account. No EKEventStore is constructed in the desktop tests.
private final class SampleCalendar: CalendarReading, CalendarWriting, LunarCalendarWriting, CalendarDeleting {
    private let english: Bool
    init(english: Bool = false) { self.english = english }
    var account: CalendarChoice { CalendarChoice(id: "demo", title: english ? "Schedule" : "日程", account: "Google", writable: true, sourceID: "demo-google") }
    var work: CalendarChoice { CalendarChoice(id: "demo-work", title: english ? "Projects" : "项目安排", account: "iCloud", writable: true, sourceID: "demo-icloud") }
    var life: CalendarChoice { CalendarChoice(id: "demo-life", title: english ? "Weekend" : "周末计划", account: "Google", writable: true, sourceID: "demo-google") }
    var hasCategoryCalendars = false
    var lifeAvailable = true
    var requests = 0
    var reads = 0
    private var writable: [CalendarChoice] {
        hasCategoryCalendars ? [account, work] + (lifeAvailable ? [life] : []) : [account]
    }
    var authorization: EKAuthorizationStatus = .fullAccess
    var writes = [DeadlineItem]()
    var events = [CalendarOccurrence]()
    var deletions = [MemoCalendarLink]()
    var deleteError: CalendarDeleteError?
    var writeError: CalendarWriteError?
    func newDraft(_ item: DeadlineItem) -> DeadlineItem {
        item.calendarDraft(original: nil, destination: account.id, localOnly: false)
    }
    func writeLunar(_ batch: LunarBatch,
                    completion: @escaping @MainActor (Result<[MemoCalendarLink], CalendarWriteError>) -> Void) {
        let target = writable.first { $0.id == batch.calendarID }!
        var links = batch.history
        for entry in batch.entries {
            var link = entry.snapshot
            if let original = entry.original {
                let existing = events.firstIndex { $0.eventID == original.eventID }!
                try! LunarBatch.check(original, observed: events[existing])
                events.remove(at: existing)
            } else {
                link.eventID = "demo-" + UUID().uuidString
                link.externalID = link.eventID
            }
            events.append(CalendarOccurrence(calendar: target, uid: link.eventID, occurrence: nil,
                title: link.lastTitle, start: link.lastStart, end: link.lastEnd, allDay: true, cancelled: false,
                declined: false, organizedByMe: true, eventID: link.eventID, externalID: link.externalID))
            links.append(link)
        }
        DispatchQueue.main.async { completion(.success(links)) }
    }
    func deleteLinked(_ item: DeadlineItem,
                      completion: @escaping @MainActor (Result<Void, CalendarDeleteError>) -> Void) {
        let request = try! (item.isExternal ? CalendarDeletion(imported: item) : CalendarDeletion(item))
        guard let index = events.firstIndex(where: {
            $0.calendar.id == request.link.calendarID && $0.eventID == request.link.eventID
        }) else { fatalError("Deletion must use the original event") }
        let rules = item.special == nil ? [] : [EKRecurrenceRule(recurrenceWith: .yearly, interval: 1, end: nil)]
        let span = try! request.span(for: events[index], rules: rules)
        precondition(span == (item.special == nil ? .thisEvent : .futureEvents))
        if let deleteError {
            DispatchQueue.main.async { completion(.failure(deleteError)) }
            return
        }
        deletions.append(request.link)
        events.remove(at: index)
        DispatchQueue.main.async { completion(.success(())) }
    }
    func request(_ completion: @escaping @MainActor (String?) -> Void) {
        precondition(authorization == .notDetermined)
        requests += 1
        authorization = .fullAccess
        DispatchQueue.main.async { completion(nil) }
    }
    func read(windows: [DateInterval], selected: Set<String>,
              then completion: @escaping @MainActor ([CalendarChoice], [CalendarOccurrence]) -> Void) {
        precondition(authorization == .fullAccess)
        reads += 1
        let choices = writable + [CalendarChoice(id: "life", title: english ? "Family" : "家庭", account: english ? "Demo" : "模拟日历")]
        let rows = events.filter { selected.contains($0.calendar.id) }
        DispatchQueue.main.async { completion(choices, rows) }
    }
    func write(_ draft: DeadlineItem,
               completion: @escaping @MainActor (Result<MemoCalendarLink, CalendarWriteError>) -> Void) {
        guard draft.syncEnabled, let target = writable.first(where: { $0.id == draft.targetID }) else {
            fatalError("Invalid simulated target")
        }
        precondition(!draft.linked || draft.calendarLink?.calendarID == target.id)
        if let writeError {
            DispatchQueue.main.async { completion(.failure(writeError)) }
            return
        }
        let plan = CalendarDraft(draft)
        let key = draft.calendarLink?.eventID ?? UUID().uuidString
        writes.append(draft)
        events.removeAll { $0.uid == key }
        events.append(CalendarOccurrence(calendar: target, uid: key, occurrence: plan.special == nil ? nil : plan.start, title: plan.title,
            start: plan.start, end: plan.end, allDay: plan.allDay, cancelled: false, declined: false,
            organizedByMe: true, eventID: key, externalID: key, hasRecurrenceRules: plan.special != nil,
            meeting: draft.meeting))
        let saved = plan.snapshot(calendarID: target.id, eventID: key, externalID: key)
        DispatchQueue.main.async { completion(.success(saved)) }
    }
}

@main
@MainActor
struct DesktopTests {
    static func settle(_ seconds: TimeInterval = 0.16) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    // This harness doesn't use NSApplication.run(). Drain activation, focus
    // and animation events before checking a native AppKit transition.
    static func waitForUI(_ timeout: TimeInterval = 2, until ready: () -> Bool) {
        let limit = Date().addingTimeInterval(timeout)
        while !ready(), Date() < limit {
            if let event = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.02),
                                           inMode: .default, dequeue: true) {
                NSApp.sendEvent(event)
            }
            NSApp.updateWindows()
        }
    }

    static func capture(_ w: NSWindow, name: String, temp: URL) {
        settle()
        let view = w.contentView!
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let file = temp.appendingPathComponent(name + ".png")
        if CommandLine.arguments.last?.hasPrefix("showcase-") == true {
            try! showcasePNG(bitmap).write(to: file)
        } else {
            try! bitmap.representation(using: .png, properties: [:])!.write(to: file)
        }
    }
    static func click(_ w: NSWindow, _ x: CGFloat, _ y: CGFloat, count: Int = 1) {
        let pos = CGPoint(x: x, y: w.contentView!.bounds.height-y)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(with: type, location: pos, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
                context: nil, eventNumber: 100, clickCount: count, pressure: 1)!
            NSApp.postEvent(event, atStart: false)
        }
        let end = Date().addingTimeInterval(1.5)
        while Date() < end {
            if let e = NSApp.nextEvent(matching: .any, until: end, inMode: .default, dequeue: true) {
                NSApp.sendEvent(e)
                if e.type == .leftMouseUp && e.windowNumber == w.windowNumber { break }
            }
        }
        settle(0.12)
    }

    static func sendKey(to week: NSWindow, code: UInt16, flags: NSEvent.ModifierFlags = [],
                                repeated: Bool = false, settleAfter: Bool = true) {
        waitForUI { week.isKeyWindow && NSEvent.pressedMouseButtons == 0 }
        precondition(week.isKeyWindow && NSEvent.pressedMouseButtons == 0)
        let characters: String
        switch code {
        case 51: characters = "\u{7f}"
        case 117: characters = "\u{f728}"
        case 6: characters = "z"
        default: fatalError("Unsupported test key")
        }
        let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: week.windowNumber, context: nil,
            characters: characters, charactersIgnoringModifiers: characters, isARepeat: repeated, keyCode: code)!
        NSApp.sendEvent(key)
        if settleAfter { settle() }
    }

    private static func checkDeleteKeys(_ model: MemoApp, _ sample: SampleCalendar, _ access: CalendarAccess) throws {
        let monday = WeekLayout.monday(containing: Date())
        func day(_ offset: Int) -> Date { Agenda.calendar.date(byAdding: .day, value: offset, to: monday)! }
        let local = DeadlineItem(title: "本机AB", due: day(0), end: day(1), allDay: true)
        let linked = DeadlineItem(title: "同步行程", due: day(1), end: day(2), allDay: true)
        try model.store.save([local])
        precondition(model.save(sample.newDraft(linked)))
        waitForUI { model.store.items.last?.linked == true }
        let saved = model.store.items.last!
        precondition(saved.id == linked.id && saved.linked)
        for offset in [2, 3] {
            let key = "remote-\(offset)"
            sample.events.append(CalendarOccurrence(calendar: sample.account, uid: key, occurrence: nil, title: "同名行程",
                start: day(offset), end: day(offset + 1), allDay: true, cancelled: false, declined: false,
                organizedByMe: true, eventID: key, externalID: key, hasAttendees: offset == 3))
        }
        access.reload()
        waitForUI { access.items.count == 3 }
        model.handle(.week)
        settle()
        let week = NSApp.windows.first { $0.title == "周历" && $0.isVisible }!
        defer { week.close() }
        func select(_ offset: Int) {
            precondition(model.weekSession.request == nil)
            let column = (week.contentView!.bounds.width - 289) / 7
            click(week, 289 + (CGFloat(offset) + 0.5) * column, 122)
            waitForUI { week.isKeyWindow && model.weekSession.request?.item?.due == day(offset) }
            precondition(week.isKeyWindow && model.weekSession.request?.item?.due == day(offset))
        }
        func press(_ code: UInt16, flags: NSEvent.ModifierFlags = [], repeated: Bool = false) {
            sendKey(to: week, code: code, flags: flags, repeated: repeated)
        }
        press(51)
        precondition(model.store.items == [local, saved] && sample.deletions.isEmpty)
        select(0)
        press(51, repeated: true)
        press(117, flags: [.option, .function])
        precondition(model.weekSession.request?.item == local && model.store.items == [local, saved])
        click(week, week.contentView!.bounds.width - 88, 92)
        waitForUI { week.firstResponder is NSTextView }
        guard let field = week.firstResponder as? NSTextView else { fatalError("Expected editable title") }
        field.setSelectedRange(NSRange(location: (field.string as NSString).length, length: 0))
        press(51)
        precondition(field.string == "本机A" && model.weekSession.draft?.title == "本机A")
        precondition(model.store.items == [local, saved] && sample.deletions.isEmpty)
        model.weekSession.clear()
        settle()
        print("PASS Delete preserves selection safety, modifier shortcuts, auto-repeat and title editing")
        select(0)
        press(117, flags: .function)
        precondition(model.weekSession.request == nil && model.store.items == [saved] && sample.deletions.isEmpty)
        select(1)
        press(51)
        waitForUI { model.weekSession.request == nil }
        precondition(model.store.items.isEmpty && sample.deletions == [saved.calendarLink!])
        print("PASS click and Fn+Delete on a local item, Delete on a linked event with one calendar deletion")
        select(2)
        precondition(model.weekSession.request?.calendarEditable == true)
        press(117, flags: .function)
        waitForUI { model.weekSession.request == nil && access.items.count == 1 }
        precondition(sample.deletions.map(\.eventID) == [saved.calendarLink!.eventID, "remote-2"])
        select(3)
        precondition(model.weekSession.request?.calendarEditable == false)
        press(51)
        precondition(sample.deletions.count == 2 && sample.events.map(\.eventID) == ["remote-3"])
        precondition(sample.writes.count == 1 && model.store.items.isEmpty)
        print("PASS Delete targets one editable import, leaving the same-named participant event untouched")
        model.weekSession.clear()
        model.appearance.skins.enabled = true
        let due = Agenda.calendar.dateInterval(of: .hour, for: Date())!.start.addingTimeInterval(1200)
        let deadline = DeadlineItem(title: "提交模拟材料", due: due)
        precondition(model.save(sample.newDraft(deadline)))
        waitForUI { model.store.items.first?.id == deadline.id }
        let link = model.store.items[0].calendarLink!
        func tile(in root: NSView) -> NSView? {
            if let tile = root as? WeekDragInput.Surface, tile.input?.item?.id == deadline.id { return tile }
            for child in root.subviews {
                if let match = tile(in: child) { return match }
            }
            return nil
        }
        func selectDeadline() {
            settle()
            guard let block = tile(in: week.contentView!) else { fatalError("Missing deadline tile") }
            let point = block.convert(CGPoint(x: block.bounds.midX, y: block.bounds.midY), to: nil)
            click(week, point.x, week.contentView!.bounds.height - point.y)
            waitForUI { week.firstResponder === model.weekSession.selectionKeys }
            precondition(week.firstResponder === model.weekSession.selectionKeys)
            precondition(model.weekSession.request?.item?.id == deadline.id)
        }
        selectDeadline()
        click(week, 315, 264)
        precondition(week.firstResponder !== model.weekSession.selectionKeys)
        press(51)
        precondition(model.store.items.first?.id == deadline.id && sample.deletions.count == 2)
        selectDeadline()
        press(51)
        waitForUI { model.weekSession.request == nil }
        precondition(model.store.items.isEmpty && sample.deletions.count == 3 && sample.deletions.last == link)
        print("PASS timed DDL under a skin, empty grid disarms Delete, reselect deletes exactly once")
    }

    private static func checkDeletionUndo(_ model: MemoApp, _ sample: SampleCalendar, _ access: CalendarAccess) throws {
        let session = model.weekSession
        let queue = session.deletions
        precondition(queue.delay == .seconds(10) && queue.pending.isEmpty)
        let monday = WeekLayout.monday(containing: Date())
        func day(_ n: Int) -> Date { Agenda.calendar.date(byAdding: .day, value: n, to: monday)! }
        let linked = DeadlineItem(title: "模拟行程", due: day(0), end: day(1), allDay: true)
        let local = DeadlineItem(title: "本机事项", due: day(2), end: day(3), allDay: true)
        let spare = DeadlineItem(title: "编辑标题AB", due: day(3), end: day(4), allDay: true)
        try model.store.save([local, spare])
        precondition(model.save(sample.newDraft(linked)))
        waitForUI { model.store.items.last?.linked == true }
        let link = model.store.items.last!.calendarLink!
        sample.events.append(CalendarOccurrence(calendar: sample.account, uid: "remote", occurrence: nil,
            title: linked.title, start: day(1), end: day(2), allDay: true, cancelled: false,
            declined: false, organizedByMe: true, eventID: "remote", externalID: "remote"))
        access.reload()
        waitForUI { access.items.count == 2 }
        let imported = access.items.first { $0.calendarLink?.eventID == "remote" }!
        let originalRows = model.store.items
        let originalEvents = sample.events
        model.handle(.week)
        settle()
        let week = NSApp.windows.first { $0.title == "周历" && $0.isVisible }!
        let host = week.contentViewController as! NSHostingController<WeekView>
        func visible() -> Set<UUID> { Set(host.rootView.items.map(\.id)) }
        func pending() -> [UUID] { queue.pending.map { $0.item.id } }
        func select(_ n: Int) {
            precondition(session.request == nil)
            let column = (week.contentView!.bounds.width - 289) / 7
            click(week, 289 + (CGFloat(n) + 0.5) * column, 122)
            waitForUI { week.isKeyWindow && session.request?.item?.due == day(n) }
            precondition(week.isKeyWindow && session.request?.item?.due == day(n))
        }
        func remove(_ n: Int) {
            select(n)
            let id = session.request!.item!.id
            sendKey(to: week, code: 51)
            precondition(session.request == nil && pending().last == id && !visible().contains(id))
        }
        func undo(rapid: Bool = false) { sendKey(to: week, code: 6, flags: .command, settleAfter: !rapid) }

        remove(0)
        remove(1)
        remove(2)
        precondition(pending() == [linked.id, imported.id, local.id] && visible() == [spare.id])
        access.reload()
        model.handleWeek(.navigate(monday))
        settle()
        precondition(visible() == [spare.id] && model.store.items == originalRows && sample.events == originalEvents)
        undo(rapid: true)
        precondition(pending() == [linked.id, imported.id] && visible() == [local.id, spare.id])
        undo(rapid: true)
        precondition(pending() == [linked.id] && visible() == [local.id, spare.id, imported.id])
        undo(rapid: true)
        settle()
        precondition(pending().isEmpty && visible() == [local.id, spare.id, imported.id, linked.id])
        precondition(sample.writes.count == 1 && sample.deletions.isEmpty && sample.events == originalEvents)
        print("PASS 10-second undo, refresh suppression and three successive Command-Z restores without calendar writes")

        remove(0)
        let size = week.contentView!.bounds.size
        click(week, size.width - 162, size.height - 17)
        precondition(pending().isEmpty && visible().contains(linked.id) && sample.deletions.isEmpty)
        print("PASS clicking the week footer undo button restores the selected event")

        remove(1)
        select(3)
        click(week, week.contentView!.bounds.width - 88, 92)
        waitForUI { week.firstResponder is NSTextView }
        guard let field = week.firstResponder as? NSTextView else { fatalError("Expected title field for text undo") }
        field.setSelectedRange(NSRange(location: (field.string as NSString).length, length: 0))
        sendKey(to: week, code: 51)
        precondition(field.string == "编辑标题A")
        undo()
        precondition(field.string == spare.title && pending() == [imported.id] && !visible().contains(imported.id))
        session.clear()
        settle()
        precondition(queue.undoLatest() && visible().contains(imported.id) && sample.deletions.isEmpty)
        print("PASS Command-Z in a title field undoes text only and keeps the pending deletion intact")

        // Each deadline runs independently. Undoing the second deletion must
        // not revive the expired first one or fire a delayed duplicate write.
        let firstStart = ContinuousClock.now
        remove(0)
        settle(1.25)
        remove(1)
        let secondEnqueued = ContinuousClock.now
        precondition(sample.deletions.isEmpty && pending() == [linked.id, imported.id])
        waitForUI(11) { !sample.deletions.isEmpty }
        precondition(firstStart.duration(to: .now) >= .seconds(10))
        waitForUI { model.store.items == [local, spare] }
        precondition(sample.deletions == [link] && pending() == [imported.id])
        undo()
        precondition(pending().isEmpty && visible().contains(imported.id) && !visible().contains(linked.id))
        waitForUI(5) { secondEnqueued.duration(to: .now) >= .milliseconds(10200) }
        precondition(secondEnqueued.duration(to: .now) >= .seconds(10))
        precondition(sample.deletions == [link] && sample.events.map(\.eventID) == ["remote"])
        precondition(!queue.undoLatest() && model.store.items == [local, spare])
        print("PASS independent real 10-second timeouts, one linked deletion on expiry and no delayed delete after undo")

        queue.delay = .seconds(1)
        remove(1)
        model.handleWeek(.newItem(day(4), .work))
        waitForUI { week.firstResponder is NSTextView }
        guard let input = week.firstResponder as? NSTextView else { fatalError("Expected another draft") }
        input.insertText("另一个草稿", replacementRange: NSRange(location: 0, length: 0))
        let draftID = session.request!.id
        waitForUI(3) { sample.events.isEmpty && access.items.isEmpty && queue.pending.isEmpty }
        precondition(sample.events.isEmpty && access.items.isEmpty && queue.pending.isEmpty)
        precondition(sample.deletions.map(\.eventID) == [link.eventID, "remote"] && sample.writes.count == 1)
        precondition(session.request?.id == draftID && session.dirty && session.draft?.title == "另一个草稿")
        session.clear()
        print("PASS imported expiry deletes precisely once without clearing another in-progress draft")
        queue.delay = .milliseconds(350)
        model.remove(local, fromEditor: false)
        precondition(pending() == [local.id] && model.store.items == [local, spare])
        week.close()
        waitForUI { model.store.items == [spare] }
        precondition(model.store.items == [spare] && queue.pending.isEmpty && sample.deletions.count == 2)
        print("PASS closing the week keeps a confirmed local deletion scheduled without touching Google")
    }

    private static func sticker(_ id: String, on week: NSWindow) -> NSWindow {
        let matches = (week.childWindows ?? []).filter { $0.identifier?.rawValue == "skins." + id }
        guard matches.count == 1, let target = matches.first, target.isVisible,
              !target.ignoresMouseEvents, !target.canBecomeKey else {
            fatalError("Expected one nonactivating click target for " + id)
        }
        return target
    }

    private static func checkWeekStickers(_ week: NSWindow, theme: SkinSettings, folder: URL) {
        let ids = ["robin", "bell", "stocking", "snowman", "ginger", "tree", "gift", "mug", "cat"]
        let visible = week.screen!.visibleFrame
        let size = CGSize(width: max(900, min(1050, visible.width - 140)),
                          height: max(520, min(620, visible.height - 200)))
        week.setContentSize(size)
        let origin = CGPoint(x: (visible.midX - week.frame.width/2).rounded(),
                             y: (visible.midY - week.frame.height/2 + 10).rounded())
        week.setFrameOrigin(origin)
        settle()
        precondition(week.isOpaque && week.alphaValue == 1 && week.styleMask.contains(.resizable))
        for control in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            precondition(week.standardWindowButton(control) != nil)
        }
        let trim = SkinSurface.week.trim
        precondition(trim.top == 0 && trim.leading == 0 && trim.trailing == 0 && trim.bottom == 0)
        let first = ids.map { sticker($0, on: week).frame }
        let body = week.frame
        // Small displays may already require the titlebar fallback on some edges.
        if visible.contains(body.insetBy(dx: -60, dy: -85)) {
            precondition(sticker("cat", on: week).frame.midY < body.minY)
            precondition(sticker("robin", on: week).frame.midY > body.maxY)
            precondition(sticker("snowman", on: week).frame.midX < body.minX)
            precondition(sticker("ginger", on: week).frame.midX > body.maxX)
            week.setFrameOrigin(CGPoint(x: origin.x + 13, y: origin.y - 7))
            settle()
            for (id, old) in zip(ids, first) {
                let moved = sticker(id, on: week).frame
                precondition(abs(moved.midX - old.midX - 13) <= 1 && abs(moved.midY - old.midY + 7) <= 1,
                             "Sticker detached while moving: " + id)
            }
            if size.width >= 1000 {
                let right = sticker("ginger", on: week).frame.midX - week.frame.maxX
                week.setContentSize(CGSize(width: size.width - 90, height: size.height))
                settle()
                precondition(abs(sticker("ginger", on: week).frame.midX - week.frame.maxX - right) <= 2)
                week.setContentSize(size)
            }
        }
        week.setFrameOrigin(CGPoint(x: visible.minX, y: visible.minY))
        settle()
        for id in ids {
            precondition(visible.contains(sticker(id, on: week).frame), "Off-screen sticker: " + id)
        }
        week.setFrameOrigin(origin)
        settle()
        capture(week, name: "xmas-week", temp: folder)
        let cat = sticker("cat", on: week)
        if week.isKeyWindow {
            let location = CGPoint(x: cat.frame.midX, y: cat.frame.midY)
            func hit() -> Int { NSWindow.windowNumber(at: location, belowWindowWithWindowNumber: 0) }
            waitForUI { hit() == cat.windowNumber }
            precondition(hit() == cat.windowNumber,
                         "Piano hit target expected \(cat.windowNumber), got \(hit()) at \(location), active \(NSApp.isActive)")
        }
        let pulse = theme.week.pulses["cat", default: 0]
        click(cat, cat.frame.width/2, cat.frame.height/2)
        precondition(theme.week.pulses["cat", default: 0] == pulse + 1 && theme.music.playing == nil)
        guard let art = week.childWindows?.first(where: { $0.ignoresMouseEvents && !$0.isOpaque && $0.isVisible })
        else { fatalError("Missing click-through decoration layer") }
        capture(art, name: "xmas-piano", temp: folder)
        print("PASS frameless Skin trim, moving and resizing, screen edges, silent piano click")
    }

    private static func checkSongControls(_ model: MemoApp, folder: URL) {
        let theme = model.appearance.skins, music = theme.music
        let panel = model.desktop.window
        var last: AVPlayer?
        music.makePlayer = {
            let silent = AVPlayer()
            silent.isMuted = true
            last = silent
            return silent
        }
        theme.snow = 0
        theme.enabled = true
        theme.sound = true
        settle()
        func tapNote(_ id: String) {
            let icon = SkinPlacement.layout(in: panel.frame.size, surface: .note).first { $0.id == id }!
            click(panel, icon.frame.midX, icon.frame.midY)
        }
        tapNote("cat")
        precondition(music.playing == nil && last == nil && theme.note.message != nil)
        let clip = folder.deletingLastPathComponent().appendingPathComponent("tone.wav")
        for slot in SkinTrack.all { precondition(music.setCustom(clip, for: slot.id)) }
        func expect(_ id: String, _ source: UUID) {
            waitForUI(5) { !music.loading && (last?.currentTime().seconds ?? 0) > 0.05 || music.errorMessage != nil }
            precondition(music.owner == source && music.playing == id &&
                         last?.isMuted == true && !music.loading, music.errorMessage ?? "Song did not start")
        }
        tapNote("cat")
        expect("cat", theme.note.source)
        capture(panel, name: "song-note", temp: folder)
        let cat = last!
        tapNote("cat")
        precondition(music.playing == nil && cat.currentItem == nil)
        tapNote("bell")
        expect("bell", theme.note.source)
        tapNote("bell")
        precondition(music.playing == nil)
        tapNote("tree")
        theme.sound = false
        precondition(last?.currentItem == nil && music.playing == nil)
        theme.sound = true
        model.handle(.expand)
        settle()
        tapNote("stocking")
        expect("stocking", theme.note.source)
        capture(panel, name: "song-expanded", temp: folder)
        let stocking = last!
        model.handle(.week)
        settle(0.75)
        let week = NSApp.windows.first { $0.title == "周历" && $0.isVisible }!
        func tapWeek(_ id: String) {
            let button = sticker(id, on: week)
            click(button, button.frame.width/2, button.frame.height/2)
        }
        tapWeek("ginger")
        expect("ginger", theme.week.source)
        precondition(stocking.currentItem == nil)
        capture(week, name: "song-week", temp: folder)
        theme.note.stop(music)
        precondition(music.playing == "ginger")
        tapWeek("mug")
        theme.enabled = false
        settle(0.45)
        precondition(last?.currentItem == nil && music.playing == nil && music.errorMessage == nil)
        week.close()
        print("PASS muted local tone playback, repeat-click, mute while loading, cross-window switch and skin off")
    }

    // Posting directly to an NSWindow bypasses WindowServer's transparent
    // pixel test. Check that routing first, then check the drawing itself.
    private static func checkNoteStickers(_ model: MemoApp) {
        let panel = model.desktop.window
        let theme = model.appearance.skins
        model.appearance.noteOpacity = MemoAppearance.bounds.lowerBound
        theme.snow = 0
        theme.enabled = true
        precondition(!theme.sound)
        func receives(_ x: CGFloat, _ y: CGFloat) -> Bool {
            let screen = panel.convertPoint(toScreen: CGPoint(x: x, y: panel.frame.height - y))
            return NSWindow.windowNumber(at: screen, belowWindowWithWindowNumber: 0) == panel.windowNumber
        }
        func artwork(_ frame: CGRect) -> Data {
            let view = panel.contentView!
            let rect = CGRect(x: frame.minX, y: view.bounds.height - frame.maxY,
                              width: frame.width, height: frame.height).insetBy(dx: 3, dy: 3)
            view.displayIfNeeded()
            let bitmap = view.bitmapImageRepForCachingDisplay(in: rect)!
            view.cacheDisplay(in: rect, to: bitmap)
            return bitmap.representation(using: .png, properties: [:])!
        }
        for expanded in [false, true] {
            model.handle(expanded ? .expand : .collapse)
            settle(0.35)
            let size = panel.frame.size
            let icons = SkinPlacement.layout(in: size, surface: .note)
            waitForUI { receives(size.width / 2, size.height / 2) }
            precondition(receives(size.width / 2, size.height / 2), "Test note is obscured: \(panel.occlusionState), frame \(panel.frame)")
            precondition(icons.count == 6 && !receives(size.width * 0.32, 12), "Empty trim intercepted a click")
            for icon in icons {
                let f = icon.frame
                for x in [f.minX + 2, f.midX, f.maxX - 2] {
                    for y in [f.minY + 2, f.midY, f.maxY - 2] {
                        precondition(receives(x, y), "WindowServer missed \(icon.id) at \(x), \(y)")
                    }
                }
                let before = artwork(f)
                click(panel, f.midX, f.midY)
                precondition(artwork(f) != before, "No animation for \(icon.id) in \(expanded ? 7 : 3)-day note")
                precondition(theme.music.playing == nil && model.weekSession.request == nil)
            }
        }
        print("PASS both note layouts receive all sticker clicks at minimum opacity, gaps click through and six silent effects animate")
    }

    @MainActor
    private final class MenuProbe: NSObject {
        var opened: [NSMenu] = []
        var choose: String?
        @objc private func selectItem(_ menu: NSMenu) {
            if let choose, let option = menu.items.firstIndex(where: { $0.title == choose && $0.isEnabled }) {
                menu.performActionForItem(at: option)
            }
            menu.cancelTracking()
        }
        @objc func started(_ note: Notification) {
            guard let menu = note.object as? NSMenu else { return }
            opened.append(menu)
            // Context menus track inside a nested run loop until dismissed.
            perform(#selector(selectItem(_:)), with: menu, afterDelay: 0.04,
                         inModes: [.eventTracking, .default])
        }
    }

    private static func checkNoteMenu(_ model: MemoApp, folder: URL) throws {
        let panel = model.desktop.window
        let theme = model.appearance.skins
        let probe = MenuProbe()
        let center = NotificationCenter.default
        center.addObserver(probe, selector: #selector(MenuProbe.started(_:)),
                           name: NSMenu.didBeginTrackingNotification, object: nil)
        defer { center.removeObserver(probe) }

        func open(_ x: CGFloat, _ y: CGFloat, control: Bool = false) -> NSMenu {
            probe.opened.removeAll()
            let frame = panel.frame
            let event = NSEvent.mouseEvent(with: control ? .leftMouseDown : .rightMouseDown,
                location: CGPoint(x: x, y: frame.height - y), modifierFlags: control ? .control : [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, eventNumber: 124, clickCount: 1, pressure: 1)!
            panel.sendEvent(event)
            settle(0.10)
            precondition(probe.opened.count == 1, "Expected one native note menu")
            let menu = probe.opened[0]
            let status = model.statusMenu()
            precondition(menu.items.map(\.title) == status.items.map(\.title))
            precondition(menu.items.map(\.state) == status.items.map(\.state))
            precondition(menu.items.map { $0.representedObject as? String } ==
                         status.items.map { $0.representedObject as? String })
            precondition(panel.frame == frame && model.weekSession.request == nil)
            return menu
        }
        let compact = open(25, 24)
        precondition(compact.item(withTitle: "展开为横版 · 7 天") != nil)
        let example = DeadlineItem(title: "提交报告", due: Date())
        try model.store.save([example])
        compact.performActionForItem(at: compact.indexOfItem(withTitle: "展开为横版 · 7 天"))
        settle()
        precondition(model.desktop.expanded)
        _ = open(91, 119) // The completion button.
        _ = open(132, 119) // The event title.
        precondition(model.store.items == [example] && !NSApp.windows.contains { $0.isVisible && $0.title == "编辑事项" })
        click(panel, 91, 119)
        guard model.store.items.first?.completedAt != nil else {
            capture(panel, name: "completion-target", temp: folder)
            fatalError("Only a regular left click should mark the item complete")
        }
        let wide = open(140, 60, control: true)
        precondition(wide.items.contains { $0.representedObject as? String == "undo" })
        let language = wide.item(withTitle: "语言 / Language")!.submenu!
        language.performActionForItem(at: language.indexOfItem(withTitle: "English"))
        settle()
        let english = open(300, 115)
        precondition(english.item(withTitle: "Collapse to 3 Days") != nil)
        english.performActionForItem(at: english.items.firstIndex { $0.representedObject as? String == "toggleSkin" }!)
        settle()
        precondition(theme.enabled)
        let gift = SkinPlacement.layout(in: panel.frame.size, surface: .note).first { $0.id == "gift" }!
        let decorated = open(gift.frame.midX, gift.frame.midY)
        precondition(theme.note.pulses.isEmpty && theme.music.playing == nil)
        decorated.performActionForItem(at: decorated.indexOfItem(withTitle: "Open Week…"))
        waitForUI { NSApp.windows.contains { $0.title == "Week" && $0.isVisible } }
        precondition(NSApp.windows.contains { $0.title == "Week" && $0.isVisible })
        print("PASS note right-click and Control-click match status menu, switch layouts and language, skip sticker effects and open Week")
    }

    private static func checkHorizontalNote(_ desk: Desktop, folder: URL) {
        let panel = desk.window
        defer { desk.hide() }
        let cal = Agenda.calendar
        func at(_ index: Int, _ hour: Int = 0) -> Date {
            cal.date(from: DateComponents(year: 2026, month: 12, day: 28 + index, hour: hour))!
        }
        var birthday = DeadlineItem(title: "妈妈", due: at(0), end: at(1), allDay: true)
        birthday.special = .birthday
        var outing = DeadlineItem(title: "跨年聚餐", due: at(3, 18), end: at(3, 20))
        outing.area = .life
        let report = DeadlineItem(title: "提交报告", due: at(0, 17))
        var sport = DeadlineItem(title: "羽毛球", due: at(5, 15), end: at(5, 17))
        sport.area = .life
        let rows = [birthday, outing, sport, report,
                    DeadlineItem(title: "课题组会", due: at(1, 10), end: at(1, 12)),
                    DeadlineItem(title: "论文讨论", due: at(2, 14), end: at(2, 16))]
        var actions = [MemoAction]()
        func show(_ expanded: Bool, now: Date) {
            desk.show(Agenda(items: rows, now: now, expanded: expanded)) { actions.append($0) }
            settle()
        }
        func tap(_ x: CGFloat, _ y: CGFloat) -> MemoAction {
            actions.removeAll()
            click(panel, x, y)
            precondition(actions.count == 1, "Expected one action at \(x), \(y), received \(actions)")
            return actions[0]
        }
        // At the December/January boundary, an event enters at the far
        // edge after midnight, not before. The first label remains today.
        for expanded in [false, true] {
            let count = expanded ? 7 : 3
            let event = DeadlineItem(title: "新一天", due: at(3 + count))
            let empty = Agenda(items: [event], now: at(3), expanded: expanded)
            precondition(empty.days.flatMap(\.rows).isEmpty && empty.footer == nil)
            let before = Agenda(items: [outing, event], now: at(4).addingTimeInterval(-1), expanded: expanded)
            let after = Agenda(items: [outing, event], now: at(4), expanded: expanded)
            precondition(before.days.map(\.date) == (3..<(3 + count)).map { at($0) })
            precondition(after.days.map(\.date) == (4..<(4 + count)).map { at($0) })
            precondition(before.days.flatMap(\.rows) == [outing] && after.days.flatMap(\.rows) == [event])
            precondition(after.days.first?.label == "今天" && after.days[1].label == "明天")
            precondition(after.days.filter(\.isToday).map(\.date) == [at(4)])
        }
        show(true, now: at(0, 9))
        capture(panel, name: "horizontal", temp: folder)
        let column = (panel.frame.width - 2 * 16 - 60) / 7
        func x(_ i: Int) -> CGFloat { 76 + (CGFloat(i) + 0.5) * column }
        for i in 0..<7 {
            guard case .add(let date) = tap(x(i), 60), date == at(i) else {
                fatalError("Seven dates must be clickable in one row from left to right")
            }
        }
        guard case .addIn(let work, .work) = tap(x(6), 123), work == at(6),
              case .addIn(let life, .life) = tap(x(6), 175), life == at(6),
              case .complete(let checked) = tap(91, 119), checked.id == report.id else {
            fatalError("Category rows and completion must correspond to the correct day")
        }
        let more = [
            DeadlineItem(title: "周末学术活动协调会", due: at(0, 11), end: at(0, 12)),
            DeadlineItem(title: "确认场地", due: at(0, 19)),
            DeadlineItem(title: "上传材料", due: at(0, 20))
        ]
        let busy = Agenda(items: rows + more, now: at(0, 9), expanded: true)
        desk.show(busy) { actions.append($0) }
        capture(panel, name: "horizontal-busy", temp: folder)
        actions.removeAll()
        click(panel, 76 + column - 18, 176)
        capture(panel, name: "horizontal-day", temp: folder)
        precondition(actions.isEmpty, "Expanding extra items must not edit or create anything")
        guard case .add(let selectedDay) = tap(60, 90), selectedDay == at(0) else {
            fatalError("Overflow should show the selected day's details")
        }
        click(panel, 265, 25)
        guard case .add(let lastDay) = tap(x(6), 60), lastDay == at(6) else {
            fatalError("Returning from details should restore all seven columns")
        }
        // Leave tomorrow's details open overnight. Once the day changes,
        // the note should return to the overview even though the date still fits.
        desk.show(Agenda(items: rows + more, now: at(0).addingTimeInterval(-1), expanded: true)) { actions.append($0) }
        settle()
        click(panel, 76 + 2 * column - 18, 176)
        guard case .add(let tomorrow) = tap(60, 90), tomorrow == at(0) else {
            fatalError("Expected tomorrow's details")
        }
        show(true, now: at(0))
        guard case .add(let newFirst) = tap(x(0), 60), newFirst == at(0),
              case .add(let newLast) = tap(x(6), 60), newLast == at(6),
              case .collapse = tap(94, 25) else { fatalError("Midnight refresh or collapse failed") }
        show(false, now: at(0))
        for i in 0..<3 {
            guard case .add(let date) = tap(42, 94 + 49 * CGFloat(i)), date == at(i) else {
                fatalError("Three dates must still be stacked in the compact note")
            }
        }
        guard case .expand = tap(124, 25) else { fatalError("Cannot expand the compact note") }
        show(true, now: at(0))
        guard case .add(let start) = tap(x(0), 60), start == at(0) else {
            fatalError("Expanding must start at today")
        }
        print("PASS fixed three and seven days from today, midnight update, New Year and detail reset")
    }

    // Read only this process's AppKit tree. SwiftUI's label widths and the
    // native popover arrow can vary between macOS releases.
    private static func controlFrame(_ root: Any, named name: String, depth: Int = 0) -> CGRect? {
        guard depth < 35, let element = root as? NSAccessibilityProtocol else { return nil }
        if element.accessibilityIdentifier() == name || element.accessibilityLabel() == name {
            return element.accessibilityFrame()
        }
        for child in element.accessibilityChildren() ?? [] {
            if let frame = controlFrame(child, named: name, depth: depth + 1) { return frame }
        }
        return nil
    }

    private static func tap(_ window: NSWindow, _ id: String, fallbackX: CGFloat, y: CGFloat) {
        if let frame = controlFrame(window.contentView!, named: id), !frame.isEmpty {
            let center = window.convertPoint(fromScreen: CGPoint(x: frame.midX, y: frame.midY))
            if window.contentView!.bounds.contains(center) {
                click(window, center.x, window.contentView!.bounds.height - center.y)
                return
            }
        }
        click(window, fallbackX, y)
    }

    private static func checkBeta(_ model: MemoApp, _ sample: SampleCalendar, _ access: CalendarAccess,
                                    folder: URL, enter: (String, NSWindow) -> Void) throws {
        let cal = FormDates.calendar
        let session = model.weekSession
        let today = cal.startOfDay(for: Date())
        precondition(access.setRoute(.local, for: .work))
        precondition(access.route(for: .life) == .calendar(sample.account.id))
        model.handle(.addIn(today, .work))
        settle(0.45)
        let week = NSApp.windows.first { $0.title == "周历" && $0.isVisible }!
        let size = week.contentView!.bounds.size
        enter("每周一、三下午两点到三点组会，共四次", week)
        capture(week, name: "beta-repeat-recognized", temp: folder)
        let expected = RepeatRule(frequency: .weekly, weekdays: [2, 4], count: 4)
        guard let draft = session.draft, draft.title == "组会", draft.repeatRule == expected,
              draft.end?.timeIntervalSince(draft.due) == 3600, cal.component(.hour, from: draft.due) == 14
        else { fatalError("Expected a four-meeting series from the Chinese quick entry") }
        precondition(sample.writes.isEmpty && sample.events.isEmpty && model.store.items.isEmpty)
        let before = Set(NSApp.windows.filter(\.isVisible).map(\.windowNumber))
        tap(week, "repeat.settings", fallbackX: size.width - 143, y: 375)
        func popover() -> NSWindow? {
            NSApp.windows.first { $0.isVisible && !before.contains($0.windowNumber) &&
                $0.frame.width > 290 && $0.frame.height > 170 && $0.contentView != nil }
        }
        waitForUI { popover() != nil }
        guard let options = popover() else { fatalError("Missing repeat popover") }
        settle(0.3)
        capture(options, name: "beta-repeat-panel", temp: folder)

        let preview = EditorTimes(item: draft).occurrencePreview(expected)
        let range = DateInterval(start: today, end: cal.date(byAdding: .day, value: 28, to: today)!)
        func meetings() -> [DeadlineItem] {
            LocalSeries.visible(model.store.items, windows: [range])
                .filter { $0.localSeriesID != nil }.sorted { $0.due < $1.due }
        }
        tap(options, "repeat.done", fallbackX: options.contentView!.bounds.width - 54,
            y: options.contentView!.bounds.height - 41)
        waitForUI { !options.isVisible }
        precondition(!options.isVisible && session.draft?.repeatRule == expected)
        model.changeLanguage(.english)
        settle(0.4)
        capture(week, name: "beta-repeat-en", temp: folder)
        model.changeLanguage(.chinese)
        settle(0.4)
        click(week, size.width - 60, size.height - 31)
        waitForUI { session.request == nil && model.store.items.count == 1 }
        let saved = meetings()
        precondition(model.store.items.first?.isLocal == true && saved.count == 4)
        precondition(saved.allSatisfy { $0.repeatRule == expected } && Set(saved.map(\.id)).count == 4)
        precondition(preview.dates == Array(saved.prefix(3).map(\.due)) && preview.last == saved.last?.due)
        precondition(sample.writes.isEmpty && sample.events.isEmpty)
        capture(week, name: "beta-repeat-week", temp: folder)
        model.toggle(saved[0])
        precondition(meetings().filter { $0.completedAt != nil }.map(\.id) == [saved[0].id])
        model.toggle(meetings()[0])
        precondition(meetings() == saved)

        func thisOnly(_ name: String, _ action: () -> Void) {
            let timer = Timer(timeInterval: 0.12, repeats: true) { timer in
                MainActor.assumeIsolated {
                    guard let dialog = NSApp.modalWindow else { return }
                    timer.invalidate()
                    capture(dialog, name: name, temp: folder)
                    NSApp.stopModal(withCode: .alertFirstButtonReturn)
                }
            }
            RunLoop.main.add(timer, forMode: .modalPanel)
            action()
            settle(0.45)
            precondition(!timer.isValid, "A scope choice is required before editing or deleting a series")
        }
        let selected = saved[1]
        model.handleWeek(.edit(selected))
        settle(0.4)
        guard let edit = session.request, var update = session.draft else {
            fatalError("Expected an editable local occurrence")
        }
        update.due = cal.date(byAdding: .day, value: 1, to: selected.due)!
        update.end = update.due.addingTimeInterval(3600)
        thisOnly("beta-edit-scope") { model.handleWeek(.save(edit, update)) }
        let changed = meetings()
        precondition(changed.count == 4 && changed.map(\.id) == saved.map(\.id))
        precondition(changed[1].isRepeatException && changed[1].due == update.due && changed[1].end == update.end)
        precondition(saved.filter { $0.id != selected.id }.allSatisfy(changed.contains))
        let target = saved[2]
        model.handleWeek(.navigate(WeekLayout.monday(containing: target.due)))
        model.handleWeek(.edit(target))
        settle(0.35)
        let host = week.contentViewController as! NSHostingController<WeekView>
        func targetVisible() -> Bool { host.rootView.items.contains { $0.id == target.id } }
        precondition(targetVisible())
        thisOnly("beta-delete-scope") { model.handleWeek(.delete(target)) }
        precondition(session.deletions.pending.map { $0.item.id } == [target.id] && !targetVisible())
        NSApp.activate(ignoringOtherApps: true)
        week.makeKeyAndOrderFront(nil)
        sendKey(to: week, code: 6, flags: .command)
        waitForUI { targetVisible() }
        precondition(session.deletions.pending.isEmpty && targetVisible() && meetings() == changed)
        precondition(sample.deletions.isEmpty && sample.events.isEmpty && sample.writes.isEmpty)
        print("PASS local series preview, save, individual completion, edit, delete and Command-Z")

        model.handle(.addIn(today, .life))
        settle(0.45)
        enter("农历八月十五是妈妈生日", week)
        let midAutumn = LunarBirthday(month: 8, day: 15)
        guard let birthday = session.draft, birthday.lunar == midAutumn, birthday.special == .birthday,
              birthday.targetID == sample.account.id else { fatalError("Expected a lunar birthday in the simulated calendar") }
        if let frame = controlFrame(week.contentView!, named: "annual.preview"), !frame.isEmpty {
            let arrow = week.convertPoint(fromScreen: CGPoint(x: frame.minX + 5, y: frame.midY))
            click(week, arrow.x, size.height - arrow.y)
        }
        capture(week, name: "beta-lunar-zh", temp: folder)
        model.changeLanguage(.english)
        settle(0.4)
        capture(week, name: "beta-lunar-en", temp: folder)
        precondition(session.draft?.lunar == midAutumn && session.draft?.special == .birthday)
        week.makeKeyAndOrderFront(nil)
        settle(0.25)
        tap(week, "week.save", fallbackX: size.width - 60, y: size.height - 31)
        waitForUI { session.request == nil && model.store.items.count == 2 && sample.events.count == 5 }
        if session.request != nil || model.store.items.count != 2 || sample.events.count != 5 {
            print("Unfinished sample", session.request != nil, session.draft?.id == session.request?.id, session.busy, model.store.items.count, sample.events.count)
            capture(week, name: "beta-before-failure", temp: folder)
        }
        let restored = try DeadlineStore(directory: folder.appendingPathComponent("TestData"))
        precondition(restored.items == model.store.items && restored.items.count == 2)
        let stored = restored.items.first { $0.lunar == midAutumn }!
        let links = try LunarBatch.validatedLinks(stored)
        let next = birthday.lunarOccurrences(onOrAfter: Date(), count: 5)
        precondition(links.count == 5 && links.map(\.eventID) == sample.events.map(\.eventID))
        precondition(sample.events.map(\.start) == next.map(\.due))
        precondition(sample.events.allSatisfy { $0.allDay && $0.end == cal.date(byAdding: .day, value: 1, to: $0.start) })
        precondition(meetings() == changed && sample.writes.isEmpty && sample.deletions.isEmpty)
        print("PASS lunar birthday entry, bilingual draft, five simulated all-day calendar events and reload")
        model.changeLanguage(.chinese)
        func settings(_ name: String) -> NSWindow {
            let menu = model.statusMenu()
            menu.performActionForItem(at: menu.items.firstIndex { $0.representedObject as? String == name }!)
            settle(0.4)
            return NSApp.windows.first { $0.title == "便签与周历设置" && $0.isVisible }!
        }
        let dates = settings("dateOptions")
        capture(dates, name: "beta-dates", temp: folder)
        let pane = settings("backups")
        tap(pane, "backup.save", fallbackX: 70, y: 165)
        capture(pane, name: "beta-backup", temp: folder)
        let folderURL = model.store.fileURL.deletingLastPathComponent().appendingPathComponent("Backups")
        let files = try FileManager.default.contentsOfDirectory(at: folderURL, includingPropertiesForKeys: nil)
        guard files.count == 1 else { fatalError("Expected one manual backup") }
        let archive = try Data(contentsOf: files[0])
        let original = model.store.items
        let fresh = try LocalBackup.preview(archive, against: original)
        precondition(fresh.items == original.filter(\.isLocal) && fresh.unchanged == 1)
        var modified = original
        modified[0].title = "Changed locally"
        try model.store.save(modified)
        let plan = try LocalBackup.preview(archive, against: modified)
        try model.restoreBackup(plan, replace: false, styles: true)
        precondition(Set(model.store.items.map(\.id)) == Set(original.map(\.id)) &&
                     original.allSatisfy(model.store.items.contains) && sample.events.count == 5)
        let snapshots = try FileManager.default.contentsOfDirectory(at: folderURL, includingPropertiesForKeys: nil)
        let previous = try LocalBackup.preview(Data(contentsOf: snapshots.first { $0.lastPathComponent.hasPrefix("Before-Restore") }!), against: model.store.items)
        precondition(previous.items == modified.filter(\.isLocal))
        print("PASS backup button, local-only restore, pre-restore snapshot and linked item preserved")
        let beyond = cal.date(byAdding: .month, value: 5, to: today)!
        var converted = DeadlineItem(title: "Completed single", due: beyond, completedAt: today)
        precondition(model.save(converted))
        converted.repeatRule = RepeatRule(frequency: .weekly, count: 2)
        precondition(model.save(converted))
        let snapshot = try DeadlineStore(directory: folder.appendingPathComponent("TestData"))
        let convertedRows = LocalSeries.visible(snapshot.items, windows: [
            DateInterval(start: beyond, duration: 14 * 86400)
        ]).filter { $0.localSeriesID == converted.id }
        precondition(convertedRows.count == 2 && convertedRows[0].completedAt == today
                     && convertedRows[1].completedAt == nil)
        let catalog = LocalSeries.library(snapshot.items, windows: [range])
        precondition(catalog.contains(convertedRows[0]) && sample.events.count == 5)
        print("PASS converting a completed local item keeps its first completion and remains findable outside the current calendar")
    }

    static func main() throws {
        guard CommandLine.arguments.count == 3 else { throw CocoaError(.fileNoSuchFile) }
        setbuf(stdout, nil)
        let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let mode = CommandLine.arguments[2]
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        // Each write/read pair shares a fresh domain for two processes.
        // The offline pair also exercises the actual first-launch defaults.
        let offline = ["local-write", "local-read"].contains(mode)
        let pair = ["write", "read"].contains(mode)
        let suite = "local.robin.test." + (offline ? "offline." + folder.deletingLastPathComponent().lastPathComponent :
            pair ? folder.lastPathComponent : UUID().uuidString)
        let defaults = UserDefaults(suiteName: suite)!
        if !offline {
            if mode != "read" { defaults.set(AppLanguage.chinese.rawValue, forKey: AppLanguage.key) }
        }
        if mode == "stickers" { defaults.set(true, forKey: "pinned") }
        defer { if mode != "write" && mode != "local-write" { defaults.removePersistentDomain(forName: suite) } }
        let sample = SampleCalendar(english: mode == "showcase-en")
        var factoryCalls = 0
        let simulated: CalendarAccess?
        if mode == "connection" || mode.hasPrefix("showcase-") {
            if mode == "connection" { sample.authorization = .notDetermined }
            sample.hasCategoryCalendars = true
            simulated = CalendarAccess(defaults: defaults, readerFactory: {
                factoryCalls += 1
                return sample
            })
        } else {
            simulated = offline || mode == "context-menu" ? nil : CalendarAccess(defaults: defaults, reader: sample)
        }
        let model = MemoApp(directory: folder.appendingPathComponent("TestData"), defaults: defaults, calendarAccess: simulated)
        let access = model.calendars
        let skins = model.appearance.skins
        if ["context-menu", "stickers", "music", "keys", "undo", "skins"].contains(mode) {
            try skins.install(from: URL(fileURLWithPath: ProcessInfo.processInfo.environment["ROBIN_TEST_SKIN_FILE"]!))
            skins.enabled = false
        }
        // Existing tests exercise commit-time success and failure handling.
        // The undo fixture below runs the real delay and keyboard path.
        if mode != "undo" && mode != "beta" && !offline { model.weekSession.deletions.delay = .zero }
        app.delegate = model
        app.finishLaunching()
        if model.store == nil { model.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification)) }
        let panel = model.desktop.window
        settle(0.25)
        let cal = Agenda.calendar, today = cal.startOfDay(for: Date())
        func enterTitle(_ value: String, in window: NSWindow, recognize: Bool = false) {
            waitForUI { window.firstResponder is NSTextView }
            guard let input = window.firstResponder as? NSTextView else {
                capture(window, name: "missing-focus", temp: folder)
                print("Inspector focus", window.isKeyWindow, String(describing: window.firstResponder?.className))
                fatalError("The new-item inspector should focus its title")
            }
            input.insertText(value, replacementRange: NSRange(location: 0, length: 0))
            settle(recognize ? 0.85 : 0.16)
            if !recognize {
                waitForUI { model.weekSession.draft?.title == value }
                precondition(model.weekSession.draft?.title == value, "Unexpected title for fixture: \(value)")
            }
        }
        func openCalendars() {
            let menu = model.statusMenu()
            menu.performActionForItem(at: menu.items.firstIndex { ($0.representedObject as? String) == "calendars" }!)
            settle()
        }
        if simulated != nil && mode != "connection" && !mode.hasPrefix("showcase-") {
            waitForUI { !access.targets.isEmpty }
            if mode != "read" {
                access.setSelected([sample.account.id])
                for area in ItemArea.allCases {
                    precondition(access.setRoute(.calendar(sample.account.id), for: area))
                }
            }
            settle()
            precondition(access.selected == [sample.account.id])
            precondition(ItemArea.allCases.allSatisfy { access.route(for: $0) == .calendar(sample.account.id) })
        }
        if mode == "beta" {
            try checkBeta(model, sample, access, folder: folder) { enterTitle($0, in: $1, recognize: true) }
            return
        }
        if mode.hasPrefix("showcase-") {
            let english = mode == "showcase-en"
            let suffix = english ? "-en" : "-zh"
            try showcase(model, defaults: defaults, folder: folder, english: english)
            let aboutMenu = model.statusMenu()
            let index = aboutMenu.indexOfItem(withTitle: L("关于知更…", "About Robin…"))
            precondition(index >= 0 && StudioAbout.mark?.isValid == true)
            aboutMenu.performActionForItem(at: index)
            aboutMenu.performActionForItem(at: index)
            let panels = app.windows.filter { $0.isVisible && $0.title == L("关于知更", "About Robin") }
            precondition(panels.count == 1)
            let about = panels[0]
            // The test runner is a bare executable. Use the same plist as the application.
            let host = about.contentViewController as! NSHostingController<StudioAbout>
            let info = Bundle.main.resourceURL!.appendingPathComponent("RobinInfo.plist")
            host.rootView.info = try PropertyListSerialization.propertyList(from: Data(contentsOf: info),
                options: [], format: nil) as! [String: Any]
            host.view.layoutSubtreeIfNeeded()
            let required = host.sizeThatFits(in: CGSize(width: host.view.bounds.width, height: 0))
            precondition(required.height <= host.view.bounds.height, "About content does not fit")
            capture(about, name: "about" + suffix, temp: folder)
            model.changeLanguage(english ? .chinese : .english)
            precondition(about.title == (english ? "关于知更" : "About Robin"))
            model.changeLanguage(english ? .english : .chinese)
            about.close()
            precondition(!about.isVisible && access.localOnly && factoryCalls == 0)

            openCalendars()
            let name = L("便签与周历设置", "Notes & Week Settings")
            let window = app.windows.first { $0.title == name && $0.isVisible }!
            window.ignoresMouseEvents = true
            showcaseSettings(model, window: window, defaults: defaults, folder: folder, suffix: suffix)
            precondition(access.localOnly && factoryCalls == 0 && sample.reads == 0)
            // The only possible reader is our already-authorized SampleCalendar.
            access.connect()
            settle()
            precondition(factoryCalls == 1 && sample.requests == 0 && access.targets.count == 3)
            access.setSelected([sample.work.id, sample.life.id])
            access.setArea(.life, for: sample.life)
            precondition(access.setRoute(.calendar(sample.work.id), for: .work))
            precondition(access.setRoute(.calendar(sample.life.id), for: .life))
            openCalendars()
            window.setContentSize(CGSize(width: 610, height: 820))
            capture(window, name: "calendars" + suffix, temp: folder)
            let menu = model.statusMenu()
            menu.performActionForItem(at: menu.items.firstIndex { ($0.representedObject as? String) == "skinOptions" }!)
            capture(window, name: "plain" + suffix, temp: folder)
            try skins.install(from: URL(fileURLWithPath: ProcessInfo.processInfo.environment["ROBIN_TEST_SKIN_FILE"]!))
            window.setContentSize(CGSize(width: 650, height: 710))
            settle(0.5)
            capture(window, name: "skins" + suffix, temp: folder)
            try skins.removeSelected()
            settle()
            precondition(!skins.enabled && skins.packs.isEmpty)
            precondition(sample.requests == 0 && sample.writes.isEmpty && sample.deletions.isEmpty && model.store.items.isEmpty)
            window.close()
            print("PASS bilingual showcase with simulated data " + suffix)
            return
        }
        if mode == "connection" {
            openCalendars()
            let settings = app.windows.first { $0.title == "便签与周历设置" && $0.isVisible }!
            capture(settings, name: "calendar-opt-in", temp: folder)
            precondition(access.localOnly && factoryCalls == 0 && sample.requests == 0 && sample.reads == 0)
            tap(settings, "calendars.connect", fallbackX: 69, y: 231) // Connect Mac Calendars
            waitForUI { access.targets.count == 3 }
            precondition(factoryCalls == 1 && sample.requests == 1 && sample.reads > 0)
            precondition(access.selected.isEmpty && access.items.isEmpty)
            precondition(ItemArea.allCases.allSatisfy { access.route(for: $0) == .local })
            settings.setContentSize(CGSize(width: 580, height: 710))
            capture(settings, name: "connected", temp: folder)
            let probe = MenuProbe()
            let center = NotificationCenter.default
            center.addObserver(probe, selector: #selector(MenuProbe.started(_:)),
                               name: NSMenu.didBeginTrackingNotification, object: nil)
            probe.choose = sample.life.displayName
            tap(settings, "calendars.route.life", fallbackX: 368, y: 241)
            precondition(probe.opened.last?.items.map(\.title) ==
                         ["仅存本机", sample.account.displayName, sample.work.displayName, sample.life.displayName])
            precondition(access.route(for: .life) == .calendar(sample.life.id))
            probe.choose = sample.work.displayName
            tap(settings, "calendars.route.work", fallbackX: 368, y: 209)
            precondition(access.route(for: .work) == .calendar(sample.work.id))
            probe.choose = "仅存本机"
            tap(settings, "calendars.route.work", fallbackX: 368, y: 209)
            precondition(access.route(for: .work) == .local)
            tap(settings, "calendars.show.\(sample.work.id)", fallbackX: 40, y: 465) // Only show the iCloud source.
            precondition(access.selected == [sample.work.id])
            probe.choose = "生活"
            tap(settings, "calendars.column.\(sample.life.id)", fallbackX: 480, y: 498) // The imported source fallback isn't a save destination.
            precondition(access.area(for: sample.life) == .life)
            precondition(access.route(for: .work) == .local && access.route(for: .life) == .calendar(sample.life.id))
            settings.setContentSize(CGSize(width: 580, height: 680))
            capture(settings, name: "calendar-mixed", temp: folder)
            settings.close()
            settle()

            func newItem(_ title: String, _ area: ItemArea) -> NSWindow {
                model.handle(.addIn(today, area))
                settle()
                let week = app.windows.first { $0.title == "周历" && $0.isVisible }!
                enterTitle(title, in: week)
                return week
            }
            func commit(_ week: NSWindow) {
                let size = week.contentView!.bounds.size
                click(week, size.width - 60, size.height - 31)
                waitForUI { model.weekSession.request == nil }
                precondition(model.weekSession.request == nil)
            }
            let week = newItem("整理资料", .work)
            precondition(model.weekSession.draft?.isLocal == true)
            precondition(access.setRoute(.calendar(sample.work.id), for: .work))
            settle()
            precondition(model.weekSession.draft?.isLocal == true)
            commit(week)
            precondition(model.store.items.first?.isLocal == true && sample.writes.isEmpty)
            _ = newItem("公园散步", .life)
            capture(week, name: "choose-calendar", temp: folder)
            precondition(model.weekSession.draft?.targetID == sample.life.id)
            probe.choose = "仅存本机"
            tap(week, "week.destination", fallbackX: week.contentView!.bounds.width - 155, y: 399)
            precondition(model.weekSession.draft?.isLocal == true && access.route(for: .life) == .calendar(sample.life.id))
            probe.choose = "跟随「生活」栏"
            tap(week, "week.destination", fallbackX: week.contentView!.bounds.width - 155, y: 399)
            precondition(model.weekSession.draft?.targetID == sample.life.id)
            center.removeObserver(probe)
            capture(week, name: "calendar-draft", temp: folder)
            precondition(access.setRoute(.local, for: .life))
            settle()
            precondition(model.weekSession.draft?.targetID == sample.life.id)
            commit(week)
            precondition(!access.selected.contains(sample.life.id))
            precondition(sample.writes.map(\.targetID) == [sample.life.id])
            _ = newItem("准备汇报", .work)
            commit(week)
            precondition(sample.writes.map(\.targetID) == [sample.life.id, sample.work.id])
            precondition(model.store.items.map(\.calendarLink?.calendarID) == [nil, sample.life.id, sample.work.id])
            precondition(access.setRoute(.calendar(sample.life.id), for: .life))
            access.setSelected([sample.work.id, sample.life.id])
            openCalendars()
            let connected = app.windows.first { $0.title == "便签与周历设置" && $0.isVisible }!
            connected.setContentSize(CGSize(width: 580, height: 710))
            capture(connected, name: "calendars-zh", temp: folder)
            model.changeLanguage(.english)
            capture(connected, name: "calendars-en", temp: folder)
            model.changeLanguage(.chinese)
            settle()
            click(connected, 520, 81) // Disconnect
            settle()
            precondition(access.localOnly && sample.writes.count == 2 && sample.deletions.isEmpty)
            precondition(!access.canDeleteStored(model.store.items[1]))
            precondition(access.route(for: .work) == .calendar(sample.work.id))
            capture(connected, name: "calendar-disconnected", temp: folder)
            precondition(access.setRoute(.local, for: .work))
            connected.close()
            settle()
            commit(newItem("本机草稿", .work))
            precondition(model.store.items.count == 4 && model.store.items.last?.isLocal == true)
            precondition(sample.requests == 1 && sample.writes.count == 2 && sample.deletions.isEmpty)
            week.close()
            print("PASS opt-in, local plus two accounts, frozen drafts, hidden destinations, disconnect and explicit local reset")
        } else if offline {
            try checkLocalMode(model, access: access, defaults: defaults, folder: folder, restoring: mode == "local-read")
        } else if mode == "context-menu" {
            try checkNoteMenu(model, folder: folder)
            precondition(sample.writes.isEmpty && sample.deletions.isEmpty && model.store.items.count == 1)
        } else if mode == "language" {
            func choose(_ language: AppLanguage) {
                let menu = model.statusMenu()
                let choices = menu.item(withTitle: "语言 / Language")!.submenu!
                precondition(choices.items.filter { $0.state == .on }.map(\.title) == [AppLanguage.current.label])
                choices.performActionForItem(at: choices.indexOfItem(withTitle: language.label))
                settle()
                precondition(defaults.string(forKey: AppLanguage.key) == language.rawValue)
                precondition(AppLanguage.current == language)
            }
            precondition(AppLanguage.current == .chinese && panel.title == "知更 · Robin")
            let tomorrow = cal.date(byAdding: .day, value: 1, to: today)!
            let due = cal.date(bySettingHour: 14, minute: 0, second: 0, of: tomorrow)!
            var event = DeadlineItem(title: "Coffee", due: due, end: due.addingTimeInterval(3600))
            event.manualArea = .life
            let deadline = DeadlineItem(title: "Send draft", due: due.addingTimeInterval(7200))
            let initial = [event, deadline]
            try model.store.save(initial)
            let originalTarget = CalendarDraft(deadline).title
            choose(.english)
            precondition(panel.title == "Robin" && model.statusMenu().item(withTitle: "Open Week…") != nil)
            precondition(ItemArea.life.displayName == "Life" && ItemArea.life.rawValue == "生活")
            precondition(CalendarDraft(deadline).title == originalTarget)
            capture(panel, name: "en-note", temp: folder)
            model.handle(.expand)
            capture(panel, name: "en-expanded", temp: folder)
            model.handle(.week)
            settle(0.45)
            let week = app.windows.first { $0.title == "Week" && $0.isVisible }!
            model.handle(.addIn(tomorrow, .life))
            let value = "Design review 设计稿"
            enterTitle(value, in: week)
            let request = model.weekSession.request!.id
            capture(week, name: "en-week", temp: folder)
            choose(.chinese)
            precondition(week.title == "周历" && panel.title == "知更 · Robin")
            precondition(model.weekSession.dirty && model.weekSession.draft?.title == value)
            capture(week, name: "zh-week", temp: folder)
            choose(.english)
            precondition(model.weekSession.request?.id == request && model.weekSession.draft?.title == value)
            model.weekSession.clear()
            model.handleWeek(.appearance)
            settle()
            let settings = app.windows.first { $0.title == "Notes & Week Settings" && $0.isVisible }!
            settle(1.0) // Wait for asynchronous background thumbnails.
            capture(settings, name: "en-appearance", temp: folder)
            click(settings, 125, 21)
            capture(settings, name: "en-sources", temp: folder)
            click(settings, 356, 21)
            capture(settings, name: "en-skins", temp: folder)
            model.handle(.library)
            settle()
            let library = app.windows.first { $0.title == "All Items" && $0.isVisible }!
            capture(library, name: "en-library", temp: folder)
            choose(.chinese)
            precondition(settings.title == "便签与周历设置" && library.title == "全部事项")
            capture(settings, name: "zh-skins", temp: folder)
            choose(.system)
            precondition(AppLanguage.isEnglish == !(Locale.preferredLanguages.first ?? "en").lowercased().hasPrefix("zh"))
            choose(.english)
            AppLanguage.load(from: .init(suiteName: suite)!)
            precondition(AppLanguage.current == .english && model.store.items == initial)
            precondition(sample.writes.isEmpty && sample.deletions.isEmpty)
            print("PASS bilingual menus, open views, draft, stored language, system choice and stable calendar data")
        } else if mode == "music" {
            checkSongControls(model, folder: folder)
            precondition(sample.writes.isEmpty && sample.deletions.isEmpty)
        } else if mode == "stickers" {
            checkNoteStickers(model)
            precondition(sample.writes.isEmpty && sample.deletions.isEmpty)
        } else if mode == "horizontal" {
            checkHorizontalNote(Desktop(defaults: defaults, skins: model.appearance.skins), folder: folder)
            precondition(sample.writes.isEmpty && sample.deletions.isEmpty)
        } else if mode == "undo" {
            try checkDeletionUndo(model, sample, access)
        } else if mode == "keys" {
            try checkDeleteKeys(model, sample, access)
        } else if mode == "skins" {
            let theme = model.appearance.skins
            let initial = panel.frame.size
            let original = model.store.items
            precondition(!theme.enabled && !theme.sound)
            theme.enabled = true
            settle()
            precondition(panel.frame.height == initial.height + SkinSurface.note.extraHeight)
            capture(panel, name: "xmas-note", temp: folder)
            let gift = SkinPlacement.layout(in: panel.frame.size, surface: .note).first { $0.id == "gift" }!
            click(panel, gift.frame.midX, gift.frame.midY)
            capture(panel, name: "xmas-gift", temp: folder)
            let before = try Data(contentsOf: folder.appendingPathComponent("xmas-note.png"))
            let after = try Data(contentsOf: folder.appendingPathComponent("xmas-gift.png"))
            precondition(before != after, "Gift click did not change the note")
            click(panel, 124, SkinSurface.note.trim.top + 25)
            precondition(model.desktop.expanded)
            capture(panel, name: "xmas-expanded", temp: folder)
            click(panel, 94, SkinSurface.note.trim.top + 25)
            precondition(!model.desktop.expanded)
            click(panel, 180, SkinSurface.note.trim.top + 25)
            guard let week = app.windows.first(where: { $0.title == "周历" && $0.isVisible }) else { fatalError("Lost note toolbar") }
            settle(0.55)
            checkWeekStickers(week, theme: theme, folder: folder)
            click(week, week.contentView!.bounds.width - 40, 26)
            precondition(model.weekSession.request != nil, "Lost week toolbar")
            let request = model.weekSession.request?.id
            enterTitle("界面草稿", in: week)
            theme.snow = 2
            settle()
            precondition(model.weekSession.dirty && model.weekSession.draft?.title == "界面草稿")
            capture(week, name: "xmas-editor", temp: folder)
            week.miniaturize(nil)
            waitForUI { week.isMiniaturized && model.weekSession.minimized && week.childWindows?.isEmpty != false }
            settle()
            precondition(week.isMiniaturized && model.weekSession.minimized && !model.weekSession.clockVisible)
            model.handle(.week)
            waitForUI { !week.isMiniaturized && !model.weekSession.minimized && model.weekSession.clockVisible &&
                week.childWindows?.contains(where: { $0.identifier?.rawValue == "skins.cat" }) == true }
            settle()
            precondition(!week.isMiniaturized && !model.weekSession.minimized)
            precondition(model.weekSession.clockVisible == week.occlusionState.contains(.visible))
            precondition(model.weekSession.request?.id == request && model.weekSession.draft?.title == "界面草稿")
            print("PASS week minimize and restore, clock state and unsaved draft")
            let attachments = week.childWindows ?? []
            let weekFrame = week.frame
            theme.enabled = false
            settle()
            precondition(model.weekSession.request?.id == request && panel.frame.size == initial)
            precondition(week.frame == weekFrame && attachments.allSatisfy { $0.parent == nil && !$0.isVisible })
            theme.enabled = true
            theme.snow = 0
            settle()
            precondition(model.weekSession.request?.id == request && week.frame == weekFrame)
            precondition(model.weekSession.dirty && model.weekSession.draft?.title == "界面草稿")
            _ = sticker("cat", on: week)
            model.weekSession.clear()
            model.handleWeek(.appearance)
            settle()
            let settings = app.windows.first { $0.title == "便签与周历设置" && $0.isVisible }!
            settings.setContentSize(CGSize(width: 580, height: 700))
            settle()
            let skinMenu = model.statusMenu()
            skinMenu.performActionForItem(at: skinMenu.items.firstIndex { $0.representedObject as? String == "skinOptions" }!)
            settle()
            capture(settings, name: "xmas-controls", temp: folder)
            // Exercise each icon and the shared reset control. The fixture
            // uses an isolated preferences domain and a synthetic audio clip.
            let clip = folder.deletingLastPathComponent().appendingPathComponent("tone.wav")
            let tracks = SkinTrack.all
            for track in tracks {
                let saved = theme.music.setCustom(clip, for: track.id)
                precondition(saved)
            }
            settle()
            let step = (settings.contentView!.bounds.width - 48 + 6) / CGFloat(tracks.count)
            for i in [1, 3, 5, 0, 7, 4, 2, 8, 6] {
                click(settings, 21 + (CGFloat(i) + 0.5) * step, 427)
                if i == 1 { capture(settings, name: "xmas-custom", temp: folder) }
                let active = tracks.filter { theme.music.customName($0.id) != nil }
                click(settings, 411, 486)
                let expected = active.filter { $0.id != tracks[i].id }
                precondition(theme.music.customName(tracks[i].id) == nil &&
                             tracks.filter { theme.music.customName($0.id) != nil } == expected,
                             "Wrong custom song reset at sticker \(i)")
                precondition(theme.music.playing == nil && theme.music.errorMessage == nil)
            }
            print("PASS all nine sticker selectors and independent reset buttons without triggering playback")
            settings.close()
            model.handle(.library)
            settle()
            let list = app.windows.first { $0.title == "全部事项" && $0.isVisible }!
            capture(list, name: "xmas-list", temp: folder)
            list.close()
            let restored = week.childWindows ?? []
            week.close()
            settle()
            precondition(week.contentViewController == nil && settings.contentViewController == nil &&
                         list.contentViewController == nil && !model.weekSession.clockVisible)
            precondition(restored.allSatisfy { $0.parent == nil && !$0.isVisible })
            theme.enabled = false
            precondition(model.store.items == original && sample.writes.isEmpty && sample.deletions.isEmpty)
            print("PASS Skin gift, note, expanded note, week editor retained, windows, no calendar writes")
        } else if mode == "write" {
            precondition(model.store.items.isEmpty && model.appearance.background == .cabin)
            model.handleWeek(.displayDays(9))
            precondition(defaults.integer(forKey: "week.displayDays") == 9)
            model.appearance.background = .sanya
            defaults.set(0.56, forKey: "appearance.weekOpacity")
            capture(panel, name: "empty", temp: folder)
            let names = ["提交会议摘要","课题组例会","回复审稿意见","整理参考文献","论文讨论","提交报销单"]
            for (i,title) in names.enumerated() {
                let d = cal.date(byAdding: .day, value: [0,1,1,2,3,5][i], to: today)!
                let due = cal.date(bySettingHour: [23,10,21,16,14,17][i], minute: i == 0 ? 55 : 0, second: 0, of: d)!
                let row = DeadlineItem(title: title, due: due, end: i == 1 || i == 4 ? due.addingTimeInterval(3600) : nil)
                try model.store.save(model.store.items + [row])
            }
            precondition(model.store.items.count == 6)
            model.changeLanguage(.english)
            precondition(panel.title == "Robin")
            print("PASS first launch, stored six sample records in the isolated test location")
        } else if mode == "read" {
            precondition(AppLanguage.current == .english && panel.title == "Robin", "Lost the language between launches")
            model.changeLanguage(.chinese)
            settle()
            print("PASS restored language across launches and switched back to Chinese")
            precondition(model.appearance.background == .sanya, "Lost background between launches")
            let items = model.store.items
            precondition(items.count == 6 && items[0].title == "提交会议摘要" && cal.component(.minute, from: items[0].due) == 55)
            precondition(items[1].end?.timeIntervalSince(items[1].due) == 3600)
            print("PASS second process restored all records including date and time")
            precondition(access.route(for: .work) == .calendar(sample.account.id))
            precondition(sample.writes.isEmpty)
            var birthday = DeadlineItem(title:"妈妈", due:today, end:cal.date(byAdding: .day, value: 1, to: today)!, allDay:true)
            birthday.special = .birthday
            let dinnerOn = cal.date(byAdding: .day, value: 1, to: today)!
            let dinner = cal.date(bySettingHour: 18, minute: 30, second: 0, of: dinnerOn)!
            var outing = DeadlineItem(title: "家庭聚餐", due: dinner, end: dinner.addingTimeInterval(5400))
            outing.area = .life
            try model.store.save(model.store.items + [birthday, outing])
            model.handle(.collapse)
            let a = Agenda(items:model.store.items, expanded:false)
            precondition(a.days[0].items(in: .life).first?.special == .birthday)
            precondition(a.days[0].items(in: .work).count == 1 && a.days[1].items(in: .life) == [outing])
            capture(panel, name: "compact", temp: folder)
            print("panel", panel.frame, "screen",NSScreen.screens[0].visibleFrame, "visible",panel.isVisible)
            click(panel, 180, 25)
            guard let week = app.windows.first(where: { $0.title == "周历" && $0.isVisible }) else {
                fatalError("Week did not open from the desktop note")
            }
            precondition(week.level == .normal && panel.isVisible)
            let rangeHost = week.contentViewController as! NSHostingController<WeekView>
            precondition(rangeHost.rootView.dayCount == 9, "Visible day count lost on restart")
            let friday = cal.date(byAdding: .day, value: 4, to: WeekLayout.monday(containing: today))!
            model.handleWeek(.navigate(friday))
            for count in 5...9 {
                model.handleWeek(.displayDays(count))
                settle(0.08)
                precondition(rangeHost.rootView.dayCount == count && rangeHost.rootView.start == friday)
            }
            model.handleWeek(.displayDays(7))
            model.handleWeek(.navigate(WeekLayout.monday(containing: today)))
            precondition(sample.writes.isEmpty && sample.deletions.isEmpty && model.store.items.count == 8)
            print("PASS day count persists across process restart, preserves start and never writes calendar events")
            capture(week, name: "integrated-week", temp: folder)
            let width = week.contentView!.bounds.width
            let first = 223 + 66 + (width - 223 - 66) / 14
            let x = cal.component(.weekday, from: today) == 2 ? first + (width-289)/7 : first
            click(week, x, 121)
            click(week, x, 121, count: 2)
            precondition(model.weekSession.request?.allDay == true, "Missing all-day inspector")
            capture(week, name: "all-day", temp: folder)
            model.weekSession.clear()
            settle()
            click(week, first, 325)
            precondition(model.weekSession.request == nil, "Single click must not open the editor")
            click(week, first, 325, count: 2)
            guard let edit = model.weekSession.request, let end = edit.end, !edit.allDay,
                  end.timeIntervalSince(edit.start) == 3600, model.weekSession.draft?.syncEnabled == true else {
                fatalError("Double click should prefill a one-hour plan")
            }
            precondition(!app.windows.contains { $0.title == "添加事项" && $0.isVisible })
            capture(week, name: "timed-slot", temp: folder)
            guard let field = week.firstResponder as? NSTextView else { fatalError("Inspector focus") }
            field.insertText("周历试填", replacementRange: NSRange(location: 0, length: 0))
            settle()
            model.handle(.collapse)
            settle()
            precondition(model.weekSession.dirty && model.weekSession.draft?.title == "周历试填")
            let savedDraft = model.weekSession.draft
            model.handleWeek(.displayDays(5))
            model.handleWeek(.navigate(friday))
            settle()
            precondition(model.weekSession.dirty && model.weekSession.draft == savedDraft)
            model.handleWeek(.displayDays(7))
            model.handleWeek(.navigate(WeekLayout.monday(containing: today)))
            settle()
            precondition(sample.writes.isEmpty && model.store.items.count == 8)
            guard let draft = model.weekSession.draft, draft.syncEnabled, draft.targetID == sample.account.id
            else { fatalError("Expected the explicitly configured destination") }
            click(week, width - 60, week.contentView!.bounds.height - 31)
            settle()
            precondition(model.store.items.last?.title == "周历试填" && model.weekSession.request == nil)
            let local = model.store.items.last!
            precondition(local.linked && sample.writes.count == 1 && local.calendarLink?.calendarID == sample.account.id)
            model.handleWeek(.edit(local))
            settle()
            precondition(model.weekSession.request?.item == local)
            model.handleWeek(.delete(local))
            settle()
            precondition(model.weekSession.request == nil && model.store.items.count == 8)
            precondition(sample.events.isEmpty && sample.deletions.count == 1)
            sample.writes.removeAll()
            sample.deletions.removeAll()
            model.handleWeek(.appearance)
            settle()
            let settings = app.windows.first { $0.title == "便签与周历设置" && $0.isVisible }!
            precondition(week.isOpaque && week.titlebarAppearsTransparent && week.alphaValue == 1)
            settle(0.6)
            capture(settings, name: "background-picker", temp: folder)
            for (i, photo) in WeekBackground.photos.enumerated() {
                click(settings, 85 + CGFloat(i % 4)*137, 140 + CGFloat(i / 4)*106)
                precondition(model.appearance.background == photo, "Background tile " + photo.id)
                settle(0.55)
            }
            click(settings, 515, 78)
            precondition(model.appearance.background == .solid)
            click(settings, 495, 350)
            precondition(model.appearance.background == .cabin)
            precondition(model.store.items.count == 8 && sample.writes.isEmpty)
            print("PASS 12 selectable thumbnails, solid color and reselect cabin without calendar writes")
            model.appearance.noteOpacity = 0.73
            precondition(abs(panel.alphaValue - 0.73) < 0.01 && week.alphaValue == 1)
            precondition(settings.alphaValue == 1)
            capture(settings, name: "appearance", temp: folder)
            openCalendars()
            capture(settings, name: "sources", temp: folder)
            settings.close()
            week.close()
            settle()
            model.handle(.week)
            settle()
            let reopenedWeek = app.windows.first { $0.title == "周历" && $0.isVisible }!
            precondition(reopenedWeek.alphaValue == 1 && model.appearance.background == .cabin)
            model.appearance.noteOpacity = 1
            precondition(panel.alphaValue == 1 && reopenedWeek.alphaValue == 1)
            reopenedWeek.close()
            settle()
            precondition(panel.isVisible && sample.writes.isEmpty)
            print("PASS single and double click, all-day and timed inline edits, refresh retention, save, delete, opacity and reopen")
            click(panel, 124, 25)
            print("EXPANDED VIA CLICK", model.desktop.expanded)
            precondition(model.desktop.expanded)
            print("expanded frame", panel.frame, model.desktop.window.frame)
            capture(panel, name: "detail", temp: folder)
            click(panel, 94, 25)
            print("COLLAPSED VIA CLICK", !model.desktop.expanded)
            precondition(!model.desktop.expanded)
            model.handle(.hide)
            settle()
            print("Same window?",panel === model.desktop.window,"Visibility",panel.isVisible, "expected false")
            precondition(!panel.isVisible)
            model.handle(.collapse)
            precondition(panel.isVisible)
            let previous = panel.frame
            model.handle(.drag(CGPoint(x: previous.minX-30, y: previous.minY-30)))
            precondition(panel.frame == previous)
            model.handle(.lock)
            model.handle(.drag(CGPoint(x: previous.minX-30, y: previous.minY-30)))
            model.handle(.dropped)
            precondition(!model.desktop.unlocked && panel.frame != previous)
            let moved = panel.frame
            model.handle(.expand)
            model.handle(.collapse)
            precondition(panel.frame == moved)
            print("PASS hide/restore, lock, drag, restore compact position")
            model.handle(.library)
            if let w = app.windows.first(where: { $0.title == "全部事项" }) {
                capture(w, name: "library", temp: folder)
                w.close()
            }
            model.remove(birthday, fromEditor:false)
            model.remove(outing, fromEditor:false)
            model.handle(.edit(items[0]))
            if let w = app.windows.first(where: { $0.title == "编辑事项" }) {
                capture(w, name: "form", temp: folder)
                w.close()
            }
            model.toggle(items[1])
            precondition(model.store.items[1].completedAt != nil)
            model.toggle(items[1])
            print("PASS completed and restored")
            func newInspector(on day: Date, area: ItemArea) -> NSWindow {
                settle()
                let weeks = app.windows.filter { $0.title == "周历" && $0.isVisible }
                precondition(weeks.count == 1)
                precondition(!app.windows.contains { $0.title == "添加事项" && $0.isVisible })
                let window = weeks[0]
                guard let host = window.contentViewController as? NSHostingController<WeekView>,
                      let request = model.weekSession.request, request.item == nil,
                      let draft = model.weekSession.draft else { fatalError("Missing new-item inspector") }
                precondition(host.rootView.start == WeekLayout.monday(containing: day))
                precondition(cal.isDate(draft.due, inSameDayAs: day) && draft.area == area)
                precondition(draft.title.isEmpty && draft.end == nil && draft.syncEnabled)
                return window
            }
            func saveInspector(_ window: NSWindow) {
                let size = window.contentView!.bounds.size
                click(window, size.width - 60, size.height - 31)
                settle()
                precondition(window.isVisible && model.weekSession.request == nil)
            }
            click(panel, panel.frame.width - 101, 25)
            let editor = newInspector(on: today, area: .work)
            let right = editor.contentView!.bounds.width
            enterTitle("测试中文录入", in: editor)
            capture(editor, name:"add", temp:folder)
            sample.writeError = .failed
            let dismissFailure = Timer(timeInterval: 0.04, repeats: true) { timer in
                MainActor.assumeIsolated {
                    if NSApp.modalWindow != nil {
                        timer.invalidate()
                        NSApp.stopModal(withCode: .alertFirstButtonReturn)
                    }
                }
            }
            RunLoop.main.add(dismissFailure, forMode: .modalPanel)
            let failedDraft = model.weekSession.draft!
            model.handleWeek(.save(model.weekSession.request!, failedDraft))
            precondition(model.weekSession.busy && !model.store.items.contains(failedDraft))
            settle(0.55)
            precondition(!dismissFailure.isValid && !model.weekSession.busy && model.weekSession.draft == failedDraft)
            precondition(model.store.items.count == 6 && sample.writes.isEmpty && sample.events.isEmpty)
            sample.writeError = nil
            saveInspector(editor)
            precondition(sample.writes.count == 1 && sample.events.count == 1)
            precondition(model.store.items.count == 7, "Adding from real editor failed")
            let inserted = model.store.items.last!
            let reopened = try DeadlineStore(directory: folder.appendingPathComponent("TestData"))
            precondition(reopened.items.contains(inserted) && inserted.title == "测试中文录入" && inserted.end == nil)
            model.remove(inserted, fromEditor: false)
            settle()
            precondition(inserted.linked && sample.events.isEmpty && sample.deletions.count == 1)
            sample.writes.removeAll()
            sample.deletions.removeAll()
            print("PASS failed submission keeps draft, retry saves one linked DDL, ignores legacy opt-out")
            let past = DeadlineItem(title: "昨日事项", due: today.addingTimeInterval(-60))
            let future = DeadlineItem(title: "未来事项", due: cal.date(byAdding: .day, value: 12, to: today)!)
            let summary = Agenda(items: [past, future], expanded: false)
            precondition(summary.overdue == 1 && summary.footer == "1 项已过期")
            let next = Agenda(items: [future], expanded: true)
            precondition(next.days.flatMap(\.rows).isEmpty && next.footer == nil)
            print("PASS overdue and future dates")
            model.handle(.addIn(future.due, .life))
            let nextWeek = newInspector(on: future.due, area: .life)
            precondition(nextWeek === editor)
            click(nextWeek, right - 30, 27)
            precondition(model.weekSession.request == nil && model.store.items.count == 6 && sample.writes.isEmpty)
            print("PASS note reused week, followed date and life column across weeks, cancellation wrote nothing")
            model.handle(.library)
            settle()
            let list = app.windows.first { $0.title == "全部事项" && $0.isVisible }!
            click(list, list.contentView!.bounds.width - 63, 29)
            let viaList = newInspector(on: today, area: .work)
            precondition(viaList === editor && !list.isVisible)
            let activeID = model.weekSession.request?.id
            model.weekSession.busy = true
            model.handle(.addIn(future.due, .life))
            precondition(model.weekSession.request?.id == activeID)
            precondition((editor.contentViewController as? NSHostingController<WeekView>)?.rootView.start == WeekLayout.monday(containing: today))
            model.weekSession.busy = false
            click(viaList, right - 30, 27)
            list.close()
            print("PASS library shortcut and busy draft guard")
            // Generic '+' follows title rules, an explicit column wins even
            // for a conflicting title, and neither preview publishes a change.
            model.handle(.add(today))
            let autoWindow = newInspector(on: today, area: .work)
            enterTitle("Jazz 舞蹈课", in: autoWindow)
            click(autoWindow, right - 251, 144)
            precondition(model.weekSession.draft?.area == .life && model.weekSession.draft?.manualArea == nil)
            capture(autoWindow, name: "auto-area", temp: folder)
            model.weekSession.clear()
            settle()
            model.handle(.add(today))
            let symbolWindow = newInspector(on: today, area: .work)
            enterTitle("❤️", in: symbolWindow)
            click(symbolWindow, right - 251, 144)
            precondition(model.weekSession.draft?.displaySpecial == .anniversary &&
                         model.weekSession.draft?.special == nil && model.weekSession.draft?.isPlan == true)
            capture(symbolWindow, name: "emoji-marker", temp: folder)
            model.weekSession.clear()
            settle()
            model.handle(.addIn(today, .work))
            let chosenWindow = newInspector(on: today, area: .work)
            enterTitle("Jazz 舞蹈课", in: chosenWindow)
            precondition(model.weekSession.draft?.manualArea == .work && model.weekSession.draft?.area == .work)
            model.weekSession.clear()
            settle()
            precondition(sample.writes.isEmpty)
            print("PASS new draft suggests life and preserves explicit work override")
            click(panel, panel.frame.width - 101, 25)
            let planning = newInspector(on: today, area: .work)
            precondition(planning === editor)
            enterTitle("周会讨论", in: planning)
            click(planning, right - 251, 144)
            capture(planning, name:"plan", temp:folder)
            saveInspector(planning)
            guard let plan = model.store.items.last, plan.title == "周会讨论", let end = plan.end else {
                fatalError("Expected plan from real editor")
            }
            precondition(end.timeIntervalSince(plan.due) == 3600)
            precondition(plan.linked && plan.syncEnabled && sample.writes.count == 1)
            var override = plan
            override.area = .life
            override.allDay = false
            precondition(model.save(override) && model.store.items.last?.area == .life)
            precondition(model.store.items.last?.allDay == plan.allDay)
            override.manualArea = nil
            precondition(model.save(override) && model.store.items.last?.area == .work)
            precondition(model.save(plan))
            precondition(sample.writes.count == 1 && sample.events.count == 1)
            print("PASS linked local classification and automatic reset produce zero calendar writes")
            var correction = plan
            correction.title = "改期讨论"
            model.save(correction)
            settle()
            precondition(sample.writes.count == 2 && sample.events.count == 1 && sample.events[0].title == correction.title)
            precondition(CalendarMerge.visible(local: model.store.items, remote: access.items).count == 7)
            let old = sample.events[0]
            sample.events[0] = CalendarOccurrence(calendar: old.calendar, uid: old.uid, occurrence: nil,
                title: "日历修改", start: old.start.addingTimeInterval(1800), end: old.end.addingTimeInterval(1800),
                allDay: false, cancelled:false, declined:false, organizedByMe:true, eventID:old.eventID, externalID:old.externalID)
            access.reload()
            settle()
            precondition(model.store.items.last?.title == "日历修改" && sample.writes.count == 2)
            let changedPlan = model.store.items.last!
            precondition(sample.deletions.isEmpty && changedPlan.deleteMessage(in: access.choices).contains(sample.account.title))
            precondition(!items[0].deleteMessage(in: access.choices).contains("Google"))
            model.handleWeek(.edit(changedPlan))
            settle()
            // Close only this test process's simulated failure alert. For a
            // missing original the first button explicitly retains the row.
            for failure in [CalendarDeleteError.failed, .missing] {
                sample.deleteError = failure
                let dismiss = Timer(timeInterval: 0.04, repeats: true) { timer in
                    MainActor.assumeIsolated {
                        if NSApp.modalWindow != nil {
                            timer.invalidate()
                            NSApp.stopModal(withCode: .alertFirstButtonReturn)
                        }
                    }
                }
                RunLoop.main.add(dismiss, forMode: .modalPanel)
                model.handleWeek(.delete(changedPlan))
                settle(0.45)
                precondition(!dismiss.isValid && model.store.items.contains(changedPlan))
                precondition(model.weekSession.request?.item == changedPlan && !model.weekSession.busy)
                precondition(sample.deletions.isEmpty && sample.events.count == 1)
                let onDisk = try DeadlineStore(directory: folder.appendingPathComponent("TestData"))
                precondition(onDisk.items.contains(changedPlan))
            }
            sample.deleteError = nil
            print("PASS failed and missing calendar deletion retain the local row and open editor")
            model.handleWeek(.delete(changedPlan))
            precondition(model.weekSession.busy && model.store.items.contains(changedPlan))
            model.handleWeek(.delete(changedPlan))
            precondition(sample.deletions.count == 1 && model.applicationShouldTerminate(app) == .terminateCancel)
            settle()
            precondition(model.weekSession.request == nil && !model.weekSession.busy && sample.events.isEmpty)
            precondition(!model.store.items.contains(changedPlan) && access.items.isEmpty)
            print("PASS explicit calendar save, update-in-place, inbound edit, one confirmed linked deletion")
            click(panel, panel.frame.width - 23, 56) // Life column's plus button
            let annual = newInspector(on: today, area: .life)
            precondition(annual === editor)
            enterTitle("示例丙", in: annual)
            click(annual, right - 120, 144)
            capture(annual, name:"birthday", temp:folder)
            saveInspector(annual)
            guard let added = model.store.items.last, added.special == .birthday, added.area == .life,
                added.linked, sample.writes.count == 3 else { fatalError("birthday failed") }
            precondition(added.deleteQuestion.contains("整个") && added.deleteMessage(in: access.choices).contains("生日系列"))
            model.remove(added, fromEditor:false)
            settle()
            precondition(model.store.items.count == 6 && sample.events.isEmpty && sample.deletions.count == 2)
            print("PASS yearly birthday from life editor")
            print("PASS add plan from native UI and save interval")
            // A regular imported event must be updated in place, without a
            // local duplicate. Start with two independent events from Google.
            sample.events = ["日历修改", "另一个日程"].map { title in
                let key = UUID().uuidString
                return CalendarOccurrence(calendar: sample.account, uid: key, occurrence: nil, title: title,
                    start: old.start, end: old.end, allDay: false, cancelled: false, declined: false,
                    organizedByMe: true, eventID: key, externalID: key)
            }
            access.reload()
            settle()
            let imported = access.items.first { $0.title == "日历修改" }!
            model.remove(imported, fromEditor: false)
            precondition(sample.deletions.count == 2 && sample.events.count == 2)
            model.handle(.week)
            settle()
            let inline = app.windows.first { $0.title == "周历" && $0.isVisible }!
            model.handleWeek(.edit(imported))
            settle()
            precondition(model.weekSession.request?.calendarEditable == true)
            let bounds = inline.contentView!.bounds
            click(inline, bounds.width - 88, 92)
            guard let title = inline.firstResponder as? NSTextView else { fatalError("Edit Google event") }
            title.selectAll(nil)
            title.insertText("右栏改名", replacementRange: title.selectedRange())
            settle()
            precondition(model.weekSession.draft?.title == "右栏改名" && sample.writes.count == 3)
            click(inline, bounds.width - 60, bounds.height - 31)
            settle()
            precondition(model.weekSession.request == nil && sample.writes.count == 4)
            precondition(sample.events.count == 2 && model.store.items.count == 6)
            precondition(access.items.first { $0.id == imported.id }?.title == "右栏改名")
            let remote = access.items.first { $0.id == imported.id }!
            let move = WeekDrag.adjusted(remote, kind: .move, days: 2, steps: -1)!
            model.handleWeek(.reschedule(remote, move))
            settle()
            let movedEvent = access.items.first { $0.id == imported.id }!
            precondition(movedEvent.due == move.due && movedEvent.end == move.end)
            precondition(sample.writes.count == 5 && sample.events.count == 2 && model.store.items.count == 6)
            let longer = WeekDrag.adjusted(movedEvent, kind: .end, days: 0, steps: 2)!
            model.handleWeek(.reschedule(movedEvent, longer))
            settle()
            let resized = access.items.first { $0.id == imported.id }!
            precondition(sample.writes.count == 6 && resized.due == movedEvent.due && resized.end == longer.end)
            model.handleWeek(.reschedule(remote, move)) // stale event
            model.handleWeek(.reschedule(resized, resized)) // no motion
            model.weekSession.dirty = true
            model.handleWeek(.reschedule(resized, movedEvent))
            model.weekSession.dirty = false
            settle()
            precondition(sample.writes.count == 6 && sample.events.count == 2)
            var linked = DeadlineItem(title: "同步的行程", due: dinner, end: dinner.addingTimeInterval(3600))
            linked.syncEnabled = true
            linked.targetID = sample.account.id
            linked.area = .life
            model.save(linked)
            settle()
            let beforeResize = model.store.items.last!
            let change = WeekDrag.adjusted(beforeResize, kind: .start, days: 0, steps: -2)!
            model.handleWeek(.reschedule(beforeResize, change))
            settle()
            let updated = model.store.items.last!
            precondition(updated.id == linked.id && updated.area == .life && updated.syncEnabled)
            precondition(updated.calendarLink?.eventID == beforeResize.calendarLink?.eventID)
            precondition(updated.due == change.due && updated.end == beforeResize.end && updated.syncIssue == nil)
            precondition(sample.writes.count == 8 && sample.events.count == 3)
            precondition(sample.events.last?.start == updated.due && sample.events.last?.end == updated.end)
            // Enable the two new calendars while a life plan is linked to the original main calendar.
            let oldRows = model.store.items
            let oldEvents = sample.events.map { $0.uid }
            sample.hasCategoryCalendars = true
            access.reload()
            settle(0.45)
            precondition(access.route(for: .work) == .calendar(sample.account.id))
            precondition(access.setRoute(.calendar(sample.work.id), for: .work))
            precondition(access.setRoute(.calendar(sample.life.id), for: .life))
            access.setSelected([sample.account.id, sample.work.id, sample.life.id])
            settle()
            precondition(access.route(for: .life) == .calendar(sample.life.id))
            precondition(oldRows == model.store.items && oldEvents == sample.events.map { $0.uid })
            model.handleWeek(.edit(updated))
            settle()
            precondition(model.weekSession.draft?.targetID == sample.account.id)
            precondition(model.weekSession.draft?.area == .life && !model.weekSession.dirty)
            model.weekSession.clear()
            settle()
            precondition(sample.writes.count == 8)
            print("PASS selected calendars across accounts without changing existing links, records or calendar events")
            model.remove(updated, fromEditor: false)
            settle()
            precondition(sample.deletions.last == updated.calendarLink && sample.events.count == 2)
            precondition(sample.deletions.last?.calendarID == sample.account.id && !model.store.items.contains(updated))
            let localOnly = model.store.items[0]
            let localMove = WeekDrag.adjusted(localOnly, kind: .move, days: 1, steps: -4)!
            model.handleWeek(.reschedule(localOnly, localMove))
            settle()
            let disk = try DeadlineStore(directory: folder.appendingPathComponent("TestData"))
            precondition(disk.items[0] == localMove && disk.items[0].isLocal && sample.writes.count == 8)
            print("PASS reschedule and resize, imported identity, local drag without upload, stale and dirty handling")
            inline.close()
            print("PASS inspector updates one imported mock event in place")
            let date = cal.date(from:DateComponents(year:2027,month:2,day:4,hour:10))!
            let interval = DeadlineItem(title: "跨日行程", due:date, end:date.addingTimeInterval(36*3600))
            let flag = DeadlineItem(title:"交报告", due:date.addingTimeInterval(40*3600))
            let external = DeadlineItem(title:"线上讨论会",due:date.addingTimeInterval(7200),end:date.addingTimeInterval(10800),source:"测试日历")
            let festive = Agenda(items:[interval,flag,external],now:date,expanded:true)
            model.desktop.show(festive, action:{_ in})
            capture(panel, name:"holidays", temp:folder)
            model.desktop.show(Agenda(items:[interval,flag,external],now:date,expanded:false),action:{_ in})
            capture(panel,name:"holiday_short",temp:folder)
            precondition(festive.days[0].rows.count == 2 && festive.days[1].rows == [interval] && festive.days[2].rows == [flag])
            let midnight = cal.startOfDay(for:date.addingTimeInterval(86400))
            let fullDay = DeadlineItem(title:"全天",due:today, end:midnight, allDay:true)
            let mixed = Agenda(items:[fullDay],now:date,expanded:true)
            precondition(mixed.days[0].rows == [fullDay] && mixed.days[1].rows.isEmpty)
            model.toggle(external)
            model.save(external)
            precondition(model.store.items.count == 6)
            print("PASS spanning days, midnight exclusion and read-only external items")

            // All following writes use the in-memory calendars above.
            model.handle(.add(today))
            let routed = newInspector(on: today, area: .work)
            let edge = routed.contentView!.bounds.width
            precondition(model.weekSession.draft?.targetID == sample.work.id && !model.weekSession.dirty)
            enterTitle("羽毛球训练", in: routed)
            click(routed, edge - 251, 144)
            guard let preview = model.weekSession.draft, preview.area == .life, preview.manualArea == nil,
                  preview.targetID == sample.life.id, preview.isPlan else {
                fatalError("New plan must follow the inferred life category")
            }
            capture(routed, name: "route-life", temp: folder)
            saveInspector(routed)
            let savedRows = try DeadlineStore(directory: folder.appendingPathComponent("TestData")).items
            guard let saved = savedRows.last, saved.id == preview.id,
                  saved.targetID == sample.life.id, saved.calendarLink?.calendarID == sample.life.id,
                  saved.title == preview.title, saved.due == preview.due, saved.end == preview.end,
                  saved.syncEnabled, saved.syncIssue == nil else { fatalError("Routed plan not saved correctly") }
            precondition(sample.writes.count == 9 && sample.writes.last?.targetID == sample.life.id)
            precondition(sample.events.last?.calendar == sample.life && sample.events.last?.uid == saved.calendarLink?.eventID)

            model.handle(.addIn(today, .work))
            let manual = newInspector(on: today, area: .work)
            enterTitle("羽毛球训练", in: manual)
            precondition(model.weekSession.draft?.manualArea == .work && model.weekSession.draft?.targetID == sample.work.id)
            click(manual, edge - 120, 144)
            precondition(model.weekSession.draft?.special == .birthday && model.weekSession.draft?.targetID == sample.life.id)
            click(manual, edge - 54, 144)
            precondition(model.weekSession.draft?.special == .anniversary && model.weekSession.draft?.targetID == sample.life.id)
            click(manual, edge - 186, 144)
            precondition(model.weekSession.draft?.isPlan == false && model.weekSession.draft?.targetID == sample.work.id)
            saveInspector(manual)
            precondition(sample.writes.count == 10 && sample.events.last?.calendar == sample.work)
            precondition(model.store.items.last?.calendarLink?.calendarID == sample.work.id)
            precondition(sample.events.last?.title == "【DDL】羽毛球训练")
            print("PASS routed title, plan, explicit category, birthday, anniversary and work deadline")

            model.handle(.addIn(today, .life))
            let disabled = newInspector(on: today, area: .life)
            enterTitle("组会", in: disabled)
            precondition(model.weekSession.draft?.targetID == sample.life.id)
            access.setSelected(access.selected.subtracting([sample.life.id]))
            settle(0.35)
            precondition(access.destination(for: model.weekSession.draft!, replacing: nil) == .calendar(sample.life.id))
            sample.lifeAvailable = false
            access.reload()
            settle()
            precondition(model.weekSession.draft?.syncEnabled == true && model.weekSession.draft?.targetID == sample.life.id)
            precondition(access.destination(for: model.weekSession.draft!, replacing: nil) == .unavailable)
            click(disabled, edge - 60, disabled.contentView!.bounds.height - 31)
            precondition(model.weekSession.request != nil && sample.writes.count == 10)
            precondition(!model.store.items.contains(where: { $0.id == model.weekSession.draft?.id }))
            precondition(sample.writes.count == 10)
            sample.lifeAvailable = true
            access.reload()
            settle(0.35)
            precondition(access.route(for: .life) == .calendar(sample.life.id))
            precondition(model.weekSession.draft?.targetID == sample.life.id)
            model.weekSession.clear()
            settle()
            openCalendars()
            settle()
            let routingSettings = app.windows.first { $0.title == "便签与周历设置" && $0.isVisible }!
            capture(routingSettings, name: "route-settings", temp: folder)
            routingSettings.close()
            routed.close()
            print("PASS unavailable route blocks both local and wrong calendar writes, destination recovers")

            model.handle(.add(today))
            let phrase = newInspector(on: today, area: .work)
            enterTitle("明晚七点半打羽毛球，两个小时", in: phrase, recognize: true)
            let sport = model.weekSession.draft!
            precondition(sport.title == "打羽毛球" && sport.targetID == sample.life.id)
            precondition(cal.component(.hour, from: sport.due) == 19 && sport.end?.timeIntervalSince(sport.due) == 7200)
            capture(phrase, name: "quick-entry", temp: folder)
            model.weekSession.clear()
            settle()
            model.handle(.add(today))
            let partial = newInspector(on: today, area: .work)
            enterTitle("明天下午和老师开组会", in: partial, recognize: true)
            click(partial, edge - 60, partial.contentView!.bounds.height - 31)
            precondition(model.weekSession.request != nil && sample.writes.count == 10)
            model.weekSession.clear()
            settle()
            model.handle(.add(today))
            let notice = newInspector(on: today, area: .work)
            enterTitle("""
                【学术讲座通知】
                报告题目：城市规划与交通设计
                报告时间：下周二 14:30–16:00
                报告人：示例教授
                地点：示例楼 B001
                #腾讯会议：000-000-001
                https://meeting.tencent.com/dm/ExampleOnly
                """, in: notice, recognize: true)
            capture(notice, name: "meeting-notice", temp: folder)
            let talk = model.weekSession.draft!
            precondition(talk.title == "城市规划与交通设计" && talk.targetID == sample.work.id)
            precondition(talk.meeting?.meetingID == "000000001" && talk.meeting?.location == "示例楼 B001")
            precondition(talk.end?.timeIntervalSince(talk.due) == 5400 && talk.shareMeeting == true)
            precondition((notice.contentViewController as? NSHostingController<WeekView>)?.rootView.start == WeekLayout.monday(containing: talk.due))
            precondition(sample.writes.count == 10 && !model.store.items.contains(where: { $0.id == talk.id }))
            notice.makeKeyAndOrderFront(nil)
            waitForUI { notice.isKeyWindow }
            click(notice, notice.contentView!.bounds.width - 155, 128)
            waitForUI { (notice.firstResponder as? NSTextView)?.string == talk.title }
            guard let field = notice.firstResponder as? NSTextView, field.string == talk.title
            else { fatalError("Editable recognized title expected, key \(notice.isKeyWindow), responder \(String(describing: notice.firstResponder?.className))") }
            field.insertText("城市规划专题报告", replacementRange: NSRange(location: 0, length: (field.string as NSString).length))
            settle(0.55)
            precondition(model.weekSession.draft?.title == "城市规划专题报告" && model.weekSession.draft?.meeting == talk.meeting)
            precondition(sample.writes.count == 10)
            saveInspector(notice)
            let stored = try DeadlineStore(directory: folder.appendingPathComponent("TestData")).items.last!
            precondition(stored.id == talk.id && stored.title == "城市规划专题报告" && stored.meeting == talk.meeting && sample.writes.count == 11)
            precondition(CalendarDraft(sample.writes.last!).notes?.contains("000000001") == true &&
                         CalendarDraft(sample.writes.last!).location == "示例楼 B001")
            model.handleWeek(.edit(stored))
            settle()
            capture(notice, name: "meeting-saved", temp: folder)
            model.weekSession.clear()
            settle()
            model.handle(.add(today))
            let zoom = newInspector(on: today, area: .work)
            enterTitle("""
                Topic: Reading Group
                Time: 明天 15:00–16:30
                Join Zoom Meeting
                https://zoom.us/j/000000002?pwd=Example
                Meeting ID: 000 000 002
                Passcode: sample-only
                """, in: zoom, recognize: true)
            let online = model.weekSession.draft!
            precondition(online.meeting?.meetingID == "000000002" && online.meeting?.platform == "Zoom" && online.shareMeeting == true)
            capture(zoom, name: "zoom-notice", temp: folder)
            precondition(model.weekSession.draft?.shareMeeting == true && sample.writes.count == 11)
            saveInspector(zoom)
            let shared = CalendarDraft(sample.writes.last!)
            precondition(shared.notes?.contains("000000002") == true && shared.notes?.contains("pwd=Example") == true)
            precondition(shared.notes?.contains("sample-only") == false && sample.writes.count == 12)
            precondition(MeetingDetails(platform: "腾讯会议", meetingURL: "https://zoom.us/j/000000002").issue != nil)
            precondition(MeetingDetails(meetingID: "000000001", meetingURL: "https://zoom.us/j/000000002").issue != nil)
            notice.close()
            settle()
            let last = model.store.items.last!
            precondition(last.linked && last.targetID == sample.work.id)
            model.handle(.edit(last))
            settle()
            let standalone = app.windows.first { $0.isVisible && $0.title == "编辑事项" }!
            model.remove(last, fromEditor: true)
            settle()
            precondition(!standalone.isVisible && sample.deletions.last == last.calendarLink)
            let reopenedAfterDelete = try DeadlineStore(directory: folder.appendingPathComponent("TestData"))
            precondition(!reopenedAfterDelete.items.contains(last) && reopenedAfterDelete.items.contains(stored))
            precondition(sample.deletions.count == 4 && sample.writes.count == 12)
            print("PASS library, week, editor and annual deletions, unchanged original calendar, disk and cache")
            print("PASS natural draft, review gate, week navigation, local meeting details and save-only simulated sync")

            // Losing permission while typing must leave the linked draft in
            // place. Check the action handler too, beyond the disabled button.
            let beforeRevocation = model.store.items
            model.handle(.week)
            model.handleWeek(.edit(stored))
            settle()
            let active = app.windows.first { $0.title == "周历" && $0.isVisible }!
            click(active, active.contentView!.bounds.width - 88, 92)
            guard let name = active.firstResponder as? NSTextView else { fatalError("Missing linked title") }
            name.selectAll(nil)
            name.insertText("保留这份草稿", replacementRange: name.selectedRange())
            settle()
            let request = model.weekSession.request!
            let draftBeforeLoss = model.weekSession.draft!
            precondition(draftBeforeLoss.title == "保留这份草稿" && draftBeforeLoss.origin == .linked)
            sample.authorization = .denied
            access.reload()
            settle()
            precondition(!access.localOnly && access.targets.isEmpty && !access.canDeleteStored(stored))
            click(active, active.contentView!.bounds.width - 60, active.contentView!.bounds.height - 31)
            model.handleWeek(.save(request, draftBeforeLoss))
            model.handleWeek(.delete(stored))
            precondition(model.weekSession.request?.id == request.id && model.weekSession.draft == draftBeforeLoss)
            precondition(model.weekSession.dirty && model.weekSession.deletions.isEmpty)
            precondition(model.store.items == beforeRevocation && sample.writes.count == 12 && sample.deletions.count == 4)
            model.weekSession.clear()
            active.close()
            print("PASS revocation during an edit preserves the draft and original link without a local copy or queued deletion")
        }
        panel.orderOut(nil)
        print("DONE")
        withExtendedLifetime(model) {}
    }
}
