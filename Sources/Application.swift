// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import AppKit

// Only the schedule and library opt into deletion undo. Let AppKit route
// editing commands normally when the user is typing, including field editors.
private final class MemoWindow: NSWindow {
    weak var deletions: DeletionQueue?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let deletions, !deletions.pending.isEmpty, isKeyWindow, attachedSheet == nil,
           NSApp.modalWindow == nil, event.type == .keyDown,
           event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command,
           event.charactersIgnoringModifiers?.lowercased() == "z",
           !(firstResponder is NSText), !(firstResponder is NSControl) {
            return event.isARepeat || deletions.undoLatest()
        }
        return super.performKeyEquivalent(with: event)
    }
}

@MainActor
final class MemoApp: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private(set) var store: DeadlineStore!
    private(set) var desktop: Desktop!
    private var status: NSStatusItem!
    private static var title: String { L("知更 · Robin", "Robin") }
    private static var quitTitle: String { L("退出知更", "Quit Robin") }
    private static let visibleIcon = statusIcon("RobinVisible")
    private static let hiddenIcon = statusIcon("RobinHidden")
    private var expanded = false
    private var hidden = false
    private var noteNeedsRefresh = false
    private var timer: Timer?
    private enum LocalChange {
        case category, complete, restore
        var label: String {
            switch self {
            case .category: return L("分栏", "Category Change")
            case .complete: return L("完成", "Mark Complete")
            case .restore: return L("恢复", "Restore")
            }
        }
    }
    private var lastChange: ([DeadlineItem], LocalChange)?
    private var waitingToQuit = false
    private var editor: NSWindow?
    private var editingExternal = false
    private var editorTitle: String {
        editingExternal ? L("编辑日程", "Edit Calendar Event") : L("编辑事项", "Edit Item")
    }
    private var library: NSWindow?
    private var calendarWindow: NSWindow?
    private var aboutWindow: NSWindow?
    let calendars: CalendarAccess
    let weekSession = WeekSession()
    private var deletions: DeletionQueue { weekSession.deletions }
    let appearance: MemoAppearance
    private let settings = SettingsSelection()
    private var weekWindow: NSWindow?
    private var weekHost: NSHostingController<WeekView>?
    private var weekDecorations: SkinWeekWindows?
    private var browsedStart: Date?
    private var weekDayCount: Int
    private var weekDate: Date {
        if let browsedStart { return Agenda.calendar.startOfDay(for: browsedStart) }
        return WeekLayout.initialStart(containing: Date(), dayCount: weekDayCount)
    }
    private func browse(from date: Date) {
        let first = Agenda.calendar.startOfDay(for: date)
        let current = WeekLayout.initialStart(containing: Date(), dayCount: weekDayCount)
        browsedStart = first == current ? nil : first
        redraw()
    }
    private var publishing = Set<UUID>()
    private weak var submittingEditor: NSWindow?
    private var presence = LinkedCalendarState()
    private var pendingRecheck: Task<Void, Never>?
    private var nextLunarRetry: [UUID: Date] = [:]
    private var allItems: [DeadlineItem] { visibleItems(library: false) }
    private func visibleItems(library: Bool) -> [DeadlineItem] {
        let c = Agenda.calendar
        let today = c.startOfDay(for: Date())
        var windows = [DateInterval(start: c.date(byAdding: .day, value: -30, to: today)!,
                                    end: c.date(byAdding: .day, value: 91, to: today)!)]
        if weekWindow != nil || browsedStart != nil {
            windows.append(DateInterval(start: weekDate, end: c.date(byAdding: .day, value: weekDayCount, to: weekDate)!))
        }
        let available = store.items.filter { $0.calendarRemoved != true }
        let local = library ? LocalSeries.library(available, windows: windows)
                            : LocalSeries.visible(available, windows: windows)
        // Merge before filtering so a pending local item still suppresses
        // its calendar projection when another device refreshes the calendar.
        let merged = CalendarMerge.visible(local: local, remote: calendars.items)
        if deletions.isEmpty { return merged }
        let pending = deletions.hidden
        return merged.filter { row in !pending.contains { $0.deletionAffects(row) } }
    }

    private func calendarChanged() {
        // Only changes to previously linked items can update the local file.
        // Refresh never publishes, and never infers a deletion from a missing event.
        let remote = calendars.items
        let merged = store.items.map { item in
            publishing.contains(item.id) ? item : presence.observe(item, remote: remote)
        }
        if merged != store.items {
            do { try store.save(merged); lastChange = nil }
            catch { alert(L("日历变更未保存到本机", "Couldn’t save calendar changes on this Mac"), error.localizedDescription) }
        }
        redraw()
        libraryHost?.rootView = libraryView()
    }

    // Only replenish series explicitly saved with a lunar rule and verified
    // calendar identities. New items and old Gregorian series never qualify.
    private func extendLunarSeries(in calendars: CalendarAccess) {
        guard editor == nil, weekSession.request == nil, publishing.isEmpty,
              deletions.isEmpty, !waitingToQuit else { return }
        let now = Date()
        guard let series = store.items.first(where: { item in
            item.lunar != nil && (nextLunarRetry[item.id] ?? .distantPast) <= now &&
            LunarBatch.needsExtension(item, now: now) &&
            calendars.targets.contains { $0.id == item.targetID }
        }), (try? store.verifyCurrentSnapshot()) != nil else { return }
        nextLunarRetry[series.id] = now.addingTimeInterval(6 * 3600)
        publishing.insert(series.id)
        calendars.publishLinks(series, now: now, extending: true) { [weak self] result in
            guard let self else { return }
            publishing.remove(series.id)
            var rows = store.items
            guard let index = rows.firstIndex(of: series) else { return }
            switch result {
            case .success(let links):
                rows[index].calendarLink = links.first
                rows[index].lunarLinks = links
                rows[index].syncIssue = nil
                nextLunarRetry[series.id] = nil
            case .failure(let error):
                rows[index].syncIssue = error.rawValue
            }
            if rows != store.items { persist(rows, reason: nil) }
        }
    }

    private func reconcileLinkedItems() {
        if !calendars.localOnly { extendLunarSeries(in: calendars) }
        let visible = calendars.items.compactMap(\.calendarLink)
        let enabled = calendars.selected.intersection(calendars.targets.map(\.id))
        let candidates = store.items.filter { row in
            !publishing.contains(row.id) && row.targetID.map(enabled.contains) == true &&
                presence.needsLookup(row, visible: visible)
        }
        let originals = Dictionary(uniqueKeysWithValues: candidates.map { ($0.id, $0) })
        presence.retainChecks(for: Set(originals.keys))
        calendars.checkLinked(candidates.compactMap(\.calendarLink)) { [weak self] missing, found in
            guard let self else { return }
            let rows = store.items.map { row -> DeadlineItem in
                guard originals[row.id] == row, !self.publishing.contains(row.id) else { return row }
                return self.presence.verify(row, absent: missing, found: found, now: Date())
            }
            if rows != store.items { persist(rows, reason: nil, failureTitle: L("无法刷新本机日历缓存", "Couldn’t update the local calendar cache")) }
            if presence.needsRecheck && pendingRecheck == nil {
                pendingRecheck = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(LinkedCalendarState.delay + 1))
                    self?.pendingRecheck = nil
                    self?.calendars.reload()
                }
            }
        }
    }
    private var libraryHost: NSHostingController<DeadlineLibrary>?
    private let directory: URL?
    private let defaults: UserDefaults

    init(directory: URL? = nil, defaults: UserDefaults = .standard, calendarAccess: CalendarAccess? = nil) {
        AppLanguage.load(from: defaults)
        ColumnPreferences.load(from: defaults)
        DateOptions.load(defaults)
        ColumnRules.load(defaults)
        self.directory = directory
        self.defaults = defaults
        let count = defaults.integer(forKey: "week.displayDays")
        weekDayCount = WeekLayout.dayCounts.contains(count) ? count : 7
        let dataRoot = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(DeadlineStore.supportFolderName, isDirectory: true)
        appearance = MemoAppearance(defaults: defaults, skinDirectory: dataRoot.appendingPathComponent("Skins"))
        calendars = calendarAccess ?? CalendarAccess(defaults: defaults)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard store == nil else { return }
        do { store = try DeadlineStore(directory: directory) }
        catch {
            alert(L("未能打开截止事项", "Couldn’t open your schedule"), error.localizedDescription)
            NSApp.terminate(nil)
            return
        }
        calendars.storedItems = { [weak self] in self?.store.items ?? [] }
        calendars.dayRepairCompleted = { [weak self] original in
            guard let self else { return }
            var rows = store.items
            guard let index = rows.firstIndex(of: original) else { return }
            rows[index].calendarLink?.correctedAllDay = true
            _ = persist(rows, reason: nil)
        }
        calendars.preventCalendarRepair = { [weak self] in
            guard let self else { return true }
            return !publishing.isEmpty || !deletions.isEmpty || editor != nil || weekSession.dirty || weekSession.busy
        }
        desktop = Desktop(defaults: defaults, skins: appearance.skins) { [weak self] in
            self?.statusMenu()
        }
        deletions.didChange = { [weak self] in
            guard let self else { return }
            redraw()
            libraryHost?.rootView = libraryView()
            if waitingToQuit && deletions.isEmpty {
                waitingToQuit = false
                DispatchQueue.main.async { NSApp.terminate(nil) }
            }
        }
        deletions.commit = { [weak self] item, finish in
            guard let self else { finish(); return }
            commitDeletion(item, finish: finish)
        }
        appearance.didChange = { [weak self] in self?.applyOpacity() }
        appearance.skins.didToggle = { [weak self] in
            guard let self else { return }
            self.weekDecorations?.update()
            self.displayNote()
            self.editor?.setContentSize(self.editorSize)
            self.styleSecondaryWindow(self.editor)
            self.styleSecondaryWindow(self.library)
            self.sizeLibrary()
        }
        applyOpacity()
        configureEditing()
        if directory == nil {
            configureStatus()
            if CommandLine.arguments.contains("--expanded") { expanded = true }
            if CommandLine.arguments.contains("--appearance") {
                DispatchQueue.main.async { [weak self] in
                    self?.showWeek()
                    self?.showCalendars(tab: .appearance)
                }
            } else if CommandLine.arguments.contains("--week") {
                DispatchQueue.main.async { [weak self] in
                    self?.showWeek()
                }
            } else if CommandLine.arguments.contains("--calendar-setup") {
                DispatchQueue.main.async { [weak self] in self?.showCalendars() }
            }
        }
        calendars.didChange = { [weak self] in self?.calendarChanged() }
        calendars.didFinishRead = { [weak self] in self?.reconcileLinkedItems() }
        redraw()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(noteVisibilityChanged),
                           name: NSWindow.didChangeOcclusionStateNotification, object: desktop.window)
        for name in [NSApplication.didChangeScreenParametersNotification, .NSCalendarDayChanged,
                     .NSSystemTimeZoneDidChange, .NSSystemClockDidChange] {
            center.addObserver(self, selector: #selector(refresh), name: name, object: nil)
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(refresh),
                                                         name: NSWorkspace.didWakeNotification, object: nil)
        let next = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970 / 60 + 1)*60 + 0.15)
        timer = Timer(fireAt: next, interval: 60, target: self, selector: #selector(minuteTick),
                      userInfo: nil, repeats: true)
        timer?.tolerance = 0.5
        RunLoop.main.add(timer!, forMode: .common)
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard desktop != nil else { return false }
        hidden = false
        redraw()
        if let editor { present(editor) }
        return false
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    private func alert(_ title: String, _ details: String) {
        let box = NSAlert()
        box.messageText = title
        box.informativeText = details
        box.alertStyle = .warning
        box.window.level = .modalPanel
        NSApp.activate(ignoringOtherApps: true)
        box.runModal()
    }
    @objc private func refresh() {
        weekDecorations?.update()
        redraw()
    }
    @objc private func minuteTick() { redraw(periodic: true) }
    @objc private func noteVisibilityChanged() {
        if noteNeedsRefresh && !hidden && desktop.window.occlusionState.contains(.visible) { displayNote() }
    }
    private func redraw(periodic: Bool = false) {
        let c = Agenda.calendar
        let now = Date()
        let start = c.startOfDay(for: now)
        let end = c.date(byAdding: .day, value: Agenda.dayCount(expanded: expanded), to: start)!
        refreshCalendars(calendars, from: start, to: end, calendar: c)
        // The time marker has its own clock. The rest of the week changes at
        // midnight or in response to an edit, navigation or calendar update.
        if let host = weekHost,
           !periodic || (weekSession.clockVisible && !c.isDateInToday(host.rootView.now)) {
            host.rootView = makeWeek(calendars)
        }
        if periodic && (hidden || !desktop.window.occlusionState.contains(.visible)) {
            noteNeedsRefresh = !hidden
            return
        }
        displayNote(now: now)
    }
    private func refreshCalendars(_ calendars: CalendarAccess, from start: Date, to end: Date, calendar c: Calendar) {
        var retained = deletions.hidden.compactMap { item in
            item.isExternal ? c.dateInterval(of: .day, for: item.due) : nil
        }
        // Keep the original occurrence verifiable if the inspector stays open
        // while its day scrolls out of the visible range.
        if let original = weekSession.request?.item, original.isExternal,
           let interval = c.dateInterval(of: .day, for: original.due) { retained.append(interval) }
        calendars.refresh(start: start, end: end,
                           weekStart: weekWindow == nil ? nil : weekDate, weekDayCount: weekDayCount,
                           retained: retained)
    }
    private func displayNote(now: Date = Date()) {
        noteNeedsRefresh = false
        if hidden { desktop.hide() }
        else {
            let agenda = Agenda(items: allItems, now: now, expanded: expanded)
            desktop.show(agenda) { [weak self] action in self?.handle(action) }
        }
        let icon = hidden ? Self.hiddenIcon : Self.visibleIcon
        status?.button?.title = icon == nil ? "R" : ""
        status?.button?.image = icon
        status?.button?.toolTip = Self.title + (hidden ? L(" · 点击显示便签，右击打开菜单", " · Click to show notes, right-click for the menu") : L(" · 点击打开菜单", " · Click for the menu"))
    }

    func handle(_ action: MemoAction) {
        switch action {
        case .expand: expanded = true; hidden = false
        case .collapse: expanded = false; hidden = false
        case .lock: desktop.unlocked.toggle()
        case .drag(let origin): desktop.move(origin); return
        case .dropped: desktop.endMove()
        case .hide: hidden = true
        case .library: showLibrary(); return
        case .week: showWeek(); return
        case .addIn(let d, let area): addInWeek(on: d, area: area); return
        case .add(let d): addInWeek(on: d, area: nil); return
        case .edit(let item): showEditor(item); return
        case .complete(let item): toggle(item); return
        }
        redraw()
    }

    @discardableResult
    private func persist(_ items: [DeadlineItem], reason: LocalChange?, failureTitle: String = L("本次修改未保存", "Changes not saved")) -> Bool {
        let old = store.items
        do { try store.save(items) }
        catch { alert(failureTitle, error.localizedDescription); return false }
        lastChange = reason.map { (old, $0) }
        redraw()
        libraryHost?.rootView = libraryView()
        return true
    }
    @discardableResult
    func save(_ draft: DeadlineItem, fromWeek: Bool = false, rescheduled: Bool = false, seriesOriginal: DeadlineItem? = nil) -> Bool {
        guard !draft.isExternal, !publishing.contains(draft.id), !deletions.contains(draft) else { return false }
        var item = draft
        var rows = store.items
        let existing = rows.firstIndex { $0.id == item.id }
        let original = existing.map { rows[$0] }
        if item.localSeriesID != nil {
            guard let before = seriesOriginal ?? weekSession.request?.item,
                  before.isLocal, before.id == item.id, item.isLocal, unchanged(before) else { return false }
            if item == before {
                if fromWeek { weekSession.clear() }
                return true
            }
            guard let scope = repeatScope(before, changes: item) else { return false }
            do {
                let updated = try LocalSeries.changing(rows, original: before, changes: item, scope: scope)
                guard persist(updated, reason: nil) else { return false }
                if fromWeek && (!rescheduled || weekSession.request?.item?.id == item.id) { weekSession.clear() }
                if !fromWeek { editor?.close() }
                weekSession.notify(L("重复日程已更新 · 仅存本机", "Repeating event updated on this Mac"))
                return true
            } catch {
                alert(L("无法更新重复日程", "Couldn’t update series"), error.localizedDescription)
                return false
            }
        }
        if original?.calendarLink != item.calendarLink || original?.lunarLinks != item.lunarLinks ||
            (original?.linked == true && (original?.lunar == nil) != (item.lunar == nil)) ||
            original?.calendarRemoved == true {
            alert(L("日历已更改", "Calendar changed"), L("请取消本次编辑并重新打开，确认最新内容后再保存。", "Cancel this edit and reopen the event to review the latest details."))
            return false
        }
        let activeEditor = fromWeek ? nil : editor
        let requestID = fromWeek ? weekSession.request?.id : nil
        func finish() {
            if fromWeek && weekSession.request?.id == requestID &&
                (!rescheduled || weekSession.request?.item?.id == item.id) { weekSession.clear() }
            activeEditor?.close()
        }
        // A local display preference must not change the calendar event.
        if let existing, item == rows[existing], item.linked, item.syncEnabled, item.syncIssue == nil {
            finish()
            return true
        }
        if let existing, rows[existing].origin != .unresolved, item.onlyChangesClassification(from: rows[existing]) {
            rows[existing].manualArea = item.manualArea
            rows[existing].fallbackArea = item.fallbackArea
            guard persist(rows, reason: .category) else { return false }
            finish()
            return true
        }
        switch calendars.destination(for: item, replacing: original) {
        case .local:
            if item.repeatRule != nil {
                item.localSeriesTimeZone = item.localSeriesTimeZone ?? TimeZone.current.identifier
            }
            if let existing { rows[existing] = item }
            else { rows.append(item) }
            guard persist(rows, reason: nil) else { return false }
            finish()
            if fromWeek {
                weekSession.notify(rescheduled ? L("时间已调整 · 已存到本机", "Time changed · Saved on this Mac")
                                               : L("已存到本机", "Saved on this Mac"))
            }
            return true
        case .unavailable:
            let message = L("原保存位置不可用。草稿已保留，未另存副本。", "The original destination is unavailable. Your draft is safe. No copy was created.")
            if fromWeek { weekSession.notify(message) }
            else { alert(L("未保存事项", "Item not saved"), message) }
            return false
        case .calendar(let target):
            // Keep changes out of the local cache until this exact calendar accepts them.
            item.targetID = target
            item.syncEnabled = true
            item.syncIssue = nil
            if existing == nil { item.shareMeeting = item.meeting?.isEmpty == false ? true : nil }
        }
        do { try store.verifyCurrentSnapshot() }
        catch { alert(L("未保存事项", "Item not saved"), error.localizedDescription); return false }
        let id = item.id
        publishing.insert(id)
        if fromWeek { weekSession.busy = true }
        if let activeEditor { submittingEditor = activeEditor }
        activeEditor?.ignoresMouseEvents = true
        activeEditor?.contentView?.alphaValue = 0.7
        calendars.publishLinks(item) { [weak self] result in
            guard let self else { return }
            self.publishing.remove(id)
            if fromWeek { self.weekSession.busy = false }
            activeEditor?.ignoresMouseEvents = false
            activeEditor?.contentView?.alphaValue = 1
            if self.submittingEditor === activeEditor { self.submittingEditor = nil }
            switch result {
            case .success(let links):
                guard let link = links.first else {
                    self.alert(L("日历未返回关联记录", "Missing calendar link"), L("请刷新后检查原日历。", "Refresh and check the original calendar."))
                    return
                }
                var current = self.store.items
                if item.repeatRule != nil {
                    self.calendars.rememberSeriesArea(item.area, for: link)
                    self.lastChange = nil
                    if let original, current.contains(original) {
                        current.removeAll { $0.id == id }
                        _ = self.persist(current, reason: nil, failureTitle: L("重复日程已提交，请刷新日历", "Series submitted. Refresh Calendar."))
                    }
                    finish()
                    if fromWeek { self.weekSession.notify(L("重复日程已提交到日历", "Series submitted to Calendar")) }
                    return
                }
                var saved = item
                saved.calendarLink = link
                saved.lunarLinks = item.lunar == nil ? nil : links
                saved.calendarRemoved = false
                if let index = current.firstIndex(where: { $0.id == id }) { current[index] = saved }
                else { current.append(saved) }
                self.lastChange = nil
                let cached = self.persist(current, reason: nil, failureTitle: L("已提交到日历，本机缓存未更新。请刷新日历，勿重复添加", "Submitted to the calendar. Refresh to update the local copy. Avoid adding it twice."))
                finish()
                if cached && fromWeek { self.weekSession.notify(rescheduled ? L("时间已调整 · 已提交日历更新", "Time changed · Calendar update submitted") : L("已提交到日历", "Submitted to Calendar")) }
            case .failure(let issue):
                if rescheduled { self.weekSession.notify(L("未更新日历 · 已恢复原时间", "Calendar update failed · Original time restored")) }
                self.alert(rescheduled ? L("改期未成功", "Couldn’t reschedule") : L("未保存到日历，草稿已保留", "Couldn’t save to Calendar. Your draft is safe."), issue.displayName)
            }
        }
        return true
    }
    func toggle(_ item: DeadlineItem) {
        guard !item.isExternal || item.managedOccurrence == true, item.special == nil, !publishing.contains(item.id), !deletions.contains(item) else { return }
        if let editor { present(editor); return }
        var rows = store.items
        // Completing the selected row elsewhere would invalidate the editor's
        // snapshot. Keep an unfinished edit, or close a clean selection.
        if weekSession.request?.item?.id == item.id {
            guard !weekSession.dirty && !weekSession.busy else {
                if let weekWindow { present(weekWindow) }
                weekSession.notify(L("请先保存或取消当前修改。", "Save or cancel your changes first."))
                return
            }
            weekSession.clear()
        }
        if item.isExternal {
            guard calendars.isOwnSeries(item), calendars.items.contains(item) else { return }
            defaults.set(item.completedAt == nil ? Date() : nil, forKey: "completion." + item.id.uuidString)
            calendars.refreshCompletions()
            return
        }
        if item.localSeriesID != nil {
            do {
                let updated = try LocalSeries.toggle(rows, item: item)
                persist(updated, reason: item.completedAt == nil ? .complete : .restore)
            } catch { alert(L("无法修改完成状态", "Couldn’t mark this occurrence"), error.localizedDescription) }
            return
        }
        guard let i = rows.firstIndex(where: { $0.id == item.id }) else { return }
        let completing = rows[i].completedAt == nil
        rows[i].completedAt = completing ? Date() : nil
        persist(rows, reason: completing ? .complete : .restore)
    }
    func remove(_ item: DeadlineItem, fromEditor: Bool, fromWeek: Bool = false) {
        guard !item.isExternal, !publishing.contains(item.id), !deletions.contains(item) else { return }
        guard calendars.canDeleteStored(item) else {
            weekSession.notify(L("原日历不可用，已保留这条事项。", "Original calendar unavailable. This item was kept."))
            return
        }
        if !fromEditor, let editor { present(editor); return }
        let selected = weekSession.request?.item?.id == item.id
        if selected && !fromWeek && weekSession.dirty {
            if let weekWindow { present(weekWindow) }
            return
        }
        guard (!fromWeek || selected), !selected || !weekSession.busy, unchanged(item) else { return }
        stageDeletion(item, selected: selected, activeEditor: fromEditor ? editor : nil)
    }

    private func deleteWeekImport(_ item: DeadlineItem) {
        guard let selection = weekSession.request, selection.item == item, selection.calendarEditable,
              !weekSession.dirty, !weekSession.busy, !publishing.contains(item.id),
              !deletions.contains(item), calendars.canEditImported(item) else { return }
        if let editor { present(editor); return }
        stageDeletion(item, selected: true, activeEditor: nil)
    }

    private func repeatScope(_ item: DeadlineItem, changes: DeadlineItem?) -> RepeatScope? {
        let deleting = changes == nil
        let next = deleting ? item.repeatRule : changes?.repeatRule
        let options: [(RepeatScope, String)] = [
            (.occurrence, L("仅此次", "This Event Only")),
            (.future, L("此次及以后", "This and Future Events")),
            (.series, L("整个系列", "Entire Series"))
        ]
        let choices = options.filter { item.permits($0.0, changingTo: next) }
        guard !choices.isEmpty else { return nil }
        let box = NSAlert()
        box.messageText = deleting ? L("删除哪些重复日程？", "Which events do you want to delete?")
                                   : L("修改哪些重复日程？", "Which events do you want to change?")
        let date = DateFormatter.localizedString(from: item.due, dateStyle: .medium, timeStyle: item.allDay == true ? .none : .short)
        var note = "\(item.displayTitle.prefix(48)) · \(date)\n"
        if item.isRepeatException {
            note += L("这次日程已单独调整，只会更新这一次。", "This occurrence was edited separately. Only this event will change.")
        } else if !deleting && next == nil {
            note += L("关闭重复后，所选范围内只保留首条，其余日期将被移除。", "Turning off repeat keeps only the first event in the selected range and removes the other dates.")
        } else {
            if next != item.repeatRule {
                note += L("更改重复规则会影响多个日期。\n", "A change to the repeat rule applies to multiple dates.\n")
            }
            note += L("「整个系列」包含之前的日期。", "The entire series includes past events.")
        }
        note += item.isLocal ? L("\n仅更改本机记录。", "\nOn this Mac only.") : L("\n将更改原日历。", "\nThis changes the original calendar.")
        if deleting { note += L("\n10 秒内可按 ⌘Z 撤销。", "\nPress ⌘Z within 10 seconds to undo.") }
        box.informativeText = note
        for (_, label) in choices {
            let button = box.addButton(withTitle: label)
            button.hasDestructiveAction = deleting || (next == nil && !item.isRepeatException)
            button.keyEquivalent = ""
        }
        let cancel = box.addButton(withTitle: L("取消", "Cancel"))
        cancel.keyEquivalent = "\u{1b}"
        box.window.defaultButtonCell = nil
        box.window.level = .modalPanel
        let index = box.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        return choices.indices.contains(index) ? choices[index].0 : nil
    }

    private func stageDeletion(_ original: DeadlineItem, selected: Bool, activeEditor: NSWindow?) {
        var item = original
        if item.repeatInstance != nil {
            guard let scope = repeatScope(original, changes: nil) else { return }
            item.deletionScope = scope
        }
        // The immediate mode also exercises the original editor's failure path
        // in the isolated calendar tests. Both paths use the same commit checks.
        guard deletions.delay > .zero else {
            commitDeletion(item, selected: selected, activeEditor: activeEditor, finish: {})
            return
        }
        if selected { weekSession.clear() }
        activeEditor?.close()
        deletions.enqueue(item)
    }

    // Never use a selection or an editor opened after the original request.
    // Revalidate the original snapshot, including changes from another device.
    private func commitDeletion(_ item: DeadlineItem, selected: Bool = false,
                                activeEditor: NSWindow? = nil, finish: @escaping () -> Void) {
        var submitted = false
        defer { if !submitted { finish() } }
        guard !publishing.contains(item.id) else { return }
        if item.localSeriesID != nil {
            guard let scope = item.deletionScope else { return }
            var before = item
            before.deletionScope = nil
            guard unchanged(before) else { return }
            do {
                if persist(try LocalSeries.changing(store.items, original: before, changes: nil, scope: scope), reason: nil) {
                    if selected { weekSession.clear() }
                    activeEditor?.close()
                }
            } catch { alert(L("无法删除重复日程", "Couldn’t delete series"), error.localizedDescription) }
            return
        }
        if !item.isExternal && !unchanged(item) { return }
        if item.isLocal {
            if persist(store.items.filter { $0.id != item.id }, reason: nil) {
                if selected { weekSession.clear() }
                activeEditor?.close()
            }
            return
        }
        guard !calendars.localOnly, item.origin != .unresolved,
              let link = item.calendarLink, !store.items.contains(where: { row in
            if item.isExternal && row.id == item.id { return true }
            return row.id != item.id && row.calendarLink.map(link.matches) == true
        }) else {
            alert(L("未删除事项", "Item not deleted"), L("无法唯一确定关联的日历事件，请核对原日历。", "Couldn’t identify a unique matching event. Check the original calendar."))
            return
        }
        do { try store.verifyCurrentSnapshot() }
        catch { alert(L("未删除事项", "Item not deleted"), error.localizedDescription); return }
        // Keep the saved association intact until the exact original calendar
        // accepts the operation. A standalone import has no local fallback.
        submitted = true
        publishing.insert(item.id)
        if selected { weekSession.busy = true }
        let complete: @MainActor (Result<Void, CalendarDeleteError>) -> Void = { [weak self, weak activeEditor] result in
            defer { finish() }
            guard let self else { return }
            publishing.remove(item.id)
            if selected { weekSession.busy = false }
            switch result {
            case .failure(.missing) where !item.isExternal && item.lunar == nil:
                guard confirmMissingEvent(item), unchanged(item) else { return }
                guard persist(store.items.filter { $0.id != item.id }, reason: nil) else { return }
            case .failure(let error):
                alert(item.isExternal ? L("未删除日程", "Calendar event not deleted") : L("未能同时删除，已保留本机记录", "Deletion failed. The local copy was kept."), error.localizedDescription)
                return
            case .success:
                if !item.isExternal {
                    lastChange = nil
                    guard store.items.first(where: { $0.id == item.id }) == item else {
                        alert(L("日历已提交删除", "Calendar deletion submitted"), L("本机事项发生变化，已保留本机记录。请重新打开核对。", "The local item changed and was kept. Reopen it to review."))
                        return
                    }
                    guard persist(store.items.filter { $0.id != item.id }, reason: nil,
                                  failureTitle: L("日历已提交删除，本机记录未能删除", "Calendar deletion submitted. Couldn’t remove the local copy.")) else { return }
                }
            }
            if selected && weekSession.request?.item?.id == item.id { weekSession.clear() }
            activeEditor?.close()
        }
        if item.isExternal { calendars.deleteImported(item, completion: complete) }
        else { calendars.deleteLinked(item, completion: complete) }
    }

    private func confirmMissingEvent(_ item: DeadlineItem) -> Bool {
        let box = NSAlert()
        box.messageText = L("原日历里没有找到这条事项", "Event missing from the original calendar")
        box.informativeText = L("「\(item.displayTitle.prefix(60))」可能已从其他设备删除，也可能移到了别处。请先核对原日历。仅删除本机记录不会删除其他日历事件。",
                                "“\(item.displayTitle.prefix(60))” may have been moved or deleted on another device. Check Calendar first. Removing the local copy leaves calendar events untouched.")
        box.addButton(withTitle: L("保留本机记录", "Keep Local Copy"))
        box.addButton(withTitle: L("仅删除本机", "Remove Local Copy")).hasDestructiveAction = true
        box.window.level = .modalPanel
        return box.runModal() == .alertSecondButtonReturn
    }

    private func present(_ window: NSWindow) {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
    private func window(_ title: String, size: CGSize, minimum: CGSize, resizable: Bool) -> MemoWindow {
        var style: NSWindow.StyleMask = [.titled, .closable]
        if resizable { style.insert(.resizable) }
        let w = MemoWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: style, backing: .buffered, defer: false)
        w.title = title
        w.isReleasedWhenClosed = false
        w.isRestorable = false
        w.tabbingMode = .disallowed
        w.contentMinSize = minimum
        w.delegate = self
        w.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        w.level = .floating
        return w
    }
    private func applyOpacity() {
        desktop.window.alphaValue = CGFloat(appearance.noteOpacity)
        weekWindow?.alphaValue = 1
    }

    private func defaultDue(on day: Date) -> Date {
        let cal = Agenda.calendar
        let now = Date()
        let due = cal.date(bySettingHour: 18, minute: 0, second: 0, of: day) ?? day
        if cal.isDate(now, inSameDayAs: day), due < now {
            return cal.date(bySettingHour: 23, minute: 59, second: 0, of: day) ?? day
        }
        return due
    }

    private func makeWeek(_ access: CalendarAccess) -> WeekView {
        WeekView(start: weekDate, dayCount: weekDayCount, items: allItems, now: Date(),
                 session: weekSession, access: access, appearance: appearance) { [weak self] event in
            self?.handleWeek(event)
        }
    }

    private func addInWeek(on day: Date, area: ItemArea?) {
        if let editor { present(editor); return }
        // The library and preferences float above the normal week window.
        // Keep their state but move them out of the way of the inspector.
        library?.orderOut(nil)
        calendarWindow?.orderOut(nil)
        // Activate the window before mounting the text field. Otherwise
        // AppKit's initial key view can take focus away from the new title.
        showWeek()
        let request = WeekEditRequest(id: UUID(), item: nil, start: defaultDue(on: day), end: nil,
                                      allDay: false, area: area ?? .work, calendarEditable: false,
                                      revealInWeek: true, manualArea: area)
        // Do not navigate away from an unfinished draft if the user keeps it.
        guard weekSession.begin(request) else { return }
        let first = weekDate
        let end = Agenda.calendar.date(byAdding: .day, value: weekDayCount, to: first)!
        browse(from: day >= first && day < end ? first : WeekLayout.initialStart(containing: day, dayCount: weekDayCount))
    }

    private func beginWeekEdit(_ item: DeadlineItem? = nil, start: Date, end: Date? = nil,
                               allDay: Bool = false, area: ItemArea) {
        if let editor { present(editor); return }
        if let item, publishing.contains(item.id) || deletions.contains(item) { return }
        let canEdit = item.map { calendars.canEditImported($0) } ?? false
        weekSession.begin(WeekEditRequest(id: UUID(), item: item, start: start, end: end,
                                          allDay: allDay, area: area, calendarEditable: canEdit))
    }

    // Resolve projections at the start of editing. Reject a stale edit if a
    // remote refresh, undo or another window changed the local row meanwhile.
    private func unchanged(_ item: DeadlineItem) -> Bool {
        let current = item.localSeriesID != nil ? LocalSeries.current(item, in: store.items) : store.items.first(where: { $0.id == item.id }) == item
        guard !publishing.contains(item.id), current else {
            alert(L("这条事项已变动", "Item changed"), L("请先复制需要保留的内容，再从周历重新打开最新版本。", "Copy any edits you want to keep, then reopen the latest version from Week."))
            return false
        }
        return true
    }

    // A drop changes dates only. Never adopt the preview's title, identity,
    // target or sync preference, and never use a drop to create a cloud copy.
    private func reschedule(_ original: DeadlineItem, to proposal: DeadlineItem) {
        guard !weekSession.busy, !weekSession.dirty,
              !publishing.contains(original.id), original.id == proposal.id,
              original.completedAt == nil, original.special == nil,
              original.isPlan == proposal.isPlan,
              original.due != proposal.due || original.end != proposal.end,
              proposal.end.map({ $0 > proposal.due }) ?? true else { return }
        if let editor { present(editor); return }
        var changed = original
        changed.due = proposal.due
        changed.end = proposal.end
        if original.isExternal {
            guard calendars.canEditImported(original) else {
                weekSession.notify(L("日历已变化，请刷新后再试", "Calendar changed. Refresh and try again."))
                return
            }
            weekSession.notify(L("正在更新日历…", "Updating Calendar…"))
            updateImported(original, changes: changed, fromWeek: true, rescheduled: true)
        } else {
            guard unchanged(original) else { return }
            if original.origin == .linked { weekSession.notify(L("正在更新日历…", "Updating calendar…")) }
            save(changed, fromWeek: true, rescheduled: true, seriesOriginal: original)
        }
    }

    func handleWeek(_ event: WeekAction) {
        switch event {
        case .navigate(let date):
            browse(from: date)
        case .displayDays(let count):
            guard WeekLayout.dayCounts.contains(count), weekDayCount != count else { return }
            let first = weekDate
            weekDayCount = count
            defaults.set(count, forKey: "week.displayDays")
            browse(from: first)
        case .add(let start, let end, let allDay, let area):
            beginWeekEdit(start: start, end: end, allDay: allDay, area: area)
        case .newItem(let date, let area):
            beginWeekEdit(start: defaultDue(on: date), area: area)
        case .edit(let item):
            guard let row = (item.isExternal || item.localSeriesID != nil) ? item : store.items.first(where: { $0.id == item.id }) else { return }
            beginWeekEdit(row, start: row.due, end: row.end, allDay: row.allDay == true, area: row.area)
        case .reschedule(let original, let proposal):
            reschedule(original, to: proposal)
        case .save(let edit, let draft):
            guard edit.id == weekSession.request?.id, !weekSession.busy,
                  draft.id == (edit.item?.id ?? edit.id) else { return }
            // End native text editing before SwiftUI disables or removes the inspector.
            // Otherwise the field editor can ask for focus again during the same update.
            if let window = weekWindow, window.firstResponder is NSText,
               !window.makeFirstResponder(nil) { return }
            if let original = edit.item {
                if original.isExternal {
                    guard edit.calendarEditable else { return }
                    updateImported(original, changes: draft, fromWeek: true)
                    return
                }
                guard unchanged(original) else { return }
            }
            save(draft, fromWeek: true)
        case .delete(let item):
            guard weekSession.request?.item == item else { return }
            if item.isExternal { deleteWeekImport(item) }
            else { remove(item, fromEditor: false, fromWeek: true) }
        case .move(let item, let area):
            guard item.isExternal, weekSession.request?.item == item else { return }
            calendars.move(item, to: area)
            weekSession.clear()
        case .settings: showCalendars(tab: .columns)
        case .appearance: showCalendars(tab: .appearance)
        case .refresh: calendars.reload()
        case .list: showLibrary()
        case .note:
            hidden = false
            redraw()
            weekWindow?.performClose(nil)
        }
    }

    private func showWeek() {
        if let w = weekWindow {
            if w.isMiniaturized { w.deminiaturize(nil) }
            present(w)
            return
        }
        let available = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1300, height: 900)
        let holiday = appearance.skins.enabled
        let size = CGSize(width: max(900, min(1360,available.width - (holiday ? 96 : 44))),
                          height: max(520, min(820,available.height - (holiday ? 180 : 82))))
        let w = window(L("周历", "Week"), size: size, minimum: CGSize(width: 900,height: 520), resizable: true)
        w.deletions = deletions
        w.level = .normal
        w.styleMask.insert(.miniaturizable)
        w.collectionBehavior = [.fullScreenPrimary, .managed]
        w.appearance = NSAppearance(named: .darkAqua)
        w.titlebarAppearsTransparent = true
        w.backgroundColor = NSColor(WeekInk.base)
        w.isOpaque = true
        let host = NSHostingController(rootView: makeWeek(calendars))
        host.sizingOptions = []
        w.contentViewController = host
        w.setContentSize(size)
        w.center()
        if holiday, let area = w.screen?.visibleFrame {
            // A first launch needs space above and below the native frame.
            // A previously saved position still takes precedence.
            w.setFrameOrigin(CGPoint(x: floor(area.midX - w.frame.width/2),
                                     y: floor(area.midY - w.frame.height/2 + 10)))
        }
        if directory == nil {
            w.setFrameAutosaveName(DeadlineStore.supportFolderName + ".Week")
            // Fit the old solid-framed window once. Subsequent positions,
            // including deliberately snapped ones, belong to the user.
            let migrated = "appearance.skins.weekFitted"
            if holiday, !defaults.bool(forKey: migrated), let visible = w.screen?.visibleFrame {
                let minimum = w.frameRect(forContentRect: CGRect(origin: .zero, size: w.contentMinSize)).size
                let fitted = SkinWeekLayout.fitting(w.frame, in: visible, minimum: minimum)
                if fitted != w.frame { w.setFrame(fitted, display: false) }
                defaults.set(true, forKey: migrated)
            }
        }
        weekHost = host
        weekWindow = w
        weekDecorations = SkinWeekWindows(owner: w, settings: appearance.skins)
        applyOpacity()
        present(w)
        updateWeekVisibility(w)
        weekDecorations?.update()
        redraw()
    }

    private func refreshPresentation() {
        redraw()
        libraryHost?.rootView = libraryView()
    }

    func restoreBackup(_ plan: LocalBackup.Plan, replace: Bool, styles: Bool) throws {
        guard publishing.isEmpty, deletions.isEmpty, editor == nil, !weekSession.dirty,
              !weekSession.busy, !waitingToQuit else {
            throw NSError(domain: "Robin", code: 1, userInfo: [NSLocalizedDescriptionKey:
                L("请先保存或取消草稿，等正在进行的操作结束后重试。", "Save or cancel open drafts and wait for pending changes to finish.")])
        }
        let restored = try plan.result(current: store.items, replace: replace)
        _ = try LocalBackup.write(store, automatic: true)
        try store.save(restored)
        if styles { plan.preferences?.apply(defaults) }
        lastChange = nil
        weekSession.clear()
        refreshPresentation()
    }

    private func showCalendars(tab: SettingsSelection.Tab = .sources) {
        settings.tab = tab
        if let calendarWindow { present(calendarWindow); return }
        let size = CGSize(width: 580, height: 602)
        let w = window(L("便签与周历设置", "Notes & Week Settings"), size: size, minimum: size, resizable: true)
        w.appearance = NSAppearance(named: .darkAqua)
        let host = NSHostingController(rootView: MemoSettings(selection: settings, access: calendars, defaults: defaults,
            store: store, refresh: { [weak self] in self?.refreshPresentation() },
            restore: { [weak self] plan, replace, styles in
                guard let self else { throw LocalBackup.Issue.changed }
                try self.restoreBackup(plan, replace: replace, styles: styles)
            },
            appearance: appearance, selectLanguage: { [weak self] in self?.changeLanguage($0) }))
        host.sizingOptions = []
        w.contentViewController = host
        w.setContentSize(size)
        w.center()
        calendarWindow = w
        present(w)
    }
    private func showEditor(_ incoming: DeadlineItem) {
        guard !deletions.contains(incoming) else { return }
        if let editor { present(editor); return }
        if weekSession.request?.item?.id == incoming.id, let weekWindow {
            present(weekWindow)
            return
        }
        if incoming.repeatInstance != nil {
            showWeek()
            guard weekSession.mayDiscard() else { return }
            weekSession.clear()
            browse(from: WeekLayout.initialStart(containing: incoming.due, dayCount: weekDayCount))
            handleWeek(.edit(incoming))
            return
        }
        // Resolve an annual projection back to the series' original year.
        guard !publishing.contains(incoming.id),
              var item = incoming.isExternal ? incoming : store.items.first(where: { $0.id == incoming.id }) else { return }
        var importedOriginal: DeadlineItem?
        if let source = item.source {
            let external = item
            let details = NSAlert()
            details.messageText = external.displayTitle
            let editable = calendars.canEditImported(external)
            let other: ItemArea = external.area == .work ? .life : .work
            let hint = editable ? L("编辑后可以更新日历中的这条行程。移列只改变本机显示。", "Edits update the event in Calendar. Moving columns only changes the view on this Mac.") :
                L("这条日程在这里仅供查看。请在原日历中修改重复日程、邀请和其他只读事项。", "This event is read-only here. Edit recurring events, invitations, and other read-only items in the original calendar.")
            details.informativeText = "\(FormDates.stamp(external))\n\(external.calendarLabel(in: calendars) ?? source) · \(external.area.displayName)\n\n\(hint)"
            details.addButton(withTitle: editable ? L("编辑日程…", "Edit Event…") : L("知道了", "OK"))
            if external.special == nil { details.addButton(withTitle: L("移到", "Move to ") + other.displayName) }
            if editable { details.addButton(withTitle: L("取消", "Cancel")).keyEquivalent = "\u{1b}" }
            details.window.level = .modalPanel
            NSApp.activate(ignoringOtherApps: true)
            let answer = details.runModal()
            if external.special == nil && answer == .alertSecondButtonReturn {
                calendars.move(external, to: other)
                return
            }
            guard editable && answer == .alertFirstButtonReturn,
                  let link = external.calendarLink else { return }
            importedOriginal = external
            item.source = nil
            item.targetID = link.calendarID
            item.syncEnabled = true
        }
        let view = DeadlineEditor(access: calendars, item: item,
            editingCalendar: importedOriginal != nil, onSave: { [weak self] change in
                guard let self else { return }
                guard let original = importedOriginal else {
                    if self.unchanged(item) { self.save(change) }
                    return
                }
                self.updateImported(original, changes: change)
            }, onDelete: { [weak self] change in
                if importedOriginal == nil { self?.remove(change, fromEditor: true) }
            }, onCancel: { [weak self] in self?.editor?.close() })
        let size = editorSize
        editingExternal = importedOriginal != nil
        let title = editorTitle
        let w = window(title, size: size, minimum: size, resizable: false)
        styleSecondaryWindow(w)
        let host = NSHostingController(rootView: view.modifier(SkinFrame(settings: appearance.skins, surface: .window)))
        host.sizingOptions = []
        w.contentViewController = host
        w.setContentSize(size)
        w.center()
        editor = w
        present(w)
    }

    private func updateImported(_ original: DeadlineItem, changes: DeadlineItem, fromWeek: Bool = false,
                              rescheduled: Bool = false) {
        guard !publishing.contains(original.id), !deletions.contains(original) else { return }
        var scope: RepeatScope?
        if original.repeatInstance != nil {
            guard let choice = repeatScope(original, changes: changes) else {
                if rescheduled { weekSession.notify(L("已取消改期", "Reschedule canceled")) }
                return
            }
            scope = choice
        }
        publishing.insert(original.id)
        if fromWeek { weekSession.busy = true }
        let activeEditor = fromWeek ? nil : editor
        activeEditor?.contentView?.subviews.forEach { $0.alphaValue = 0.75 }
        calendars.updateImported(original, changes: changes, scope: scope) { [weak self, weak activeEditor] result in
            guard let self else { return }
            self.publishing.remove(original.id)
            activeEditor?.contentView?.subviews.forEach { $0.alphaValue = 1 }
            if fromWeek { self.weekSession.busy = false }
            switch result {
            case .success:
                if fromWeek {
                    if self.weekSession.request?.item?.id == original.id { self.weekSession.clear() }
                    if rescheduled { self.weekSession.notify(L("时间已调整 · 已提交日历更新", "Time changed · Calendar update submitted")) }
                } else { activeEditor?.close() }
            case .failure(let issue):
                if rescheduled { self.weekSession.notify(L("未更新日历 · 已恢复原时间", "Calendar update failed · Original time restored")) }
                self.alert(L("未更新原日历", "Couldn’t update the original calendar"), issue.displayName)
            }
        }
    }
    private var editorSize: CGSize {
        CGSize(width: 500, height: 430 + (appearance.skins.enabled ? SkinSurface.window.extraHeight : 0))
    }
    private func styleSecondaryWindow(_ window: NSWindow?) {
        window?.appearance = appearance.skins.enabled ? NSAppearance(named: .darkAqua) : nil
        if window === editor { window?.contentMinSize = editorSize }
    }
    private func sizeLibrary() {
        guard let library else { return }
        let minimum = CGSize(width: 470, height: 300 + (appearance.skins.enabled ? SkinSurface.window.extraHeight : 0))
        library.contentMinSize = minimum
        if let size = library.contentView?.bounds.size, size.height < minimum.height {
            library.setContentSize(CGSize(width: size.width, height: minimum.height))
        }
    }
    private func libraryView() -> DeadlineLibrary {
        DeadlineLibrary(skins: appearance.skins, items: visibleItems(library: true), access: calendars,
                        onAdd: { [weak self] area in self?.addInWeek(on: Date(), area: area) },
                        onEdit: { [weak self] in self?.showEditor($0) },
                        onToggle: { [weak self] in self?.toggle($0) },
                        onDelete: { [weak self] in self?.remove($0, fromEditor: false) })
    }
    private func showLibrary() {
        if let editor { present(editor); return }
        if let library { present(library); return }
        let size = CGSize(width: 580, height: 490)
        let w = window(L("全部事项", "All Items"), size: size, minimum: .init(width: 470, height: 300), resizable: true)
        w.deletions = deletions
        styleSecondaryWindow(w)
        let host = NSHostingController(rootView: libraryView())
        host.sizingOptions = []
        w.contentViewController = host
        w.setContentSize(size)
        w.center()
        library = w
        sizeLibrary()
        libraryHost = host
        present(w)
    }
    private func updateWeekEdges(_ note: Notification) {
        guard let w = note.object as? NSWindow, w === weekWindow else { return }
        weekDecorations?.update()
    }
    func windowDidMove(_ notification: Notification) { updateWeekEdges(notification) }
    func windowDidResize(_ notification: Notification) { updateWeekEdges(notification) }
    func windowDidChangeScreen(_ notification: Notification) { updateWeekEdges(notification) }
    private func updateWeekVisibility(_ window: NSWindow) {
        let visible = window.isVisible && !window.isMiniaturized && window.occlusionState.contains(.visible)
        if weekSession.minimized != window.isMiniaturized { weekSession.minimized = window.isMiniaturized }
        guard weekSession.clockVisible != visible else { return }
        weekSession.clockVisible = visible
        if visible { weekHost?.rootView = makeWeek(calendars) }
    }
    func windowDidChangeOcclusionState(_ notification: Notification) {
        if let w = notification.object as? NSWindow, w === weekWindow { updateWeekVisibility(w) }
    }
    func windowDidDeminiaturize(_ notification: Notification) {
        windowDidChangeOcclusionState(notification)
        updateWeekEdges(notification)
    }
    func windowDidMiniaturize(_ notification: Notification) {
        windowDidChangeOcclusionState(notification)
        if let w = notification.object as? NSWindow, w === weekWindow {
            appearance.skins.week.stop(appearance.skins.music)
            weekDecorations?.remove()
        }
    }
    private func transitionWeek(_ sender: Any?, moving: Bool, full: Bool) {
        guard let w = sender as? NSWindow, w === weekWindow else { return }
        weekDecorations?.transition(moving, fullScreen: full)
    }
    func windowWillEnterFullScreen(_ notification: Notification) {
        transitionWeek(notification.object, moving: true, full: true)
    }
    func windowDidEnterFullScreen(_ notification: Notification) {
        transitionWeek(notification.object, moving: false, full: true)
    }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) {
        transitionWeek(window, moving: false, full: false)
    }
    func windowWillExitFullScreen(_ notification: Notification) {
        transitionWeek(notification.object, moving: true, full: true)
    }
    func windowDidExitFullScreen(_ notification: Notification) {
        transitionWeek(notification.object, moving: false, full: false)
    }
    func windowDidFailToExitFullScreen(_ window: NSWindow) {
        transitionWeek(window, moving: false, full: true)
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender !== submittingEditor && (sender !== weekWindow || weekSession.mayDiscard())
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Keep the normal run loop alive so the countdown, undo shortcuts and
        // EventKit callbacks run. Retry quit after the final callback, then
        // check again for any new edits before actually exiting.
        if !deletions.isEmpty {
            waitingToQuit = true
            return .terminateCancel
        }
        return publishing.isEmpty && weekSession.mayDiscard() ? .terminateNow : .terminateCancel
    }
    func windowWillClose(_ notification: Notification) {
        guard let w = notification.object as? NSWindow else { return }
        if w === editor { editor = nil }
        if w === weekWindow {
            weekDecorations?.remove()
            weekDecorations = nil
            appearance.skins.weekInFullScreen = false
            appearance.skins.week.stop(appearance.skins.music)
            // AppKit can retain a closed window. Detach its SwiftUI tree so it
            // stops observing future drafts and competing for keyboard focus.
            w.contentViewController = nil
            weekSession.clockVisible = false
            weekSession.minimized = false
            weekSession.clear()
            weekHost = nil
            weekWindow = nil
            browsedStart = nil
            redraw()
        }
        if w === aboutWindow { w.contentViewController = nil; aboutWindow = nil }
        if w === calendarWindow { w.contentViewController = nil; calendarWindow = nil }
        if w === library { w.contentViewController = nil; libraryHost = nil; library = nil }
    }

    // Provide standard macOS keyboard actions to the native title and search fields.
    private func configureEditing() {
        let main = NSMenu()
        let app = NSMenu()
        app.addItem(withTitle: Self.quitTitle, action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = NSMenu(title: L("编辑", "Edit"))
        for (title, selector, key) in [(L("撤销", "Undo"),"undo:","z"), (L("重做", "Redo"),"redo:","Z"), (L("剪切", "Cut"),"cut:","x"),
                                       (L("复制", "Copy"),"copy:","c"), (L("粘贴", "Paste"),"paste:","v"), (L("全选", "Select All"),"selectAll:","a"),
                                       (L("关闭窗口", "Close Window"),"performClose:","w")] {
            edit.addItem(withTitle: title, action: Selector(selector), keyEquivalent: key)
        }
        for submenu in [app, edit] {
            let item = NSMenuItem()
            main.addItem(item)
            item.submenu = submenu
        }
        NSApp.mainMenu = main
    }
    private static func statusIcon(_ resource: String) -> NSImage? {
        // AppKit loads the 1x and 2x representations together and tints the alpha mask.
        if let image = NSImage(named: NSImage.Name(resource)) {
            image.size = NSSize(width: 18, height: 18)
            image.isTemplate = true
            image.accessibilityDescription = title
            return image
        }
        return nil
    }
    private func configureStatus() {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.setAccessibilityLabel(Self.title)
        status.button?.target = self
        status.button?.action = #selector(statusClick)
        status.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }
    func changeLanguage(_ language: AppLanguage) {
        guard AppLanguage.current != language else { return }
        AppLanguage.select(language, defaults: defaults)
        configureEditing()
        status?.button?.setAccessibilityLabel(Self.title)
        weekWindow?.title = L("周历", "Week")
        calendarWindow?.title = L("便签与周历设置", "Notes & Week Settings")
        aboutWindow?.title = L("关于知更", "About Robin")
        (aboutWindow?.contentViewController as? NSHostingController<StudioAbout>)?.rootView = aboutView()
        editor?.title = editorTitle
        library?.title = L("全部事项", "All Items")
        weekDecorations?.updateLabels()
        // Rebuild presentation values only. Keep the editor, selection and undo queue alive.
        if let host = weekHost { host.rootView = makeWeek(calendars) }
        libraryHost?.rootView = libraryView()
        displayNote()
    }
    @objc private func selectMenuLanguage(_ sender: NSMenuItem) {
        guard let code = sender.representedObject as? String, let choice = AppLanguage(rawValue: code) else { return }
        changeLanguage(choice)
    }
    @objc private func statusClick() {
        if hidden && NSApp.currentEvent?.type != .rightMouseUp {
            hidden = false
            redraw()
            return
        }
        guard let button = status.button else { return }
        statusMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height+3), in: button)
    }
    private func aboutView() -> StudioAbout {
        StudioAbout(license: { [weak self] in self?.showLicense() })
    }
    private func showAbout() {
        if let aboutWindow { present(aboutWindow); return }
        let size = CGSize(width: 416, height: 462)
        let w = window(L("关于知更", "About Robin"), size: size, minimum: size, resizable: false)
        w.appearance = NSAppearance(named: .aqua)
        let host = NSHostingController(rootView: aboutView())
        host.sizingOptions = []
        w.contentViewController = host
        w.setContentSize(size)
        w.center()
        aboutWindow = w
        present(w)
    }
    private func showLicense() {
        let panel = NSAlert()
        panel.messageText = L("知更 · Robin 许可与版权", "Robin · License & Copyright")
        panel.informativeText = L("本程序采用 GNU GPL 第 3 版（仅此版本），允许按许可条款修改和再分发，不提供任何担保。",
                                   "You may modify and redistribute Robin under GNU GPL version 3 only. It comes without warranty.")
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 470, height: 315))
        scroll.hasVerticalScroller = true
        let content = NSTextView(frame: scroll.contentView.bounds)
        content.isEditable = false
        content.isVerticallyResizable = true
        content.autoresizingMask = [.width]
        content.textContainer?.widthTracksTextView = true
        content.textContainerInset = NSSize(width: 8, height: 8)
        content.font = .systemFont(ofSize: 12)
        content.string = ["NOTICE.md", "BRAND.md", "LICENSE"].compactMap { name -> String? in
            guard let file = Bundle.main.resourceURL?.appendingPathComponent(name) else { return nil }
            return try? String(contentsOf: file, encoding: .utf8)
        }.joined(separator: "\n\n")
        scroll.documentView = content
        panel.accessoryView = scroll
        panel.addButton(withTitle: L("完成", "Done"))
        panel.runModal()
    }

    func statusMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        func command(_ name: String, _ key: String, check: Bool = false) {
            let m = menu.addItem(withTitle: name, action: #selector(performMenu(_:)), keyEquivalent: "")
            m.target = self
            m.representedObject = key
            m.state = check ? .on : .off
        }
        command(hidden ? L("显示便签", "Show Notes") : L("隐藏便签", "Hide Notes"), "visibility")
        command(expanded ? L("收起为竖版 · 3 天", "Collapse to 3 Days") : L("展开为横版 · 7 天", "Expand to 7 Days"), "mode")
        menu.addItem(.separator())
        command(L("打开周历…", "Open Week…"), "week")
        command(L("添加事项或行程…", "Add Deadline or Event…"), "add")
        command(L("全部事项…", "All Items…"), "library")
        if let latest = deletions.pending.last {
            command(L("撤销删除「", "Undo Delete “") + String(latest.item.displayTitle.prefix(22)) + L("」", "”"), "undoDeletion")
            menu.items.last?.identifier = NSUserInterfaceItemIdentifier(latest.id.uuidString)
        } else if let lastChange, editor == nil, publishing.isEmpty, deletions.isEmpty {
            command(L("撤销上次", "Undo ") + lastChange.1.label, "undo")
        }
        menu.addItem(.separator())
        command(L("便签分栏…", "Note Columns…"), "columns")
        command(L("日期与节日…", "Dates & Holidays…"), "dateOptions")
        command(L("备份与恢复…", "Back Up & Restore…"), "backups")
        command(calendars.localOnly ? L("连接 Mac 日历…", "Connect Mac Calendars…") :
                    L("日历与保存位置…", "Calendars & Save Locations…"), "calendars")
        command(L("周历背景与便签外观…", "Week & Note Appearance…"), "appearance")
        let parent = menu.addItem(withTitle: "语言 / Language", action: nil, keyEquivalent: "")
        let choices = NSMenu(title: parent.title)
        for language in AppLanguage.allCases {
            let item = choices.addItem(withTitle: language.label, action: #selector(selectMenuLanguage(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = language.rawValue
            item.state = AppLanguage.current == language ? .on : .off
        }
        parent.submenu = choices
        if let pack = appearance.skins.selectedPack {
            command(pack.displayName, "toggleSkin", check: appearance.skins.enabled)
        }
        command(L("皮肤…", "Skins…"), "skinOptions")
        if appearance.skins.music.playing != nil { command(L("停止装饰音乐", "Stop Music"), "stopSkin") }
        if !calendars.localOnly {
            command(L("刷新日历", "Refresh Calendars"), "reload")
        }
        menu.addItem(.separator())
        command(L("始终置顶", "Keep on Top"), "pin", check: desktop.pinned)
        command(desktop.unlocked ? L("锁定位置", "Lock Position") : L("解锁位置", "Unlock Position"), "lock")
        command(L("还原默认位置", "Reset Position"), "reset")
        command(L("打开数据文件夹", "Open Data Folder"), "folder")
        menu.addItem(.separator())
        command(L("关于知更…", "About Robin…"), "about")
        command(L("许可与版权…", "License & Copyright…"), "license")
        command(Self.quitTitle, "quit")
        return menu
    }
    @objc private func performMenu(_ sender: NSMenuItem) {
        switch sender.representedObject as? String {
        case "visibility": hidden.toggle(); redraw()
        case "mode": handle(expanded ? .collapse : .expand)
        case "week": showWeek()
        case "add": handle(.add(Date()))
        case "library": handle(.library)
        case "columns": showCalendars(tab: .columns)
        case "dateOptions": showCalendars(tab: .dates)
        case "backups": showCalendars(tab: .backups)
        case "calendars": showCalendars()
        case "appearance": showCalendars(tab: .appearance)
        case "toggleSkin": appearance.skins.enabled.toggle()
        case "skinOptions": showCalendars(tab: .skins)
        case "stopSkin": appearance.skins.music.stop()
        case "reload": calendars.reload()
        case "undoDeletion":
            if let latest = deletions.pending.last, latest.id.uuidString == sender.identifier?.rawValue {
                deletions.undoLatest()
            }
        case "undo":
            if let lastChange, editor == nil, publishing.isEmpty, deletions.isEmpty {
                persist(lastChange.0, reason: nil)
            }
        case "pin": desktop.pinned.toggle(); hidden = false; redraw()
        case "lock": hidden = false; handle(.lock)
        case "reset": desktop.resetPositions(); handle(.collapse)
        case "folder": NSWorkspace.shared.open(store.fileURL.deletingLastPathComponent())
        case "about": showAbout()
        case "license": showLicense()
        case "quit": NSApp.terminate(nil)
        default: break
        }
    }
}

@MainActor
private final class SettingsSelection: ObservableObject {
    enum Tab { case columns, sources, appearance, skins, dates, backups }
    @Published var tab = Tab.columns
}

private struct MemoSettings: View {
    @ObservedObject var selection: SettingsSelection
    @ObservedObject var access: CalendarAccess
    let defaults: UserDefaults
    let store: DeadlineStore
    let refresh: () -> Void
    let restore: (LocalBackup.Plan, Bool, Bool) throws -> Void
    let appearance: MemoAppearance
    let selectLanguage: (AppLanguage) -> Void
    var body: some View {
        VStack(spacing: 0) {
            Picker(L("设置", "Settings"), selection: $selection.tab) {
                Text(L("分栏", "Columns")).tag(SettingsSelection.Tab.columns)
                Text(L("日历", "Calendars")).tag(SettingsSelection.Tab.sources)
                Text(L("日期", "Dates")).tag(SettingsSelection.Tab.dates)
                Text(L("外观", "Look")).tag(SettingsSelection.Tab.appearance)
                Text(L("皮肤", "Skins")).tag(SettingsSelection.Tab.skins)
                Text(L("备份", "Backup")).tag(SettingsSelection.Tab.backups)
            }.labelsHidden().pickerStyle(.segmented).frame(width: 458).padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 14)
            .overlay(alignment: .trailing) {
                Menu {
                    ForEach(AppLanguage.allCases, id: \.self) { language in
                        Button { selectLanguage(language) } label: {
                            if AppLanguage.current == language { Label(language.label, systemImage: "checkmark") }
                            else { Text(language.label) }
                        }
                    }
                } label: {
                    Label(AppLanguage.isEnglish ? "English" : "中文", systemImage: "globe")
                }
                .menuStyle(.borderlessButton).fixedSize().padding(.trailing, 14)
                .help("语言 / Language").accessibilityLabel("语言 / Language")
            }
            Divider()
            switch selection.tab {
            case .appearance: ScrollView { AppearancePane(appearance: appearance).padding(.bottom, 10) }
            case .columns:
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ColumnSettings(defaults: defaults)
                        Divider().padding(.horizontal, 20)
                        RuleSettings(defaults: defaults, refresh: refresh)
                        Divider().padding(.horizontal, 20)
                        VStack(alignment: .leading, spacing: 8) {
                            Text(L("在日历设置中，可以分别选择两栏新事项的保存位置。默认仅存本机。",
                                   "Choose where to save new items in each column under Calendars. Both start on this Mac."))
                                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            Button { selection.tab = .sources } label: {
                                Label(L("日历与保存位置", "Calendars & Save Locations"), systemImage: "calendar")
                            }
                        }.padding(20)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            case .dates: ScrollView { DateSettings(defaults: defaults, refresh: refresh) }
            case .backups: ScrollView { BackupSettings(store: store, restore: restore) }
            case .sources: ScrollView { CalendarPreferences(access: access) }
            case .skins: SkinPane(settings: appearance.skins)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(WeekInk.base)
        .modifier(SkinFrame(settings: appearance.skins, surface: .window))
        .environment(\.colorScheme, .dark)
        .environment(\.locale, AppLanguage.locale)
    }
}
