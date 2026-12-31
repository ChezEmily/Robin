// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

extension EditorTimes {
    func repeatHint(original: DeadlineItem, local: Bool) -> String? {
        if repeatException {
            return L("本次已单独调整，只更新这一次。", "Only this exception will change.")
        }
        if original.repeatInstance != nil {
            return L("保存时可选择修改范围。", "Choose which occurrences to update when saving.")
        }
        guard repeatRule != nil else { return nil }
        if local {
            return L("整个系列保存在这台 Mac 上。每次可以单独完成或改期。",
                     "The series stays on this Mac. Complete or reschedule each occurrence separately.")
        }
        return kind == .deadline
            ? L("将在所选日历中重复显示 1 分钟的截止标记。", "Each deadline appears as a one-minute marker in the selected calendar.")
            : L("将在所选日历中保存一个重复系列。", "Saves a recurring series in the selected calendar.")
    }

    /// Use the original slot for the remaining count, including dates before
    /// the selected one which have been moved or individually deleted.
    func occurrencePreview(_ value: RepeatRule) -> (dates: [Date], last: Date?) {
        var candidate = value
        if let instance, let first = instance.masterStart, let current = existingRule {
            var c = FormDates.calendar
            if !dayOnly, let zone = instance.timeZone.flatMap(TimeZone.init(identifier:)) { c.timeZone = zone }
            if value == current { candidate = value.shiftedWeekdays(from: instance.date, to: due, calendar: c) }
            if current.count != nil && value.count == current.count,
               let remaining = current.remaining(from: first, including: instance.date, calendar: c) {
                if remaining.count == 1 { return ([due], due) }
                candidate.count = remaining.count
            }
        }
        return candidate.preview(from: due, limit: 3)
    }
}

/// The inspector and the compact editor both commit the rule and the adjusted
/// dates in one change. Closing the popover without applying leaves them intact.
struct RepeatFields: View {
    @Binding var times: EditorTimes
    var compact = false
    @State private var showing = false

    private var label: String {
        if times.repeatException { return L("仅此次 · 单独调整", "This occurrence only") }
        return times.repeatRule?.summary ?? L("不重复", "Doesn’t repeat")
    }

    var body: some View {
        Button { showing = true } label: {
            HStack(spacing: 6) {
                Image(systemName: times.repeatException ? "repeat.1" : "repeat")
                if !compact { Text(L("重复", "Repeat")).fixedSize() }
                Spacer(minLength: 0)
                Text(label).multilineTextAlignment(.trailing).lineLimit(compact ? 1 : 3)
                    .minimumScaleFactor(0.88).fixedSize(horizontal: false, vertical: true)
                Image(systemName: times.repeatException ? "lock" : "chevron.right")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .font(.callout).padding(.horizontal, 8).padding(.vertical, 5)
            .frame(minHeight: 27).background(Color.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(times.repeatException)
        .accessibilityIdentifier("repeat.settings").help(times.repeatRule?.summary ?? label)
        .popover(isPresented: $showing) {
            RepeatOptions(times: times, cancel: { showing = false }) { rule in
                times.selectRepeat(rule)
                showing = false
            }
        }
    }
}

private enum RepeatPreset: String, CaseIterable {
    case none, daily, weekdays, weekly, biweekly, monthly, yearly, custom

    var label: String {
        switch self {
        case .none: return L("不重复", "None")
        case .daily: return L("每天", "Daily")
        case .weekdays: return L("工作日", "Weekdays")
        case .weekly: return L("每周", "Weekly")
        case .biweekly: return L("每两周", "Biweekly")
        case .monthly: return L("每月", "Monthly")
        case .yearly: return L("每年", "Yearly")
        case .custom: return L("自定义", "Custom")
        }
    }
}

private enum RepeatEnd { case never, date, count }

private struct RepeatOptions: View {
    private let times: EditorTimes
    private let cancel: () -> Void
    private let apply: (RepeatRule?) -> Void
    @State private var preset: RepeatPreset
    @State private var frequency: RepeatRule.Frequency
    @State private var interval: String
    @State private var weekdays: Set<Int>
    @State private var ending: RepeatEnd
    @State private var until: Date
    @State private var count: String

    init(times: EditorTimes, cancel: @escaping () -> Void, apply: @escaping (RepeatRule?) -> Void) {
        self.times = times
        self.cancel = cancel
        self.apply = apply
        let calendar = FormDates.calendar
        let rule = times.repeatRule
        let days = rule?.weekdays ?? []
        let selection: RepeatPreset
        switch (rule?.frequency, rule?.interval) {
        case (nil, _): selection = .none
        case (.daily, 1): selection = .daily
        case (.weekly, 1) where Set(days) == Set(2...6): selection = .weekdays
        case (.weekly, 1) where days.isEmpty: selection = .weekly
        case (.weekly, 2) where days.isEmpty: selection = .biweekly
        case (.monthly, 1): selection = .monthly
        case (.yearly, 1): selection = .yearly
        default: selection = .custom
        }
        _preset = State(initialValue: selection)
        _frequency = State(initialValue: rule?.frequency ?? .weekly)
        _interval = State(initialValue: String(rule?.interval ?? 1))
        _weekdays = State(initialValue: days.isEmpty ? [calendar.component(.weekday, from: times.due)] : Set(days))
        _ending = State(initialValue: rule?.until != nil ? .date : rule?.count != nil ? .count : .never)
        _until = State(initialValue: rule?.until ?? calendar.date(byAdding: .month, value: 3, to: times.due) ?? times.due)
        _count = State(initialValue: String(rule?.count ?? 10))
    }

    private func select(_ value: RepeatPreset) {
        preset = value
        switch value {
        case .none, .custom: return
        case .daily: frequency = .daily
        case .weekly, .biweekly, .weekdays: frequency = .weekly
        case .monthly: frequency = .monthly
        case .yearly: frequency = .yearly
        }
        interval = value == .biweekly ? "2" : "1"
        weekdays = value == .weekdays ? Set(2...6) : [FormDates.calendar.component(.weekday, from: times.due)]
    }

    private var rule: RepeatRule? {
        guard preset != .none else { return nil }
        var days = [Int]()
        if frequency == .weekly && (preset == .custom || preset == .weekdays) {
            // Preserve the original order so an untouched calendar rule still
            // compares equal when editing an occurrence on a different day.
            let original = times.repeatRule?.weekdays ?? []
            days = Set(original) == weekdays ? original : weekdays.sorted()
        }
        return RepeatRule(frequency: frequency, interval: Int(interval) ?? 0, weekdays: days,
                          until: ending == .date ? until : nil,
                          count: ending == .count ? (Int(count) ?? 0) : nil)
    }

    private var adjusted: EditorTimes {
        var result = times
        result.selectRepeat(rule)
        return result
    }

    private var issue: String? {
        guard let rule else { return nil }
        if !(1...999).contains(rule.interval) { return L("间隔请填 1 到 999。", "Enter an interval from 1 to 999.") }
        if frequency == .weekly && weekdays.isEmpty { return L("请至少选择一天。", "Select at least one weekday.") }
        if let count = rule.count, !(2...730).contains(count) {
            return L("总次数请填 2 到 730，含首次。", "Enter 2 to 730 occurrences, including the first.")
        }
        if adjusted.repeatIssue != nil {
            return L("截止日期不能早于首次日程。", "Choose an end date on or after the first occurrence.")
        }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text(L("重复设置", "Repeat")).font(.headline)
            Grid(horizontalSpacing: 5, verticalSpacing: 5) {
                ForEach(0..<2) { row in
                    GridRow {
                        ForEach(0..<4) { column in
                            let option = RepeatPreset.allCases[row * 4 + column]
                            choice(option.label, selected: preset == option) { select(option) }
                                .accessibilityIdentifier("repeat." + option.rawValue)
                        }
                    }
                }
            }
            if preset != .none {
                if preset == .custom { intervalRow }
                if frequency == .weekly { weekdayRow }
                Divider()
                endOptions
                preview
            }
            HStack {
                Spacer()
                Button(L("取消", "Cancel"), action: cancel).keyboardShortcut(.cancelAction)
                Button(L("完成", "Done")) { apply(rule) }.keyboardShortcut(.defaultAction).disabled(issue != nil)
                    .accessibilityIdentifier("repeat.done")
            }
        }
        .frame(width: 303).padding(16).fixedSize(horizontal: false, vertical: true)
        .background(WeekInk.base)
        .environment(\.colorScheme, .dark)
    }

    private func choice(_ name: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(name).font(.callout).fontWeight(selected ? .semibold : .regular).lineLimit(1)
                .minimumScaleFactor(0.8).frame(maxWidth: .infinity, minHeight: 28)
                .background(selected ? Color.accentColor.opacity(0.26) : Color.primary.opacity(0.055),
                            in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(selected ? Color.accentColor : .clear))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var intervalRow: some View {
        HStack {
            Text(L("每", "Every"))
            number(L("间隔", "Interval"), value: $interval, range: 1...999)
            Picker(L("单位", "Unit"), selection: $frequency) {
                Text(L("天", "Day(s)")).tag(RepeatRule.Frequency.daily)
                Text(L("周", "Week(s)")).tag(RepeatRule.Frequency.weekly)
                Text(L("个月", "Month(s)")).tag(RepeatRule.Frequency.monthly)
                Text(L("年", "Year(s)")).tag(RepeatRule.Frequency.yearly)
            }.labelsHidden().frame(width: 113)
        }
    }

    private func number(_ title: String, value: Binding<String>, range: ClosedRange<Int>) -> some View {
        HStack(spacing: 4) {
            TextField(title, text: value).frame(width: 52).multilineTextAlignment(.center)
            Stepper(title, value: Binding(get: { Int(value.wrappedValue) ?? range.lowerBound },
                                          set: { value.wrappedValue = String($0) }), in: range)
                .labelsHidden()
        }
    }

    private var weekdayRow: some View {
        HStack(spacing: 5) {
            ForEach([2,3,4,5,6,7,1], id: \.self) { day in
                let name = L(["日","一","二","三","四","五","六"][day-1],
                             ["Sun","Mon","Tue","Wed","Thu","Fri","Sat"][day-1])
                choice(name, selected: weekdays.contains(day)) {
                    preset = .custom
                    if !weekdays.insert(day).inserted { weekdays.remove(day) }
                }.accessibilityIdentifier("repeat.weekday.\(day)")
            }
        }
    }

    @ViewBuilder private var endOptions: some View {
        Picker(L("结束", "Ends"), selection: $ending) {
            Text(L("永不", "Never")).tag(RepeatEnd.never)
            Text(L("截止日期", "On date")).tag(RepeatEnd.date)
            Text(L("重复次数", "After")).tag(RepeatEnd.count)
        }.pickerStyle(.segmented)
        if ending == .date {
            DatePicker(L("截止日期（含当天）", "Last day (inclusive)"), selection: $until, displayedComponents: .date)
                .datePickerStyle(.field).fixedSize()
        } else if ending == .count {
            HStack {
                Text(L("总次数（含首次）", "Total including first"))
                number(L("总次数", "Occurrences"), value: $count, range: 2...730)
            }
        }
    }

    @ViewBuilder private var preview: some View {
        if let issue {
            Label(issue, systemImage: "exclamationmark.circle").foregroundStyle(.orange)
        } else if let rule {
            let values = adjusted
            let dates = values.occurrencePreview(rule)
            VStack(alignment: .leading, spacing: 5) {
                Text(rule.summary).fontWeight(.medium)
                if values.due != times.due {
                    Text(L("首日顺延至所选星期", "First date moves to the next selected weekday"))
                        .foregroundStyle(.secondary)
                } else if times.instance != nil {
                    Text(L("按此次及以后预览", "Preview from this occurrence"))
                        .foregroundStyle(.secondary)
                }
                ForEach(dates.dates.indices, id: \.self) { index in
                    previewRow(dates.dates[index], index: index + 1, last: dates.dates[index] == dates.last)
                }
                if let last = dates.last, !dates.dates.contains(last) {
                    previewRow(last, index: nil, last: true)
                }
            }.font(.callout).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func previewRow(_ date: Date, index: Int?, last: Bool) -> some View {
        HStack(spacing: 8) {
            Text(last ? L("末次", "Last") : String(index ?? 1))
                .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                .frame(width: 31, alignment: .leading)
            Text(FormDates.date.string(from: date)).lineLimit(1).minimumScaleFactor(0.85)
            Spacer(minLength: 0)
            Text(times.dayOnly ? L("全天", "All day") : FormDates.clock.string(from: date))
        }.monospacedDigit()
    }
}
