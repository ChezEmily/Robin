// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

/// A month navigator and a single-day agenda. The week window owns the selection,
/// so using Today or paging the main grid also moves the month highlight.
struct WeekSidebar: View {
    let start: Date
    let dayCount: Int
    let now: Date
    let selectedDate: Date
    let items: [DeadlineItem]
    @Binding var area: ItemArea?
    let selectDay: (Date) -> Void
    let openItem: (DeadlineItem) -> Void
    let settings: () -> Void
    let appearance: () -> Void

    private let cal = FormDates.calendar
    private var weekdays: [String] {
        AppLanguage.isEnglish ? ["Mo", "Tu", "We", "Th", "Fr", "Sa", "Su"] : ["一", "二", "三", "四", "五", "六", "日"]
    }
    private var selected: Date { cal.startOfDay(for: selectedDate) }

    private var selectedItems: [DeadlineItem] {
        let day = selected
        guard let end = cal.dateInterval(of: .day, for: day)?.end else { return [] }
        func order(_ item: DeadlineItem) -> Int {
            if item.displaySpecial != nil { return 0 }
            return item.allDay == true ? 1 : 2
        }
        return items.compactMap { item -> DeadlineItem? in
            guard item.completedAt == nil, area == nil || item.area == area else { return nil }
            let occurrence = item.occurrence(onOrAfter: day)
            return occurrence.intersects(day, until: end) ? occurrence : nil
        }.sorted { a, b in
            if order(a) != order(b) { return order(a) < order(b) }
            if a.due != b.due { return a.due < b.due }
            return a.title.localizedStandardCompare(b.title) == .orderedAscending
        }
    }

    private var weeks: [Date] {
        guard let month = cal.dateInterval(of: .month, for: selected),
              let end = cal.date(byAdding: .day, value: dayCount, to: cal.startOfDay(for: start)) else { return [] }
        // Include both the selected month and the whole range, even if a
        // nine-day span extends two rows past the month's last Sunday.
        let first = WeekLayout.monday(containing: min(month.start, start))
        let days = cal.dateComponents([.day], from: first, to: max(month.end, end)).day ?? 0
        return stride(from: 0, to: days, by: 7).compactMap { offset in
            cal.date(byAdding: .day, value: offset, to: first)
        }
    }

    private func turnMonth(_ offset: Int) {
        if let d = cal.date(byAdding: .month, value: offset, to: selected) {
            selectDay(cal.startOfDay(for: d))
        }
    }

    private var monthHeader: some View {
        HStack(spacing: 3) {
            Text(verbatim: AppLanguage.isEnglish
                 ? selected.formatted(.dateTime.year().month(.wide).locale(AppLanguage.locale))
                 : "\(cal.component(.year, from: selected)) 年 \(cal.component(.month, from: selected)) 月")
                .lineLimit(1).minimumScaleFactor(0.85)
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(WeekInk.ink)
            Spacer(minLength: 0)
            ForEach([-1, 1], id: \.self) { offset in
                Button { turnMonth(offset) } label: {
                    Image(systemName: offset < 0 ? "chevron.left" : "chevron.right")
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(WeekInk.soft)
                        .frame(width: 25, height: 26)
                }
                .accessibilityLabel(offset < 0 ? L("上个月", "Previous month") : L("下个月", "Next month"))
                .help(offset < 0 ? L("上个月", "Previous month") : L("下个月", "Next month"))
            }
        }.padding(.leading, 5)
    }

    private func dateButton(_ date: Date, visible: Bool) -> some View {
        let today = cal.isDate(date, inSameDayAs: now)
        let chosen = cal.isDate(date, inSameDayAs: selected)
        let sameMonth = cal.isDate(date, equalTo: selected, toGranularity: .month)
        let info = ChineseDay(date, on: .month)
        let fill = today ? WeekInk.red : chosen ? WeekInk.blue : Color.clear
        let normal = sameMonth || visible ? WeekInk.ink : WeekInk.soft.opacity(0.48)
        let text = today ? .white : chosen ? Color(red: 0.06, green: 0.15, blue: 0.23) : normal
        return Button { selectDay(date) } label: {
            Text(verbatim: String(cal.component(.day, from: date)))
                .font(.system(size: 12.5, weight: chosen || today ? .bold : .regular, design: .rounded))
                .monospacedDigit().foregroundStyle(text)
                .frame(width: 23, height: 23)
                .background(fill, in: Circle())
                .overlay(alignment: .bottomTrailing) {
                    if info.hasOccasion || info.isWork || info.isRest {
                        Circle().fill(info.hasFestival || info.isWork ? WeekInk.orange : WeekInk.green)
                            .frame(width: 4, height: 4)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .help(info.detailLabel)
        .accessibilityLabel(FormDates.date.string(from: date) + (today ? L(" 今天", " Today") : ""))
        .accessibilityHint(L("从这一天开始显示周历", "Start the week view on this day"))
        .accessibilityAddTraits(chosen ? [.isSelected] : [])
    }

    private func monthRow(_ monday: Date, height: CGFloat) -> some View {
        let offset = cal.dateComponents([.day], from: monday, to: cal.startOfDay(for: start)).day ?? 0
        let first = max(0, offset)
        let end = min(7, offset + dayCount)
        return HStack(spacing: 0) {
            ForEach(0..<7, id: \.self) { index in
                if let date = cal.date(byAdding: .day, value: index, to: monday) {
                    dateButton(date, visible: index >= first && index < end)
                }
            }
        }
        .frame(height: height)
        .background {
            if first < end {
                GeometryReader { geo in
                    let width = geo.size.width / 7
                    RoundedRectangle(cornerRadius: 8)
                        .fill(WeekInk.blue.opacity(0.22))
                        .frame(width: width * CGFloat(end - first), height: geo.size.height)
                        .offset(x: width * CGFloat(first))
                }
            }
        }
        .padding(.vertical, 0.5)
    }

    private var month: some View {
        let rows = weeks
        return VStack(spacing: 0) {
            monthHeader.padding(.bottom, 7)
            HStack(spacing: 0) {
                ForEach(weekdays, id: \.self) { label in
                    Text(label).font(.system(size: 11, weight: .medium))
                        .foregroundStyle(WeekInk.soft.opacity(0.80))
                        .frame(maxWidth: .infinity, minHeight: 24)
                }
            }
            ForEach(rows, id: \.self) { monday in monthRow(monday, height: rows.count > 6 ? 23 : 26) }
        }
    }

    private func filter(_ value: ItemArea?) -> some View {
        let active = area == value
        let name = value?.displayName ?? L("全部", "All")
        return Button { area = value } label: {
            HStack(spacing: 4) {
                if let value {
                    Circle().fill(WeekInk.areaColor(value))
                        .frame(width: 6, height: 6)
                }
                Text(verbatim: name).font(.system(size: 12, weight: active ? .semibold : .medium))
                    .lineLimit(1).minimumScaleFactor(0.84)
                    .foregroundStyle(active ? WeekInk.ink : WeekInk.soft)
            }.frame(maxWidth: .infinity, minHeight: 25)
             .background(.white.opacity(active ? 0.13 : 0), in: RoundedRectangle(cornerRadius: 6))
        }
        .help(name).accessibilityLabel(L("显示", "Show ") + name)
        .accessibilityIdentifier("week.filter.\(value?.columnID ?? "all")")
        .accessibilityAddTraits(active ? [.isSelected] : [])
    }

    private var filters: some View {
        HStack(spacing: 1) {
            filter(nil)
            filter(.work)
            filter(.life)
        }.padding(3).background(.black.opacity(0.18), in: RoundedRectangle(cornerRadius: 9))
    }

    private func dayHeader(count: Int) -> some View {
        let isToday = cal.isDate(selected, inSameDayAs: now)
        let weekday = AppLanguage.isEnglish
            ? selected.formatted(.dateTime.weekday(.abbreviated).locale(AppLanguage.locale))
            : "周" + weekdays[(cal.component(.weekday, from: selected)+5)%7]
        let chinese = ChineseDay(selected, on: .month)
        let date = AppLanguage.isEnglish
            ? selected.formatted(.dateTime.month(.abbreviated).day().locale(AppLanguage.locale))
            : "\(cal.component(.month, from: selected)) 月 \(cal.component(.day, from: selected)) 日"
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(isToday ? L("今天", "Today") : weekday)
                    .foregroundStyle(isToday ? WeekInk.orange : WeekInk.blue)
                Text(verbatim: date).foregroundStyle(WeekInk.ink)
                Spacer(minLength: 0)
                Text(verbatim: String(count)).monospacedDigit()
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 6).frame(minWidth: 20, minHeight: 18)
                    .foregroundStyle(WeekInk.soft)
                    .background(.white.opacity(0.08), in: Capsule())
                    .accessibilityLabel(L("\(count) 项", count == 1 ? "1 item" : "\(count) items"))
            }.font(.system(size: 13, weight: .semibold))
            HStack(spacing: 5) {
                if !chinese.lunarLabel.isEmpty { Text(L("农历", "") + chinese.lunarLabel).foregroundStyle(WeekInk.soft) }
                if let name = chinese.occasionLabel(compact: true) { Text(name).foregroundStyle(WeekInk.orange) }
                if !chinese.shiftLabel.isEmpty {
                    Text(chinese.shiftLabel).foregroundStyle(chinese.isWork ? WeekInk.orange : WeekInk.green)
                }
            }.font(.system(size: 11)).lineLimit(1).minimumScaleFactor(0.85)
        }.help(chinese.detailLabel).padding(.horizontal, 5)
    }

    private func itemTime(_ item: DeadlineItem) -> String {
        if let special = item.displaySpecial, item.allDay == true { return special.displayName + L(" · 全天", " · All day") }
        if item.allDay == true { return L("全天", "All day") }
        let clock = FormDates.clock
        guard let end = item.end else { return WeekInk.range(item) }
        let tomorrow = cal.dateInterval(of: .day, for: selected)!.end
        if item.due < selected {
            return end >= tomorrow ? L("全天 · 跨日", "All day · Multi-day") : L("续至 ", "Until ") + clock.string(from: end)
        }
        let from = clock.string(from: item.due)
        if end == tomorrow { return from + "–24:00" }
        if end > tomorrow { return L(from + " 起 · 跨日", "From " + from + " · Multi-day") }
        return from + "–" + clock.string(from: end)
    }

    private func eventRow(_ item: DeadlineItem) -> some View {
        let color = WeekInk.accent(item)
        let time = itemTime(item)
        return Button { openItem(item) } label: {
            HStack(spacing: 9) {
                Capsule().fill(color).frame(width: 3, height: 29)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 4) {
                        if let special = item.displaySpecial {
                            Image(systemName: special == .birthday ? "birthday.cake.fill" : "heart.fill")
                                .font(.system(size: 11)).foregroundStyle(color)
                        } else if WeekInk.showsDeadlineFlag(item) {
                            DeadlineFlag()
                        }
                        Text(verbatim: item.displayTitle).font(.system(size: 13, weight: .medium))
                            .lineLimit(1).foregroundStyle(WeekInk.ink)
                    }
                    Text(verbatim: time).font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(color)
                }
                Spacer(minLength: 0)
            }.frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
             .padding(.horizontal, 6)
        }.help(WeekInk.itemLabel(item))
         .accessibilityLabel(WeekInk.itemLabel(item))
    }

    private func agenda(_ rows: [DeadlineItem]) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            dayHeader(count: rows.count)
            ScrollView(.vertical) {
                if rows.isEmpty {
                    Text(L("当天暂无安排", "Nothing scheduled")).font(.system(size: 12)).foregroundStyle(WeekInk.soft)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 5).padding(.top, 8)
                } else {
                    LazyVStack(spacing: 1) {
                        ForEach(rows) { eventRow($0) }
                    }
                }
            }.id(selected).scrollBounceBehavior(.basedOnSize)
        }.frame(maxHeight: .infinity, alignment: .top)
    }

    private var controls: some View {
        HStack(spacing: 4) {
            Button(action: settings) {
                Label(L("分栏与日历", "Settings"),
                      systemImage: "slider.horizontal.3")
                    .frame(maxWidth: .infinity, minHeight: 30)
            }
            Rectangle().fill(WeekInk.grid).frame(width: 1, height: 14)
            Button(action: appearance) {
                Label(L("外观", "Appearance"), systemImage: "paintpalette").frame(maxWidth: .infinity, minHeight: 30)
            }.help(L("切换周历背景、皮肤与便签不透明度", "Change the week background, skin, or note opacity"))
        }.font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.85).foregroundStyle(WeekInk.soft)
    }

    var body: some View {
        VStack(spacing: 0) {
            month.padding(.top, 16)
            filters.padding(.top, 16)
            Rectangle().fill(WeekInk.grid).frame(height: 1).padding(.vertical, 16)
            agenda(selectedItems)
            Rectangle().fill(WeekInk.grid).frame(height: 1)
            controls.padding(.vertical, 10)
        }
        .padding(.horizontal, 14)
        .frame(width: 222)
        .buttonStyle(SidebarHoverStyle())
    }
}

private struct SidebarHoverStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Surface(configuration: configuration) }

    private struct Surface: View {
        let configuration: ButtonStyle.Configuration
        @State private var hovering = false
        var body: some View {
            configuration.label.contentShape(Rectangle())
                .background(.white.opacity(configuration.isPressed ? 0.14 : hovering ? 0.07 : 0),
                            in: RoundedRectangle(cornerRadius: 6))
                .onHover { hovering = $0 }
        }
    }
}
