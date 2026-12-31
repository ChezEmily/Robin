// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

private var deadlineLocale: Locale { AppLanguage.locale }

private func actionColor(_ scheme: ColorScheme) -> Color {
    scheme == .dark
        ? Color(red: 0.30, green: 0.51, blue: 0.71)
        : Color(red: 0.16, green: 0.32, blue: 0.49)
}

extension DeadlineItem {
    // Only a new calendar draft can take a destination. An existing item keeps
    // its origin even if the selected calendars change while editing.
    func calendarDraft(original: DeadlineItem?, destination: String?, localOnly: Bool) -> Self {
        guard !localOnly else { return self }
        if let original {
            guard original.origin != .unresolved, original.linked else { return self }
            if !original.isExternal && onlyChangesClassification(from: original) { return self }
        }
        var draft = self
        draft.syncEnabled = true
        draft.targetID = original?.calendarLink?.calendarID ?? destination
        if original == nil && draft.meeting?.isEmpty == false { draft.shareMeeting = true }
        return draft
    }

    @MainActor func calendarLabel(in access: CalendarAccess) -> String? {
        guard let id = calendarLink?.calendarID ?? targetID, !id.isEmpty else { return source }
        return access.label(for: id)
    }

    var deleteLabel: String {
        if repeatInstance != nil { return L("选择要删除的重复日程", "Choose which occurrences to delete") }
        if lunar != nil { return L("删除整组农历日期", "Delete all linked lunar dates") }
        if special != nil || calendarLink?.lastSpecial != nil { return L("删除整个年度系列", "Delete the entire yearly series") }
        return linked ? L("同时从本机和原日历删除", "Delete from This Mac and the Original Calendar") : L("删除本机事项", "Delete from This Mac")
    }

    var deleteQuestion: String {
        if lunar != nil { return L("删除整组农历日期？", "Delete all linked lunar dates?") }
        if special != nil || calendarLink?.lastSpecial != nil { return L("删除整个年度系列？", "Delete the entire yearly series?") }
        return linked ? L("同时从本机和原日历删除？", "Delete from this Mac and the original calendar?") : L("删除本机事项？", "Delete from this Mac?")
    }

    func deleteMessage(in calendars: [CalendarChoice], calendarName: String? = nil) -> String {
        func name(_ value: String) -> String {
            let text = value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return text.count > 80 ? String(text.prefix(79)) + "…" : text
        }
        guard let link = calendarLink else {
            if special != nil {
                return L("将从这台 Mac 删除「\(name(title))」的所有年份记录。", "This will remove every yearly occurrence of “\(name(title))” from this Mac.")
            }
            return L("将从便签和周历中删除「\(name(title))」。", "This will remove “\(name(title))” from Notes and Week.")
        }
        // Use the saved link, never a draft title, area or current default calendar.
        let label = calendarName ?? calendars.first { $0.id == link.calendarID }?.displayName
        let source = L("原日历", "the original calendar") + (label.map {
            L("「\(name($0))」", " “\(name($0))”")
        } ?? "")
        if let lunar {
            return L("将删除本机的「\(name(title))」（农历\(lunar.label)），以及知更在\(source)中为它写入的所有关联日期，包括过去的日期。",
                     "This deletes “\(name(title))” (\(lunar.label)) from this Mac and all dates Robin linked to it in \(source), including past dates.")
        }
        let scope = link.lastSpecial.map { "的整个\($0.displayName)系列" } ?? ""
        let subject = link.lastSpecial.map { "the entire \($0.displayName.lowercased()) series for “\(name(title))”" }
            ?? "“\(name(title))”"
        var message = L("将从本机和 \(source) 中删除「\(name(title))」\(scope)。",
                        "This will delete \(subject) from this Mac and \(source).")
        let prefix = link.lastSpecial.map { "【\($0.rawValue)】" } ?? "【DDL】"
        if CalendarDraft.untag(link.lastTitle, prefix: prefix) != title {
            message += L("\n日历中的标题为「\(name(link.lastTitle))」。", "\nCalendar title is “\(name(link.lastTitle))”.")
        }
        if link.lastSpecial == nil {
            message += "\n" + FormDates.date.string(from: link.lastStart)
            if !link.lastAllDay { message += " " + FormDates.clock.string(from: link.lastStart) }
        }
        if !syncEnabled { message += L("\n这条旧记录仍关联原日历。", "\nThis older item is still linked to its original calendar.") }
        return message + L("\n同步此日历的其他设备也会移除这条事项。", "\nOther devices that sync this calendar will also remove the event.")
    }
}

struct LocalStorageNotice: View {
    var detail: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(L("仅存本机", "On This Mac"), systemImage: "internaldrive").fontWeight(.medium)
            Text(detail ?? L("保存在这台 Mac 的知更中，不会同步到其他设备。", "Saved in Robin on this Mac. Changes won’t sync to other devices."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct SavedMeetingSummary: View {
    let item: DeadlineItem
    let details: MeetingDetails

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            MeetingSummary(details: details)
            if !item.isExternal && item.shareMeeting != true {
                Text(L("这些会议信息仅存本机，不会写入日历。",
                       "These meeting details stay on this Mac and won’t be added to a calendar."))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct OriginalCalendarLabel: View {
    let name: String
    var body: some View {
        Label { Text(verbatim: name) } icon: { Image(systemName: "lock") }
            .fontWeight(.medium).lineLimit(1).truncationMode(.middle)
            .accessibilityLabel(L("原日历 · ", "Original calendar · ") + name)
            .help(L("原日历 · ", "Original calendar · ") + name)
    }
}

struct UnavailableCalendarNotice: View {
    let unresolved: Bool
    let name: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            OriginalCalendarLabel(name: name ?? L("无法访问原日历", "Original Calendar Unavailable"))
            Text(unresolved
                 ? L("原日历关联信息不完整，无法保存或删除。草稿会留在这里。", "The calendar link is incomplete. Saving and deleting are disabled. Your draft stays open.")
                 : L("无法更新原事件，请检查原日历和访问权限。草稿会留在这里，不会另存为本机事项。", "Can’t update the original event. Check the calendar and permissions. Your draft stays open and won’t be copied to this Mac."))
                .font(.callout).fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension View {
    func confirmDeletion(_ target: Binding<DeadlineItem?>,
                         access: CalendarAccess,
                         perform: @escaping (DeadlineItem) -> Void) -> some View {
        let visible = Binding(get: { target.wrappedValue != nil },
                              set: { if !$0 { target.wrappedValue = nil } })
        return alert(target.wrappedValue?.deleteQuestion ?? L("删除事项？", "Delete item?"), isPresented: visible,
                     presenting: target.wrappedValue) { item in
            Button(L("取消", "Cancel"), role: .cancel) {}
            Button(item.linked ? L("同时删除", "Delete from Both") : L("删除", "Delete"), role: .destructive) {
                if !item.isExternal { perform(item) }
            }
        } message: { item in
            Text(verbatim: item.deleteMessage(in: access.choices, calendarName: item.calendarLabel(in: access)))
        }
    }
}

enum FormDates {
    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .autoupdatingCurrent
        return c
    }

    static func minute(_ date: Date) -> Date {
        calendar.dateInterval(of: .minute, for: date)?.start ?? date
    }

    static func stamp(_ item: DeadlineItem) -> String {
        let stamp = dateStamp(item)
        if item.isRepeatException { return stamp + L("  ·  仅此次", "  ·  Exception") }
        if let repeatRule = item.repeatRule { return stamp + "  ·  " + repeatRule.summary }
        return stamp
    }

    private static func dateStamp(_ item: DeadlineItem) -> String {
        if let special = item.special, !item.isExternal {
            if let lunar = item.lunar {
                let next = date.string(from: item.occurrence(onOrAfter: Date()).due)
                return L("\(special.displayName)  ·  农历\(lunar.label)  ·  下次 \(next)",
                         "\(special.displayName)  ·  \(lunar.label)  ·  Next \(next)")
            }
            let cal = item.specialCalendar
            let month = cal.component(.month, from: item.due)
            let day = cal.component(.day, from: item.due)
            return L("\(special.displayName)  ·  每年\(month)月\(day)日",
                     "\(special.displayName)  ·  Every \(monthDay(month, day))")
        }
        let start = date.string(from: item.due)
        let startTime = clock.string(from: item.due)
        let kind = item.displaySpecial?.displayName ?? (item.displayDeadline ? L("截止", "Deadline") : item.isPointReminder ? L("提醒", "Reminder") :
                                                    item.allDay == true ? L("全天行程", "All-day Event") : L("行程", "Event"))
        guard let end = item.end else { return "\(kind)  ·  \(start)  \(startTime)" }
        if item.allDay == true {
            // The calendar's exclusive end is the first instant outside the event.
            let last = end.addingTimeInterval(-1)
            let range = calendar.isDate(item.due, inSameDayAs: last)
                ? start : "\(start) – \(date.string(from: last))"
            return "\(kind)  ·  \(range)"
        }
        let endDay = calendar.isDate(item.due, inSameDayAs: end) ? "" : date.string(from: end) + "  "
        return "\(kind)  ·  \(start)  \(startTime) – \(endDay)\(clock.string(from: end))"
    }

    private static func formatter(_ pattern: String, _ locale: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: locale)
        f.calendar = calendar
        f.timeZone = .autoupdatingCurrent
        f.dateFormat = pattern
        return f
    }

    private static let chineseDate = formatter("yyyy年M月d日 EEE", "zh_CN")
    private static let englishDate = formatter("EEE, MMM d, yyyy", "en_US_POSIX")
    static var date: DateFormatter { AppLanguage.isEnglish ? englishDate : chineseDate }
    static let clock = formatter("HH:mm", "en_US_POSIX")

    // Components are already in the event's time zone.
    static func monthDay(_ month: Int, _ day: Int) -> String {
        "\(englishDate.monthSymbols[month - 1]) \(day)"
    }
}

enum EntryKind: String, CaseIterable {
    case deadline = "截止事项"
    case plan = "计划行程"
    case birthday = "生日"
    case anniversary = "纪念日"

    var displayName: String {
        switch self {
        case .deadline: return L(rawValue, "Deadline")
        case .plan: return L(rawValue, "Event")
        case .birthday: return SpecialDay.birthday.displayName
        case .anniversary: return SpecialDay.anniversary.displayName
        }
    }

    var special: SpecialDay? {
        switch self {
        case .birthday: return .birthday
        case .anniversary: return .anniversary
        default: return nil
        }
    }

    var placeholder: String {
        switch self {
        case .deadline: return L("例如，提交会议摘要", "e.g. Submit conference abstract")
        case .plan: return L("例如，项目讨论会", "e.g. Project meeting")
        case .birthday: return L("例如，妈妈", "e.g. Mom")
        case .anniversary: return L("例如，结婚纪念日", "e.g. Wedding anniversary")
        }
    }
}

/// Editor dates are inclusive in the all-day picker. Translate only at the model boundary.
struct EditorTimes {
    var kind: EntryKind {
        didSet {
            if oldValue.special != nil && kind.special == nil && repeatRule != nil { alignToRepeatDay() }
        }
    }
    var allDay: Bool
    var start: Date
    var end: Date
    private var chosenRule: RepeatRule?
    let existingRule: RepeatRule?
    let instance: RepeatInstance?
    let repeatException: Bool
    var repeatRule: RepeatRule? { kind.special == nil ? chosenRule : nil }
    // Keep the Gregorian picker intact when switching calendars. The user's
    // leap-month or day-30 choice must survive a fallback date in this year.
    private var lunarChoice: LunarBirthday?
    private var lunarAnchor: Date?
    private var usesLunar = false
    var lunar: LunarBirthday? { kind.special != nil && usesLunar ? lunarChoice : nil }

    init(item: DeadlineItem) {
        existingRule = item.repeatInstance != nil || item.linked ? item.repeatRule : nil
        instance = item.repeatInstance
        repeatException = item.isRepeatException
        chosenRule = item.repeatRule
        if let special = item.special {
            kind = special == .birthday ? .birthday : .anniversary
            let civilDate = item.specialCalendar.dateComponents([.year, .month, .day], from: item.due)
            start = FormDates.calendar.date(from: civilDate) ?? item.due
            allDay = true
            end = start
            if let rule = item.lunar {
                lunarChoice = rule
                lunarAnchor = start
                usesLunar = true
            }
        } else {
            kind = item.isPlan ? .plan : .deadline
            allDay = item.allDay == true && item.isPlan
            start = FormDates.minute(item.due)
            let finish = item.end ?? start.addingTimeInterval(3600)
            end = allDay ? finish.addingTimeInterval(-1) : FormDates.minute(finish)
            if repeatRule != nil { alignToRepeatDay() }
        }
    }

    var isPlan: Bool { kind == .plan }
    var dayOnly: Bool { kind.special != nil || (isPlan && allDay) }
    var due: Date {
        if lunar != nil, let lunarAnchor { return lunarAnchor }
        return dayOnly ? FormDates.calendar.startOfDay(for: start) : FormDates.minute(start)
    }
    var finish: Date {
        guard dayOnly else { return FormDates.minute(end) }
        return FormDates.calendar.dateInterval(of: .day, for: kind.special == nil ? end : due)?.end ?? end
    }
    var valid: Bool {
        (lunar == nil || lunarAnchor != nil) && (kind == .deadline || finish > due) && repeatIssue == nil
    }

    // Moving one existing instance must not snap it back to the series weekday.
    // Align only a new or explicitly changed recurrence, keeping its duration.
    private func firstStart(from date: Date) -> Date? {
        guard let rule = repeatRule, rule != existingRule, !repeatException else { return date }
        return rule.firstStart(onOrAfter: date, calendar: FormDates.calendar)
    }

    var repeatIssue: String? {
        guard let rule = repeatRule, rule != existingRule, !repeatException else { return nil }
        guard let first = firstStart(from: due), FormDates.calendar.isDate(first, inSameDayAs: due),
              rule.isValid(for: due, calendar: FormDates.calendar) else {
            return L("请核对重复日期和结束条件。", "Check the repeat dates and end conditions.")
        }
        return nil
    }

    mutating func selectRepeat(_ value: RepeatRule?) {
        guard !repeatException else { return }
        chosenRule = value
        alignToRepeatDay()
    }

    private mutating func alignToRepeatDay() {
        if let first = firstStart(from: start), first != start { moveStart(to: first) }
    }

    mutating func selectLunar(_ enabled: Bool) {
        usesLunar = enabled
        if enabled && lunarChoice == nil { changeLunarDate(LunarBirthday(date: start)) }
    }

    mutating func changeLunarDate(_ rule: LunarBirthday) {
        lunarChoice = rule
        lunarAnchor = rule.occurrence(in: LunarBirthday.year(of: start))
    }

    mutating func moveStart(to proposedStart: Date) {
        let c = FormDates.calendar
        let newStart = firstStart(from: proposedStart) ?? proposedStart
        if dayOnly {
            let offset = c.dateComponents([.day], from: c.startOfDay(for: start),
                                          to: c.startOfDay(for: newStart)).day ?? 0
            end = c.date(byAdding: .day, value: offset, to: end) ?? end
        } else {
            let duration = end.timeIntervalSince(start)
            end = newStart.addingTimeInterval(duration > 0 ? duration : 3600)
        }
        start = newStart
        if usesLunar {
            if let rule = lunarChoice { changeLunarDate(rule) }
        } else {
            lunarChoice = nil
            lunarAnchor = nil
        }
    }
}

/// Both editors use the same calendar switch, lunar rule and Gregorian preview.
struct AnnualDateFields: View {
    @Binding var times: EditorTimes
    let draft: DeadlineItem
    let linked: Bool
    let writingToCalendar: Bool

    static func syncHint(linked: Bool) -> String {
        linked
            ? L("只更新今天和以后的农历日期，已过去的日历记录不变。",
                "Only today’s and future dates will change. Past events stay as saved.")
            : L("将接下来 \(LunarBatch.horizon) 次日期分别写为全天日程，知更会逐年补充。",
                "Robin adds the next \(LunarBatch.horizon) dates as separate all-day events and adds more each year.")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Picker(L("历法", "Calendar system"), selection: Binding(
                    get: { times.lunar != nil },
                    set: { if !linked { times.selectLunar($0) } }
                )) {
                    Text(L("公历", "Gregorian")).tag(false)
                    Text(L("农历", "Lunar")).tag(true)
                }
                .labelsHidden().pickerStyle(.segmented).disabled(linked)
                .accessibilityIdentifier("annual.calendar")
                if linked {
                    Label(L("换历法请另建", "Create a new item to switch"), systemImage: "lock")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        .help(L("已同步的系列不能切换历法。请另建生日或纪念日。",
                                "To change calendars for a linked series, create a new birthday or anniversary."))
                }
            }
            if let rule = times.lunar {
                lunarFields(Binding(get: { times.lunar ?? rule }, set: { times.changeLunarDate($0) }))
                if times.valid {
                    let next = FormDates.date.string(from: draft.occurrence(onOrAfter: Date()).due)
                    Label(L("下次公历  \(next)", "Next  \(next)"), systemImage: "calendar")
                        .font(.callout.weight(.medium))
                        .lineLimit(1).minimumScaleFactor(0.85)
                    if writingToCalendar {
                        let future = draft.lunarOccurrences(onOrAfter: Date(), count: LunarBatch.horizon)
                        DisclosureGroup(L("将写入的日期（共 \(future.count) 次）", "Dates to save (\(future.count))")) {
                            VStack(alignment: .leading, spacing: 5) {
                                ForEach(future.indices, id: \.self) { index in
                                    Text(FormDates.date.string(from: future[index].due))
                                        .monospacedDigit().frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }.padding(.top, 4)
                        }.font(.callout).accessibilityIdentifier("annual.preview")
                    }
                    if rule.isLeapMonth || rule.day == 30 {
                        Text(fallbackNote(rule)).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    Text(L("请核对农历日期。", "Check the lunar date.")).font(.callout).foregroundStyle(.orange)
                }
            }
        }
    }

    private func lunarFields(_ choice: Binding<LunarBirthday>) -> some View {
        HStack(spacing: 8) {
            Picker(L("农历月份", "Lunar month"), selection: choice.month) {
                ForEach(1...12, id: \.self) { Text(LunarBirthday.monthLabel($0)).tag($0) }
            }.labelsHidden().accessibilityIdentifier("annual.month")
            Picker(L("农历日期", "Lunar day"), selection: choice.day) {
                ForEach(1...30, id: \.self) { Text(LunarBirthday.dayLabel($0)).tag($0) }
            }.labelsHidden().accessibilityIdentifier("annual.day")
            Toggle(L("闰月", "Leap"), isOn: choice.isLeapMonth)
                .toggleStyle(.checkbox).fixedSize()
                .accessibilityLabel(L("使用闰月", "Use the leap month"))
                .help(L("若生日或纪念日原本在闰月，请勾选。", "Select this if the original date was in a leap month."))
        }.pickerStyle(.menu)
    }

    private func fallbackNote(_ rule: LunarBirthday) -> String {
        var notes = [String]()
        if rule.isLeapMonth {
            notes.append(L("有对应闰月时取闰月，否则取同名普通月。", "Use the leap month when present, otherwise the regular month."))
        }
        if rule.day == 30 {
            notes.append(L("小月没有三十时，按廿九。", "In short months, use day 29."))
        }
        return notes.joined(separator: L("", " "))
    }
}

/// Leave room after the last minute digit. On macOS 26 the SwiftUI
/// stepper field clips it even when its outer frame is made wider.
struct EditorClock: NSViewRepresentable {
    let label: String
    @Binding var value: Date

    @MainActor final class Coordinator: NSObject {
        var selection: Binding<Date>
        init(_ selection: Binding<Date>) { self.selection = selection }

        @objc func edited(_ sender: NSDatePicker) {
            let date = sender.dateValue
            if date != selection.wrappedValue { selection.wrappedValue = date }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator($value) }

    func makeNSView(context: Context) -> NSDatePicker {
        let picker = NSDatePicker()
        picker.datePickerStyle = .textFieldAndStepper
        picker.datePickerElements = .hourMinute
        picker.isBezeled = true
        picker.isContinuous = true
        picker.font = .systemFont(ofSize: NSFont.systemFontSize)
        picker.target = context.coordinator
        picker.action = #selector(Coordinator.edited(_:))
        return picker
    }

    func updateNSView(_ picker: NSDatePicker, context: Context) {
        context.coordinator.selection = $value
        let calendar = context.environment.calendar
        if picker.calendar != calendar { picker.calendar = calendar }
        if picker.timeZone != calendar.timeZone { picker.timeZone = calendar.timeZone }
        picker.setAccessibilityLabel(label)
        if picker.dateValue != value { picker.dateValue = value }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSDatePicker, context: Context) -> CGSize? {
        let size = nsView.intrinsicContentSize
        return CGSize(width: size.width + 10, height: size.height)
    }
}

private struct DateRow: View {
    let label: String
    @Binding var value: Date
    let dayOnly: Bool
    @State private var showCalendar = false

    var body: some View {
        HStack(spacing: 9) {
            Text(label).fontWeight(.medium).frame(width: AppLanguage.isEnglish ? 84 : 64, alignment: .leading)
            DatePicker(label + L("日期", " date"), selection: $value, displayedComponents: .date)
                .datePickerStyle(.field).labelsHidden().fixedSize()
            Button { showCalendar.toggle() } label: {
                Image(systemName: "calendar").font(.title3)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(label + L("日历", " calendar")).help(L("从日历选择日期", "Choose a date from the calendar"))
            .popover(isPresented: $showCalendar) {
                VStack(alignment: .trailing, spacing: 12) {
                    DatePicker(label + L("日期", " date"), selection: $value, displayedComponents: .date)
                        .datePickerStyle(.graphical).labelsHidden().fixedSize()
                    Button(L("完成", "Done")) { showCalendar = false }
                }.padding(14)
            }
            Spacer(minLength: 0)
            if !dayOnly {
                EditorClock(label: label + L("时间", " time"), value: $value).fixedSize()
            }
        }.frame(height: 27)
    }
}

struct AreaPicker: View {
    @Binding var manual: ItemArea?
    // A nil suggestion means this is the list filter, whose first choice is All.
    let suggested: ItemArea?
    var draftHelp: String? = nil
    @Environment(\.colorScheme) private var scheme

    private var first: String {
        if let suggested { return L("自动·", "Auto · ") + suggested.displayName }
        return L("全部", "All")
    }

    private var columnHelp: String {
        let name = manual?.displayName ?? first
        guard suggested != nil else { return name }
        let hint = draftHelp ?? L("自动分栏会参考标题和来源。更改分栏只影响本机显示。",
                                  "Auto uses the title and source. Changing columns only affects the view on this Mac.")
        return name + "\n" + hint
    }

    private var choices: some View {
        Picker(suggested == nil ? L("筛选栏目", "Filter by column") : L("便签分栏", "Column in Notes"), selection: $manual) {
            Text(verbatim: first).tag(ItemArea?.none)
            ForEach(ItemArea.allCases, id: \.self) { Text(verbatim: $0.displayName).tag(Optional($0)) }
        }
        .labelsHidden()
    }

    var body: some View {
        HStack(spacing: 6) {
            if let selected = manual ?? suggested {
                Circle().fill(WeekInk.areaColor(selected, scheme: scheme)).frame(width: 8, height: 8)
                    .accessibilityHidden(true)
            }
            // Long names need the full menu instead of three clipped segments.
            ViewThatFits(in: .horizontal) {
                choices.pickerStyle(.segmented).fixedSize()
                choices.pickerStyle(.menu).lineLimit(1).truncationMode(.tail)
            }
        }
        .help(columnHelp)
    }
}

struct DeadlineEditor: View {
    private let original: DeadlineItem
    private let editingCalendar: Bool
    @ObservedObject private var access: CalendarAccess
    private let onSave: (DeadlineItem) -> Void
    private let onDelete: (DeadlineItem) -> Void
    private let onCancel: () -> Void
    @State private var name: String
    @State private var times: EditorTimes
    @State private var area: ItemArea?
    @State private var deleting: DeadlineItem?
    @State private var meetingVisible = false
    @FocusState private var focused: Bool
    @Environment(\.colorScheme) private var scheme

    init(access: CalendarAccess, item value: DeadlineItem,
         editingCalendar: Bool,
         onSave: @escaping (DeadlineItem) -> Void,
         onDelete: @escaping (DeadlineItem) -> Void, onCancel: @escaping () -> Void) {
        original = value
        self.editingCalendar = editingCalendar
        self.access = access
        _name = State(initialValue: value.title)
        _times = State(initialValue: EditorTimes(item: value))
        _area = State(initialValue: value.manualArea)
        self.onSave = onSave
        self.onDelete = onDelete
        self.onCancel = onCancel
    }

    private var target: CalendarChoice? {
        guard case .calendar(let id) = access.destination(for: original, replacing: original) else { return nil }
        // The standalone editor receives a projected copy of an import. Its
        // original occurrence must still exist and remain editable.
        if editingCalendar {
            guard let event = access.items.first(where: { $0.id == original.id && $0.calendarLink == original.calendarLink }),
                  access.canEditImported(event) else { return nil }
        }
        return access.targets.first { $0.id == id }
    }
    private var title: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var classificationOnly: Bool { !editingCalendar && original.origin == .linked && draft.onlyChangesClassification(from: original) }
    private var canSave: Bool {
        guard !title.isEmpty, times.valid, !original.isExternal else { return false }
        if original.isLocal || classificationOnly { return true }
        guard let target else { return false }
        if editingCalendar {
            guard let link = original.calendarLink else { return false }
            return target.id == link.calendarID && original.targetID == link.calendarID &&
                original.special == nil && times.kind.special == nil
        }
        return original.calendarLink?.calendarID == target.id
    }

    private var draft: DeadlineItem {
        var result = original
        result.title = title
        result.special = times.kind.special
        result.repeatRule = times.repeatRule
        result.lunar = times.lunar
        result.manualArea = times.kind.special == nil ? area : nil
        result.due = times.due
        result.end = times.kind == .deadline ? nil : times.finish
        result.allDay = times.dayOnly ? true : nil
        // The editor displays minutes. Renaming an imported event should not
        // round its unchanged timestamps down to the preceding minute.
        if original.allDay != true, !times.dayOnly {
            if times.due == FormDates.minute(original.due) { result.due = original.due }
            if times.isPlan, let end = original.end, times.finish == FormDates.minute(end) {
                result.end = end
            }
        }
        if result.special != nil { result.completedAt = nil }
        return result.calendarDraft(original: original, destination: nil, localOnly: access.localOnly)
    }

    private func save() {
        guard canSave else { return }
        onSave(draft)
    }

    private func chooseDay(_ offset: Int) {
        let c = FormDates.calendar
        let time = c.dateComponents([.hour, .minute], from: times.start)
        guard let day = c.date(byAdding: .day, value: offset, to: Date()),
              let hour = time.hour, let minute = time.minute,
              let newStart = c.date(bySettingHour: hour, minute: minute, second: 0, of: day)
        else { return }
        times.moveStart(to: newStart)
    }

    private var kindPicker: some View {
        Picker(L("事项类型", "Item type"), selection: $times.kind) {
            ForEach(EntryKind.allCases, id: \.self) { kind in
                if (editingCalendar || original.repeatInstance != nil) ? kind.special == nil : (!original.linked || (kind.special == nil) == (original.special == nil)) {
                    Text(kind.displayName).tag(kind)
                }
            }
        }.labelsHidden()
    }

    private var classification: some View {
        HStack(spacing: 8) {
            if AppLanguage.isEnglish {
                kindPicker.pickerStyle(.menu)
            } else {
                kindPicker.pickerStyle(.segmented)
            }
            Spacer(minLength: 0)
            if times.kind.special != nil || editingCalendar {
                let column = times.kind.special == nil ? original.area : ItemArea.life
                Text(verbatim: column.displayName).lineLimit(1).truncationMode(.tail)
                    .foregroundStyle(WeekInk.areaColor(column, scheme: scheme))
                    .help(editingCalendar ? L("可在日程详情中移列", "Change columns in event details") : L("生日和纪念日固定在「\(column.displayName)」栏", "Birthdays and anniversaries always appear in \(column.displayName)"))
            } else {
                AreaPicker(manual: $area, suggested: EventClassification.area(for: title) ?? original.fallbackArea ?? .work)
                    .frame(width: AppLanguage.isEnglish ? 196 : 170)
            }
        }
    }

    private var titleField: some View {
        let label = times.kind == .birthday ? L("姓名", "Name") : (times.isPlan ? L("行程名称", "Event title") : L("事项名称", "Title"))
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(label).fontWeight(.medium)
                Spacer()
                if times.isPlan { Toggle(L("全天", "All day"), isOn: $times.allDay).toggleStyle(.checkbox) }
            }
            TextField(times.kind.placeholder, text: $name)
                .textFieldStyle(.roundedBorder).controlSize(.large)
                .accessibilityLabel(label).focused($focused)
        }
    }

    @ViewBuilder private var summary: some View {
        if let issue = times.repeatIssue {
            Label(issue, systemImage: "exclamationmark.circle").foregroundStyle(.red)
        } else if !times.valid {
            Label(times.dayOnly ? L("结束日期不能早于开始日期", "The end date must be on or after the start date.") : L("结束时间必须晚于开始时间", "The end time must be after the start time."),
                  systemImage: "exclamationmark.circle").foregroundStyle(.red)
        } else if times.kind.special != nil {
            let month = FormDates.calendar.component(.month, from: times.due)
            let day = FormDates.calendar.component(.day, from: times.due)
            let leapOnly = month == 2 && day == 29
            Label(L("每年 \(month) 月 \(day) 日  ·  全天", "Every \(FormDates.monthDay(month, day))  ·  All day") + (leapOnly ? L("  ·  仅在闰年显示", "  ·  Leap years only") : "  ·  " + ItemArea.life.displayName),
                  systemImage: "repeat").lineLimit(1)
        } else if times.dayOnly {
            Label(L("全天行程包含选定的结束日期", "All-day events include the selected end date."), systemImage: "calendar")
        } else if times.isPlan {
            let duration = Duration.seconds(times.finish.timeIntervalSince(times.due))
            Label(L("时长  ", "Duration  ") + duration.formatted(.units(allowed: [.days, .hours, .minutes], width: .wide)
                .locale(deadlineLocale)), systemImage: "clock")
        } else {
            Label {
                let stamp = FormDates.date.string(from: times.due) + "  " + FormDates.clock.string(from: times.due)
                Text(L("\(stamp) 截止", "Due \(stamp)"))
            } icon: {
                Image(systemName: "flag.fill").foregroundStyle(.orange)
            }
        }
    }

    private var dates: some View {
        VStack(alignment: .leading, spacing: 10) {
            if times.kind.special != nil {
                AnnualDateFields(times: $times, draft: draft, linked: original.linked,
                                 writingToCalendar: original.linked && target != nil)
            }
            if times.lunar == nil {
                DateRow(label: times.kind.special?.displayName ?? (times.isPlan ? L("开始", "Start") : L("截止", "Deadline")),
                        value: Binding(get: { times.start }, set: { times.moveStart(to: $0) }),
                        dayOnly: times.dayOnly)
            }
            if times.isPlan { DateRow(label: L("结束", "End"), value: $times.end, dayOnly: times.dayOnly) }
            if times.kind.special == nil {
                HStack(spacing: 7) {
                    Button(L("今天", "Today")) { chooseDay(0) }
                    Button(L("明天", "Tomorrow")) { chooseDay(1) }
                    Button(L("后天", "+2 days")) { chooseDay(2) }
                    Button(L("一周后", "+1 week")) { chooseDay(7) }
                }.controlSize(.small).padding(.leading, AppLanguage.isEnglish ? 93 : 73)
            } else if times.lunar == nil {
                Text(L("按公历每年重复，保留首次日期的年份。", "Repeats yearly on the Gregorian calendar. The original year is saved."))
                    .font(.callout).foregroundStyle(.secondary).padding(.leading, AppLanguage.isEnglish ? 93 : 73)
            }
            if times.lunar == nil {
                HStack(spacing: 8) {
                    summary.font(.callout).foregroundStyle(.secondary).lineLimit(2).minimumScaleFactor(0.85)
                    if times.kind.special == nil {
                        Spacer(minLength: 0)
                        RepeatFields(times: $times, compact: true).frame(maxWidth: 213, alignment: .trailing)
                    }
                }
            }
        }
    }

    private var syncHint: String {
        if classificationOnly { return L("仅调整便签分栏，原日历不变。", "Only the column in Notes will change. The calendar stays the same.") }
        if let issue = original.syncIssue { return CalendarWriteError.localizedIssue(issue) }
        if times.lunar != nil { return AnnualDateFields.syncHint(linked: original.linked) }
        if let hint = times.repeatHint(original: original, local: original.isLocal) { return hint }
        if editingCalendar {
            return times.kind == .deadline
                ? L("保存将原事件更新为截止时刻的 1 分钟标记，不会新增本地副本。", "This changes the event to a one-minute deadline marker without adding a local copy.")
                : L("保存将直接更新原日历中的事件，不会新增本地副本。", "This updates the original event without adding a local copy.")
        }
        if times.kind == .deadline { return L("日历从截止时刻起标记 1 分钟，支持时设为空闲。", "Deadlines appear as one-minute events marked free when supported.") }
        if times.kind.special != nil { return L("从下一次日期开始写入日历，往年的生日和纪念日不补录。", "Only the next occurrence and future years are added to the calendar.") }
        return L("按起止时间更新原日历。", "Updates the start and end times in the original calendar.")
    }

    private var syncPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            if original.isLocal {
                LocalStorageNotice(detail: times.repeatHint(original: original, local: true))
            } else if target != nil || classificationOnly {
                OriginalCalendarLabel(name: original.calendarLabel(in: access) ?? L("原日历", "Original calendar"))
                Text(syncHint).font(.callout)
                    .foregroundStyle(!classificationOnly && original.syncIssue != nil ? Color.orange : Color.secondary)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true).help(syncHint)
            } else {
                UnavailableCalendarNotice(unresolved: original.origin == .unresolved,
                                          name: original.calendarLabel(in: access))
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(actionColor(scheme).opacity(scheme == .dark ? 0.16 : 0.07),
                    in: RoundedRectangle(cornerRadius: 10))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            classification
            titleField
            if times.kind.special != nil {
                ScrollView { dates.frame(maxWidth: .infinity, alignment: .leading) }
                    .scrollBounceBehavior(.basedOnSize)
            } else {
                dates
                Spacer(minLength: 0)
            }
            syncPanel
            Divider()
            HStack(spacing: 10) {
                if !editingCalendar && access.canDeleteStored(original) {
                    Button(L("删除…", "Delete…"), role: .destructive) {
                        if original.repeatInstance != nil { onDelete(original) }
                        else { deleting = original }
                    }
                        .buttonStyle(.borderless).foregroundStyle(.red)
                        .help(original.deleteLabel).accessibilityLabel(original.deleteLabel)
                }
                if let meeting = original.meeting {
                    Button(L("地点与会议", "Location & Meeting")) { meetingVisible.toggle() }
                        .buttonStyle(.borderless)
                        .popover(isPresented: $meetingVisible) {
                            SavedMeetingSummary(item: original, details: meeting).frame(width: 276).padding()
                        }
                }
                Spacer()
                Button(L("取消", "Cancel"), action: onCancel).keyboardShortcut(.cancelAction)
                Button(editingCalendar ? L("更新日历", "Update Calendar") : L("保存", "Save"), action: save)
                    .buttonStyle(.borderedProminent).tint(actionColor(scheme))
                    .keyboardShortcut(.defaultAction).disabled(!canSave)
            }
        }
        .padding(.horizontal, 22).padding(.vertical, 18)
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.locale, deadlineLocale)
        .environment(\.calendar, FormDates.calendar)
        .confirmDeletion($deleting, access: access, perform: onDelete)
        .onAppear { focused = true }
    }
}

private enum LibraryBucket: Hashable {
    case pending, ended, completed

    init(_ item: DeadlineItem, at now: Date) {
        if item.special != nil && !item.isExternal { self = .pending }
        else if item.completedAt != nil { self = .completed }
        else if (item.end ?? .distantFuture) <= now || (item.isExternal && item.managedOccurrence != true && !item.isPlan && item.due < now) { self = .ended }
        else { self = .pending }
    }

    func earlier(_ lhs: DeadlineItem, _ rhs: DeadlineItem, at now: Date) -> Bool {
        switch self {
        case .completed:
            if let a = lhs.completedAt, let b = rhs.completedAt, a != b { return a > b }
        case .ended:
            let a = lhs.end ?? lhs.due, b = rhs.end ?? rhs.due
            if a != b { return a > b }
        case .pending:
            // Sort recurring dates by their next occurrence without losing
            // the original year when an entry is reopened in the editor.
            let a = lhs.occurrence(onOrAfter: now).due
            let b = rhs.occurrence(onOrAfter: now).due
            if a != b { return a < b }
        }
        if lhs.due != rhs.due { return lhs.due < rhs.due }
        return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
    }

    var emptyText: String {
        switch self {
        case .pending: return L("暂无待办事项或行程", "No pending items or events")
        case .ended: return L("暂无已结束的行程", "No past events")
        case .completed: return L("暂无已完成事项", "No completed items")
        }
    }
}

struct DeadlineLibrary: View {
    let skins: SkinSettings
    private let items: [DeadlineItem]
    @ObservedObject private var access: CalendarAccess
    private let onAdd: (ItemArea?) -> Void
    private let onEdit: (DeadlineItem) -> Void
    private let onToggle: (DeadlineItem) -> Void
    private let onDelete: (DeadlineItem) -> Void
    @State private var bucket: LibraryBucket = .pending
    @State private var area: ItemArea?
    @State private var query = ""
    @State private var deleting: DeadlineItem?
    @Environment(\.colorScheme) private var scheme

    init(skins: SkinSettings, items: [DeadlineItem], access: CalendarAccess, onAdd: @escaping (ItemArea?) -> Void,
         onEdit: @escaping (DeadlineItem) -> Void, onToggle: @escaping (DeadlineItem) -> Void,
         onDelete: @escaping (DeadlineItem) -> Void) {
        self.skins = skins
        self.items = items
        self.access = access
        self.onAdd = onAdd
        self.onEdit = onEdit
        self.onToggle = onToggle
        self.onDelete = onDelete
    }

    private func toolbar(_ groups: [LibraryBucket: [DeadlineItem]]) -> some View {
        VStack(spacing: 12) {
            HStack {
                Picker(L("状态", "Status"), selection: $bucket) {
                    Text(L("待办  \(groups[.pending]?.count ?? 0)", "Pending  \(groups[.pending]?.count ?? 0)")).tag(LibraryBucket.pending)
                    Text(L("已结束  \(groups[.ended]?.count ?? 0)", "Ended  \(groups[.ended]?.count ?? 0)")).tag(LibraryBucket.ended)
                    Text(L("已完成  \(groups[.completed]?.count ?? 0)", "Done  \(groups[.completed]?.count ?? 0)")).tag(LibraryBucket.completed)
                }
                .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 320, alignment: .leading)
                Spacer(minLength: 10)
                Button { onAdd(area) } label: { Label(L("添加事项", "Add Item"), systemImage: "plus") }
                    .help(L("在周历中添加事项或行程", "Add an item or event in Week"))
                    .buttonStyle(.borderedProminent).tint(actionColor(scheme))
                    .keyboardShortcut("n", modifiers: .command).fixedSize()
            }
            HStack(spacing: 12) {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(access.localOnly ? L("搜索事项或分栏", "Search items or columns") :
                              L("搜索事项、分栏或日历", "Search items, columns or calendars"), text: $query)
                        .textFieldStyle(.plain)
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }.buttonStyle(.plain).accessibilityLabel(L("清除搜索", "Clear search"))
                    }
                }
                .padding(.horizontal, 9).frame(height: 29)
                .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))
                AreaPicker(manual: $area, suggested: nil).frame(width: 168, alignment: .trailing)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
    }

    @ViewBuilder
    private func status(_ item: DeadlineItem, now: Date) -> some View {
        if item.special != nil && !item.isExternal {
            let next = item.occurrence(onOrAfter: now)
            if FormDates.calendar.isDate(next.due, inSameDayAs: now) {
                Text(L("今天", "Today")).foregroundStyle(.orange)
            } else if FormDates.calendar.isDateInTomorrow(next.due) {
                Text(L("明天", "Tomorrow")).foregroundStyle(.secondary)
            }
        } else if item.completedAt != nil {
            Text(L("已完成", "Done")).foregroundStyle(.secondary)
        } else if (item.end ?? .distantFuture) <= now || (item.isExternal && item.managedOccurrence != true && !item.isPlan && item.due < now) {
            Text(L("已结束", "Ended")).foregroundStyle(.secondary)
        } else if item.isPlan && item.due <= now {
            Text(L("进行中", "In progress")).foregroundStyle(.green)
        } else if item.due < now {
            Text(L("已过期", "Overdue")).foregroundStyle(.red)
        } else if FormDates.calendar.isDate(item.due, inSameDayAs: now) {
            Text(L("今天", "Today")).foregroundStyle(scheme == .dark ?
                Color(red: 1, green: 0.75, blue: 0.56) : Color(red: 0.70, green: 0.31, blue: 0.11))
        } else if FormDates.calendar.isDateInTomorrow(item.due) {
            Text(L("明天", "Tomorrow")).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func storage(_ item: DeadlineItem) -> some View {
        if item.isLocal {
            Label(L("仅存本机", "On This Mac"), systemImage: "internaldrive").foregroundStyle(.secondary)
        } else {
            let unavailable = !item.isExternal && access.destination(for: item, replacing: item) == .unavailable
            let name = item.calendarLabel(in: access) ?? L("原日历不可用", "Calendar unavailable")
            let icon = unavailable ? "lock" : (item.isExternal ? "calendar" : "link")
            Label { Text(verbatim: name) } icon: { Image(systemName: icon) }
                .foregroundStyle(unavailable ? Color.orange : Color.secondary)
                .lineLimit(1).truncationMode(.middle)
                .help(unavailable ? L("无法写入原日历 · ", "Can’t update original calendar · ") + name : name)
            if let issue = item.syncIssue, item.syncEnabled, !unavailable {
                let message = CalendarWriteError.localizedIssue(issue)
                Label(message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).lineLimit(2).help(message)
            } else if !unavailable, !item.isExternal, !item.syncEnabled {
                Text(L("旧记录 · 保存后恢复同步", "Older item · Save to resume syncing")).foregroundStyle(.secondary)
            }
        }
    }

    private func row(_ item: DeadlineItem, now: Date) -> some View {
        let completed = item.completedAt != nil
        return HStack(spacing: 13) {
            if let special = item.displaySpecial, item.isExternal || item.special != nil {
                Image(systemName: special == .birthday ? "birthday.cake" : "heart")
                    .font(.system(size: 17)).foregroundStyle(.pink)
                    .frame(width: 24, height: 32).accessibilityLabel(special.displayName)
            } else if item.isExternal && item.managedOccurrence != true {
                Image(systemName: "calendar").font(.system(size: 17))
                    .foregroundStyle(.secondary).frame(width: 24, height: 32)
            } else {
                Button { onToggle(item) } label: {
                    Image(systemName: completed ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 18)).foregroundStyle(completed ? Color.green : Color.secondary)
                        .frame(width: 24, height: 32).contentShape(Rectangle())
                }
                .accessibilityLabel(completed ? L("恢复为待办", "Mark as pending") : L("标记为完成", "Mark as done"))
                .help(completed ? L("恢复为待办", "Mark as pending") : L("标记为完成", "Mark as done"))
            }
            Button { onEdit(item) } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        let tint = WeekInk.areaColor(item.area, scheme: scheme)
                        Text(verbatim: item.area.displayName).font(.caption).fontWeight(.medium)
                            .lineLimit(1).truncationMode(.tail).help(item.area.displayName)
                            .foregroundStyle(tint).padding(.horizontal, 5).padding(.vertical, 2)
                            .background(tint.opacity(0.11), in: RoundedRectangle(cornerRadius: 4))
                            .frame(maxWidth: 110, alignment: .leading).layoutPriority(1)
                        if WeekInk.showsDeadlineFlag(item) {
                            Image(systemName: "flag.fill").foregroundStyle(.orange)
                                .font(.system(size: 11)).accessibilityLabel(L("截止", "Deadline"))
                        }
                        Text(verbatim: item.displayTitle).font(.system(size: 14, weight: .medium))
                            .foregroundStyle(completed ? .secondary : .primary)
                            .strikethrough(completed).lineLimit(2)
                        status(item, now: now).font(.caption).fontWeight(.semibold).fixedSize()
                    }
                    Text(FormDates.stamp(item)).monospacedDigit()
                        .foregroundStyle(.secondary).lineLimit(2)
                    storage(item)
                }
                .font(.system(size: 12)).multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .help(item.isExternal ? L("查看行程详情", "Show event details") : L("编辑「\(item.title)」", "Edit “\(item.displayTitle)”"))
            if item.isExternal {
                Button { onEdit(item) } label: {
                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                        .frame(width: 24, height: 30).contentShape(Rectangle())
                }.help(L("查看行程详情", "Show event details")).accessibilityLabel(L("查看行程详情", "Show event details"))
            } else if access.canDeleteStored(item) {
                Button {
                    if item.repeatInstance != nil { onDelete(item) }
                    else { deleting = item }
                } label: {
                    Image(systemName: "trash").foregroundStyle(.secondary)
                        .frame(width: 24, height: 30).contentShape(Rectangle())
                }
                .help(item.deleteLabel).accessibilityLabel(item.deleteLabel)
            }
        }
        .buttonStyle(.plain).padding(.vertical, 7)
    }

    private func content(now: Date) -> some View {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = items.filter { item in
            guard area == nil || area == item.area else { return false }
            return needle.isEmpty || item.title.localizedStandardContains(needle)
                || item.area.displayName.localizedStandardContains(needle)
                || item.source?.localizedStandardContains(needle) == true
                || item.calendarLabel(in: access)?.localizedStandardContains(needle) == true
                || item.displaySpecial?.rawValue.localizedStandardContains(needle) == true
                || item.displaySpecial?.displayName.localizedStandardContains(needle) == true
        }
        let groups = Dictionary(grouping: filtered) { LibraryBucket($0, at: now) }
        let shown = (groups[bucket] ?? []).sorted { bucket.earlier($0, $1, at: now) }
        return VStack(spacing: 0) {
            toolbar(groups)
            Divider()
            if shown.isEmpty {
                ContentUnavailableView(needle.isEmpty ? bucket.emptyText : L("当前分类没有匹配的事项", "No matches in this category"),
                                       systemImage: needle.isEmpty ? "checklist" : "magnifyingglass")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(shown) { item in
                    row(item, now: now)
                }.listStyle(.inset)
            }
        }
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { content(now: $0.date) }
            .frame(minWidth: 470, minHeight: 300)
            .background(Color(nsColor: .windowBackgroundColor))
            .modifier(SkinFrame(settings: skins, surface: .window))
            .environment(\.locale, deadlineLocale)
            .confirmDeletion($deleting, access: access, perform: onDelete)
    }
}
