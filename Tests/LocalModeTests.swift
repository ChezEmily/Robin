// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import SwiftUI

// This pair runs the real editor and data store in two separate processes.
// The test owns its windows, temporary directory and preferences domain.
extension DesktopTests {
    static func checkLocalMode(_ model: MemoApp, access: CalendarAccess, defaults: UserDefaults,
                               folder: URL, restoring: Bool) throws {
        let session = model.weekSession
        let queue = session.deletions
        let expected = folder.appendingPathComponent("expected.json")
        let note = model.desktop.window
        precondition(access.localOnly && access.selected.isEmpty && access.targets.isEmpty)
        precondition(model.statusMenu().items.allSatisfy { $0.representedObject as? String != "reload" })
        if restoring {
            let rows = try JSONDecoder().decode([DeadlineItem].self, from: Data(contentsOf: expected))
            precondition(model.store.items == rows && rows.count == 2 && rows.allSatisfy(\.isLocal))
            precondition(rows[0].completedAt != nil && !rows[0].isPlan && rows[1].isPlan)
            precondition(AppLanguage.current == .english)
            precondition(ItemArea.work.displayName == "Studio A" && ItemArea.life.displayName == "闲暇")
            precondition(WeekInk.areaColor(.work) == ColumnColor.lavender.ink(.dark))
            precondition(WeekInk.areaColor(.life) == ColumnColor.lemon.ink(.dark))
            model.handleWeek(.settings)
            settle()
            let settings = NSApp.windows.first { $0.title == "Notes & Week Settings" && $0.isVisible }!
            click(settings, 515, 169)
            precondition(ItemArea.work.displayName == "Work" && WeekInk.areaColor(.work) == WeekInk.blue)
            model.changeLanguage(.chinese)
            settle()
            precondition(ItemArea.work.displayName == "工作" && ItemArea.life.displayName == "闲暇")
            click(settings, 510, 255)
            precondition(ItemArea.life.displayName == "生活" && WeekInk.areaColor(.life) == WeekInk.green)
            settings.close()
            precondition(model.store.items == rows && queue.isEmpty)
            print("PASS offline restart preserves IDs, exact times, completion, deletion, columns and language-specific resets")
            return
        }
        precondition(model.store.items.isEmpty && AppLanguage.current == .system && queue.delay == .seconds(10))
        model.changeLanguage(.chinese)
        let calendar = Agenda.calendar
        let today = calendar.startOfDay(for: Date())
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)!
        let ten = calendar.date(bySettingHour: 10, minute: 0, second: 0, of: tomorrow)!
        model.handle(.addIn(tomorrow, .work))
        settle(0.4)
        let week = NSApp.windows.first { $0.title == "周历" && $0.isVisible }!
        let host = week.contentViewController as! NSHostingController<WeekView>
        precondition(host.rootView.access.localOnly)
        func type(_ title: String, in window: NSWindow) {
            waitForUI { window.isKeyWindow && window.firstResponder is NSTextView }
            guard let field = window.firstResponder as? NSTextView else { fatalError("Expected title field") }
            field.selectAll(nil)
            field.insertText(title, replacementRange: field.selectedRange())
            settle(0.2)
        }
        func save() -> DeadlineItem {
            guard let row = session.draft, row.isLocal, !row.title.isEmpty else { fatalError("Expected local draft") }
            let size = week.contentView!.bounds.size
            click(week, size.width - 60, size.height - 31)
            waitForUI { session.request == nil }
            guard session.request == nil && model.store.items.contains(row) && host.rootView.items.contains(row) else {
                capture(week, name: "save-failure", temp: folder)
                fatalError("Save failed for \(row.title), key=\(week.isKeyWindow) open=\(session.request != nil) dirty=\(session.dirty) rows=\(model.store.items.count)")
            }
            return row
        }

        type("提交草稿", in: week)
        let draft = session.draft!
        let request = session.request!.id
        model.handleWeek(.settings)
        settle()
        let settings = NSApp.windows.first { $0.isVisible && $0.title == "便签与周历设置" }!
        click(settings, 105, 191)
        type("Studio A", in: settings)
        click(settings, 367, 191)
        click(settings, 105, 293)
        type("闲暇", in: settings)
        click(settings, 400, 293)
        precondition(ItemArea.work.displayName == "Studio A" && ItemArea.life.displayName == "闲暇")
        precondition(ColumnPreferences.color(for: .work) == .lavender && ColumnPreferences.color(for: .life) == .lemon)
        capture(settings, name: "columns-zh", temp: folder)
        model.changeLanguage(.english)
        capture(settings, name: "columns-en", temp: folder)
        settings.close()
        week.makeKeyAndOrderFront(nil)
        settle()
        precondition(session.request?.id == request && session.draft == draft && session.dirty)
        precondition(draft.manualArea == .work && draft.area.displayName == "Studio A")
        precondition(model.store.items.isEmpty && WeekInk.accent(draft) == ColumnColor.lavender.ink(.dark))
        capture(week, name: "local-draft-en", temp: folder)
        let deadline = save()
        precondition(!deadline.isPlan && WeekInk.showsDeadlineFlag(deadline))
        model.handle(.edit(deadline))
        settle()
        let editor = NSApp.windows.first { $0.isVisible && $0.title == "Edit Item" }!
        type("Send proposal", in: editor)
        capture(editor, name: "local-editor", temp: folder)
        let size = editor.contentView!.bounds.size
        click(editor, size.width - 53, size.height - 29)
        waitForUI { !editor.isVisible }
        var renamed = deadline
        renamed.title = "Send proposal"
        precondition(!editor.isVisible && model.store.items == [renamed])
        model.changeLanguage(.chinese)
        week.makeKeyAndOrderFront(nil)
        model.handleWeek(.navigate(today))
        model.handleWeek(.add(ten, ten.addingTimeInterval(3600), false, .life))
        settle()
        type("散步", in: week)
        let plan = save()
        precondition(plan.area == .life && plan.due == ten && plan.end == ten.addingTimeInterval(3600))
        model.handleWeek(.edit(plan))
        settle()
        click(week, week.contentView!.bounds.width - 88, 92)
        type("公园散步", in: week)
        model.handle(.complete(plan))
        precondition(session.dirty && session.draft?.title == "公园散步" && model.store.items.last == plan)
        let revised = save()
        precondition(revised.id == plan.id && revised.title == "公园散步" && revised.area == .life)
        print("PASS offline first launch, custom columns during a live bilingual draft, deadline and plan in both editors")

        // Exercise the actual drag surface, including both resize hit regions.
        let moved = dragLocal(revised, .move, days: 1, steps: 4, in: week, model: model)
        let earlier = dragLocal(moved, .start, days: 0, steps: -1, in: week, model: model)
        let longer = dragLocal(earlier, .end, days: 0, steps: 2, in: week, model: model)
        precondition(longer.end!.timeIntervalSince(longer.due) == 6300 && longer.id == plan.id)
        precondition(host.rootView.items == [renamed, longer])
        for expanded in [false, true] {
            model.handle(expanded ? .expand : .collapse)
            let agenda = Agenda(items: model.store.items, now: today, expanded: expanded)
            precondition(agenda.days[1].items(in: .work) == [renamed] && agenda.days[2].items(in: .life) == [longer])
            capture(note, name: expanded ? "local-seven" : "local-three", temp: folder)
        }
        capture(week, name: "local-week", temp: folder)
        model.handle(.library)
        settle()
        let library = NSApp.windows.first { $0.title == "全部事项" && $0.isVisible }!
        capture(library, name: "local-library", temp: folder)
        click(library, 108, 69)
        type("闲暇", in: library)
        capture(library, name: "local-library-filter", temp: folder)
        library.close()
        week.makeKeyAndOrderFront(nil)
        model.toggle(longer)
        precondition(model.store.items.last?.completedAt != nil)
        model.toggle(longer)
        precondition(model.store.items.last == longer)
        print("PASS offline drag across days, start/end resize, note layouts, week, library and completion")

        model.handle(.add(tomorrow))
        settle()
        type("""
            Topic: Reading Group
            Time: 明天 15:00–16:30
            Join Zoom Meeting
            https://zoom.us/j/000000002?pwd=Example
            Meeting ID: 000 000 002
            Passcode: sample-only
            """, in: week)
        // The title editor collapses as soon as recognition finishes.
        settle(0.65)
        waitForUI { session.draft?.meeting?.meetingID == "000000002" && week.isKeyWindow }
        precondition(session.draft?.shareMeeting != true && session.draft?.meeting?.meetingID == "000000002")
        capture(week, name: "local-meeting", temp: folder)
        let meeting = save()
        let all = [renamed, longer, meeting]
        precondition(model.store.items == all && all.allSatisfy(\.isLocal))
        func remove(_ item: DeadlineItem) {
            model.handleWeek(.edit(item))
            waitForUI { session.selectionKeys != nil && week.firstResponder === session.selectionKeys }
            sendKey(to: week, code: 51)
            precondition(session.request == nil && queue.pending.last?.item == item && !host.rootView.items.contains(item))
        }
        for row in all { remove(row) }
        precondition(queue.pending.map(\.item) == all && host.rootView.items.isEmpty && model.store.items == all)
        for count in [2, 1, 0] {
            sendKey(to: week, code: 6, flags: .command)
            precondition(queue.pending.map(\.item) == Array(all.prefix(count)))
            precondition(host.rootView.items == Array(all.dropFirst(count)))
        }
        precondition(queue.isEmpty && model.store.items == all)
        print("PASS local meeting stays private and three keyboard deletions undo newest first")

        let started = ContinuousClock.now
        remove(meeting)
        settle(1.1)
        remove(longer)
        waitForUI(11) { model.store.items == [renamed, longer] }
        precondition(started.duration(to: .now) >= .seconds(10) && queue.pending.map(\.item) == [longer])
        sendKey(to: week, code: 6, flags: .command)
        precondition(!queue.undoLatest() && host.rootView.items == [renamed, longer])
        model.toggle(renamed)
        model.changeLanguage(.english)
        settle(1.4)
        precondition(model.store.items.first?.completedAt != nil && model.store.items.last == longer)
        precondition(model.store.items.count == 2 && queue.isEmpty && session.request == nil)
        precondition(defaults.object(forKey: "calendars.status") == nil && access.items.isEmpty)
        try JSONEncoder().encode(model.store.items).write(to: expected)
        week.close()
        print("PASS independent local 10-second timers, expired delete and later undo with no calendar activity")
    }

    private static func dragLocal(_ row: DeadlineItem, _ kind: WeekDragKind, days: Int, steps: Int,
                                  in week: NSWindow, model: MemoApp) -> DeadlineItem {
        func find(_ view: NSView) -> WeekDragInput.Surface? {
            if let tile = view as? WeekDragInput.Surface, tile.input?.item == row { return tile }
            for child in view.subviews {
                if let hit = find(child) { return hit }
            }
            return nil
        }
        settle()
        guard let tile = find(week.contentView!), let input = tile.input else { fatalError("Missing local event tile") }
        tile.scrollToVisible(tile.bounds.insetBy(dx: 0, dy: -60))
        settle()
        let y = kind == .move ? tile.bounds.midY : kind == .start ? 2 : tile.bounds.maxY - 2
        let origin = CGPoint(x: tile.bounds.midX, y: y)
        let target = CGPoint(x: origin.x + CGFloat(days) * input.column, y: origin.y + CGFloat(steps) * input.hour / 4)
        func mouse(_ type: NSEvent.EventType, at point: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: tile.convert(point, to: nil), modifierFlags: [],
                               timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: week.windowNumber,
                               context: nil, eventNumber: 42, clickCount: 1, pressure: 1)!
        }
        let result = WeekDrag.adjusted(row, kind: kind, days: days, steps: steps)!
        tile.mouseDown(with: mouse(.leftMouseDown, at: origin))
        tile.mouseDragged(with: mouse(.leftMouseDragged, at: target))
        precondition(model.weekSession.dragPreview == result && model.store.items.contains(row))
        tile.mouseUp(with: mouse(.leftMouseUp, at: target))
        precondition(model.weekSession.dragPreview == nil && model.store.items.contains(result))
        return result
    }
}
