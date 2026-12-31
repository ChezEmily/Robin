// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import AppKit

// Give the selected event a responder of its own. As soon as a text field,
// date picker or another window takes focus, it owns its normal Delete keys.
private struct WeekSelectionKeys: NSViewRepresentable {
    let session: WeekSession
    let remove: () -> Void

    final class Target: NSView {
        var remove: (() -> Void)?
        override var acceptsFirstResponder: Bool { true }
        override var canBecomeKeyView: Bool { false }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.makeFirstResponder(self)
        }
        override func keyDown(with event: NSEvent) {
            // Physical Backspace and Forward Delete, including Fn + Delete.
            guard event.keyCode == 51 || event.keyCode == 117,
                  event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty
            else { super.keyDown(with: event); return }
            guard !event.isARepeat, NSEvent.pressedMouseButtons == 0,
                  let window, window.isKeyWindow, window.firstResponder === self,
                  window.attachedSheet == nil, NSApp.modalWindow == nil else { return }
            remove?()
        }
    }

    func makeNSView(context: Context) -> Target {
        let target = Target()
        session.selectionKeys = target
        return target
    }
    func updateNSView(_ view: Target, context: Context) { view.remove = remove }
    static func dismantleNSView(_ view: Target, coordinator: ()) { view.remove = nil }
}

/// The right panel edits a snapshot. Only an explicit save commits the draft.
struct WeekInspector: View {
    let request: WeekEditRequest
    @ObservedObject var access: CalendarAccess
    let session: WeekSession
    let onSave: (DeadlineItem) -> Void
    let onDelete: (DeadlineItem) -> Void
    let onMove: (DeadlineItem, ItemArea?) -> Void
    let onClose: () -> Void
    let onDirty: (Bool) -> Void
    let onDraft: (DeadlineItem) -> Void
    let onReveal: (Date) -> Void

    @State private var form: InspectorForm
    @State private var initial: InspectorForm
    private typealias Destination = CalendarAccess.SaveDestination
    // This view is keyed by request.id. Keep both original routes even while
    // preferences, authorization or the list of calendars change under us.
    @State private var columnRoutes: [ItemArea: Destination]
    @State private var destinationOverride: Destination?
    @State private var deleting: DeadlineItem?
    @State private var input = ""
    @State private var processed: String?
    @State private var recognizedRule: RepeatRule?
    @State private var warnings: [String] = []
    @State private var acknowledged = false
    @State private var meetingExpanded = false
    @State private var pasteIssue: PasteIssue?
    @State private var replaceNotice = false
    @State private var collapseOriginal = false
    @FocusState private var titleFocused: Bool

    private enum PasteIssue {
        case empty, tooLong

        var message: String {
            switch self {
            case .empty: return L("剪贴板里没有文字，请先复制通知。", "The clipboard has no text. Copy a notice first.")
            case .tooLong: return L("文字较长，请只复制一场的主题、时间和入会信息。", "Text too long. Copy only the title, time, and joining details for one event.")
            }
        }
    }

    init(request: WeekEditRequest, access: CalendarAccess, session: WeekSession,
         onSave: @escaping (DeadlineItem) -> Void, onDelete: @escaping (DeadlineItem) -> Void,
         onMove: @escaping (DeadlineItem, ItemArea?) -> Void, onClose: @escaping () -> Void,
         onDirty: @escaping (Bool) -> Void, onDraft: @escaping (DeadlineItem) -> Void,
         onReveal: @escaping (Date) -> Void = { _ in }) {
        self.request = request
        self.access = access
        self.session = session
        self.onSave = onSave
        self.onDelete = onDelete
        self.onMove = onMove
        self.onClose = onClose
        self.onDirty = onDirty
        self.onDraft = onDraft
        self.onReveal = onReveal
        let values = InspectorForm(request)
        _form = State(initialValue: values)
        _initial = State(initialValue: values)
        _columnRoutes = State(initialValue: request.item == nil
            ? Dictionary(uniqueKeysWithValues: ItemArea.allCases.map { ($0, access.route(for: $0)) })
            : [:])
    }

    private var original: DeadlineItem { initial.original }
    private var readOnly: Bool { original.isExternal && !form.calendarEdit }
    private var destination: Destination {
        if let saved = request.item {
            if saved.isLocal { return .local }
            guard saved.origin != .unresolved, let link = saved.calendarLink else { return .unavailable }
            return .calendar(link.calendarID)
        }
        return destinationOverride ?? columnRoutes[form.item.area] ?? .unavailable
    }
    private var isLocal: Bool { destination == .local }
    private var targetID: String? {
        if case .calendar(let id) = destination { return id }
        return nil
    }
    private var draft: DeadlineItem {
        if readOnly { return original }
        // Keep the intended ID even when it is no longer writable. An
        // unavailable calendar draft must never look like a local insertion.
        return form.item.calendarDraft(original: request.item, destination: targetID, localOnly: isLocal)
    }
    private var destinationAvailable: Bool {
        if form.calendarEdit { return access.canEditImported(original) }
        return destination != .unavailable && access.destination(for: draft, replacing: request.item) == destination
    }
    private var dirty: Bool {
        !input.isEmpty || form.item != initial.item || destinationOverride != nil
    }
    private var classificationOnly: Bool {
        original.origin == .linked && draft.onlyChangesClassification(from: original)
    }
    private var pending: Bool {
        guard request.item == nil else { return false }
        if let processed { return processed != input }
        return form.name != input || QuickEntry.shouldRecognize(input)
    }
    private var titleIssue: Bool {
        request.item == nil && processed != nil &&
            form.name.range(of: #"[\r\n]|://|密码[:：]|会议号[:：]|[Pp]asscode:"#, options: .regularExpression) != nil
    }
    private var canSave: Bool {
        guard !readOnly, !draft.title.isEmpty, form.times.valid, !pending,
              warnings.isEmpty || acknowledged, !titleIssue, form.details.issue == nil else { return false }
        if classificationOnly { return true }
        guard destinationAvailable else { return false }
        return !form.calendarEdit || (dirty && CalendarDraft.importedUpdate(original, changes: draft) != nil)
    }
    private var canDelete: Bool {
        guard let saved = request.item else { return false }
        if saved.isExternal { return form.calendarEdit && access.canEditImported(saved) }
        return access.canDeleteStored(saved)
    }
    private var accent: Color { WeekInk.accent(draft) }

    var body: some View {
        VStack(spacing: 0) {
            heading
            rule
            ScrollView {
                VStack(alignment: .leading, spacing: processed == nil ? 18 : 11) {
                    if readOnly {
                        readOnlyDetails
                    } else {
                        entry
                        rule
                        schedule
                        if !warnings.isEmpty { review }
                    }
                    rule
                    category
                    rule
                    if request.item == nil && processed != nil {
                        meetingFields
                        rule
                    } else if let meeting = original.meeting {
                        SavedMeetingSummary(item: original, details: meeting)
                        rule
                    }
                    calendar
                    if request.item == nil && processed == nil {
                        rule
                        meetingFields
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
            }
            rule
            actions
        }
        .foregroundStyle(WeekInk.ink)
        .tint(WeekInk.blue)
        .environment(\.colorScheme, .dark)
        .environment(\.locale, AppLanguage.locale)
        .environment(\.calendar, FormDates.calendar)
        // Wait for the toolbar button to finish its click and the sidebar to
        // settle before asking AppKit to hand typing to the new draft.
        .task(id: request.id) {
            guard request.item == nil else { return }
            await Task.yield()
            guard !Task.isCancelled else { return }
            titleFocused = true
        }
        .onChange(of: input) { previous, value in
            pasteIssue = nil
            if value.contains(where: \.isNewline) && value.count > previous.count + 15 {
                collapseOriginal = true
            } else if value.isEmpty { collapseOriginal = false }
            if value.isEmpty {
                if processed != nil {
                    let manual = form.times.repeatRule != recognizedRule ? form.times.repeatRule : nil
                    form.times = initial.times
                    if let manual { form.times.selectRepeat(manual) }
                    form.details = MeetingDetails()
                    meetingExpanded = false
                }
                processed = nil
                recognizedRule = nil
                warnings = []
                form.name = ""
            } else if processed == nil && !QuickEntry.shouldRecognize(value) {
                form.name = value
            }
        }
        .task(id: input) {
            let source = input
            guard request.item == nil, !source.isEmpty, source != processed,
                  processed != nil || QuickEntry.shouldRecognize(source) else { return }
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            if source == input && source != processed && !Task.isCancelled { recognize(source) }
        }
        .onChange(of: draft, initial: true) { _, value in
            if !readOnly { onDraft(value) }
        }
        .onChange(of: dirty) { _, changed in onDirty(changed) }
        .alert(L("用通知重新填写草稿？", "Replace this draft with the pasted notice?"), isPresented: $replaceNotice) {
            Button(L("取消", "Cancel"), role: .cancel) {}
            Button(L("粘贴并识别", "Paste & Extract")) { pasteNotice() }
        } message: {
            Text(L("当前草稿的标题、时间、重复设置和会议信息会被替换。", "This will replace the title, time, repeat settings and meeting details in your draft."))
        }
        .confirmDeletion($deleting, access: access, perform: onDelete)
        .background {
            if let saved = request.item {
                WeekSelectionKeys(session: session) {
                    guard session.request?.id == request.id, !session.busy, session.dragPreview == nil,
                          deleting == nil, !replaceNotice else { return }
                    if readOnly {
                        session.notify(L("受保护的日程，请到原日历处理", "This event is protected. Edit it in the original calendar."))
                    } else if dirty || session.dirty {
                        session.notify(L("请先保存或取消修改，再选择要删除的事项", "Save or cancel your changes before selecting an item to delete."))
                    } else if !canDelete {
                        session.notify(L("原日历不可用，已保留这条事项。", "Original calendar unavailable. This item was kept."))
                    } else if saved.special != nil || saved.calendarLink?.lastSpecial != nil {
                        deleting = saved
                    } else {
                        onDelete(saved)
                    }
                }
            }
        }
    }

    private var rule: some View { Rectangle().fill(WeekInk.grid).frame(height: 1) }
    private var meetingFields: some View {
        MeetingFields(details: $form.details, expanded: $meetingExpanded, localOnly: isLocal)
    }

    private var heading: some View {
        HStack(spacing: 9) {
            Circle().fill(accent).frame(width: 9, height: 9)
            Text(readOnly ? L("日程详情", "Details") : request.item == nil ? L("新建事项", "New Item") : L("编辑事项", "Edit Item"))
                .font(.system(size: 15, weight: .semibold))
            Spacer()
            if request.item == nil {
                Button {
                    if dirty { replaceNotice = true } else { pasteNotice() }
                } label: {
                    Label(L("粘贴通知", "Paste"), systemImage: "doc.on.clipboard").font(.callout)
                        .padding(.horizontal, 8).frame(height: 26)
                        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                }.buttonStyle(.plain).help(L("从剪贴板读取一条会议或讲座通知，仅在本机识别", "Paste a meeting or lecture notice. Robin extracts the details on this Mac."))
            }
            if readOnly { Label(L("只读", "Read Only"), systemImage: "lock").font(.caption).foregroundStyle(WeekInk.soft) }
            Button(action: onClose) {
                Image(systemName: "xmark").font(.system(size: 12, weight: .medium))
                    .foregroundStyle(WeekInk.soft).frame(width: 24, height: 24).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(L("关闭详情", "Close details")).help(L("关闭详情", "Close details"))
        }
        .padding(.horizontal, 18).frame(height: 54)
    }

    private var readOnlyDetails: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: original.displayTitle).font(.system(size: 17, weight: .semibold)).textSelection(.enabled)
            if original.allDay == true {
                Label(original.displaySpecial?.displayName ?? L("全天行程", "All-day event"), systemImage: "calendar").foregroundStyle(accent)
                Text(FormDates.date.string(from: original.due))
                if let end = original.end?.addingTimeInterval(-1),
                   !FormDates.calendar.isDate(original.due, inSameDayAs: end) {
                    Text(L("至 ", "Through ") + FormDates.date.string(from: end))
                }
            } else {
                Label(FormDates.date.string(from: original.due), systemImage: "calendar")
                if let end = original.end, !FormDates.calendar.isDate(original.due, inSameDayAs: end) {
                    let from = FormDates.clock.string(from: original.due)
                    let to = FormDates.clock.string(from: end)
                    Label(L(from + " 开始", "Starts at " + from), systemImage: "clock")
                    Label(FormDates.date.string(from: end), systemImage: "calendar")
                    Label(L(to + " 结束", "Ends at " + to), systemImage: "clock")
                } else {
                    if WeekInk.showsDeadlineFlag(original) {
                        Label { Text(WeekInk.range(original)).foregroundStyle(accent) }
                            icon: { DeadlineFlag(size: 12) }
                    } else {
                        Label(WeekInk.range(original), systemImage: "clock").foregroundStyle(accent)
                    }
                }
            }
            if original.isRepeatException {
                Label(L("重复日程的单次例外", "Exception to a repeating event"), systemImage: "repeat.1")
            } else if let rule = original.repeatRule {
                Label(rule.summary, systemImage: "repeat")
            } else if original.importedSeries == true {
                Label(L("重复日程", "Repeating event"), systemImage: "repeat")
            }
        }.fixedSize(horizontal: false, vertical: true)
    }

    private func pasteNotice() {
        guard let source = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !source.isEmpty else { pasteIssue = .empty; return }
        guard source.utf16.count <= QuickEntry.limit else {
            pasteIssue = .tooLong
            return
        }
        input = source
        collapseOriginal = source.contains(where: \.isNewline)
        recognize(source, replacing: true)
    }

    private func recognize(_ source: String, replacing: Bool = false) {
        let proposal = QuickEntry.parse(source, selected: request.start, now: Date(), calendar: FormDates.calendar)
        var item = proposal.item
        // Keep the user's choice, including "None", when retyping a title
        // or time. A new repeat phrase or confirmed paste replaces that choice.
        if !replacing, item.special == nil, form.times.kind.special == nil,
           item.repeatRule == recognizedRule, form.times.repeatRule != recognizedRule,
           item.repeatRule != nil || source.range(of: RepeatPhrase.hint, options: .regularExpression) == nil {
            item.repeatRule = form.times.repeatRule
        }
        recognizedRule = proposal.item.repeatRule
        processed = source
        form.name = item.title
        form.times = EditorTimes(item: item)
        form.details = item.meeting ?? MeetingDetails()
        meetingExpanded = item.meeting != nil
        warnings = proposal.warnings
        acknowledged = false
        pasteIssue = nil
        if proposal.reveal { onReveal(form.times.due) }
    }

    @ViewBuilder private var inputBox: some View {
        if collapseOriginal && processed == input {
            Button {
                collapseOriginal = false
                titleFocused = true
            } label: {
                HStack {
                    Label(warnings.isEmpty ? L("已识别通知", "Details extracted") : L("通知待核对", "Review details"), systemImage: "text.viewfinder")
                        .foregroundStyle(warnings.isEmpty ? WeekInk.blue : WeekInk.orange)
                    Spacer()
                    Text(L("查看原文", "View original"))
                    Image(systemName: "chevron.down").font(.caption)
                }.font(.callout).lineLimit(1).minimumScaleFactor(0.85)
                    .padding(.horizontal, 10).frame(height: 30)
                    .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
            }.buttonStyle(.plain)
        } else {
            sourceEditor
        }
    }

    // Offer editable examples in the same space as the extract button.
    // Once the draft changes, never replace manual input with a sample.
    private var examples: some View {
        let texts = [
            L("每周三下午两点到四点开组会，共8次", "Every Wednesday 2–4 PM Team meeting for 8 weeks"),
            L("每周五下午五点交周报", "Every Friday 5 PM submit report"),
            L("农历八月十五妈妈生日", "Lunar 8/15 Mom’s birthday")
        ]
        return Menu {
            ForEach(texts, id: \.self) { text in
                Button {
                    input = text
                    recognize(text)
                    titleFocused = true
                } label: { Text(verbatim: text) }
            }
        } label: {
            Label(L("示例", "Examples"), systemImage: "sparkles").font(.caption)
                .foregroundStyle(WeekInk.blue).padding(.horizontal, 5).frame(height: 26)
                .background(WeekInk.blue.opacity(0.11), in: RoundedRectangle(cornerRadius: 6))
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help(L("选择一句示例，可以修改后再保存。", "Choose an example to edit before saving."))
    }

    private var sourceEditor: some View {
        HStack(spacing: 4) {
            ZStack(alignment: .leading) {
                if input.isEmpty {
                    Text(L("输入标题或一句话…", "Title or quick entry…")).foregroundStyle(WeekInk.soft).padding(.leading, 5)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $input).font(.system(size: 14)).scrollContentBackground(.hidden)
                    .focused($titleFocused).accessibilityLabel(L("一句话新建或粘贴通知", "Type a quick entry or paste a notice"))
                    .frame(height: input.contains(where: \.isNewline) ? 49 : processed != nil ? 34 : 21)
            }
            if !dirty {
                examples
            } else {
                let canFold = processed == input && input.contains(where: \.isNewline)
                Button {
                    if canFold { collapseOriginal = true } else { recognize(input) }
                } label: {
                    Label(canFold ? L("收起", "Collapse") : L("识别", "Extract"), systemImage: canFold ? "chevron.up" : "sparkles").font(.caption).fixedSize()
                        .foregroundStyle(WeekInk.blue).padding(.horizontal, 5).frame(height: 26)
                        .background(WeekInk.blue.opacity(0.11), in: RoundedRectangle(cornerRadius: 6))
                }.buttonStyle(.plain).disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .help(canFold ? L("收起通知原文", "Hide original notice") : L("识别时间、重复规则和会议信息", "Extract dates, repeat rules and meeting details"))
            }
        }
        .padding(.horizontal, 7).padding(.vertical, 7).frame(minHeight: 41)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8)
            .strokeBorder(titleFocused ? accent.opacity(0.65) : .clear).allowsHitTesting(false))
    }

    private var review: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(warnings.map(RecognitionLabels.warning).joined(separator: " "))
                .font(.callout).foregroundStyle(WeekInk.orange)
                .fixedSize(horizontal: false, vertical: true)
            Toggle(L("已核对以上信息", "I’ve checked the details"), isOn: $acknowledged).toggleStyle(.checkbox)
        }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(WeekInk.orange.opacity(0.09), in: RoundedRectangle(cornerRadius: 8))
    }

    private var entry: some View {
        VStack(spacing: processed == nil ? 13 : 8) {
            if request.item == nil { inputBox }
            if let pasteIssue {
                Text(pasteIssue.message).font(.callout).foregroundStyle(WeekInk.orange)
            }
            if request.item != nil || processed != nil {
                TextField("", text: $form.name, prompt: Text(form.times.kind.placeholder).foregroundColor(WeekInk.soft))
                    .font(.system(size: 15, weight: .medium))
                    .textFieldStyle(.plain)
                    .accessibilityLabel(form.times.kind == .birthday ? L("姓名", "Name") : L("事项名称", "Title"))
                    .padding(.horizontal, 12).frame(height: processed == nil ? 41 : 34)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                if titleIssue {
                    Text(L("这里只填写标题，请用上方「粘贴通知」识别整段文字。", "Enter only the title here. Use Paste above to extract details from a notice.")).font(.callout)
                        .foregroundStyle(WeekInk.orange).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 3) {
                ForEach(form.kinds, id: \.self) { kind in
                    let chosen = form.times.kind == kind
                    let label = kind.special?.displayName ?? (kind == .plan ? L("行程", "Event") : L("DDL", "Deadline"))
                    Button { form.times.kind = kind } label: {
                        Text(label).font(.system(size: AppLanguage.isEnglish ? 11 : 12, weight: .medium))
                            .lineLimit(1).minimumScaleFactor(0.82)
                            .foregroundStyle(chosen ? accent : WeekInk.soft)
                            .frame(maxWidth: .infinity, minHeight: 27)
                            .background(chosen ? accent.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help(kind.displayName).accessibilityLabel(kind.displayName)
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                }
            }.padding(3).background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private var schedule: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                if WeekInk.showsDeadlineFlag(draft) {
                    Label { Text(L("截止时间", "Due time")) } icon: { DeadlineFlag(size: 12) }
                        .fontWeight(.medium)
                } else {
                    Label(form.times.kind.special != nil ? L("每年重复", "Repeats yearly") : L("行程时间", "Event time"),
                          systemImage: form.times.kind.special != nil ? "repeat" : "clock").fontWeight(.medium)
                }
                Spacer()
                if form.times.isPlan { Toggle(L("全天", "All day"), isOn: $form.times.allDay).toggleStyle(.checkbox) }
            }
            if form.times.kind.special != nil {
                AnnualDateFields(times: $form.times, draft: draft, linked: original.linked,
                                 writingToCalendar: !isLocal && destinationAvailable)
                    .onChange(of: form.times.lunar) { _, lunar in
                        if lunar != nil && form.times.valid && request.item == nil {
                            onReveal(draft.occurrence(onOrAfter: Date()).due)
                        }
                    }
            }
            if form.times.lunar == nil {
                InspectorDate(label: form.times.kind.special != nil ? L("日期", "Date") : form.times.isPlan ? L("开始", "Start") : L("截止", "Due"),
                              value: Binding(get: { form.times.start }, set: { form.times.moveStart(to: $0) }),
                              dayOnly: form.times.dayOnly)
            }
            if form.times.isPlan {
                InspectorDate(label: L("结束", "End"), value: $form.times.end, dayOnly: form.times.dayOnly)
            }
            if let note = form.timeNote {
                Text(note).font(.callout).foregroundStyle(form.times.valid ? WeekInk.soft : WeekInk.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if form.times.kind.special == nil {
                RepeatFields(times: $form.times)
                    .onChange(of: form.times.due) { previous, current in
                        if form.times.repeatRule != nil, !FormDates.calendar.isDate(previous, inSameDayAs: current) {
                            onReveal(current)
                        }
                    }
            }
        }
    }

    private var draftColumnHelp: String? {
        guard request.item == nil else { return nil }
        if destinationOverride != nil {
            return L("这条事项已单独选择保存位置，换栏不会改变它。",
                     "You chose where to save this item. Changing columns won’t change that choice.")
        }
        if access.localOnly {
            if columnRoutes.values.allSatisfy({ $0 == .local }) {
                return L("两栏都只存到这台 Mac，无需连接日历。",
                         "In either column, this item stays on this Mac.")
            }
            return L("日历已断开。换栏后，请核对原来的保存位置。",
                     "Calendars are disconnected. Check the save location after switching columns.")
        }
        return L("保存位置跟着分栏走。自动或手动换栏后，请核对「保存」旁的位置。",
                 "Each column has a save location. If the column changes, check the location beside Save.")
    }

    private var category: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Text(L("便签分栏", "Notes column")).fontWeight(.medium).lineLimit(1).minimumScaleFactor(0.82)
                Spacer(minLength: 0)
                if form.times.kind.special != nil {
                    Text(verbatim: ItemArea.life.displayName).foregroundStyle(WeekInk.areaColor(.life))
                        .lineLimit(1).help(ItemArea.life.displayName)
                } else if original.isExternal {
                    AreaPicker(manual: Binding(get: { original.manualArea },
                                               set: { onMove(original, $0) }),
                               suggested: draft.suggestedArea)
                        .frame(width: 170).disabled(dirty)
                } else {
                    AreaPicker(manual: $form.area, suggested: draft.suggestedArea, draftHelp: draftColumnHelp)
                        .frame(width: 170)
                }
            }
            if draft.displaySpecial == .anniversary && draft.special == nil {
                Label(L("按纪念日配色显示", "Use anniversary color"), systemImage: "heart.fill")
                    .font(.caption).foregroundStyle(WeekInk.pink)
            }
        }
    }

    private var destinationName: String {
        switch destination {
        case .local: return L("仅存本机", "On This Mac")
        case .calendar(let id): return access.label(for: id)
        case .unavailable: return L("保存位置不可用", "Destination unavailable")
        }
    }

    private var destinationPicker: some View {
        let area = form.item.area
        let useColumn = L("跟随「\(area.displayName)」栏", "Use \(area.displayName) column")
        return VStack(alignment: .leading, spacing: 6) {
            Picker(L("保存到", "Save to"), selection: $destinationOverride) {
                Text(verbatim: useColumn).tag(Destination?.none)
                Divider()
                Text(L("仅存本机", "On This Mac")).tag(Optional(Destination.local))
                if case .calendar(let id) = destinationOverride,
                   !access.targets.contains(where: { $0.id == id }) {
                    Text(verbatim: access.label(for: id)).tag(Optional(Destination.calendar(id))).disabled(true)
                }
                ForEach(access.targets) { choice in
                    Text(verbatim: access.label(for: choice.id)).tag(Optional(Destination.calendar(choice.id)))
                }
            }
            .pickerStyle(.menu).lineLimit(1).truncationMode(.middle)
            .accessibilityIdentifier("week.destination")
            .accessibilityValue(destinationOverride == nil ? useColumn + " · " + destinationName : destinationName)
            .help(L("仅设置这条事项的保存位置。选择跟随分栏时，沿用打开草稿时的设置。",
                    "Choose where to save this item only. Column defaults are those in effect when you opened this draft."))
            if destinationOverride == nil, access.route(for: area) != destination {
                Text(L("分栏设置已更改。这条草稿仍使用打开时的保存位置。",
                       "Column settings changed. This draft keeps its original destination."))
                    .font(.caption).foregroundStyle(WeekInk.soft).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var calendar: some View {
        VStack(alignment: .leading, spacing: 9) {
            if request.item == nil && (!access.localOnly || !isLocal || destinationOverride != nil) {
                destinationPicker
            }
            if isLocal {
                LocalStorageNotice(detail: form.times.repeatHint(original: original, local: true))
            } else if request.item == nil {
                Label { Text(verbatim: destinationName) } icon: {
                    Image(systemName: destinationAvailable ? "calendar" : "exclamationmark.triangle")
                }
                .fontWeight(.medium).lineLimit(2).truncationMode(.middle).help(destinationName)
                if destinationAvailable {
                    syncDescription
                } else {
                    Text(L("无法写入这个日历。请恢复访问或重新选择保存位置，草稿会保留在这里。",
                           "Robin can’t write to this calendar. Restore access or choose another destination. Your draft stays open."))
                        .font(.callout).foregroundStyle(WeekInk.orange).fixedSize(horizontal: false, vertical: true)
                }
            } else if !readOnly && !classificationOnly && !destinationAvailable {
                UnavailableCalendarNotice(unresolved: original.origin == .unresolved,
                                          name: original.calendarLabel(in: access))
            } else {
                OriginalCalendarLabel(name: original.calendarLabel(in: access) ?? L("日历", "Calendar"))
                if readOnly {
                    Text(L("请在原日历中修改这条日程。", "Edit this event in its original calendar."))
                        .foregroundStyle(WeekInk.soft).font(.callout)
                } else if classificationOnly {
                    Label(L("仅调整便签分栏，原日历不变。", "Only the Notes column will change. The original calendar stays the same."),
                          systemImage: "rectangle.split.2x1").font(.callout)
                } else {
                    syncDescription
                }
            }
        }
    }

    private var syncDescription: some View {
        Text(syncNote).font(.callout).lineSpacing(3)
            .foregroundStyle(original.syncIssue == nil ? WeekInk.soft : WeekInk.orange)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var syncNote: String {
        if let issue = original.syncIssue { return CalendarWriteError.localizedIssue(issue) }
        if form.times.lunar != nil { return AnnualDateFields.syncHint(linked: original.linked) }
        if let hint = form.times.repeatHint(original: original, local: false) { return hint }
        if form.times.kind == .deadline { return L("日历会从截止时刻起标记 1 分钟。", "A one-minute marker will appear at the deadline.") }
        if request.item != nil { return L("保存后更新原日历中的事件。", "Saving updates the event in its original calendar.") }
        if form.times.kind.special != nil { return L("按公历每年重复，首次同步从下次日期开始。", "Repeats yearly on the Gregorian calendar. Sync starts with the next occurrence.") }
        return L("按起止时间写入所选日历。", "Saves the start and end times to the selected calendar.")
    }

    private var actions: some View {
        HStack(spacing: 12) {
            if canDelete && original.repeatInstance != nil {
                Button { onDelete(original) } label: {
                    Image(systemName: "trash").foregroundStyle(WeekInk.red).frame(width: 26, height: 28)
                }.buttonStyle(.plain).disabled(dirty)
                    .help(original.deleteLabel).accessibilityLabel(original.deleteLabel)
            } else if !original.isExternal && canDelete {
                Button { deleting = original } label: {
                    Image(systemName: "trash").foregroundStyle(WeekInk.red).frame(width: 26, height: 28)
                }.buttonStyle(.plain).help(original.deleteLabel).accessibilityLabel(original.deleteLabel)
            }
            if pending {
                Text(L("正在识别…", "Extracting…")).foregroundStyle(WeekInk.soft).font(.caption)
            } else if !warnings.isEmpty && !acknowledged {
                Text(L("待核对", "Review")).foregroundStyle(WeekInk.orange).font(.caption)
            } else if !readOnly, form.times.repeatIssue != nil {
                Text(L("请检查重复设置", "Check repeat settings")).foregroundStyle(WeekInk.orange).font(.caption)
            } else if !readOnly, !draft.title.isEmpty, !canSave, !form.times.valid || !destinationAvailable {
                Text(!form.times.valid ? L("请检查时间", "Check time") : L("请检查日历", "Check calendar"))
                    .foregroundStyle(WeekInk.orange).font(.caption)
            } else if request.item == nil && (!access.localOnly || !isLocal) {
                // The picker may be below the fold when reviewing a long notice.
                Label { Text(verbatim: destinationName) } icon: {
                    Image(systemName: isLocal ? "internaldrive" : "calendar")
                }
                .font(.caption).lineLimit(1).truncationMode(.middle).foregroundStyle(WeekInk.soft)
                .help(destinationName).accessibilityLabel(L("保存到 · ", "Save to · ") + destinationName)
            }
            Spacer(minLength: 0)
            Button(readOnly ? L("关闭", "Close") : L("取消", "Cancel"), action: onClose).buttonStyle(.plain).fixedSize()
            if !readOnly {
                Button { if canSave { onSave(draft) } } label: {
                    Text(form.calendarEdit ? L("更新日历", "Update") : L("保存", "Save"))
                        .fontWeight(.semibold).foregroundStyle(Color(red: 0.06, green: 0.15, blue: 0.23))
                        .lineLimit(1).minimumScaleFactor(0.88)
                        .frame(width: 84, height: 31)
                        .background(WeekInk.blue, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain).disabled(!canSave).accessibilityIdentifier("week.save")
            }
        }.padding(.horizontal, 18).frame(height: 62)
    }
}

private struct InspectorDate: View {
    let label: String
    @Binding var value: Date
    let dayOnly: Bool
    @State private var showCalendar = false

    private var dateLabel: String {
        label == L("日期", "Date") ? label : label + L("日期", " date")
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(label).font(.callout).foregroundStyle(WeekInk.soft).fixedSize()
            Button { showCalendar.toggle() } label: {
                Text(FormDates.date.string(from: value)).font(.system(size: 12)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.88)
                    .frame(maxWidth: .infinity, minHeight: 28)
                    .background(Color.white.opacity(0.065), in: RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain).accessibilityLabel(dateLabel).help(L("选择日期", "Choose date"))
            .popover(isPresented: $showCalendar) {
                VStack(alignment: .trailing, spacing: 12) {
                    DatePicker(dateLabel, selection: $value, displayedComponents: .date)
                        .datePickerStyle(.graphical).labelsHidden().fixedSize()
                    HStack {
                        DatePicker(dateLabel, selection: $value, displayedComponents: .date)
                            .datePickerStyle(.field).labelsHidden()
                        Spacer()
                        Button(L("完成", "Done")) { showCalendar = false }
                    }
                }.fixedSize().padding(12)
            }
            if !dayOnly {
                EditorClock(label: label + L("时间", " time"), value: $value).fixedSize()
            }
        }
    }
}

private struct InspectorForm {
    let original: DeadlineItem
    let calendarEdit: Bool
    var name: String
    var times: EditorTimes
    var area: ItemArea?
    var details = MeetingDetails()

    init(_ request: WeekEditRequest) {
        let value = request.item ?? DeadlineItem(id: request.id, title: "", due: request.start,
            end: request.end, allDay: request.end != nil && request.allDay ? true : nil)
        var source = value
        // A week filter supplies a fallback. A column shortcut supplies a
        // manual choice that can be cleared by switching back to automatic.
        if request.item == nil && request.manualArea == nil && request.area != .work { source.fallbackArea = request.area }
        original = source
        calendarEdit = request.calendarEditable && value.isExternal && value.linked && value.special == nil
        name = value.title
        times = EditorTimes(item: value)
        area = request.item?.manualArea ?? request.manualArea
    }

    var kinds: [EntryKind] {
        let available: [EntryKind] = [.plan, .deadline, .birthday, .anniversary]
        if original.repeatInstance != nil { return [.plan, .deadline] }
        return available.filter { !original.linked || ($0.special == nil) == (original.special == nil) }
    }

    var item: DeadlineItem {
        if original.isExternal && !calendarEdit { return original }
        var value = original
        value.source = nil
        value.title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        value.special = times.kind.special
        value.lunar = times.lunar
        value.repeatRule = times.repeatRule
        value.manualArea = times.kind.special == nil ? area : nil
        value.due = times.due
        value.end = times.kind == .deadline ? nil : times.finish
        value.allDay = times.dayOnly ? true : nil
        // A rename must preserve any seconds hidden by the minute-resolution controls.
        if original.allDay != true, !times.dayOnly {
            if times.due == FormDates.minute(original.due) { value.due = original.due }
            if times.isPlan, let end = original.end, times.finish == FormDates.minute(end) { value.end = end }
        }
        if value.special != nil { value.completedAt = nil }
        if !details.isEmpty {
            value.meeting = details.normalized
        }
        return value
    }

    var timeNote: String? {
        if times.lunar != nil { return nil }
        if let issue = times.repeatIssue { return issue }
        if !times.valid { return times.dayOnly ? L("结束日期不能早于开始日期", "The end date can’t be before the start date.") : L("结束时间必须晚于开始时间", "The end time must be after the start time.") }
        if times.kind.special != nil {
            let parts = FormDates.calendar.dateComponents([.month, .day], from: times.due)
            let column = ItemArea.life.displayName
            return parts.month == 2 && parts.day == 29 ? L("每逢闰年 2 月 29 日提醒。", "Reminds you on February 29 in leap years.") : L("按公历每年重复，固定显示在「\(column)」栏。", "Repeats yearly on the Gregorian calendar. Always shown in \(column).")
        }
        if times.dayOnly { return L("全天行程包含结束当天。", "All-day events include the end date.") }
        guard times.isPlan else { return nil }
        let duration = Duration.seconds(times.finish.timeIntervalSince(times.due))
        return L("共 ", "Duration · ") + duration.formatted(.units(allowed: [.days, .hours, .minutes], width: .wide)
            .locale(AppLanguage.locale))
    }
}
