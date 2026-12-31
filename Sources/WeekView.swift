// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import AppKit

enum WeekAction {
    case navigate(Date), displayDays(Int), add(Date, Date, Bool, ItemArea), edit(DeadlineItem)
    case newItem(Date, ItemArea), settings, appearance, refresh, list, note
    case reschedule(DeadlineItem, DeadlineItem)
    case save(WeekEditRequest, DeadlineItem), delete(DeadlineItem), move(DeadlineItem, ItemArea?)
}

struct WeekEditRequest: Identifiable {
    let id: UUID
    let item: DeadlineItem?
    let start: Date
    let end: Date?
    let allDay: Bool
    let area: ItemArea
    let calendarEditable: Bool
    var revealInWeek = false
    var manualArea: ItemArea?
}

/// Lives outside the view tree so a calendar refresh never resets an edit.
@MainActor
final class WeekSession: ObservableObject {
    let deletions = DeletionQueue()
    @Published var clockVisible = true
    @Published var minimized = false
    @Published private(set) var request: WeekEditRequest?
    @Published var draft: DeadlineItem?
    @Published var busy = false
    @Published var dirty = false
    @Published var dragPreview: DeadlineItem?
    @Published var message: String?
    private var messageTimer: Task<Void, Never>?
    weak var selectionKeys: NSView?

    func focusSelection() {
        guard let view = selectionKeys, !busy else { return }
        view.window?.makeFirstResponder(view)
    }

    func releaseSelection() {
        guard let view = selectionKeys, let window = view.window, window.firstResponder === view else { return }
        window.makeFirstResponder(nil)
    }

    func notify(_ text: String) {
        messageTimer?.cancel()
        message = text
        messageTimer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            self?.message = nil
        }
    }

    func mayDiscard() -> Bool {
        guard !busy else { return false }
        guard dirty else { return true }
        let alert = NSAlert()
        alert.messageText = L("放弃周历中尚未保存的修改？", "Discard unsaved changes to this item?")
        alert.informativeText = L("选择继续编辑，可以回到右侧保存这条事项。", "Choose Keep Editing to return to the sidebar and save this item.")
        alert.addButton(withTitle: L("继续编辑", "Keep Editing"))
        alert.addButton(withTitle: L("放弃修改", "Discard Changes")).hasDestructiveAction = true
        alert.window.level = .modalPanel
        return alert.runModal() == .alertSecondButtonReturn
    }

    @discardableResult
    func begin(_ edit: WeekEditRequest) -> Bool {
        if let original = edit.item, request?.item?.id == original.id { return false }
        guard mayDiscard() else { return false }
        dirty = false
        draft = nil
        request = edit
        return true
    }

    func clear() {
        releaseSelection()
        dragPreview = nil
        dirty = false
        busy = false
        draft = nil
        request = nil
    }
}

enum WeekInk {
    // Match the note after its translucent gradient blends with the desktop
    // material. The week window has an opaque backing of its own.
    static let base = Color(red: 0.271, green: 0.322, blue: 0.376)
    static let eventBase = Color(red: 0.18, green: 0.24, blue: 0.302)
    static let side = LinearGradient(colors: [
        Color(red: 0.329, green: 0.384, blue: 0.447),
        Color(red: 0.231, green: 0.282, blue: 0.333)
    ], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let ink = Color.white
    static let soft = Color(red: 0.78, green: 0.85, blue: 0.92)
    static let grid = Color(red: 0.85, green: 0.90, blue: 0.99).opacity(0.205)
    static let red = Color(red: 1, green: 0.375, blue: 0.375)
    static let blue = Color(red: 0.66, green: 0.82, blue: 1)
    static let green = Color(red: 0.48, green: 0.90, blue: 0.82)
    static let orange = Color(red: 1, green: 0.75, blue: 0.56)
    static let pink = Color(red: 1, green: 0.72, blue: 0.78)
    static func areaColor(_ area: ItemArea, scheme: ColorScheme = .dark) -> Color {
        ColumnPreferences.color(for: area).ink(scheme)
    }
    static func accent(_ item: DeadlineItem) -> Color {
        item.displaySpecial != nil ? pink : areaColor(item.area)
    }
    static func showsDeadlineFlag(_ item: DeadlineItem) -> Bool {
        item.displayDeadline
    }
    // Color alone isn't enough to distinguish the columns, especially when
    // a user chooses the same swatch for both, or a special day uses pink.
    static func itemLabel(_ item: DeadlineItem) -> String {
        "\(item.displayTitle)\n\(FormDates.stamp(item)) · \(item.area.displayName)"
    }
    static func dayBackground(_ date: Date, today: Date) -> Color {
        let cal = FormDates.calendar
        if cal.isDate(date, inSameDayAs: today) { return Color(red: 0.318, green: 0.376, blue: 0.443) }
        return cal.isDateInWeekend(date) ? Color(red: 0.243, green: 0.29, blue: 0.345) : base
    }
    static func laneTint(_ date: Date, today: Date) -> Color {
        let cal = FormDates.calendar
        if cal.isDate(date, inSameDayAs: today) { return blue.opacity(0.14) }
        return cal.isDateInWeekend(date) ? eventBase.opacity(0.14) : .clear
    }
    static func range(_ item: DeadlineItem) -> String {
        let t = FormDates.clock
        let start = t.string(from: item.due)
        guard let end = item.end else {
            return item.isPointReminder ? L(start + " 提醒", "Reminder " + start) : L(start + " 截止", "Due " + start)
        }
        return start + "–" + t.string(from: end)
    }
}

struct DeadlineFlag: View {
    var size: CGFloat = 10
    var body: some View {
        Image(systemName: "flag.fill")
            .font(.system(size: size, weight: .medium))
            .foregroundStyle(WeekInk.orange).fixedSize()
            .accessibilityLabel(L("截止", "Deadline"))
    }
}

private struct WeekButtonStyle: ButtonStyle {
    var prominent = false
    func makeBody(configuration: Configuration) -> some View {
        Surface(config: configuration, prominent: prominent)
    }
    struct Surface: View {
        let config: ButtonStyle.Configuration
        let prominent: Bool
        @State private var hover = false
        var body: some View {
            config.label.font(.system(size: 13, weight: .medium))
                .foregroundStyle(prominent ? WeekInk.base : WeekInk.ink)
                .padding(.horizontal, 8).frame(minWidth: 28, minHeight: 29)
                .background(prominent ? WeekInk.blue : (hover ? WeekInk.grid : .clear),
                            in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
                .opacity(config.isPressed ? 0.62 : 1)
                .onHover { hover = $0 }
        }
    }
}

// Reuse the footer so a pending deletion never covers a time slot or the
// inspector. Observe the queue here, away from the schedule's layout work.
private struct WeekFooterStatus<Legend: View>: View {
    @ObservedObject var queue: DeletionQueue
    let visible: Bool
    @ViewBuilder let legend: () -> Legend

    var body: some View {
        if visible, let latest = queue.pending.last {
            HStack(spacing: 9) {
                Image(systemName: "trash").foregroundStyle(WeekInk.soft).accessibilityHidden(true)
                Text(verbatim: L("已删除「\(latest.item.displayTitle)」", "Deleted “\(latest.item.displayTitle)”"))
                    .lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if queue.pending.count > 1 {
                    Text(L("\(queue.pending.count) 条可撤销", "\(queue.pending.count) to undo")).foregroundStyle(WeekInk.soft).fixedSize()
                }
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Text(L("\(latest.remainingSeconds) 秒", "\(latest.remainingSeconds)s")).monospacedDigit()
                        .foregroundStyle(WeekInk.blue).frame(width: 36, alignment: .trailing)
                }.id(latest.id)
                Button {
                    guard queue.pending.last?.id == latest.id else { return }
                    queue.undoLatest()
                } label: {
                    Text(L("撤销 ⌘Z", "Undo ⌘Z")).fixedSize()
                }
                .buttonStyle(WeekButtonStyle(prominent: true))
                .accessibilityIdentifier("week.undoDeletion")
                .accessibilityLabel(L("撤销删除\(latest.item.displayTitle)", "Undo deletion of \(latest.item.displayTitle)"))
                .help(L("撤销最近一次删除，连续按 ⌘Z 可依次恢复", "Undo the last deletion. Press ⌘Z again to restore earlier items."))
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(WeekInk.ink)
            .padding(.leading, 10).padding(.trailing, 2).frame(height: 33)
            .background(WeekInk.eventBase, in: RoundedRectangle(cornerRadius: 8))
            .softenSnow()
        } else {
            legend()
        }
    }
}

struct WeekView: View {
    let start: Date
    var dayCount: Int = 7
    let items: [DeadlineItem]
    let now: Date
    @ObservedObject var session: WeekSession
    @ObservedObject var access: CalendarAccess
    let appearance: MemoAppearance
    let action: (WeekAction) -> Void
    var previewClock: Date? = nil
    @State private var area: ItemArea?
    @State private var selectedDate: Date?
    @State private var showSidebar = true
    @State private var showPicker = false
    @State private var showDay: Date?
    @State private var hour: CGFloat = 54
    @State private var centerRequest = 0
    @State private var recognizedDate: Date?
    @StateObject private var pan = WeekPan()
    private let gutter: CGFloat = 66
    private let cal = FormDates.calendar
    private var visibleStart: Date {
        guard let shift = pan.shift else { return start }
        return cal.date(byAdding: .day, value: shift, to: start)!
    }
    private func contains(_ date: Date) -> Bool {
        let first = visibleStart
        return date >= first && date < cal.date(byAdding: .day, value: dayCount, to: first)!
    }
    private func weekTitle(compact: Bool) -> String {
        let start = visibleStart
        let end = cal.date(byAdding: .day, value: dayCount - 1, to: start)!
        let a = cal.component(.year, from: start), b = cal.component(.year, from: end)
        let m = cal.component(.month, from: start), n = cal.component(.month, from: end)
        let first = cal.component(.day, from: start), last = cal.component(.day, from: end)
        if compact { return "\(m)/\(first) – \(n)/\(last)" }
        if AppLanguage.isEnglish {
            let style = Date.FormatStyle.dateTime.month(.abbreviated).day().locale(AppLanguage.locale)
            let left = start.formatted(style), right = end.formatted(style)
            if a != b { return "\(left), \(a) – \(right), \(b)" }
            let range = m == n ? "\(left)–\(last)" : "\(left) – \(right)"
            return a == cal.component(.year, from: now) ? range : "\(range), \(a)"
        }
        if a != b { return "\(a)/\(m)/\(first) – \(b)/\(n)/\(last)" }
        let year = a == cal.component(.year, from: now) ? "" : "\(a) 年 "
        return year + (m == n ? "\(m) 月 \(first) – \(last) 日" : "\(m) 月 \(first) 日 – \(n) 月 \(last) 日")
    }

    private func step(_ amount: Int) {
        if let d = cal.date(byAdding: .day, value: amount, to: start) { beginAt(d) }
    }
    private func beginAt(_ day: Date) {
        pan.cancel()
        session.releaseSelection()
        showDay = nil
        let first = cal.startOfDay(for: day)
        selectedDate = first
        if first != start { action(.navigate(first)) }
    }
    private func today() {
        beginAt(WeekLayout.initialStart(containing: now, dayCount: dayCount))
        selectedDate = now
        centerRequest += 1
    }
    private var focusDate: Date {
        if pan.shift != nil { return visibleStart }
        if let selectedDate, contains(selectedDate) { return selectedDate }
        return contains(now) ? now : start
    }
    private func selectDay(_ day: Date) {
        session.releaseSelection()
        selectedDate = day
        if !contains(day) { action(.navigate(WeekLayout.initialStart(containing: day, dayCount: dayCount))) }
    }
    private func openItem(_ item: DeadlineItem) {
        if session.request?.item?.id == item.id {
            session.focusSelection()
            return
        }
        guard session.draft?.id != item.id else { return }
        action(.edit(item))
    }
    private func icon(_ symbol: String, _ name: String, _ task: @escaping () -> Void) -> some View {
        Button(action: task) { Image(systemName: symbol) }
            .help(name).accessibilityLabel(name)
    }
    private func changeCount(_ count: Int) {
        guard count != dayCount else { return }
        pan.cancel()
        session.releaseSelection()
        showDay = nil
        if focusDate >= cal.date(byAdding: .day, value: count, to: start)! { selectedDate = start }
        action(.displayDays(count))
    }

    @ViewBuilder private func dayPicker(width: CGFloat) -> some View {
        if width < 655 {
            Menu {
                ForEach(WeekLayout.dayCounts, id: \.self) { count in
                    Button { changeCount(count) } label: {
                        if count == dayCount { Label(L("\(count) 天", "\(count) days"), systemImage: "checkmark") }
                        else { Text(L("\(count) 天", "\(count) days")) }
                    }
                }
            } label: {
                Text(L("\(dayCount) 天", "\(dayCount)d")).foregroundStyle(WeekInk.blue).fontWeight(.semibold)
            }.menuStyle(.borderlessButton).fixedSize().help(L("显示天数", "Days shown"))
        } else {
            HStack(spacing: 1) {
                ForEach(WeekLayout.dayCounts, id: \.self) { count in
                    Button { changeCount(count) } label: {
                        Text(L("\(count) 天", "\(count)d"))
                            .font(.system(size: 12, weight: count == dayCount ? .semibold : .medium))
                            .foregroundStyle(count == dayCount ? WeekInk.eventBase : WeekInk.ink)
                            .frame(width: width < 770 ? 33 : 40, height: 26)
                            .background(count == dayCount ? WeekInk.blue : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("week.dayCount.\(count)")
                    .accessibilityLabel(L("显示 \(count) 天", "Show \(count) days"))
                    .accessibilityAddTraits(count == dayCount ? [.isSelected] : [])
                    .help(L("从当前首日开始显示 \(count) 天", "Show \(count) days from the current start date"))
                }
            }.buttonStyle(.plain).padding(3)
             .background(.black.opacity(0.19), in: RoundedRectangle(cornerRadius: 9))
             .fixedSize()
        }
    }

    private func toolbar(canShow: Bool, width: CGFloat) -> some View {
        HStack(spacing: 3) {
            if canShow {
                icon("sidebar.left", showSidebar ? L("收起月历", "Hide month sidebar") : L("显示月历", "Show month sidebar")) { showSidebar.toggle() }
            }
            Button { showPicker.toggle() } label: {
                HStack(spacing: 5) {
                    Text(verbatim: weekTitle(compact: width < 800))
                        .font(.system(size: width < 800 ? 15 : 18, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.78)
                    Image(systemName: "chevron.down").font(.system(size: 10)).foregroundStyle(WeekInk.soft)
                }
            }.help(weekTitle(compact: false) + L(" · 选择起始日", " · Choose start date"))
             .popover(isPresented: $showPicker) {
                DatePicker(L("选择起始日", "Choose start date"), selection: Binding(get: { start }, set: { day in
                    showPicker = false
                    beginAt(day)
                }), displayedComponents: .date).datePickerStyle(.graphical).labelsHidden().padding()
             }
            icon("chevron.left", L("前移一天", "Previous day")) { step(-1) }.keyboardShortcut(.leftArrow, modifiers: .command)
            Button(L("今天", "Today"), action: today).keyboardShortcut("t", modifiers: .command)
                .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(WeekInk.grid).allowsHitTesting(false) }
            icon("chevron.right", L("后移一天", "Next day")) { step(1) }.keyboardShortcut(.rightArrow, modifiers: .command)
            Spacer(minLength: 8)
            dayPicker(width: width).padding(.trailing, width > 760 ? 12 : 3)
            if !showSidebar || !canShow {
                Menu {
                    Button(L("全部", "All")) { area = nil }
                        .accessibilityIdentifier("week.filter.all")
                    ForEach(ItemArea.allCases, id: \.self) { value in
                        Button { area = value } label: {
                            Label(value.displayName, systemImage: area == value ? "checkmark.circle.fill" : "circle.fill")
                                .foregroundStyle(WeekInk.areaColor(value))
                        }
                        .accessibilityIdentifier("week.filter.\(value.columnID)")
                        .accessibilityAddTraits(area == value ? [.isSelected] : [])
                    }
                } label: {
                    Image(systemName: area == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                        .foregroundStyle(area.map { WeekInk.areaColor($0) } ?? WeekInk.ink)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel(L("按分栏筛选", "Filter by column"))
                    .accessibilityValue(area?.displayName ?? L("全部", "All"))
                    .help(L("按分栏筛选", "Filter by column") + " · " + (area?.displayName ?? L("全部", "All")))
            }
            icon("rectangle.on.rectangle", L("显示桌面便签", "Show desktop notes")) { action(.note) }
            icon("list.bullet", L("全部事项", "All Items")) { action(.list) }
            if !access.localOnly {
                icon("arrow.clockwise", L("刷新日历", "Refresh calendars")) { action(.refresh) }.keyboardShortcut("r", modifiers: .command)
            }
            icon("slider.horizontal.3", L("分栏与日历设置", "Column and calendar settings")) { action(.settings) }
            Button { action(.newItem(focusDate, area ?? .work)) } label: {
                HStack(spacing: 4) { Image(systemName: "plus"); Text(L("新建", "New")) }.padding(.horizontal, 4)
            }.buttonStyle(WeekButtonStyle(prominent: true)).padding(.leading, 6)
              .keyboardShortcut("n", modifiers: .command)
        }
        .buttonStyle(WeekButtonStyle()).padding(.horizontal, 15).frame(height: 54)
    }

    private func dayLabel(_ day: WeekDay, column: CGFloat) -> some View {
        let index = (cal.component(.weekday, from: day.date) + 5) % 7
        let chinese = ChineseDay(day.date, on: .week)
        let active = cal.isDate(day.date, inSameDayAs: now)
        let tag = chinese.shiftLabel
        let weekdays = AppLanguage.isEnglish
            ? (column < 58 ? ["Mo","Tu","We","Th","Fr","Sa","Su"] : ["Mon","Tue","Wed","Thu","Fri","Sat","Sun"])
            : ["周一","周二","周三","周四","周五","周六","周日"]
        let open = { selectDay(day.date); showDay = day.date }
        return Button(action: open) {
            VStack(spacing: 2) {
                HStack(spacing: column < 65 ? 1 : 5) {
                    Text(weekdays[index])
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(active ? WeekInk.red : WeekInk.soft)
                    Text(String(cal.component(.day, from: day.date)))
                        .font(.system(size: 16, weight: .semibold, design: .rounded))
                        .foregroundStyle(active ? .white : WeekInk.ink)
                        .frame(width: 28, height: 28)
                        .background(active ? WeekInk.red : Color.clear, in: Circle())
                }
                HStack(spacing: 3) {
                    Text(chinese.occasionLabel(compact: column < 105) ?? chinese.lunarLabel)
                        .foregroundStyle(chinese.hasFestival ? WeekInk.orange : (chinese.hasOccasion ? WeekInk.green : WeekInk.soft))
                    if !tag.isEmpty { Text(tag).foregroundStyle(chinese.isWork ? WeekInk.orange : WeekInk.green) }
                }.lineLimit(1).font(.system(size: 11)).minimumScaleFactor(0.75)
            }.frame(maxWidth: .infinity, minHeight: 57).contentShape(Rectangle())
        }.buttonStyle(.plain)
          .overlay {
              SlotInput(selection: .constant(nil), allowDrag: false, pan: pan, column: column,
                        move: step, select: open, finish: { _ in })
          }
          .accessibilityLabel(FormDates.date.string(from: day.date) + " · " + chinese.detailLabel)
          .help(chinese.detailLabel + L(" · 单击查看当天安排，横拖平移日期", " · Click to view the day’s events. Drag horizontally to change dates."))
          .popover(isPresented: Binding(get: { showDay == day.date }, set: { if !$0 { showDay = nil } })) {
              focusedList(day)
          }
    }

    private func focusedList(_ day: WeekDay) -> some View {
        let rows = day.allDay + day.blocks.map(\.item)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(FormDates.date.string(from: day.date)).font(.headline)
                Spacer()
                Button(L("添加", "Add")) { showDay = nil; action(.newItem(day.date, area ?? .work)) }
            }
            if rows.isEmpty { Text(L("当天暂无安排", "Nothing scheduled")).foregroundStyle(.secondary).padding(.vertical, 10) }
            else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(rows) { item in
                            Button { showDay = nil; openItem(item) } label: {
                                HStack(spacing: 9) {
                                    Circle().fill(WeekInk.accent(item)).frame(width: 7, height: 7)
                                    if WeekInk.showsDeadlineFlag(item) { DeadlineFlag() }
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(verbatim: item.displayTitle).lineLimit(3).multilineTextAlignment(.leading)
                                        Text(FormDates.stamp(item)).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                }.padding(.vertical, 5).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                             .help(WeekInk.itemLabel(item))
                             .accessibilityLabel(WeekInk.itemLabel(item))
                        }
                    }
                }.frame(height: min(340, CGFloat(rows.count)*55))
            }
        }.padding(16).frame(width: 332)
    }

    // A selected item may be rendered from a normalized form draft. Capture
    // the original, including its calendar link, for comparisons and writes.
    private func draggable(_ shown: DeadlineItem) -> DeadlineItem? {
        guard !session.busy, !session.dirty, shown.special == nil else { return nil }
        let item: DeadlineItem
        if session.draft?.id == shown.id {
            guard let saved = session.request?.item else { return nil }
            item = saved
        } else { item = shown }
        if item.isExternal { return access.canEditImported(item) ? item : nil }
        return access.destination(for: item, replacing: item) == .unavailable ? nil : item
    }

    private func preview(_ value: DeadlineItem?) {
        if session.dragPreview != value { session.dragPreview = value }
    }

    private func commit(_ original: DeadlineItem, _ result: DeadlineItem) {
        if contains(result.due) { selectedDate = result.due }
        action(.reschedule(original, result))
    }

    private func allDay(_ day: WeekDay, rows: Int, column: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            SlotInput(selection: .constant(nil), allowDrag: false, pan: pan, column: column,
                      move: step, select: { selectDay(day.date) }) { _ in
                let end = cal.dateInterval(of: .day, for: day.date)!.end
                action(.add(day.date, end, true, area ?? .work))
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
             .help(L("双击新建全天行程", "Double-click to add an all-day event")).accessibilityLabel(L("新建全天行程", "New all-day event"))
            VStack(alignment: .leading, spacing: 2) {
                ForEach(day.allDay.prefix(day.allDay.count > rows ? rows-1 : rows)) { item in
                    let tint = WeekInk.accent(item)
                    let source = draggable(item)
                    let open = { selectedDate = day.date; openItem(item) }
                    Button(action: open) {
                        HStack(spacing: 4) {
                            if let kind = item.displaySpecial {
                                Image(systemName: kind == .birthday ? "birthday.cake.fill" : "heart.fill")
                            } else if item.displayDeadline {
                                DeadlineFlag()
                            }
                            if item.repeatInstance != nil { Image(systemName: item.isRepeatException ? "repeat.1" : "repeat").font(.system(size: 10)) }
                            Text(verbatim: item.displayTitle).lineLimit(1)
                        }.font(.system(size: 11.5, weight: .medium))
                            .padding(.horizontal, 5).frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
                            .foregroundStyle(tint).background(tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 5))
                            .background(WeekInk.eventBase, in: RoundedRectangle(cornerRadius: 5))
                            .overlay {
                                if session.draft?.id == item.id {
                                    RoundedRectangle(cornerRadius: 5).strokeBorder(tint, style: StrokeStyle(lineWidth: 1.3, dash: [4, 2]))
                                }
                            }
                    }.buttonStyle(.plain)
                     .opacity(session.dragPreview?.id == item.id ? 0.4 : 1)
                     .overlay {
                         WeekDragInput(item: source, day: day.date, start: start, dayCount: dayCount,
                                       column: column, xOffset: 4, hour: hour,
                                       top: false, bottom: false, open: open, preview: preview, drop: commit)
                     }
                     .accessibilityLabel(WeekInk.itemLabel(item))
                     .help(WeekInk.itemLabel(item) + (source == nil ? "" : L(" · 左右拖动改日期", " · Drag sideways to change the date")))
                }
                if day.allDay.count > rows {
                    Button(L("另有 \(day.allDay.count-rows+1) 项", "+\(day.allDay.count-rows+1) more")) { showDay = day.date }
                        .buttonStyle(.plain).font(.caption).foregroundStyle(WeekInk.blue)
                        .frame(height: 20)
                }
            }.padding(.horizontal, 4)
            if let proposal = session.dragPreview, proposal.allDay == true,
               proposal.intersects(day.date, until: cal.dateInterval(of: .day, for: day.date)!.end) {
                Text(verbatim: proposal.displayTitle).font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1).padding(.horizontal, 5).frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
                    .foregroundStyle(WeekInk.eventBase)
                    .background(WeekInk.accent(proposal), in: RoundedRectangle(cornerRadius: 5))
                    .padding(.horizontal, 4).allowsHitTesting(false)
            }
        }.frame(height: CGFloat(rows)*22)
    }

    private func headings(_ layout: WeekLayout, column: CGFloat) -> some View {
        let n = min(3, max(1, layout.days.map { $0.allDay.count }.max() ?? 0))
        return HStack(alignment: .top, spacing: 0) {
            VStack(spacing: 0) {
                Text(zoneName).frame(height: 57)
                Text(L("全天", "All day")).frame(height: CGFloat(n)*22)
            }.font(.system(size: 11)).foregroundStyle(WeekInk.soft).frame(width: gutter)
            WeekStrip(days: layout.days, count: dayCount, column: column, motion: pan.motion) { day in
                VStack(spacing: 0) {
                    dayLabel(day, column: column)
                    allDay(day, rows: n, column: column)
                }.frame(width: column).padding(.bottom, 4)
                 .background(WeekInk.dayBackground(day.date, today: now))
                 .overlay(alignment: .leading) { WeekRule() }
            }
        }
    }

    private var zoneName: String {
        let mins = TimeZone.current.secondsFromGMT(for: visibleStart) / 60
        let hours = abs(mins) / 60
        let sign = mins < 0 ? "−" : "+"
        let fraction = abs(mins) % 60
        return "GMT" + sign + String(hours) + (fraction > 0 ? String(format: ":%02d", fraction) : "")
    }

    var tracksCurrentTime: Bool {
        previewClock == nil && session.clockVisible && contains(now)
    }

    private func schedule(_ layout: WeekLayout, column: CGFloat) -> some View {
        let total = 24 * hour
        let width = column * CGFloat(dayCount) + gutter
        return ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                ZStack(alignment: .topLeading) {
                    VStack(spacing: 0) {
                        ForEach(0..<24, id: \.self) { h in
                            Color.clear.frame(width: gutter, height: hour).id(h)
                        }
                    }.allowsHitTesting(false)
                    HStack(spacing: 0) {
                        Color.clear.frame(width: gutter)
                        WeekStrip(days: layout.days, count: dayCount, column: column, motion: pan.motion) { day in
                            TimeLane(day: day, start: start, dayCount: dayCount, pan: pan, move: step,
                                     hour: hour, column: column, now: now, area: area ?? .work,
                                     draftID: session.draft?.id, select: { selectDay(day.date) }, openItem: openItem, action: action,
                                     draggingID: session.dragPreview?.id, draggable: draggable, preview: preview, commit: commit)
                        }
                    }.frame(width: width, height: total)
                    if let proposal = session.dragPreview, proposal.allDay != true {
                        WeekDropPreview(item: proposal, start: start, dayCount: dayCount, hour: hour, column: column, gutter: gutter)
                            .frame(width: width, height: total, alignment: .topLeading)
                            .allowsHitTesting(false)
                    }
                    ClockOverlay(start: visibleStart, dayCount: dayCount, motion: pan.motion,
                                 fixedTime: tracksCurrentTime ? nil : (previewClock ?? now),
                                 hour: hour, gutter: gutter, column: column)
                        .frame(width: width, height: total)
                        .allowsHitTesting(false)
                }.frame(width: width, height: total)
            }
            // External creation can arrive before the window exists or while
            // the user is already browsing another day in the same week.
            .onChange(of: session.request?.id, initial: true) { previous, current in
                guard let edit = session.request, edit.revealInWeek else {
                    if previous == current { DispatchQueue.main.async { snap(proxy) } }
                    return
                }
                selectedDate = edit.start
                showDay = nil
                showPicker = false
                if let filter = area, filter != edit.area { area = nil }
                DispatchQueue.main.async {
                    guard session.request?.id == edit.id else { return }
                    proxy.scrollTo(cal.component(.hour, from: edit.start), anchor: .center)
                }
            }
            .onChange(of: centerRequest) { _, _ in snap(proxy) }
            .onChange(of: recognizedDate) { _, value in
                guard let value else { return }
                DispatchQueue.main.async { proxy.scrollTo(cal.component(.hour, from: value), anchor: .center) }
            }
            .onChange(of: hour) { _, _ in DispatchQueue.main.async { snap(proxy) } }
        }
    }

    private func snap(_ proxy: ScrollViewProxy) {
        let target = cal.component(.hour, from: now)
        proxy.scrollTo(target, anchor: .center)
    }

    private func footer(width: CGFloat) -> some View {
        HStack(spacing: width > 715 ? 14 : 9) {
            if let dragged = session.dragPreview {
                if WeekInk.showsDeadlineFlag(dragged) {
                    DeadlineFlag()
                } else {
                    Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                        .foregroundStyle(WeekInk.accent(dragged))
                }
                Text(FormDates.stamp(dragged)).fontWeight(.semibold).monospacedDigit()
                    .foregroundStyle(WeekInk.ink).lineLimit(1).minimumScaleFactor(0.85)
                Spacer(minLength: 4)
                Text(L("松手保存 · Esc 取消", "Release to save · Esc to cancel")).foregroundStyle(WeekInk.soft).fixedSize()
            } else {
                WeekFooterStatus(queue: session.deletions, visible: session.clockVisible && !session.minimized) {
                    key(ItemArea.work.displayName, WeekInk.areaColor(.work))
                    key(ItemArea.life.displayName, WeekInk.areaColor(.life))
                    HStack(spacing: 4) {
                        DeadlineFlag()
                        Text(L("DDL", "Deadline")).lineLimit(1)
                    }.help(L("截止事项的底色沿用所在栏的颜色", "Flagged deadlines use their column color"))
                    key(L("生日与纪念日", width > 700 ? "Birthdays & anniversaries" : "Special days"), WeekInk.pink)
                    Spacer(minLength: 0)
                    if let message = session.message {
                        Text(message).foregroundStyle(WeekInk.ink).lineLimit(1).minimumScaleFactor(0.85).help(message)
                            .layoutPriority(1)
                    } else if session.dirty {
                        Text(L("保存或取消后可拖动", "Save or cancel to drag")).lineLimit(1)
                    } else {
                        Text(L(width > 795 ? "横滑切换日期 · 双击空白处新建 · 拖动改期 · 拉上下沿调时长" : "横滑切换日期 · 双击新建",
                               width > 795 ? "Swipe to change dates · Double-click to add · Drag to move or resize"
                                           : width > 600 ? "Swipe to browse · Double-click to add" : "Double-click to add"))
                            .lineLimit(1).minimumScaleFactor(0.85)
                    }
                }
            }
            HStack(spacing: 5) {
                icon("minus", L("缩小小时格", "Reduce hour height")) { hour = max(40, hour-8) }.disabled(hour <= 40)
                Text(L("1 小时", "1 hr")).monospacedDigit()
                icon("plus", L("放大小时格", "Increase hour height")) { hour = min(94, hour+8) }.disabled(hour >= 94)
            }.buttonStyle(WeekButtonStyle()).fixedSize()
        }.padding(.horizontal, 18).frame(height: 34).font(.system(size: 11)).foregroundStyle(WeekInk.soft)
    }
    private func key(_ name: String, _ color: Color) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(verbatim: name).lineLimit(1).minimumScaleFactor(0.85)
        }.help(name)
    }
    private var shownItems: [DeadlineItem] {
        var visible = items.filter { area == nil || $0.area == area }
        if var draft = session.draft, let request = session.request {
            visible.removeAll { $0.id == request.item?.id }
            if draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                draft.title = draft.special?.displayName ?? (draft.isPlan ? L("新行程", "New Event") : L("新截止事项", "New Deadline"))
            }
            draft.source = request.item?.source
            visible.append(draft)
        }
        return visible
    }

    private func center(width: CGFloat, canShow: Bool) -> some View {
        let column = max(1, (width - gutter) / CGFloat(dayCount))
        let layout = WeekLayout(start: visibleStart, items: shownItems, hourHeight: hour,
                                dayCount: dayCount, includeNeighbors: pan.shift != nil)
        return VStack(spacing: 0) {
            toolbar(canShow: canShow, width: width)
            WeekRule(vertical: false)
            VStack(spacing: 0) {
                headings(layout, column: column).softenSnow()
                WeekRule(vertical: false)
                schedule(layout, column: column)
                    .background {
                        if !session.minimized {
                            WeekBackdrop(appearance: appearance)
                                .padding(.leading, gutter)
                                .allowsHitTesting(false)
                        }
                    }
            }
            .background { WeekWheelInput(pan: pan, column: column, commit: step) }
            WeekRule(vertical: false)
            footer(width: width)
        }.frame(width: width).clipped()
    }

    private func inspector(_ edit: WeekEditRequest) -> some View {
        WeekInspector(request: edit, access: access, session: session,
            onSave: { action(.save(edit, $0)) },
            onDelete: { action(.delete($0)) },
            onMove: { action(.move($0, $1)) },
            onClose: { session.clear() },
            onDirty: { if edit.id == session.request?.id { session.dirty = $0 } },
            onDraft: { if edit.id == session.request?.id, $0 != session.draft { session.draft = $0 } },
            onReveal: { date in
                guard edit.id == session.request?.id else { return }
                selectDay(date)
                recognizedDate = date
            }
        )
        .id(edit.id)
        .disabled(session.busy)
        .overlay { if session.busy { ProgressView() } }
        .frame(width: 304).background(WeekInk.side)
    }

    var body: some View {
        GeometryReader { geo in
            let canShow = session.request == nil || geo.size.width >= 1110
            let left = canShow && showSidebar
            let width = max(540, geo.size.width - (left ? 223 : 0) - (session.request == nil ? 0 : 305))
            HStack(spacing: 0) {
                if left {
                    WeekSidebar(start: visibleStart, dayCount: dayCount, now: now, selectedDate: focusDate,
                                items: items, area: $area, selectDay: beginAt, openItem: openItem, settings: { action(.settings) },
                                appearance: { action(.appearance) })
                        .frame(width: 222).background(WeekInk.side)
                    WeekRule()
                }
                center(width: width, canShow: canShow)
                if let edit = session.request {
                    WeekRule()
                    inspector(edit).softenSnow()
                }
            }.frame(width: geo.size.width, height: geo.size.height)
        }
        .background(WeekInk.base).foregroundStyle(WeekInk.ink)
        .modifier(SkinFrame(settings: appearance.skins, surface: .week))
        .onChange(of: start) { _, _ in pan.cancel(); session.releaseSelection() }
        .onChange(of: dayCount) { _, _ in pan.cancel(); session.releaseSelection() }
        .onDisappear { pan.cancel() }
        .onChange(of: area) { _, _ in session.releaseSelection() }
        .background(WeekInk.base)
        .environment(\.locale, AppLanguage.locale)
        .environment(\.calendar, FormDates.calendar)
        .environment(\.colorScheme, .dark)
    }
}

private struct WeekRule: View {
    var vertical = true
    var body: some View {
        Rectangle().fill(WeekInk.grid).frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
            .allowsHitTesting(false)
    }
}

private struct ClockOverlay: View {
    let start: Date
    let dayCount: Int
    @ObservedObject var motion: WeekPan.Motion
    let fixedTime: Date?
    let hour: CGFloat
    let gutter: CGFloat
    let column: CGFloat

    var body: some View {
        // Keep the hour labels in the same scroll view even without a live marker.
        if let fixedTime {
            draw(at: fixedTime)
        } else {
            TimelineView(.periodic(from: Date(timeIntervalSince1970: 0), by: 5)) { context in
                draw(at: context.date)
            }
        }
    }
    private func draw(at current: Date) -> some View {
        let c = FormDates.calendar
        let today = c.startOfDay(for: current)
        let index = c.dateComponents([.day], from: start, to: today).day ?? -1
        let x = (CGFloat(index) + motion.fraction) * column
        let extent = CGFloat(dayCount) * column
        let onScreen = x < extent && x + column > 0
        let y = CGFloat(WeekLayout.minute(current)) * hour / 60
        let bar = max(10, min(hour * 24-10, y))
        return ZStack(alignment: .topLeading) {
            ForEach(0..<24, id: \.self) { h in
                let value = CGFloat(h) * hour
                if !onScreen || abs(value-bar) >= 16 {
                    Text(verbatim: String(format: "%02d:00", h))
                        .font(.system(size: 11).monospacedDigit()).foregroundStyle(WeekInk.soft)
                        .frame(width: gutter-10, height: 16, alignment: .trailing)
                        .offset(y: max(0, value-8))
                }
            }
            if onScreen {
                let left = gutter + max(0, x)
                let length = min(extent, x + column) - max(0, x)
                Rectangle().fill(WeekInk.red.opacity(0.38))
                    .frame(width: extent + 6, height: 0.85).offset(x: gutter-6, y: y-0.4)
                Rectangle().fill(WeekInk.red)
                    .frame(width: length, height: 2).offset(x: left, y: y-1)
                Circle().fill(WeekInk.red).frame(width: 6, height: 6).offset(x: left-3, y: y-3)
                Text(FormDates.clock.string(from: current)).font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white).frame(width: 45, height: 19)
                    .background(WeekInk.red, in: RoundedRectangle(cornerRadius: 5))
                    .offset(x: gutter-51, y: bar-9.5)
            }
        }.frame(width: gutter + extent, height: 24*hour, alignment: .topLeading)
    }
}

private struct TimeLane: View {
    let day: WeekDay
    let start: Date
    let dayCount: Int
    let pan: WeekPan
    let move: (Int) -> Void
    let hour: CGFloat
    let column: CGFloat
    let now: Date
    let area: ItemArea
    let draftID: UUID?
    let select: () -> Void
    let openItem: (DeadlineItem) -> Void
    let action: (WeekAction) -> Void
    let draggingID: UUID?
    let draggable: (DeadlineItem) -> DeadlineItem?
    let preview: (DeadlineItem?) -> Void
    let commit: (DeadlineItem, DeadlineItem) -> Void
    @State private var hoveredEvent: UUID?
    @State private var drag: SlotSelection?
    @State private var hoverY: CGFloat?

    private func selected(_ input: SlotSelection) -> (Date, Date) {
        let a = input.firstY, b = input.lastY
        let click = abs(b-a) < 4
        let low = max(0, min(24 * hour-1, click ? a : min(a,b)))
        let upper = ceil(max(a,b) / hour * 4) * 15
        let start = WeekLayout.slot(on: day.date, minute: Double(low / hour * 60))
        if click { return (start, start.addingTimeInterval(3600)) }
        let midnight = FormDates.calendar.dateInterval(of: .day, for: day.date)!.end
        let end = upper >= 1440 ? midnight : WeekLayout.slot(on: day.date, minute: Double(upper))
        return (start, max(end, start.addingTimeInterval(900)))
    }

    private var slots: some View {
        let tint = WeekInk.areaColor(area)
        return ZStack(alignment: .topLeading) {
            WeekInk.laneTint(day.date, today: now)
            VStack(spacing: 0) {
                ForEach(0..<24, id: \.self) { _ in
                    Color.clear.frame(width: column, height: hour)
                        .overlay(alignment: .top) { WeekRule(vertical: false) }
                }
            }
            if let drag {
                let (from,to) = selected(drag)
                let y = CGFloat(WeekLayout.minute(from)) * hour / 60
                let h = CGFloat(to.timeIntervalSince(from)) * hour / 3600
                let label = FormDates.clock.string(from: from) + "–" + FormDates.clock.string(from: to)
                Text(label).font(.system(size: 11, weight: .medium)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.8).padding(4).foregroundStyle(tint)
                    .frame(width: column-5, height: max(19,h), alignment: .topLeading)
                    .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 5))
                    .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(tint) }
                    .offset(x: 2, y: y)
            } else if let hoverY, draggingID == nil {
                let y = max(0,min(23 * hour, floor(hoverY / hour) * hour))
                Rectangle().fill(tint.opacity(0.045)).frame(width: column,height: hour).offset(y:y)
            }
        }.frame(width: column, height: 24*hour).clipped()
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let point): hoverY = point.y
                case .ended: hoverY = nil
                }
            }
            .overlay {
                SlotInput(selection: $drag, pan: pan, column: column, move: move, select: select) { input in
                    let (from,to) = selected(input)
                    action(.add(from, to, false, area))
                }
            }
    }

    private func tile(_ block: WeekBlock) -> some View {
        let w = (column - 3) / CGFloat(block.columns)
        let x: CGFloat = 2 + CGFloat(block.column)*w
        let item = block.item
        let original = draggable(item)
        let open: () -> Void = {
            select()
            openItem(item)
        }
        let input = WeekDragInput(item: original, day: day.date, start: start, dayCount: dayCount,
                                  column: column, xOffset: x, hour: hour,
                                  top: item.isPlan && !block.continuesBefore, bottom: item.isPlan && !block.continuesAfter,
                                  open: open, preview: preview, drop: commit)
        let tip = item.isPlan
            ? L("\n拖动改期，拉上下沿调整起止时间", "\nDrag to move. Drag the top or bottom edge to change the start or end time.")
            : L("\n拖动调整截止时间", "\nDrag to change the deadline.")
        let label = WeekInk.itemLabel(item) + (item.source.map { "\n" + $0 } ?? "")
        return WeekEventTile(block: block, width: max(1, w-2), isDraft: block.id == draftID,
                             canDrag: original != nil, hover: hoveredEvent == block.id, open: open)
            .opacity(block.id == draggingID ? 0.35 : 1)
            .softenSnow()
            .overlay { input }
            .onHover { inside in
                if inside { hoveredEvent = block.id }
                else if hoveredEvent == block.id { hoveredEvent = nil }
            }
            .help(label + (original == nil ? "" : tip))
            .offset(x: x, y: block.top + 0.5)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            slots
            ForEach(day.blocks) { block in
                tile(block)
            }
        }
        .frame(width: column, height: hour*24, alignment: .topLeading)
        .overlay(alignment: .leading) { WeekRule() }.clipped()
    }
}

private struct WeekEventTile: View {
    let block: WeekBlock
    let width: CGFloat
    let isDraft: Bool
    let canDrag: Bool
    let hover: Bool
    let open: () -> Void
    var body: some View {
        let item = block.item
        let tint = WeekInk.accent(item)
        let height = block.height - 1.5
        let large = height >= 37
        let title = (block.continuesBefore ? "↳ " : "") + item.displayTitle + (block.continuesAfter ? " ↗" : "")
        let time = WeekInk.range(item)
        let clock = FormDates.clock.string(from: item.due)
        return Button(action: open) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 3) {
                    if item.displaySpecial == .anniversary {
                        Image(systemName: "heart.fill").font(.system(size: 10))
                    } else if item.isPointReminder && !item.displayDeadline {
                        Image(systemName: "bell.fill").font(.system(size: 10))
                    } else if WeekInk.showsDeadlineFlag(item) {
                        DeadlineFlag()
                    }
                    if item.repeatInstance != nil && width > 65 { Image(systemName: item.isRepeatException ? "repeat.1" : "repeat").font(.system(size: 10)) }
                    if !item.isPlan && width >= 116 {
                        Text(clock).monospacedDigit().fixedSize()
                    }
                    Text(verbatim: title).lineLimit(large && height > 59 ? 2 : 1)
                }.font(.system(size: 12, weight: .semibold)).multilineTextAlignment(.leading)
                if large {
                    if width >= 68 {
                        Text(time).font(.system(size: 11)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                    } else if width >= 38 {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(clock)
                            if let end = item.end, height >= 75 {
                                Text(FormDates.clock.string(from: end))
                            }
                        }.font(.system(size: 10).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.82)
                    }
                }
            }
            .foregroundStyle(tint).padding(.leading, width < 65 ? 5 : 7).padding(.trailing, 3).padding(.vertical, large ? 4 : 1)
            .frame(width: width, height: height, alignment: large ? .topLeading : .leading)
            .clipped()
            .background(tint.opacity(hover || isDraft ? 0.245 : 0.16))
            .background(WeekInk.eventBase)
            .overlay(alignment: .leading) { Rectangle().fill(tint).frame(width: 3) }
            .overlay {
                if isDraft { RoundedRectangle(cornerRadius: 5).strokeBorder(tint, style: StrokeStyle(lineWidth: 1.5, dash: [4, 2])) }
            }
            .overlay {
                if hover && canDrag && item.isPlan {
                    VStack(spacing: 0) {
                        if !block.continuesBefore { grip(tint) }
                        Spacer(minLength: 0)
                        if !block.continuesAfter { grip(tint) }
                    }.padding(.vertical, 1).allowsHitTesting(false)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .overlay {
                RoundedRectangle(cornerRadius: 5)
                    .strokeBorder(tint.opacity(hover ? 0.73 : 0.36), lineWidth: hover ? 1.25 : 0.8)
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
          .accessibilityLabel(WeekInk.itemLabel(item))
    }
}

private extension WeekEventTile {
    func grip(_ tint: Color) -> some View {
        Capsule().fill(tint).frame(width: min(24, width * 0.33), height: 2.5)
    }
}

/// Keep painted positions consistent with the hour labels and midnight clips
/// while leaving all mouse events attached to the original block.
private struct WeekDropPreview: View {
    let item: DeadlineItem
    let start: Date
    let dayCount: Int
    let hour: CGFloat
    let column: CGFloat
    let gutter: CGFloat

    var body: some View {
        let days = WeekLayout(start: start, items: [item], hourHeight: hour, dayCount: dayCount).days
        let color = WeekInk.accent(item)
        let deadline = WeekInk.showsDeadlineFlag(item) && !item.isPlan
        ZStack(alignment: .topLeading) {
            ForEach(Array(days.enumerated()), id: \.element.id) { index, day in
                if let block = day.blocks.first {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            if deadline { DeadlineFlag() }
                            Text(deadline ? FormDates.clock.string(from: item.due) : WeekInk.range(item))
                                .font(.system(size: 11, weight: .bold).monospacedDigit())
                                .minimumScaleFactor(0.8)
                        }
                        if block.height > 36 {
                            Text(verbatim: item.displayTitle).font(.system(size: 12, weight: .medium))
                        }
                    }.lineLimit(1)
                     .foregroundStyle(deadline ? color : WeekInk.eventBase).padding(.horizontal, 5).padding(.vertical, 2)
                     .frame(width: column - 5, height: block.height - 1,
                            alignment: block.height > 36 ? .topLeading : .leading)
                     .background(color.opacity(deadline ? 0.23 : 0.97), in: RoundedRectangle(cornerRadius: 6))
                     .background(WeekInk.eventBase, in: RoundedRectangle(cornerRadius: 6))
                     .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(deadline ? color : .white.opacity(0.85)) }
                     .shadow(color: .black.opacity(0.26), radius: 5, y: 2)
                     .offset(x: gutter + CGFloat(index) * column + 2, y: block.top)
                }
            }
        }
    }
}

private struct SlotSelection {
    let firstY: CGFloat
    let lastY: CGFloat
}

// Receive the first click even when switching back from a floating editor.
// Only the background of a day is interactive here. Event buttons sit on top.
private struct SlotInput: NSViewRepresentable {
    @Binding var selection: SlotSelection?
    var allowDrag = true
    let pan: WeekPan
    let column: CGFloat
    let move: (Int) -> Void
    let select: () -> Void
    let finish: (SlotSelection) -> Void
    final class Pad: NSView {
        var first: CGFloat?
        var origin = NSPoint.zero
        var horizontal: Bool?
        var pan: WeekPan?
        var column: CGFloat = 0
        var move: ((Int) -> Void)?
        var doubleClick = false
        var allowDrag = true
        var select: (() -> Void)?
        var update: ((SlotSelection?) -> Void)?
        var finish: ((SlotSelection) -> Void)?
        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        private func y(_ e: NSEvent) -> CGFloat { convert(e.locationInWindow, from: nil).y }
        override func mouseDown(with event: NSEvent) {
            pan?.cancel()
            origin = event.locationInWindow
            horizontal = nil
            first = y(event)
            doubleClick = event.clickCount == 2
        }
        override func mouseDragged(with event: NSEvent) {
            guard let first else { return }
            let dx = origin.x - event.locationInWindow.x
            let dy = abs(origin.y - event.locationInWindow.y)
            if horizontal == nil {
                guard max(abs(dx), dy) >= 4 else { return }
                horizontal = abs(dx) > dy
            }
            if horizontal == true {
                pan?.drag(dx / max(1, column))
            } else if allowDrag {
                update?(SlotSelection(firstY: first, lastY: y(event)))
            }
        }
        override func mouseUp(with event: NSEvent) {
            guard let first else { return }
            self.first = nil
            if horizontal == true, let move {
                pan?.drag((origin.x - event.locationInWindow.x) / max(1, column))
                pan?.finish(move)
                horizontal = nil
                return
            }
            update?(nil)
            let last = y(event)
            select?()
            if doubleClick || (allowDrag && abs(first - last) >= 4) {
                finish?(SlotSelection(firstY: first, lastY: last))
            }
        }
    }
    func makeNSView(context: Context) -> Pad { Pad() }
    func updateNSView(_ view: Pad, context: Context) {
        view.pan = pan
        view.column = column
        view.move = move
        view.update = { selection = $0 }
        view.allowDrag = allowDrag
        view.select = select
        view.finish = finish
    }
}
