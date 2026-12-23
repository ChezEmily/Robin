// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import SwiftUI
import EventKit

private struct PreviewReader: CalendarReading {
    var authorization: EKAuthorizationStatus { .fullAccess }
    func request(_ completion: @escaping @MainActor (String?) -> Void) {
        fatalError("A preview must never request calendar access")
    }
    func read(windows: [DateInterval], selected: Set<String>,
              then completion: @escaping @MainActor ([CalendarChoice], [CalendarOccurrence]) -> Void) {
        let calendar = CalendarChoice(id: "demo", title: "个人日历", account: "Google", writable: true)
        DispatchQueue.main.async { completion([calendar], []) }
    }
}

// Allow an offscreen position even with a small display or multiple monitors.
private final class PreviewPanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

private final class PreviewScroll: NSEvent {
    weak var owner: NSWindow?
    var point = NSPoint.zero
    var delta = NSPoint.zero
    var gesturePhase: NSEvent.Phase = []
    var inertia: NSEvent.Phase = []
    override var type: NSEvent.EventType { .scrollWheel }
    override var window: NSWindow? { owner }
    override var locationInWindow: NSPoint { point }
    override var hasPreciseScrollingDeltas: Bool { true }
    override var scrollingDeltaX: CGFloat { delta.x }
    override var scrollingDeltaY: CGFloat { delta.y }
    override var modifierFlags: NSEvent.ModifierFlags { [] }
    override var phase: NSEvent.Phase { gesturePhase }
    override var momentumPhase: NSEvent.Phase { inertia }
}

/// Standalone native window test. Fixed dates exercise the same pixels
/// regardless of the time or day on which the test is run.
@main @MainActor
struct WeekViewTests {
    static func settle(_ seconds: TimeInterval = 0.28) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
    @discardableResult
    static func snapshot(_ w: NSWindow, _ name: String, _ folder: URL) -> NSBitmapImageRep {
        settle()
        let v = w.contentView!
        v.layoutSubtreeIfNeeded()
        v.displayIfNeeded()
        let bmp = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
        v.cacheDisplay(in: v.bounds, to: bmp)
        try! bmp.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name + ".png"))
        return bmp
    }
    static func point(_ w: NSWindow, _ x: CGFloat, _ y: CGFloat, count: Int = 1, downTo: CGFloat? = nil,
                      path: [CGPoint] = [], beforeRelease: (() -> Void)? = nil) {
        var trail = path
        if let to = downTo { trail += [CGPoint(x: x, y: (y + to)/2), CGPoint(x: x, y: to)] }
        for click in 1...count {
            func send(_ type: NSEvent.EventType, _ p: CGPoint) {
                let event = NSEvent.mouseEvent(with: type, location: CGPoint(x:p.x,y:w.contentView!.bounds.height-p.y),
                    modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:w.windowNumber,
                    context:nil,eventNumber:100+click,clickCount:click,pressure:1)!
                w.sendEvent(event)
            }
            let origin = CGPoint(x: x, y: y)
            send(.leftMouseDown, origin)
            for position in trail {
                send(.leftMouseDragged, position)
                if !path.isEmpty { settle(0.04) }
            }
            beforeRelease?()
            send(.leftMouseUp, trail.last ?? origin)
        }
        let end = Date().addingTimeInterval(0.09)
        while Date() < end {
            if let e = NSApp.nextEvent(matching: .any, until: end, inMode: .default, dequeue: true) { NSApp.sendEvent(e) }
        }
        settle(0.10)
    }
    static func main() {
        setbuf(stdout,nil)
        let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory:true)
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let cal = FormDates.calendar
        func time(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            cal.date(from: DateComponents(year: 2026,month: 12,day: day,hour: hour,minute: minute))!
        }
        let now = time(22,14,46)
        let monday = time(21,0)
        func entry(_ title: String, _ start: Date, _ end: Date? = nil, _ area: ItemArea = .work,
                   cloud: Bool = false, annual: SpecialDay? = nil, banner: Bool = false) -> DeadlineItem {
            var row = DeadlineItem(title:title,due:start,end:end,source:cloud ? "示例日历" : nil,allDay:annual != nil || banner)
            row.area = area
            row.special = annual
            return row
        }
        let items = [
            entry("整理研究笔记", time(21,10), time(21,11,30)), entry("游泳",time(21,17), time(21,18), .life),
            entry("示例丙", time(22,0), time(23,0), .life, annual:.birthday),
            entry("组会",time(22,10,30),time(22,12),cloud:true),
            entry("在线会议",time(22,15,30),time(22,16),cloud:true),
            entry("交会议摘要",time(22,18)),
            entry("论文讨论",time(23,14),time(23,16),cloud:true),
            entry("跑步",time(23,18,30),time(23,19,30),.life),
            entry("课程准备",time(24,10),time(24,12)),entry("答疑",time(24,11),time(24,12,15),cloud:true),
            entry("给编辑回信",time(24,16,30)),
            entry("年度总结",time(25,13),time(25,15)),entry("家庭聚餐",time(25,17,30),time(25,19,30),.life),
            entry("周末短途旅行",time(26,0),time(28,0),.life,banner:true),entry("参观展览",time(26,11),time(26,13),.life),
            entry("和朋友喝咖啡",time(27,15),time(27,16,30),.life)
        ]
        let suite = "local.robin.test.week.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(["demo"], forKey: "calendars.selected.v1")
        let access = CalendarAccess(defaults: defaults, reader: PreviewReader())
        access.refresh(start: monday, end: time(28,0))
        let appearance = MemoAppearance(defaults: defaults, skinDirectory: folder.appendingPathComponent("WeekSkins"))
        let session = WeekSession()
        var clicks = [WeekAction]()
        let task: (WeekAction) -> Void = { action in
            clicks.append(action)
            switch action {
            case .add(let start, let end, let allDay, let area):
                session.begin(WeekEditRequest(id: UUID(), item: nil, start: start, end: end,
                                              allDay: allDay, area: area, calendarEditable: false))
            case .edit(let item):
                session.begin(WeekEditRequest(id: UUID(), item: item, start: item.due, end: item.end,
                                              allDay: item.allDay == true, area: item.area, calendarEditable: false))
            default: break
            }
        }
        func root(at clock: Date?, week: Date? = nil, count: Int = 7) -> WeekView {
            WeekView(start: week ?? monday, dayCount: count, items: items, now: now, session: session, access: access, appearance: appearance,
                     action: task, previewClock: clock)
        }

        precondition(root(at: nil).tracksCurrentTime)
        precondition(root(at: nil, week: time(14,0), count: 9).tracksCurrentTime)
        precondition(!root(at: nil, week: time(14,0), count: 8).tracksCurrentTime)
        precondition(root(at: nil, week: time(18,0), count: 5).tracksCurrentTime)
        precondition(!root(at: nil, week: time(17,0), count: 5).tracksCurrentTime)
        precondition(!root(at: nil, week: time(14,0)).tracksCurrentTime)
        precondition(!root(at: nil, week: time(28,0)).tracksCurrentTime)
        precondition(!root(at: now).tracksCurrentTime)
        session.clockVisible = false
        precondition(!root(at: nil).tracksCurrentTime)
        session.clockVisible = true
        precondition(root(at: nil).tracksCurrentTime)
        print("PASS live clock only for the visible current week, fixed preview and resume")

        let size = CGSize(width: 1360, height: 800)
        let left = NSScreen.screens.map { $0.frame.minX }.min() ?? 0
        let win = PreviewPanel(contentRect: CGRect(origin: CGPoint(x: left-size.width-100, y: 0), size: size),
                               styleMask: [.titled, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        win.title = "周历 · 示例"
        win.appearance = NSAppearance(named: .darkAqua)
        win.isReleasedWhenClosed = false
        let host = NSHostingController(rootView: root(at: now))
        host.sizingOptions = []
        win.contentViewController = host
        win.setContentSize(size)
        win.makeKeyAndOrderFront(nil)
        defer { win.orderOut(nil) }
        settle(0.4)
        for area in ItemArea.allCases { precondition(access.setRoute(.calendar("demo"), for: area)) }
        let gridStart: CGFloat = 223 + 66
        func x(_ index: Int) -> CGFloat { gridStart + (CGFloat(index)+0.5) * (size.width-gridStart)/7 }
        func reset() {
            session.clear()
            clicks.removeAll()
            settle(0.12)
        }
        let first = snapshot(win, "week-example", folder)
        host.rootView = root(at: time(22,15,16))
        let later = snapshot(win, "week-later", folder)
        // The bright part of the red line spans Tuesday. Half an hour advances it
        // by half of a 54 pt row, independent of the display backing scale.
        func marker(_ bitmap: NSBitmapImageRep) -> CGFloat {
            let scale = CGFloat(bitmap.pixelsHigh) / size.height
            let column = Int(x(1) * scale)
            for y in Int(390*scale)..<Int(540*scale) {
                if let p = bitmap.colorAt(x: column, y: y)?.usingColorSpace(.sRGB),
                   p.redComponent > 0.78, p.greenComponent < 0.56, p.blueComponent < 0.58 {
                    return CGFloat(y) / scale
                }
            }
            fatalError("Missing current-time line")
        }
        precondition(abs(marker(later) - marker(first) - 27) < 1.5)
        host.rootView = root(at: now)
        settle()
        print("PASS half-hour movement of the current-time line")

        // A mini-month click pins that exact date, even in the current week.
        point(win, 138, 167)
        guard case .navigate(let skins) = clicks.last, skins == time(25,0) else {
            fatalError("The selected Friday must become the first day")
        }
        point(win, 55, 194)
        guard case .navigate(let next) = clicks.last, next == time(29,0) else {
            fatalError("Month navigator must keep Tuesday as the start")
        }
        point(win, 52, size.height-25)
        guard case .settings = clicks.last else { fatalError("Missing calendar preferences shortcut") }
        point(win, 160, size.height-25)
        guard case .appearance = clicks.last else { fatalError("Missing appearance shortcut") }
        point(win, 76, 352)
        guard case .edit(let birthday) = clicks.last, birthday.special == .birthday else {
            fatalError("Missing birthday in the sidebar agenda")
        }
        reset()
        print("PASS mini month, agenda, calendar preferences and appearance")

        func expectNavigation(_ day: Int) {
            guard clicks.count == 1, case .navigate(let date) = clicks.first,
                  date == time(day,0), session.request == nil else {
                fatalError("Expected a single range change to December \(day), got \(clicks)")
            }
            reset()
        }
        point(win, x(5), 460, path: [CGPoint(x: x(4), y: 462), CGPoint(x: x(1), y: 469)]) {
            precondition(clicks.isEmpty && session.request == nil)
            snapshot(win, "week-pan", folder)
        }
        expectNavigation(25)
        point(win, x(2), 82, path: [CGPoint(x: x(3)+24, y: 86)])
        expectNavigation(20)
        point(win, x(5), 460, path: [CGPoint(x: x(5)+12, y: 466)])
        precondition(clicks.isEmpty && session.request == nil)
        point(win, 531, 27)
        expectNavigation(22)
        point(win, 452, 27)
        expectNavigation(20)
        func sensor(_ v: NSView) -> WeekWheelInput.Surface? {
            if let input = v as? WeekWheelInput.Surface { return input }
            for sub in v.subviews { if let found = sensor(sub) { return found } }
            return nil
        }
        let wheel = sensor(win.contentView!)!
        let event = PreviewScroll()
        event.owner = win
        event.point = NSPoint(x: x(2), y: 400)
        event.gesturePhase = .began
        event.delta = NSPoint(x: -1, y: 32)
        precondition(!wheel.consume(event))
        event.delta = NSPoint(x: -2*(x(1)-x(0)), y: 5)
        precondition(wheel.consume(event))
        event.gesturePhase = .changed
        precondition(wheel.consume(event))
        event.gesturePhase = .ended
        event.delta = .zero
        precondition(wheel.consume(event))
        event.gesturePhase = []
        event.inertia = .began
        event.delta = NSPoint(x: -150, y: 0)
        precondition(wheel.consume(event))
        settle()
        expectNavigation(25)
        event.point = NSPoint(x: 85, y: 400)
        event.inertia = []
        precondition(!wheel.consume(event))
        print("PASS trackpad horizontal gesture, vertical passthrough, sidebar exclusion and momentum suppression")
        for count in [5,6,8,9] {
            point(win, 1003 + CGFloat(count - 7) * 41, 27)
            guard clicks.count == 1, case .displayDays(let selected) = clicks.first, selected == count else {
                fatalError("Missing toolbar choice \(count)")
            }
            reset()
        }
        host.rootView = root(at: now, week: time(25,0), count: 9)
        snapshot(win, "week-nine", folder)
        let ninthWidth = (size.width-gridStart)/9
        let friday = gridStart+ninthWidth/2, lastColumn = friday + ninthWidth*8
        point(win, friday, 423, path: [CGPoint(x: lastColumn, y: 423)]) {
            precondition(session.dragPreview?.due == time(33,13) && clicks.isEmpty)
        }
        guard clicks.count == 1, case .reschedule(let old, let changed) = clicks.first,
              old.title == "年度总结", changed.due == time(33,13), changed.end == time(33,15) else {
            fatalError("Could not move a timed event from Friday to the ninth day in January")
        }
        reset()
        point(win, friday+ninthWidth, 122, path: [CGPoint(x: lastColumn, y: 122)])
        guard clicks.count == 1, case .reschedule(_, let trip) = clicks.first,
              trip.due == time(33,0), trip.end == time(35,0) else {
            fatalError("Cross-year all-day drag did not use visible column offsets")
        }
        reset()
        point(win, lastColumn, 280, count: 2)
        guard case .add(let ninthStart, _, false, _) = clicks.last,
              cal.isDate(ninthStart, inSameDayAs: time(33,0)) else { fatalError("Wrong slot on ninth day") }
        win.setContentSize(CGSize(width: 900, height: 520))
        snapshot(win, "week-nine-small-editor", folder)
        win.setContentSize(size)
        reset()
        host.rootView = root(at: now, week: time(19,0), count: 5)
        snapshot(win, "week-five", folder)
        host.rootView = root(at: now)
        settle()
        print("PASS day ranges, four-day pan, header drag, small jitter, arrows, toolbar and ninth-day drags")

        point(win, x(4), 280)
        precondition(clicks.isEmpty && session.request == nil, "A single click must not create an event")
        point(win, x(4), 280, count: 2)
        guard case .add(let start, let end, let full, let area) = clicks.last else { fatalError("Missing timed slot") }
        precondition(clicks.count == 1 && !full && area == .work && end.timeIntervalSince(start) == 3600)
        precondition(cal.isDate(start, inSameDayAs: time(25,0)) && cal.component(.minute, from: start) % 15 == 0)
        precondition(session.draft?.due == start && session.draft?.end == end && session.draft?.syncEnabled == true)
        precondition(session.draft?.targetID == "demo" && !session.dirty)
        // A calendar named "个人日历" must not change the draft’s column.
        precondition(session.draft?.manualArea == nil && session.draft?.area == .work)
        snapshot(win, "week-editor", folder)
        let draft = session.draft
        win.setContentSize(CGSize(width: 980, height: 530))
        snapshot(win, "week-editor-small", folder)
        precondition(session.draft == draft && session.request != nil)
        win.setContentSize(size)
        settle()
        point(win, size.width-30, 27)
        precondition(session.draft == nil && session.request == nil && clicks.count == 1)
        reset()
        print("PASS double-click, unsaved preview, narrow window and cancel")

        point(win, 174, 240) // 生活
        point(win, x(4), 265, downTo: 343)
        guard case .add(let from, let to, let allDay, let life) = clicks.last else {
            fatalError("Missing dragged slot")
        }
        precondition(!allDay && life == .life && session.draft?.area == .life)
        precondition(to.timeIntervalSince(from) >= 5400 && cal.component(.minute, from: to) % 15 == 0)
        reset()
        point(win, 45, 240) // 全部
        point(win, x(0), 122)
        precondition(session.request == nil)
        settle(NSEvent.doubleClickInterval)
        point(win, x(0), 122, count: 2)
        guard case .add(let day, let limit, true, _) = clicks.last else { fatalError("Missing full-day editor") }
        precondition(day == monday && limit == time(22,0) && session.draft?.allDay == true)
        reset()
        print("PASS filtered drag selection and double-click for all-day events")

        // Inspect the dispatched event itself, without applying it to the fixtures.
        // Every drag must end with a single commit, keeping identity and metadata.
        func expectDrop(_ title: String, _ start: Date, _ end: Date?) {
            guard clicks.count == 1, case .reschedule(let original, let adjusted) = clicks.first,
                  original == items.first(where: { $0.title == title }) else {
                fatalError("Expected exactly one reschedule action for " + title)
            }
            var expected = original
            expected.due = start
            expected.end = end
            precondition(adjusted == expected, "Drag changed the wrong endpoint or event metadata")
            precondition(session.dragPreview == nil && session.request == nil)
            reset()
        }
        // Locate 10:00 relative to the 14:46 time marker, allowing for Retina
        // display scale and scroll rounding. A 54-point row is one hour.
        let ten = marker(first) + 1 - CGFloat(4 * 60 + 46) * 54 / 60
        let middle = ten + 36
        point(win, x(0), middle, path: [
            CGPoint(x: x(1), y: middle+54), CGPoint(x: x(2), y: middle+108)
        ]) {
            let preview = session.dragPreview
            precondition(preview?.title == "整理研究笔记" && preview?.due == time(23,12))
            precondition(preview?.end == time(23,13,30) && clicks.isEmpty)
            snapshot(win, "week-drag", folder)
            precondition(clicks.isEmpty, "Preview must not commit a change before mouse-up")
        }
        expectDrop("整理研究笔记", time(23,12), time(23,13,30))
        point(win, x(0), middle, path: [CGPoint(x: x(1), y: middle+54)]) {
            precondition(session.dragPreview != nil)
            let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: win.windowNumber, context: nil,
                characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
            NSApp.sendEvent(escape)
            settle(0.05)
            precondition(session.dragPreview == nil, "Escape should dismiss the drop preview")
        }
        precondition(clicks.isEmpty && session.dragPreview == nil, "Escape should not write")
        let top = ten+4, bottom = ten+81-4
        point(win, x(0), top, path: [CGPoint(x: x(0), y: top-27)])
        expectDrop("整理研究笔记", time(21,9,30), time(21,11,30))
        point(win, x(0), bottom, path: [CGPoint(x: x(0), y: bottom+13.5)])
        expectDrop("整理研究笔记", time(21,10), time(21,11,45))
        print("PASS event move across days, live preview, single commit, start and end handles")

        // Preserve the grid's dimensions and translate the same drag into
        // the decorated window. The snowfall must let the drag reach the grid.
        let trim = SkinSurface.week.trim
        try! appearance.skins.install(from: URL(fileURLWithPath: ProcessInfo.processInfo.environment["ROBIN_TEST_SKIN_FILE"]!))
        win.setContentSize(CGSize(width: size.width + trim.leading + trim.trailing,
                                  height: size.height + trim.top + trim.bottom))
        settle()
        snapshot(win, "skins-week", folder)
        point(win, x(0)+trim.leading, middle+trim.top,
              path: [CGPoint(x: x(1)+trim.leading, y: middle+trim.top+54)])
        expectDrop("整理研究笔记", time(22,11), time(22,12,30))
        point(win, x(0)+trim.leading, bottom+trim.top,
              path: [CGPoint(x: x(0)+trim.leading, y: bottom+trim.top+13.5)])
        expectDrop("整理研究笔记", time(21,10), time(21,11,45))
        appearance.skins.enabled = false
        win.setContentSize(size)
        settle()
        print("PASS event drag and duration change through Skin overlay")

        point(win, x(0), middle, path: [
            CGPoint(x: x(1), y: middle+54), CGPoint(x: x(0), y: middle)
        ])
        precondition(clicks.isEmpty && session.dragPreview == nil, "Dropping back at the origin should cancel")
        point(win, x(0), middle, path: [
            CGPoint(x: x(1), y: middle+54), CGPoint(x: gridStart-12, y: middle+54)
        ])
        precondition(clicks.isEmpty && session.dragPreview == nil, "Dropping in the gutter should cancel")
        point(win, x(2), 450, path: [CGPoint(x: x(3), y: 477)]) {
            precondition(session.dragPreview == nil && clicks.isEmpty, "Read-only drag preview")
        }
        precondition(clicks.isEmpty && session.dragPreview == nil, "A read-only event cannot move")
        point(win, x(1), 122, path: [CGPoint(x: x(2), y: 122)])
        precondition(clicks.isEmpty && session.dragPreview == nil, "Dragging must not rewrite an annual series")
        reset()
        point(win, x(0), middle, path: [CGPoint(x: x(0)+1, y: middle+1)])
        guard clicks.count == 1, case .edit(let clicked) = clicks.first, clicked.title == "整理研究笔记" else {
            fatalError("A slight mouse movement should still open the event")
        }
        reset()
        let deadline = ten + 8 * 54 + 10
        point(win, x(1), deadline, path: [CGPoint(x: x(3), y: deadline-27)])
        expectDrop("交会议摘要", time(24,17,30), nil)
        point(win, x(5), 122, path: [CGPoint(x: x(3), y: 122)])
        expectDrop("周末短途旅行", time(24,0), time(26,0))
        print("PASS drag back, read-only protection, small movement click, point deadline and all-day move")

        point(win, x(2), 450)
        guard case .edit(let item) = clicks.last, item.title == "论文讨论" else {
            fatalError("Clicking an event should open the existing item")
        }
        precondition(session.request?.item == item && session.draft == nil)
        reset()
        point(win, x(0), 242)
        guard session.request?.item?.title == "整理研究笔记", session.draft?.title == "整理研究笔记" else {
            fatalError("Local item should open an editable draft")
        }
        snapshot(win, "week-edit", folder)
        point(win, size.width-186, 145) // DDL
        precondition(session.dirty && session.draft?.end == nil && session.draft?.due == time(21,10))
        precondition(session.request?.item?.end == time(21,11,30) && clicks.count == 1)
        let unchanged = session.draft
        appearance.background = .village
        snapshot(win, "week-changed-during-edit", folder)
        precondition(session.dirty && session.draft == unchanged && clicks.count == 1)
        host.rootView = root(at: time(22,15,16))
        settle()
        precondition(session.dirty && session.draft?.isPlan == false, "A refresh discarded the unsaved changes")
        reset()
        var seen = Set<Data>()
        for bg in WeekBackground.allCases {
            appearance.background = bg
            settle(0.36)
            let shot = snapshot(win, "background-" + bg.id, folder)
            let signature = (0..<12).map { step in
                let x = Int(CGFloat(shot.pixelsWide) * (0.24 + CGFloat(step) * 0.06))
                let y = Int(CGFloat(shot.pixelsHigh) * 0.82)
                return UInt8(shot.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!.blueComponent * 255)
            }
            precondition(seen.insert(Data(signature)).inserted, "Unchanged background: " + bg.id)
        }
        print("PASS distinct rendering for all 12 backgrounds and solid, inline draft survives switching")
        point(win, 174, 240) // The old life-only filter would hide a work entry.
        let shortcut = WeekEditRequest(id: UUID(), item: nil, start: time(23,18), end: nil,
                                       allDay: false, area: .work, calendarEditable: false, revealInWeek: true,
                                       manualArea: .work)
        precondition(session.begin(shortcut))
        settle()
        precondition(session.draft?.due == time(23,18) && session.draft?.area == .work)
        precondition(session.draft?.manualArea == .work && session.draft?.suggestedArea == .work)
        snapshot(win, "note-to-week", folder)
        reset()
        point(win, size.width - 48, 27)
        guard case .newItem(let selected, .work) = clicks.last, cal.isDate(selected, inSameDayAs: time(23,0)) else {
            fatalError("External creation did not select its date and reveal the requested category")
        }
        print("PASS note shortcut selects a different day in the current week and clears a conflicting filter")
        win.setContentSize(CGSize(width: 870, height: 490))
        snapshot(win, "week-small", folder)
        print("PASS existing local and read-only items")

        // The source may affect editability, but never the event color or flag.
        for cloud in [false, true] {
            for area in ItemArea.allCases {
                let color = area == .work ? WeekInk.blue : WeekInk.green
                let plan = entry("行程", time(23,10), time(23,11), area, cloud: cloud)
                let ddl = entry("截止", time(23,12), nil, area, cloud: cloud)
                precondition(WeekInk.accent(plan) == color && !WeekInk.showsDeadlineFlag(plan))
                precondition(WeekInk.accent(ddl) == color && WeekInk.showsDeadlineFlag(ddl))
            }
            for kind in [SpecialDay.birthday, .anniversary] {
                let event = entry("亲友", time(23,0), time(24,0), .life, cloud: cloud, annual: kind)
                precondition(WeekInk.accent(event) == WeekInk.pink && !WeekInk.showsDeadlineFlag(event))
            }
        }
        // Use a fresh view so earlier scrolling, filters and selection don't affect this guide.
        let examples = items + [
            entry("确认球场", time(22,13), nil, .life, cloud: true),
            entry("提交报销单", time(23,11,30), cloud: true),
            entry("结婚纪念日", time(25,0), time(26,0), .life, cloud: true, annual: .anniversary),
            entry("羽毛球", time(26,16), time(26,18), .life, cloud: true),
            entry("归还图书", time(27,12), nil, .life)
        ]
        let guide = NSHostingController(rootView: WeekView(start: monday, items: examples, now: now,
            session: WeekSession(), access: access, appearance: appearance, action: { _ in }, previewClock: now))
        guide.sizingOptions = []
        win.contentViewController = guide
        win.setContentSize(size)
        settle(0.4)
        snapshot(win, "color-guide", folder)
        print("PASS consistent work and life colors, deadline flags and pink special days across sources")
    }
}
