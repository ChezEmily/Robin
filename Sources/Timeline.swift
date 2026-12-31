// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import AppKit

struct AgendaDay: Identifiable {
    let date: Date
    var id: Date { date }
    let number: Int
    let label: String
    let isToday: Bool
    let rows: [DeadlineItem]
    let chinese: ChineseDay

    func items(in area: ItemArea) -> [DeadlineItem] {
        // Give birthdays and anniversaries the first slot, even during an ongoing plan.
        let regular = rows.filter { $0.displaySpecial == nil && $0.area == area }
        return area == .life ? rows.filter { $0.displaySpecial != nil } + regular : regular
    }
}

struct Agenda {
    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .autoupdatingCurrent
        return c
    }
    static func dayCount(expanded: Bool) -> Int { expanded ? 7 : 3 }

    let now: Date
    let expanded: Bool
    let days: [AgendaDay]
    let month: String
    let overdue: Int

    init(items: [DeadlineItem], now: Date = Date(), expanded: Bool) {
        self.now = now
        self.expanded = expanded
        let cal = Self.calendar
        let today = cal.startOfDay(for: now)
        let open = items.filter { $0.completedAt == nil }.map { $0.occurrence(onOrAfter: today) }.sorted {
            if $0.due == $1.due { return $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            return $0.due < $1.due
        }
        // Read-only historical events should not make the local overdue count grow forever.
        overdue = open.filter { !$0.isPlan && (!$0.isExternal || $0.managedOccurrence == true) && $0.special == nil && $0.due < now }.count
        let count = Self.dayCount(expanded: expanded)
        days = (0..<count).map { i in
            let date = cal.date(byAdding: .day, value: i, to: today)!
            let label: String
            if i == 0 { label = L("今天", "Today") }
            else if i == 1 { label = L("明天", "Tomorrow") }
            else {
                let weekday = cal.component(.weekday, from: date)-1
                label = L("周" + ["日","一","二","三","四","五","六"][weekday],
                          ["Sun","Mon","Tue","Wed","Thu","Fri","Sat"][weekday])
            }
            let limit = cal.date(byAdding: .day, value: 1, to: date)!
            var rows = open.filter { $0.intersects(date, until: limit) }
            if date == today && !expanded {
                // Prioritize what is happening or still ahead over finished visits.
                func rank(_ row: DeadlineItem) -> Int {
                    if let end = row.end {
                        if end <= now { return 4 }
                        if row.allDay == true { return 2 }
                        if row.due <= now { return 0 }
                    } else if row.due < now { return 3 }
                    return 1
                }
                rows.sort { rank($0) < rank($1) }
            }
            return AgendaDay(date: date, number: cal.component(.day, from: date), label: label,
                             isToday: date == today, rows: rows, chinese: ChineseDay(date, on: .note))
        }
        let m1 = cal.component(.month, from: today)
        let m2 = cal.component(.month, from: days.last!.date)
        let months = ["Jan","Feb","Mar","Apr","May","Jun","Jul","Aug","Sep","Oct","Nov","Dec"]
        month = m1 == m2 ? L("\(m1)月", months[m1-1]) :
            L("\(m1)–\(m2)月", months[m1-1] + "–" + months[m2-1])
    }

    var footer: String? {
        overdue > 0 ? L("\(overdue) 项已过期", "\(overdue) overdue") : nil
    }
    static let compactRow: CGFloat = 49
    static let dateStrip: CGFloat = 59
    static let categoryWidth: CGFloat = 60
    static let labelsHeight: CGFloat = 28
    // Size each horizontal band once for the busiest day, keeping the
    // work/life divider aligned without growing taller for every extra item.
    func bandHeight(_ area: ItemArea) -> CGFloat {
        days.contains { $0.items(in: area).count > 1 } ? 93 : 52
    }
    var contentHeight: CGFloat {
        expanded ? Self.dateStrip + bandHeight(.work) + bandHeight(.life)
                 : Self.labelsHeight + CGFloat(days.count) * Self.compactRow
    }
    var chromeHeight: CGFloat { 10 + 32 + 9 + (footer == nil ? 0 : 29) }
    func size(available: CGSize) -> CGSize {
        CGSize(width: min(expanded ? 1000 : 372, available.width - 24),
               height: min(contentHeight + chromeHeight, available.height - 20))
    }
}

enum MemoAction {
    case expand, collapse, week, library, add(Date), edit(DeadlineItem), complete(DeadlineItem)
    case addIn(Date, ItemArea)
    case lock, hide, drag(CGPoint), dropped
}

private struct DragHandle: NSViewRepresentable {
    let unlocked: Bool
    let action: (MemoAction) -> Void
    final class Handle: NSView {
        var unlocked = false
        var action: ((MemoAction) -> Void)?
        private var delta: CGPoint?
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() {
            if unlocked { addCursorRect(bounds, cursor: .openHand) }
        }
        override func mouseDown(with event: NSEvent) {
            guard unlocked, let window else { return }
            let p = NSEvent.mouseLocation
            delta = CGPoint(x: p.x - window.frame.minX, y: p.y - window.frame.minY)
        }
        override func mouseDragged(with event: NSEvent) {
            guard unlocked, let delta else { return }
            let p = NSEvent.mouseLocation
            action?(.drag(CGPoint(x: p.x - delta.x, y: p.y - delta.y)))
        }
        override func mouseUp(with event: NSEvent) {
            guard delta != nil else { return }
            delta = nil
            action?(.dropped)
        }
    }
    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) {
        view.action = action
        view.unlocked = unlocked
        view.window?.invalidateCursorRects(for: view)
    }
}

private struct GlassButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HoverSurface(configuration: configuration)
    }
    private struct HoverSurface: View {
        let configuration: ButtonStyle.Configuration
        @State private var hovered = false
        var body: some View {
            configuration.label.contentShape(Rectangle())
                .background(.white.opacity(configuration.isPressed ? 0.22 : (hovered ? 0.11 : 0)),
                            in: RoundedRectangle(cornerRadius: 6))
                .onHover { hovered = $0 }
        }
    }
}

struct Timeline: View {
    let agenda: Agenda
    let unlocked: Bool
    let size: CGSize
    let act: (MemoAction) -> Void
    @State private var focusedDate: Date?
    private var wide: Bool { agenda.expanded }
    private var focusedDay: AgendaDay? {
        guard wide, let focusedDate else { return nil }
        return agenda.days.first { $0.date == focusedDate }
    }
    private let warm = WeekInk.orange
    private let secondary = Color(red: 0.78, green: 0.85, blue: 0.92)
    private let late = Color(red: 1, green: 0.64, blue: 0.62)
    private let wire = Color(red: 0.73, green: 0.83, blue: 0.94).opacity(0.30)
    private let sky = WeekInk.blue
    private var inset: CGFloat { wide ? 16 : 14 }
    private var dateWidth: CGFloat { wide ? 100 : (AppLanguage.isEnglish ? 76 : 58) }
    private var monthWidth: CGFloat { AppLanguage.isEnglish && agenda.month.contains("–") ? 67 : 52 }
    private var railWidth: CGFloat { dateWidth + 20 }
    private var gutter: CGFloat { wide ? 24 : 16 }
    private var columnWidth: CGFloat { (size.width - 2*inset - railWidth - gutter) / 2 }
    private var addDate: Date { focusedDay?.date ?? agenda.days[0].date }

    private func tool(_ image: String, _ help: String, _ action: MemoAction, width: CGFloat = 25, tint: Color? = nil) -> some View {
        Button { act(action) } label: {
            Image(systemName: image).font(.system(size: image.contains("chevron") ? 11 : 13, weight: .medium))
                .foregroundStyle(tint ?? secondary)
                .frame(width: width, height: 24)
        }.help(help).accessibilityLabel(help)
    }

    private var header: some View {
        HStack(spacing: wide ? 9 : 5) {
            Text(agenda.month).font(.system(size: 16, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.82)
                .frame(width: monthWidth, alignment: .leading).allowsHitTesting(false)
            HStack(spacing: 0) {
                ForEach([3,7], id: \.self) { n in
                    let on = wide == (n == 7)
                    Button {
                        focusedDate = nil
                        if !on { act(n == 7 ? .expand : .collapse) }
                    } label: {
                        Text(L("\(n) 天", "\(n) days")).font(.system(size: 12, weight: .medium))
                            .frame(width: AppLanguage.isEnglish ? 45 : 35, height: 21)
                            .foregroundStyle(on ? Color.white : secondary)
                            .background(.white.opacity(on ? 0.22 : 0), in: RoundedRectangle(cornerRadius: 6))
                    }.help(n == 7 ? L("横向展开七天", "Show seven days across") : L("竖向显示最近三天", "Show three days vertically"))
                }
            }.padding(2).background(.black.opacity(0.20), in: RoundedRectangle(cornerRadius: 8))
            Button { act(.week) } label: {
                HStack(spacing: 4) {
                    Image(systemName: "calendar")
                    Text(L("周历", "Week"))
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(sky)
                .frame(width: 60, height: 24)
                .background(sky.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
            }
            .accessibilityLabel(L("打开周历", "Open Week"))
            .help(L("在独立窗口中按小时查看日程", "View your hourly schedule in a separate window"))
            if let day = focusedDay {
                Button { focusedDate = nil } label: {
                    Label(L("返回七天", "Back to 7 days"), systemImage: "chevron.left")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(sky).padding(.horizontal, 5)
                }
                Text(verbatim: FormDates.date.string(from: day.date))
                    .font(.system(size: 14, weight: .medium))
            }
            Spacer(minLength: 2)
            HStack(spacing: 0) {
                tool("plus.circle.fill", L("在周历中添加事项或行程", "Add a deadline or event in Week"), .add(addDate), tint: .white)
                tool("list.bullet", L("全部事项，包括已完成和七天以外的事项", "All Items, including completed items and later dates"), .library)
                tool(unlocked ? "lock.open.fill" : "lock", unlocked ? L("拖动月份，松开后自动锁定", "Drag the month to move. Release to lock.") : L("解锁位置，拖动月份移动", "Unlock, then drag the month to move"), .lock, tint: unlocked ? warm : secondary)
                tool("eye.slash", L("隐藏到菜单栏", "Hide in menu bar"), .hide)
            }
        }
        .frame(height: 29)
        .background(DragHandle(unlocked: unlocked, action: act))
        .overlay(alignment: .leading) {
            DragHandle(unlocked: unlocked, action: act)
                .frame(width: monthWidth, height: 28)
                .help(unlocked ? L("拖动这里移动便签，松手即锁定", "Drag to move. Release to lock.") : L("位置已锁定", "Position locked"))
        }
    }

    private let mint = WeekInk.green

    private func dayLabel(_ day: AgendaDay) -> some View {
        let d = day.chinese
        let flag = d.shiftLabel
        let note = d.occasionLabel(compact: true) ?? d.lunarLabel
        return Button { act(.add(day.date)) } label: {
            VStack(alignment: wide ? .leading : .center, spacing: 1) {
                HStack(alignment: .lastTextBaseline, spacing: 3) {
                    Text(String(day.number)).font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(day.isToday ? warm : .white.opacity(day.rows.isEmpty ? 0.8 : 0.98))
                    Text(day.label).font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                        .foregroundStyle(day.isToday ? warm : secondary)
                    if wide && !flag.isEmpty { badge(flag, work: d.isWork) }
                }
                HStack(spacing: 3) {
                    Text(wide ? d.lunarLabel : note)
                        .foregroundStyle(!wide && d.occasionLabel(compact: true) != nil ? warm : secondary.opacity(0.9))
                    if wide, let holiday = d.occasionLabel(compact: true) { Text(holiday).foregroundStyle(warm) }
                    if !wide && !flag.isEmpty { badge(flag, work: d.isWork) }
                }.font(.system(size: 11)).lineLimit(1).minimumScaleFactor(0.81)
            }.frame(maxWidth: .infinity, alignment: wide ? .leading : .center)
        }.help("\(FormDates.date.string(from: day.date))  ·  \(d.detailLabel)\n" + L("点此在周历中添加事项或行程", "Click to add a deadline or event in Week"))
    }

    private func badge(_ flag: String, work: Bool) -> some View {
        Text(flag).font(.system(size: 10, weight: .semibold)).foregroundStyle(work ? warm : mint)
            .padding(.horizontal, 2).padding(.vertical, 0.5)
            .background((work ? warm : mint).opacity(0.17), in: RoundedRectangle(cornerRadius: 3))
    }

    private func node(_ day: AgendaDay) -> some View {
        Circle().fill(day.isToday ? warm : secondary.opacity(day.rows.isEmpty ? 0.56 : 1))
            .frame(width: day.isToday || !day.rows.isEmpty ? 7 : 5, height: day.isToday || !day.rows.isEmpty ? 7 : 5)
            .background { if day.isToday { Circle().fill(warm.opacity(0.18)).frame(width: 15, height: 15) } }
    }

    @ViewBuilder
    private func check(_ item: DeadlineItem) -> some View {
        if let special = item.displaySpecial, item.isExternal || item.special != nil {
            Button { act(.edit(item)) } label: {
                Image(systemName: special == .birthday ? "birthday.cake.fill" : "heart.fill")
                    .font(.system(size: 13)).foregroundStyle(WeekInk.pink)
                    .frame(width: 19, height: 22)
            }.help(L("查看", "View ") + special.displayName).accessibilityLabel(special.displayName)
        } else if item.isExternal && item.managedOccurrence != true {
            Button { act(.edit(item)) } label: {
                Image(systemName: "calendar").font(.system(size: 12)).foregroundStyle(WeekInk.accent(item))
                    .frame(width: 19, height: 22)
            }.help(L("查看来源 · ", "View source · ") + (item.source ?? L("日历", "Calendar")))
        } else {
            Button { act(.complete(item)) } label: {
                Circle().strokeBorder(WeekInk.accent(item), lineWidth: 1.2)
                    .frame(width: 13, height: 13).frame(width: 19, height: 22)
            }.help(L("标记为已完成", "Mark as complete")).accessibilityLabel(L("完成\(item.displayTitle)", "Complete \(item.displayTitle)"))
        }
    }

    private func timeLabel(_ item: DeadlineItem, on day: AgendaDay) -> String {
        if let special = item.displaySpecial, item.allDay == true { return special.displayName }
        let c = Agenda.calendar
        func clock(_ date: Date) -> String {
            String(format: "%02d:%02d", c.component(.hour, from: date), c.component(.minute, from: date))
        }
        guard let end = item.end else {
            if item.isPointReminder { return L("提醒 ", "Reminder ") + clock(item.due) }
            if let special = item.displaySpecial { return L("纪念日 ", special.displayName + " ") + clock(item.due) }
            return (item.due < agenda.now && (!item.isExternal || item.managedOccurrence == true) ? L("已过期 ", "Overdue ") : L("截止 ", "Due ")) + clock(item.due)
        }
        if item.allDay == true { return L("全天", "All day") }
        let tomorrow = c.date(byAdding: .day, value: 1, to: day.date)!
        if item.due < day.date {
            return end >= tomorrow ? L("全天 · 跨日", "All day · Ongoing") : L("续至 ", "Until ") + clock(end)
        }
        if end > tomorrow {
            if c.isDate(end, inSameDayAs: tomorrow) {
                return clock(item.due) + L("–次日", "–") + clock(end) + L("", " +1d")
            }
            return clock(item.due) + L(" 起 · 跨日", " · Multi-day")
        }
        return clock(item.due) + "–" + (end == tomorrow ? "24:00" : clock(end))
    }

    private func moreButton(_ day: AgendaDay, count: Int) -> some View {
        Button {
            if wide { focusedDate = day.date }
            else { act(.expand) }
        } label: {
            Text(count > 99 ? "99+" : "+\(count)")
                .font(.system(size: 10.5, weight: .semibold))
                .padding(.horizontal, count < 10 ? 5 : 3).frame(height: 17)
                .background(.white.opacity(0.15), in: Capsule())
        }.fixedSize().help(L("还有 \(count) 项，展开查看", "Show \(count) more"))
            .accessibilityLabel(L("展开查看其余\(count)项", "Show \(count) more"))
    }

    private func row(_ item: DeadlineItem, day: AgendaDay, more: Int = 0) -> some View {
        let detail = focusedDay != nil
        let across = wide && !detail
        let overdue = !item.isPlan && (!item.isExternal || item.managedOccurrence == true) && item.due < agenda.now
        let finished = (item.end ?? .distantFuture) <= agenda.now
        let tint = overdue ? late : WeekInk.accent(item)
        let title = Text(verbatim: item.displayTitle)
            .font(.system(size: detail ? 14 : 13, weight: .medium))
            .lineLimit(detail ? 3 : 1)
            .frame(maxWidth: .infinity, alignment: .leading)
        let time = HStack(spacing: 3) {
            if WeekInk.showsDeadlineFlag(item) { DeadlineFlag(size: detail ? 10 : 9) }
            if item.repeatInstance != nil {
                Image(systemName: item.isRepeatException ? "repeat.1" : "repeat").font(.system(size: 9)).foregroundStyle(tint)
            }
            Text(timeLabel(item, on: day))
                .font(.system(size: detail ? 12.5 : 11.5).monospacedDigit())
                .foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.74)
        }
        let help = WeekInk.itemLabel(item) + "\n" + (item.source.map { L("日历 · ", "Calendar · ") + $0 } ?? L("点击编辑", "Click to edit"))
        return HStack(alignment: across ? .top : .center, spacing: detail ? 5 : 3) {
            check(item)
            if detail {
                Button { act(.edit(item)) } label: {
                    HStack(spacing: 6) {
                        title
                        time.layoutPriority(1)
                    }.frame(minHeight: 23)
                }.help(help).accessibilityValue(item.area.displayName)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Button { act(.edit(item)) } label: { title }.help(help).accessibilityValue(item.area.displayName)
                    HStack(spacing: 2) {
                        Button { act(.edit(item)) } label: {
                            time.frame(maxWidth: .infinity, minHeight: 17, alignment: .leading)
                        }.help(help)
                        if more > 0 { moreButton(day, count: more) }
                    }
                }.padding(.top, across ? 2 : 0)
            }
        }.opacity(finished && item.special == nil ? 0.62 : 1).softenSnow()
    }

    // Keep the original symbols for the built-in names. A custom label can
    // describe anything, so use its color and give the text the extra space.
    private func columnTitle(_ area: ItemArea, horizontal: Bool) -> some View {
        let custom = ColumnPreferences.name(for: area) != nil
        return HStack(spacing: horizontal ? 4 : 5) {
            if !custom {
                Image(systemName: area == .work ? "briefcase.fill" : "leaf.fill")
                    .font(.system(size: 11)).frame(width: horizontal ? nil : 19)
            }
            Text(verbatim: area.displayName)
                .font(.system(size: horizontal ? 12 : 13, weight: .semibold))
                .lineLimit(horizontal && custom ? 2 : 1)
                .minimumScaleFactor(0.85)
                .multilineTextAlignment(.leading)
        }
    }

    private func areaHeading(_ area: ItemArea) -> some View {
        Button { act(.addIn(addDate, area)) } label: {
            HStack(spacing: 5) {
                columnTitle(area, horizontal: false)
                Spacer(minLength: 0)
                Image(systemName: "plus").font(.system(size: 10, weight: .medium))
                    .padding(.trailing, 3).opacity(0.8).fixedSize()
            }.frame(width: columnWidth, height: 24).foregroundStyle(WeekInk.areaColor(area))
        }.help(L("在周历中添加\(area.displayName)事项", "Add to \(area.displayName) in Week"))
            .accessibilityIdentifier("note.add.\(area.columnID)")
            .accessibilityLabel(L("添加\(area.displayName)事项", "Add to \(area.displayName)"))
    }

    private var legends: some View {
        HStack(spacing: 0) {
            Text(wide ? L("日期 · 农历", "Date · Lunar") : L("日期", "Date"))
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(secondary.opacity(0.86))
                .frame(width: dateWidth, alignment: wide ? .leading : .center)
                .frame(width: railWidth, alignment: .leading)
            areaHeading(.work)
            areaHeading(.life).padding(.leading, gutter)
        }.frame(height: Agenda.labelsHeight)
            .overlay(alignment: .bottom) { Rectangle().fill(wire.opacity(0.70)).frame(height: 1) }
    }

    private func empty(_ day: AgendaDay, area: ItemArea) -> some View {
        Button { act(.addIn(day.date, area)) } label: {
            HStack(spacing: 3) {
                Image(systemName: "plus").font(.system(size: 11)).frame(width: 19)
                if day.isToday || focusedDay != nil { Text(L("添加", "Add")).font(.system(size: 12)) }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 33, alignment: .leading)
            .foregroundStyle(secondary.opacity(day.isToday ? 0.86 : 0.50))
        }.help(L("在周历中添加\(area.displayName)事项", "Add to \(area.displayName) in Week"))
            .accessibilityLabel(L("\(day.number)日，添加\(area.displayName)事项", "Add to \(area.displayName) on \(FormDates.date.string(from: day.date))"))
    }

    @ViewBuilder
    private func compactCell(_ day: AgendaDay, area: ItemArea) -> some View {
        let items = day.items(in: area)
        if let first = items.first {
            row(first, day: day, more: items.count - 1)
        } else {
            empty(day, area: area)
        }
    }

    private func dayRail(_ day: AgendaDay, height: CGFloat) -> some View {
        HStack(spacing: 0) {
            dayLabel(day).frame(width: dateWidth)
            ZStack {
                Rectangle().fill(wire).frame(width: 1)
                    .padding(.top, day.id == agenda.days.first?.id ? height/2 : 0)
                    .padding(.bottom, day.id == agenda.days.last?.id ? height/2 : 0)
                node(day)
            }.frame(width: 20, height: height)
        }
    }

    private var compactDates: some View {
        VStack(spacing: 0) {
            ForEach(agenda.days) { day in
                let h = Agenda.compactRow
                HStack(spacing: 0) {
                    dayRail(day, height: h).softenSnow()
                    compactCell(day, area: .work).frame(width: columnWidth)
                    compactCell(day, area: .life).frame(width: columnWidth).padding(.leading, gutter)
                }
                .frame(height: h)
                .background {
                    if day.isToday {
                        RoundedRectangle(cornerRadius: 9).fill(.white.opacity(0.055))
                            .padding(.horizontal, -5).padding(.vertical, 1)
                    }
                }
                .overlay(alignment: .bottom) {
                    if day.id != agenda.days.last?.id {
                        Rectangle().fill(wire.opacity(0.28)).frame(height: 1).padding(.leading, railWidth)
                    }
                }
            }
        }
    }

    // Seven consecutive dates form one axis. The two category bands share
    // column widths, so each item and its add target stay under the same date.
    private var dayWidth: CGFloat {
        (size.width - 2 * inset - Agenda.categoryWidth) / CGFloat(agenda.days.count)
    }

    private var stripDates: some View {
        HStack(spacing: 0) {
            Text(L("日期", "Date")).font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(secondary.opacity(0.86))
                .frame(width: Agenda.categoryWidth, alignment: .leading)
                .padding(.bottom, 15)
            ForEach(agenda.days) { day in
                VStack(spacing: 0) {
                    dayLabel(day).padding(.horizontal, 6)
                        .frame(height: Agenda.dateStrip - 16)
                    ZStack(alignment: .leading) {
                        Rectangle().fill(wire).frame(height: 1)
                        node(day).frame(width: 19).padding(.leading, 6)
                    }.frame(height: 16)
                }.frame(width: dayWidth)
            }
        }.frame(height: Agenda.dateStrip).softenSnow()
    }

    private func stripBand(_ area: ItemArea) -> some View {
        let height = agenda.bandHeight(area)
        return HStack(alignment: .top, spacing: 0) {
            Button { act(.addIn(addDate, area)) } label: {
                columnTitle(area, horizontal: true)
                    .foregroundStyle(WeekInk.areaColor(area))
                    .frame(width: Agenda.categoryWidth - 7, alignment: .leading)
                    .frame(minHeight: 24, alignment: .leading)
            }
            .frame(width: Agenda.categoryWidth, alignment: .leading)
            .help(L("在首日添加\(area.displayName)事项", "Add to \(area.displayName) today"))
            .accessibilityIdentifier("note.add.\(area.columnID)")
            .accessibilityLabel(L("添加\(area.displayName)事项", "Add to \(area.displayName)"))
            .softenSnow()
            ForEach(agenda.days) { day in
                let items = day.items(in: area)
                VStack(alignment: .leading, spacing: 2) {
                    if items.isEmpty {
                        empty(day, area: area)
                    } else {
                        ForEach(items.prefix(2)) { item in
                            row(item, day: day, more: item.id == items.first?.id ? 0 : items.count - 2)
                                .frame(height: 39, alignment: .top)
                        }
                    }
                }
                .padding(.horizontal, 6)
                .frame(width: dayWidth, alignment: .leading)
            }
        }
        .padding(.top, 7)
        .frame(height: height, alignment: .top)
    }

    private var sevenDays: some View {
        VStack(spacing: 0) {
            stripDates
            stripBand(.work)
            stripBand(.life)
                .overlay(alignment: .top) { Rectangle().fill(wire.opacity(0.65)).frame(height: 1) }
        }
        .background(alignment: .leading) {
            if let index = agenda.days.firstIndex(where: \.isToday) {
                RoundedRectangle(cornerRadius: 9)
                    .fill(.white.opacity(0.05))
                    .frame(width: dayWidth)
                    .offset(x: Agenda.categoryWidth + CGFloat(index) * dayWidth)
            }
        }
    }

    private func fullColumn(_ day: AgendaDay, area: ItemArea) -> some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(day.items(in: area)) { item in
                    row(item, day: day)
                        .padding(.vertical, 9)
                        .overlay(alignment: .bottom) { Rectangle().fill(wire.opacity(0.3)).frame(height: 1) }
                }
                empty(day, area: area)
            }.padding(.trailing, 6)
        }.frame(width: columnWidth).scrollBounceBehavior(.basedOnSize)
    }

    @ViewBuilder
    private var list: some View {
        if let day = focusedDay {
            HStack(alignment: .top, spacing: 0) {
                dayLabel(day).frame(width: dateWidth).padding(.top, 7).padding(.trailing, 20)
                fullColumn(day, area: .work)
                fullColumn(day, area: .life).padding(.leading, gutter)
            }
        } else if agenda.contentHeight > size.height - agenda.chromeHeight {
            ScrollView(.vertical) { compactDates }
        } else {
            compactDates
        }
    }

    @ViewBuilder
    private var schedule: some View {
        let height = max(0, size.height - agenda.chromeHeight)
        if wide && focusedDay == nil {
            if agenda.contentHeight > height {
                ScrollView(.vertical) { sevenDays }.frame(height: height)
            } else {
                sevenDays
            }
        } else {
            VStack(spacing: 0) {
                legends
                list.frame(height: max(0, height - Agenda.labelsHeight), alignment: .top)
            }.overlay(alignment: .leading) {
                Rectangle().fill(wire.opacity(0.55)).frame(width: 0.5)
                    .padding(.leading, railWidth + columnWidth + gutter/2)
                    .allowsHitTesting(false)
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header.padding(.bottom, 3)
            schedule
            if let footer = agenda.footer {
                Button { act(.library) } label: {
                    HStack {
                        Text(footer).foregroundStyle(late)
                        Spacer()
                        Text(L("查看全部  ›", "View all  ›")).foregroundStyle(secondary)
                    }.padding(.horizontal, 4).frame(height: 26).font(.system(size: 12, weight: .medium))
                }.padding(.top, 3)
            }
        }
        .padding(.horizontal, inset)
        .padding(.top, 10).padding(.bottom, 9)
        .frame(width: size.width, height: size.height, alignment: .top)
        .foregroundStyle(.white)
        .buttonStyle(GlassButton())
        .background(LinearGradient(colors: [Color(red: 0.13, green: 0.212, blue: 0.305).opacity(0.77),
                                             Color(red: 0.08, green: 0.145, blue: 0.21).opacity(0.85)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
        .overlay { RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.white.opacity(0.34), lineWidth: 1).allowsHitTesting(false) }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .onChange(of: agenda.days.first?.date) { _, _ in focusedDate = nil }
        .environment(\.locale, AppLanguage.locale)
        .environment(\.colorScheme, .dark)
    }
}
