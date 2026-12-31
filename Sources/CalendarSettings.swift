// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import EventKit
import SwiftUI

struct CalendarPreferences: View {
    @ObservedObject var access: CalendarAccess
    @Environment(\.colorScheme) private var scheme
    @State private var routeRejected = false

    private typealias Destination = CalendarAccess.SaveDestination
    private var authorized: Bool { !access.localOnly && access.permission == .fullAccess }
    private var localName: String { L("仅存本机", "On This Mac") }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            if access.localOnly {
                introduction
            } else {
                connection
                Divider()
                if !access.requesting {
                    destinations
                    if authorized {
                        Divider()
                        sources
                        Divider()
                        dayCheck
                        Divider()
                        accountHelp
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .alert(L("无法更改保存位置", "Couldn’t change the save location"), isPresented: $routeRejected) {
            Button(L("知道了", "OK"), role: .cancel) {}
        } message: {
            Text(L("这个日历已无法保存新事项。请点「刷新」后重选，或选「仅存本机」。",
                   "You can no longer save here. Click Refresh and try again, or choose On This Mac."))
        }
    }

    private func note(_ text: String) -> some View {
        Text(verbatim: text).font(.callout).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    // Opening the pane never requests access. The connection itself is opt-in.
    private var introduction: some View {
        VStack(alignment: .leading, spacing: 12) {
            if ItemArea.allCases.contains(where: { access.route(for: $0) != .local }) {
                Label(L("Mac 日历未连接", "Mac Calendars Disconnected"), systemImage: "calendar")
                    .font(.system(size: 17, weight: .semibold))
                note(L("已保留两栏的保存位置。要在使用日历的栏里添加事项，请重新连接或选「仅存本机」。",
                       "Your save locations are unchanged. To add items to a column that uses a calendar, reconnect or choose On This Mac."))
                destinations
            } else {
                Label(L("仅用知更", "Robin Only"), systemImage: "internaldrive")
                    .font(.system(size: 17, weight: .semibold))
                note(L("两栏都只存到这台 Mac，无需授权，也不会同步到其他设备。",
                       "Items stay on this Mac without syncing. Neither column needs calendar access."))
            }
            Divider().padding(.vertical, 4)
            Label(L("Mac 日历", "Mac Calendars"), systemImage: "calendar").font(.headline)
            note(L("连接需要日历的「完全访问」权限。已有事项不会移动。\n连接后，你可以勾选想看的日历，为两栏分别选择保存位置。",
                   "Connecting requires Full Access and won’t move existing items.\nChoose calendars to show and a save location for each column."))
            Button(L("连接 Mac 日历", "Connect Mac Calendars")) { access.connect() }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("calendars.connect")
            Divider().padding(.vertical, 4)
            accountHelp
        }
    }

    private var accountHelp: some View {
        VStack(alignment: .leading, spacing: 8) {
            note(L("想用 iCloud 或 Google？先在这台 Mac 上添加账户并打开「日历」。同步由账户负责。",
                   "For iCloud or Google, add the account to this Mac and turn on Calendars. The account handles syncing."))
            Button(L("互联网账户…", "Internet Accounts…")) {
                openSettings("com.apple.Internet-Accounts-Settings.extension")
            }
            .accessibilityIdentifier("calendars.accounts")
        }
    }

    private func openSettings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:" + pane) { NSWorkspace.shared.open(url) }
    }

    private var connection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Label(L("Mac 日历", "Mac Calendars"), systemImage: "calendar")
                    .font(.system(size: 17, weight: .semibold))
                Spacer()
                if access.requesting || access.isRefreshing {
                    ProgressView().controlSize(.small).accessibilityLabel(access.statusText)
                }
                Button(L("刷新", "Refresh")) { access.reload() }
                    .disabled(access.requesting || access.isRefreshing)
                    .accessibilityIdentifier("calendars.refresh")
                Button(L("断开连接", "Disconnect")) { access.disconnect() }
                    .accessibilityIdentifier("calendars.disconnect")
                    .help(L("停止日历读写。保留原来的保存位置。", "Stop calendar access and keep your save locations."))
            }
            HStack(spacing: 8) {
                Circle().fill(authorized ? Color.green : Color.orange).frame(width: 7, height: 7)
                note(access.statusText)
                Spacer(minLength: 0)
                if let read = access.lastRead, authorized {
                    let stamp = read.formatted(date: .abbreviated, time: .shortened)
                    Text(verbatim: L("上次读取 ", "Last read ") + stamp)
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .help(L("显示上次从 Mac 日历读取的时间。其他设备的同步进度由账户提供方管理。",
                                "Shows when Robin last read Mac Calendar. Your account provider handles sync with other devices."))
                        .accessibilityIdentifier("calendars.lastRead")
                }
            }
            if authorized {
                let accounts = Set(access.choices.map(\.account).filter { !$0.isEmpty }).sorted()
                if !accounts.isEmpty {
                    note(L("可用账户  ", "Available accounts  ") + accounts.joined(separator: " · "))
                }
                if let issue = access.lastWriteIssue {
                    Label(CalendarWriteError.localizedIssue(issue), systemImage: "exclamationmark.triangle")
                        .font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
            }
            if !authorized && !access.requesting {
                note(L("请允许知更完全访问日历，然后刷新。原日历不可用时，知更会保留草稿，不会自动改存本机。",
                       "Allow Robin full calendar access, then refresh. If the original calendar is unavailable, your draft stays open and won’t be copied to this Mac."))
                if access.permission == .denied || access.permission == .restricted {
                    Button(L("打开日历隐私设置", "Open Calendar Privacy Settings")) {
                        openSettings("com.apple.preference.security?Privacy_Calendars")
                    }
                    .accessibilityIdentifier("calendars.privacy")
                } else {
                    Button(L("重新请求访问", "Request Access Again")) { access.request() }
                        .accessibilityIdentifier("calendars.request")
                }
            }
        }
    }

    private var destinations: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(L("新事项保存位置", "Where to Save New Items"), systemImage: "tray.and.arrow.down")
                .font(.headline)
            ForEach(ItemArea.allCases, id: \.self) { area in
                destinationRow(area)
            }
            if authorized && !access.isRefreshing && access.targets.isEmpty {
                note(L("没有可保存新事项的日历。请选「仅存本机」，或添加可编辑的日历后点「刷新」。",
                       "Choose On This Mac, or add a calendar you can edit and click Refresh."))
            } else if authorized {
                note(L("两栏可以选同一个日历。更改保存位置或断开连接都不会移动已有事项。",
                       "Both columns can use the same calendar. Changing a save location or disconnecting won’t move existing items."))
            }
        }
    }

    private func destinationRow(_ area: ItemArea) -> some View {
        let route = access.route(for: area)
        let targets = authorized ? access.targets : []
        let name: String
        let missing: Bool
        switch route {
        case .local:
            name = localName
            missing = false
        case .calendar(let id):
            name = access.label(for: id)
            missing = !targets.contains { $0.id == id }
        case .unavailable:
            name = L("原日历不可用", "Original calendar unavailable")
            missing = true
        }
        let label = L("「\(area.displayName)」新事项保存位置", "Save new items in \(area.displayName) to")
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                HStack(spacing: 7) {
                    dot(area)
                    Text(verbatim: area.displayName).fontWeight(.medium).lineLimit(1)
                        .foregroundStyle(WeekInk.areaColor(area, scheme: scheme))
                }.frame(width: 152, alignment: .leading).help(area.displayName)
                Picker(label, selection: Binding(get: { access.route(for: area) }, set: { destination in
                    if !access.setRoute(destination, for: area) { routeRejected = true }
                })) {
                    Text(localName).tag(Destination.local)
                    // Retain the actual saved selection when access or write
                    // privileges change. Never default to the first option.
                    if missing { Text(verbatim: name).tag(route).disabled(true) }
                    ForEach(targets) { target in
                        Text(verbatim: access.label(for: target.id)).tag(Destination.calendar(target.id))
                    }
                }
                .labelsHidden().pickerStyle(.menu).lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity).help(name)
                .accessibilityIdentifier("calendars.route.\(area.columnID)")
                .accessibilityLabel(label).accessibilityValue(name)
            }
            if case .calendar(let id) = route, access.isHiddenTarget(id) {
                HStack(spacing: 8) {
                    Label(L("此日历已隐藏，仍可保存新事项。", "This calendar is hidden. New items will still be saved here."),
                          systemImage: "eye.slash")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Button(L("显示", "Show")) { access.setSelected(access.selected.union([id])) }
                        .buttonStyle(.link).accessibilityIdentifier("calendars.reveal.\(area.columnID)")
                }
            }
            if missing && authorized && !access.isRefreshing {
                Label(L("原日历不可写，请恢复访问或重选保存位置。", "Can’t write to this calendar. Restore access or choose another location."),
                      systemImage: "exclamationmark.triangle")
                    .foregroundStyle(WeekInk.orange).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var dayCheck: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(L("旧版全天事项", "Older all-day items"), systemImage: "calendar.badge.clock")
                    .font(.headline)
                Spacer()
                if access.dayCheckBusy { ProgressView().controlSize(.small) }
                Button(L("只读检查", "Check dates")) { access.scanOlderAllDayItems() }
                    .disabled(access.dayCheckBusy || access.isRefreshing || access.selected.isEmpty)
                    .accessibilityIdentifier("calendars.checkDays")
            }
            note(L("旧版创建的全天事项可能多占一天。只检查已勾选的可写日历里与知更关联的记录。请保留有意延长的日程。", "Earlier versions could add a day to an all-day event. Check only Robin-linked items in writable calendars shown above. Keep any intentional extensions."))
            if let message = access.dayCheckNote { note(message) }
            ForEach(access.dayCandidates) { candidate in
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: candidate.item.displayTitle).fontWeight(.medium).lineLimit(2)
                        note(access.label(for: candidate.observed.calendarID))
                        note(dateChange(candidate))
                    }
                    Spacer()
                    Button(L("核对…", "Review…")) { review(candidate) }
                        .disabled(access.dayCheckBusy)
                }.padding(10).background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    private func dateChange(_ candidate: AllDayCandidate) -> String {
        guard let saved = candidate.item.calendarLink else { return "" }
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = AppLanguage.locale
        f.setLocalizedDateFormatFromTemplate("yMMMd")
        let first = f.string(from: saved.lastStart)
        let current = f.string(from: candidate.observed.lastEnd.addingTimeInterval(-1))
        let intended = f.string(from: saved.lastEnd.addingTimeInterval(-1))
        let proposed = first == intended ? first : first + " – " + intended
        return L("当前 \(first) – \(current)\n原计划 \(proposed)", "Current \(first) – \(current)\nOriginally \(proposed)")
    }

    private func review(_ candidate: AllDayCandidate) {
        let alert = NSAlert()
        alert.messageText = L("从原日历移除多出的一天？", "Remove the extra day from the original calendar?")
        let annual = candidate.item.special != nil
        let scope = annual
            ? L("将缩短整个年度系列，含过往日期。", "This shortens the entire yearly series, including past dates.")
            : L("仅缩短这一条日程。", "This shortens only this event.")
        alert.informativeText = [candidate.item.displayTitle, access.label(for: candidate.observed.calendarID),
                                 dateChange(candidate), scope, L("如有意延长，请取消。", "Cancel if you meant to extend this event.")].joined(separator: "\n")
        alert.addButton(withTitle: L("取消", "Cancel"))
        alert.addButton(withTitle: annual ? L("缩短年度系列", "Shorten Yearly Series") : L("缩短一天", "Shorten by One Day")).hasDestructiveAction = true
        alert.window.level = .modalPanel
        if alert.runModal() == .alertSecondButtonReturn { access.confirmDayRepair(candidate) }
    }

    private func dot(_ area: ItemArea) -> some View {
        Circle().fill(WeekInk.areaColor(area, scheme: scheme)).frame(width: 8, height: 8)
            .accessibilityHidden(true)
    }

    private var sources: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(L("显示哪些日历", "Calendars to Show"), systemImage: "eye").font(.headline)
                Spacer()
                Button(L("取消全选", "Deselect All")) { access.setSelected([]) }
                    .disabled(access.selected.isEmpty)
                    .accessibilityIdentifier("calendars.deselect")
            }
            note(L("勾选想看的日历，在右侧选默认栏。\n取消勾选不影响保存位置，你在知更里创建的事项仍会显示。",
                   "Check a calendar to show it. Choose its default column on the right.\nUnchecking it keeps your Robin items visible and leaves save locations unchanged."))
            if !access.choices.isEmpty {
                VStack(spacing: 9) {
                    ForEach(access.choices) { choice in
                        sourceRow(choice)
                    }
                }
                .padding(12).background(.black.opacity(0.13), in: RoundedRectangle(cornerRadius: 12))
            }
            Toggle(L("显示他人发来的邀请", "Show invitations from others"),
                   isOn: Binding(get: { !access.onlyMine }, set: { access.setOnlyMine(!$0) }))
                .toggleStyle(.checkbox)
                .accessibilityIdentifier("calendars.invitations")
        }
    }

    private func sourceRow(_ choice: CalendarChoice) -> some View {
        let name = access.label(for: choice.id)
        let area = choice.birthdaySource ? ItemArea.life : access.area(for: choice)
        let label = L("「\(name)」的默认栏", "Default column for \(name)")
        return HStack(spacing: 8) {
            Toggle(isOn: Binding(get: { access.selected.contains(choice.id) }, set: { show in
                var selected = access.selected
                if show { selected.insert(choice.id) } else { selected.remove(choice.id) }
                access.setSelected(selected)
            })) {
                Text(verbatim: name).lineLimit(1).truncationMode(.middle)
            }
            .toggleStyle(.checkbox).frame(maxWidth: .infinity, alignment: .leading).help(name)
            .accessibilityIdentifier("calendars.show.\(choice.id)")
            .accessibilityLabel(L("显示「\(name)」", "Show \(name)"))
            if !choice.canWrite {
                Label(L("只读", "Read-only"), systemImage: "lock.fill")
                    .font(.caption).foregroundStyle(.secondary).fixedSize()
            }
            dot(area)
            Picker(label, selection: Binding(get: { choice.birthdaySource ? .life : access.area(for: choice) },
                                             set: { access.setArea($0, for: choice) })) {
                ForEach(ItemArea.allCases, id: \.self) { column in
                    Text(verbatim: column.displayName).tag(column)
                }
            }
            .labelsHidden().pickerStyle(.menu).lineLimit(1).truncationMode(.tail).frame(width: 140)
            .disabled(choice.birthdaySource)
            .help(choice.birthdaySource
                  ? L("生日固定在「\(area.displayName)」栏", "Birthdays always appear in \(area.displayName)")
                  : label + " · " + area.displayName)
            .accessibilityIdentifier("calendars.column.\(choice.id)")
            .accessibilityLabel(label).accessibilityValue(area.displayName)
        }
    }
}
