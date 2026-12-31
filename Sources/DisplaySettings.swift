// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UniformTypeIdentifiers

struct DateSettings: View {
    let defaults: UserDefaults
    let refresh: () -> Void
    @State private var dates = DateOptions.current
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Label(L("日期与节日", "Dates & Holidays"), systemImage: "calendar.badge.clock")
                .font(.system(size: 17, weight: .semibold))
            Text(L("这些标注只在知更中显示，不会向日历写入事项。节气日期按北京时间计算。",
                   "Labels stay in Robin and never create calendar events. Solar terms follow Beijing dates, regardless of the interface language."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    option(L("农历日期", "Lunar dates"), "moon.stars", $dates.lunar)
                    option(L("传统节日", "Traditional festivals"), "sparkles", $dates.festivals)
                    option(L("二十四节气", "24 solar terms"), "leaf", $dates.terms)
                    Divider()
                    option(L("中国大陆法定节假日", "Mainland China public holidays"), "flag", $dates.holidays)
                    option(L("放假与调休补班标记", "Days off & make-up workdays"), "calendar.badge.checkmark", $dates.shifts)
                }.padding(8)
            }
            Text(L("显示位置", "Show in")).font(.headline)
            HStack(spacing: 23) {
                Toggle(L("桌面便签", "Notes"), isOn: $dates.note)
                Toggle(L("周历", "Week"), isOn: $dates.week)
                Toggle(L("侧边月历", "Mini calendar"), isOn: $dates.month)
            }.toggleStyle(.checkbox)
            Divider()
            HStack {
                Text(L("调休表覆盖 2025–2027 年。工作日重复按周一至周五计算。",
                       "Make-up days cover 2025–2027. Weekday repeats run Monday to Friday."))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(L("恢复默认", "Reset")) { dates = DateOptions() }.disabled(dates == DateOptions())
            }
        }.padding(20)
        .onChange(of: dates) { _, updated in updated.save(defaults); refresh() }
    }
    private func option(_ name: String, _ icon: String, _ value: Binding<Bool>) -> some View {
        HStack {
            Label(name, systemImage: icon)
            Spacer()
            Toggle(name, isOn: value).toggleStyle(.switch).labelsHidden().controlSize(.small)
        }
    }
}

struct RuleSettings: View {
    let defaults: UserDefaults
    let refresh: () -> Void
    @State private var first = ColumnRules.current.first.joined(separator: ", ")
    @State private var second = ColumnRules.current.second.joined(separator: ", ")
    @State private var saved = ColumnRules.current
    private var proposed: ColumnRules {
        .init(first: ColumnRules.split(first), second: ColumnRules.split(second))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(L("自动分栏关键词", "Automatic column rules"), systemImage: "text.magnifyingglass").font(.headline)
            Text(L("用逗号分隔。手动分栏优先，其次匹配最长的自定义关键词，再使用内置规则和来源。不会移动已保存的日历事项。",
                   "Separate keywords with commas. Manual choices win, then the longest matching keyword, built-in rules and the source. Saved events stay in their calendars."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            field(.work, $first, L("论文，投稿，审稿", "Paper, review, seminar"))
            field(.life, $second, L("聚餐，健身，旅行", "Dinner, gym, travel"))
            HStack {
                if let issue = proposed.issue {
                    Text(issue).font(.callout).foregroundStyle(.orange)
                } else {
                    Text(proposed == saved ? L("已保存", "Saved") : L("尚未应用", "Not applied")).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button(L("清空", "Clear")) { first = ""; second = "" }
                    .disabled(first.isEmpty && second.isEmpty)
                Button(L("应用规则", "Apply Rules")) {
                    let applied = proposed
                    applied.save(defaults)
                    saved = applied
                    first = applied.first.joined(separator: ", ")
                    second = applied.second.joined(separator: ", ")
                    refresh()
                }.disabled(proposed == saved || proposed.issue != nil).accessibilityIdentifier("rules.save")
            }
        }.padding(20)
    }
    private func field(_ area: ItemArea, _ text: Binding<String>, _ prompt: String) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: area.displayName).foregroundStyle(WeekInk.areaColor(area)).fontWeight(.medium)
                .lineLimit(1).frame(width: 74, alignment: .leading).help(area.displayName)
            TextField(prompt, text: text, axis: .vertical).lineLimit(1...4).textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("rules." + area.columnID)
        }
    }
}

struct BackupSettings: View {
    let store: DeadlineStore
    let restore: (LocalBackup.Plan, Bool, Bool) throws -> Void
    @State private var plan: LocalBackup.Plan?
    @State private var input: URL?
    @State private var lastFile: URL?
    @State private var replace = false
    @State private var applySettings = true
    @State private var confirming = false
    @State private var message: String?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Label(L("本机备份与恢复", "Back up & restore"), systemImage: "externaldrive.badge.timemachine")
                .font(.system(size: 17, weight: .semibold))
            Text(L("备份仅存本机的事项、重复规则、单次修改、完成状态、分栏与日期偏好。不会复制外部日历、账户或皮肤。",
                   "Includes local-only items, repeat rules, exceptions, completion, columns and date preferences. External calendars, accounts and skins stay separate."))
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button { backup() } label: {
                    Label(L("立即备份", "Back Up Now"), systemImage: "arrow.down.doc")
                }.buttonStyle(.borderedProminent).accessibilityIdentifier("backup.save")
                Button { choose() } label: {
                    Label(L("选择备份…", "Choose Backup…"), systemImage: "folder")
                }.accessibilityIdentifier("backup.choose")
                Spacer()
                if let file = lastFile {
                    Button(L("在访达中查看", "Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                }
            }
            if let message { Label(message, systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
            if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            if let plan {
                Divider()
                HStack {
                    Text(L("恢复预览", "Restore preview")).font(.headline)
                    Spacer()
                    Text(verbatim: input?.lastPathComponent ?? "").lineLimit(1).truncationMode(.middle)
                }
                let stats = L("新增 \(plan.added)   ·   更新 \(plan.changed)   ·   相同 \(plan.unchanged)   ·   跳过日历记录 \(plan.ignored)",
                              "\(plan.added) new   ·   \(plan.changed) changed   ·   \(plan.unchanged) identical   ·   \(plan.ignored) linked items skipped")
                Text(stats).monospacedDigit().foregroundStyle(.secondary)
                if !plan.items.isEmpty {
                    Text(verbatim: plan.items.prefix(4).map(\.displayTitle).joined(separator: "  ·  "))
                        .lineLimit(2).font(.callout)
                }
                if plan.preferences != nil {
                    Toggle(L("同时恢复分栏、关键词和日期偏好", "Restore columns, keyword rules and date preferences"), isOn: $applySettings)
                }
                if plan.missing > 0 {
                    Toggle(L("移除本机独有的 \(plan.missing) 条事项", "Remove \(plan.missing) local items missing from this backup"), isOn: $replace)
                }
                Text(L("同一标识以备份为准。恢复前自动备份当前数据。关联日历的事项保持不变。",
                       "Backup versions win for matching IDs. Robin saves a safety copy first. Linked events stay unchanged."))
                    .font(.callout).foregroundStyle(.secondary)
                HStack {
                    Button(L("取消", "Cancel")) { self.plan = nil; input = nil }
                    Spacer()
                    Button(L("恢复…", "Restore…")) { confirming = true }
                        .disabled(!replace && plan.changed + plan.added == 0 && (!applySettings || plan.preferences == nil))
                }
            }
            Divider()
            Text(L("可选择知更备份或 1.0.0 的 deadlines.json 文件。备份未加密，可能包含私人安排和会议链接。请妥善保管。",
                   "Choose a Robin backup or a 1.0.0 deadlines.json file. Backups are unencrypted and may include private notes and meeting links. Keep them safe."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.padding(20)
        .alert(L("确认恢复本机数据？", "Restore local data?"), isPresented: $confirming) {
            Button(L("取消", "Cancel"), role: .cancel) {}
            Button(L("确认恢复", "Restore"), role: .destructive) { apply() }
        } message: {
            let removed = replace ? plan?.missing ?? 0 : 0
            Text(L("将新增 \(plan?.added ?? 0) 条，更新 \(plan?.changed ?? 0) 条，移除 \(removed) 条。此操作不写入外部日历。",
                   "Add \(plan?.added ?? 0), update \(plan?.changed ?? 0), remove \(removed). This does not write to external calendars."))
        }
    }
    private func backup() {
        error = nil
        message = nil
        do {
            lastFile = try LocalBackup.write(store)
            message = L("已保存本机备份", "Local backup saved")
        } catch { self.error = error.localizedDescription }
    }
    private func choose() {
        let panel = NSOpenPanel()
        panel.directoryURL = store.fileURL.deletingLastPathComponent().appendingPathComponent("Backups")
        panel.allowedContentTypes = [.json]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let file = panel.url else { return }
        error = nil
        message = nil
        plan = nil
        replace = false
        do {
            let meta = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard meta.isRegularFile == true, let size = meta.fileSize, size <= 64*1024*1024 else { throw LocalBackup.Issue.invalid }
            plan = try LocalBackup.preview(Data(contentsOf: file), against: store.items)
            input = file
            applySettings = plan?.preferences != nil
        } catch { self.error = error.localizedDescription }
    }
    private func apply() {
        guard let plan else { return }
        do {
            try restore(plan, replace, applySettings)
            self.plan = nil
            self.error = nil
            message = L("已恢复，原数据已另存为恢复前备份。", "Restored. A pre-restore backup was saved.")
            lastFile = store.fileURL.deletingLastPathComponent().appendingPathComponent("Backups")
        } catch { self.error = error.localizedDescription }
    }
}
