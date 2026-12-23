// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import SwiftUI

@MainActor
extension DesktopTests {
    // The same native WeekView fits on a small display without covering other
    // windows. Capture only its content view, never the screen or desktop.
    private final class ShowcasePanel: NSPanel {
        override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    private static func showcaseWindow<Content: View>(_ view: Content, size: CGSize) -> NSPanel {
        let left = NSScreen.screens.map { $0.frame.minX }.min() ?? 0
        let frame = CGRect(origin: CGPoint(x: left - size.width - 100, y: 0), size: size)
        let panel = ShowcasePanel(contentRect: frame, styleMask: [.titled, .nonactivatingPanel, .resizable],
                                  backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        panel.appearance = NSAppearance(named: .darkAqua)
        let host = NSHostingController(rootView: view)
        host.sizingOptions = []
        panel.contentViewController = host
        panel.setContentSize(size)
        panel.orderFront(nil)
        return panel
    }

    // Export the rendered window in standard sRGB without embedding the
    // monitor's calibration profile, device tags, EXIF or textual metadata.
    static func showcasePNG(_ bitmap: NSBitmapImageRep) -> Data {
        let rgb = bitmap.converting(to: .sRGB, renderingIntent: .default)!
        let png = rgb.representation(using: .png, properties: [:])!
        var result = Data(png.prefix(8))
        var offset = 8
        while offset + 12 <= png.count {
            let length = png[offset..<(offset + 4)].reduce(0) { $0 * 256 + Int($1) }
            let type = String(decoding: png[(offset + 4)..<(offset + 8)], as: UTF8.self)
            let end = offset + length + 12
            if ["IHDR", "IDAT", "IEND", "sRGB", "pHYs", "gAMA", "cHRM"].contains(type) {
                result.append(png[offset..<end])
            }
            offset = end
        }
        return result
    }

    static func showcase(_ model: MemoApp, defaults: UserDefaults, folder: URL, english: Bool) throws {
        let language: AppLanguage = english ? .english : .chinese
        model.changeLanguage(language)
        precondition(defaults.string(forKey: AppLanguage.key) == language.rawValue)
        precondition(!model.appearance.skins.enabled)
        let suffix = english ? "-en" : "-zh"
        let calendar = Agenda.calendar
        let today = calendar.startOfDay(for: Date())
        func at(_ offset: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
            let day = calendar.date(byAdding: .day, value: offset, to: today)!
            if hour == 0 && minute == 0 { return day }
            return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
        }

        // Anchor both views to today's local date and the same daytime scroll
        // position, including when generating the screenshots late at night.
        let now = at(0, 13, 20)
        func item(_ area: ItemArea, _ title: String, _ start: Date, _ end: Date? = nil) -> DeadlineItem {
            var row = DeadlineItem(title: title, due: start, end: end)
            row.area = area
            return row
        }
        var birthday = item(.life, L("外婆", "Grandma"), at(3), at(4))
        birthday.allDay = true
        birthday.special = .birthday
        let items = [
            item(.work, L("设计讨论", "Design review"), at(0, 14), at(0, 15, 30)),
            item(.life, L("公园慢跑", "Park run"), at(0, 17, 30), at(0, 18, 30)),
            item(.work, L("整理照片", "Sort photos"), at(1, 9), at(1, 11)),
            item(.life, L("羽毛球", "Badminton"), at(1, 16, 30), at(1, 18)),
            item(.work, L("提交初稿", "Send draft"), at(2, 15, 30)),
            item(.life, L("朋友午餐", "Lunch date"), at(2, 11, 30), at(2, 13)),
            item(.work, L("样稿评审", "Review proofs"), at(3, 10, 30), at(3, 12, 30)),
            birthday,
            item(.work, L("调整版式", "Page layout"), at(4, 14, 30), at(4, 16, 30)),
            item(.life, L("陶艺课", "Pottery class"), at(4, 9), at(4, 10, 30)),
            item(.work, L("校对文案", "Proofread"), at(5, 11), at(5, 12)),
            item(.life, L("逛美术馆", "Art museum"), at(5, 15), at(5, 17)),
            item(.work, L("交付终稿", "Send files"), at(6, 10)),
            item(.life, L("沿湖骑行", "Lake ride"), at(6, 14), at(6, 16, 30))
        ]
        precondition(items.allSatisfy(\.isLocal))

        // Give the note and week the fixtures directly. No calendar reads,
        // form submissions or writes to the test application's store.
        for expanded in [false, true] {
            let agenda = Agenda(items: items, now: now, expanded: expanded)
            precondition(agenda.overdue == 0 && agenda.days.allSatisfy { day in
                ItemArea.allCases.allSatisfy { day.items(in: $0).count == 1 }
            })
            model.desktop.show(agenda) { _ in }
            capture(model.desktop.window, name: (expanded ? "notes" : "compact") + suffix, temp: folder)
        }

        let week = WeekView(start: today, dayCount: 7, items: items, now: now, session: WeekSession(),
                            access: model.calendars, appearance: model.appearance, action: { _ in }, previewClock: now)
        let panel = showcaseWindow(week, size: CGSize(width: 1360, height: 820))
        settle(0.4)
        capture(panel, name: "week" + suffix, temp: folder)
        panel.close()

        let library = DeadlineLibrary(skins: model.appearance.skins, items: items, access: model.calendars,
                                      onAdd: { _ in }, onEdit: { _ in }, onToggle: { _ in }, onDelete: { _ in })
        let list = showcaseWindow(library, size: CGSize(width: 630, height: 565))
        settle()
        capture(list, name: "library" + suffix, temp: folder)
        list.close()

        // Feed only this panel's own title editor, without keyboard simulation,
        // system pasteboard access or a save action.
        let session = WeekSession()
        // Omit tomorrow's badminton booking and any blocks clipped by the
        // upper edge when the evening example scrolls to the last hours.
        let context = items.filter { item in
            guard item.due != at(1, 16, 30) else { return false }
            let hour = calendar.component(.hour, from: item.due)
            return english || !(10...12).contains(hour)
        }
        let preview = WeekView(start: today, dayCount: 5, items: context,
                               now: now, session: session, access: model.calendars, appearance: model.appearance,
                               action: { _ in }, previewClock: now)
        let editor = showcaseWindow(preview, size: CGSize(width: 1360, height: 800))
        defer { editor.close() }
        settle()
        session.begin(WeekEditRequest(id: UUID(), item: nil, start: now, end: nil, allDay: false,
                                      area: .work, calendarEditable: false))
        // Keep the offscreen window non-key and never dispatch keyboard events
        // from the system queue while filling a simulated entry.
        func entryField(_ view: NSView) -> NSTextView? {
            if let field = view as? NSTextView, field.isEditable, !field.isFieldEditor { return field }
            for child in view.subviews {
                if let field = entryField(child) { return field }
            }
            return nil
        }
        settle(0.3)
        guard let input = entryField(editor.contentView!), input.window === editor, input.string.isEmpty else {
            throw CocoaError(.coderValueNotFound)
        }
        let phrase = L("明晚七点半打羽毛球，两小时", "Tomorrow 14:00–15:00 Team meeting")
        input.insertText(phrase, replacementRange: NSRange(location: 0, length: 0))
        settle(0.85)
        guard let draft = session.draft, draft.title == L("打羽毛球", "Team meeting"), draft.isLocal,
              draft.area == (english ? .work : .life), draft.due == (english ? at(1, 14) : at(1, 19, 30)),
              draft.end == (english ? at(1, 15) : at(1, 21, 30)) else { throw CocoaError(.coderInvalidValue) }
        precondition(!editor.isKeyWindow && input.string == phrase && !input.hasMarkedText())
        func clocks(_ view: NSView) -> [NSDatePicker] {
            if let picker = view as? NSDatePicker, picker.datePickerElements == .hourMinute { return [picker] }
            return view.subviews.flatMap(clocks)
        }
        let fields = clocks(editor.contentView!).sorted { $0.dateValue < $1.dateValue }
        guard fields.count == 2, fields[0].dateValue == draft.due, fields[1].dateValue == draft.end,
              fields.allSatisfy({ $0.frame.width > $0.intrinsicContentSize.width }) else {
            throw CocoaError(.coderInvalidValue)
        }
        capture(editor, name: "quick-entry" + suffix, temp: folder)
        precondition(input.string == phrase && !input.hasMarkedText())
        // Exercise both bindings in this temporary draft only. Starting later
        // preserves duration, while editing the end changes just the end.
        let moved = draft.due.addingTimeInterval(900)
        fields[0].dateValue = moved
        precondition(fields[0].sendAction(fields[0].action, to: fields[0].target))
        settle()
        precondition(session.draft?.due == moved && fields[1].dateValue == draft.end?.addingTimeInterval(900))
        let finish = moved.addingTimeInterval(2700)
        fields[1].dateValue = finish
        precondition(fields[1].sendAction(fields[1].action, to: fields[1].target))
        settle()
        precondition(session.draft?.due == moved && session.draft?.end == finish)
        print("PASS clock width, start shift, duration and end editing in an unsaved draft")
        session.clear()
    }

    static func showcaseSettings(_ model: MemoApp, window: NSWindow, defaults: UserDefaults,
                                 folder: URL, suffix: String) {
        precondition(model.calendars.localOnly)
        // The usual minimum fits the longest tab. Fit these two short panes
        // to their text for the guide, then restore the normal window size.
        let minimum = window.contentMinSize
        window.contentMinSize = CGSize(width: minimum.width, height: 360)
        window.setContentSize(CGSize(width: 610, height: 386))
        capture(window, name: "connect" + suffix, temp: folder)

        ColumnPreferences.setName(L("项目", "Projects"), for: .work, defaults: defaults)
        ColumnPreferences.setColor(.lavender, for: .work, defaults: defaults)
        ColumnPreferences.setName(L("日常", "Personal"), for: .life, defaults: defaults)
        model.handleWeek(.settings)
        window.setContentSize(CGSize(width: 610, height: 455))
        settle()
        capture(window, name: "columns" + suffix, temp: folder)
        for area in ItemArea.allCases { ColumnPreferences.reset(area, defaults: defaults) }

        let original = model.appearance.noteOpacity
        model.appearance.noteOpacity = 0.86
        window.contentMinSize = minimum
        model.handleWeek(.appearance)
        window.setContentSize(CGSize(width: 650, height: 640))
        settle(0.7)
        capture(window, name: "appearance" + suffix, temp: folder)
        model.appearance.noteOpacity = original
    }
}
