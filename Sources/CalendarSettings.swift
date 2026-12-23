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
            Text(L("该日历已不可写。请刷新后重新选择，或选择仅存本机。",
                   "That calendar is no longer writable. Refresh and choose again, or select On This Mac."))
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
                note(L("知更不会同步或更改日历。已选的保存位置仍保留。要在这些栏中新建事项，请重新连接或选择仅存本机。",
                       "Robin won’t sync or change calendars while disconnected. Your save locations are unchanged. To add items in a column that uses a calendar, reconnect or select On This Mac."))
                destinations
            } else {
                Label(L("仅用知更", "Robin Only"), systemImage: "internaldrive")
                    .font(.system(size: 17, weight: .semibold))
                note(L("新事项只保存在这台 Mac 上，无需日历权限，也不会同步到其他设备。",
                       "New items stay on this Mac. Robin doesn’t need calendar access and won’t sync them to other devices."))
            }
            Divider().padding(.vertical, 4)
            Label(L("Mac 日历", "Mac Calendars"), systemImage: "calendar").font(.headline)
            note(L("连接需要 macOS 日历的“完全访问”权限。你可以勾选要显示的日历，并为每一栏选择新事项的保存位置。连接或断开都不会迁移已有事项。",
                   "Connecting requires Full Access to calendars in macOS. Choose which calendars to show and where to save new items in each column. Connecting or disconnecting won’t move existing items."))
            Button(L("连接 Mac 日历", "Connect Mac Calendars")) { access.connect() }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("calendars.connect")
            Divider().padding(.vertical, 4)
            accountHelp
        }
    }

    private var accountHelp: some View {
        VStack(alignment: .leading, spacing: 8) {
            note(L("使用 iCloud 或 Google 日历前，请在这台 Mac 上添加账户并开启日历。跨设备同步由相应账户完成。",
                   "To use iCloud or Google Calendar, add the account to this Mac and turn on Calendars. The account handles syncing across devices."))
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
            note(access.statusText)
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
                note(L("没有可写日历。可选择仅存本机，或在 Mac 上添加可写日历后刷新。",
                       "No writable calendars are available. Select On This Mac, or add a writable calendar on this Mac and refresh."))
            } else if authorized {
                note(L("两栏可选同一个日历。更改保存位置或断开连接都不会移动已有事项。",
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
            if missing && authorized && !access.isRefreshing {
                Label(L("原日历不可写，请恢复访问或重选保存位置。", "Can’t write to this calendar. Restore access or choose another location."),
                      systemImage: "exclamationmark.triangle")
                    .foregroundStyle(WeekInk.orange).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
        }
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
            note(L("勾选要读入的日历。知更中创建的事项始终保留，保存位置不变。手动分栏优先，其次按标题分类，未匹配时使用右侧的默认栏。",
                   "Choose which events to import. Items created in Robin stay visible. Save locations are unchanged. Manual choices take priority, then title rules, then the default on the right."))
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
