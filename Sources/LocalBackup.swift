// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Portable, local-only backups. No calendar routes, permissions or external
/// event snapshots are imported. The local DB remains the source of truth.
struct LocalBackup {
    struct Style: Codable, Equatable {
        var name: String?
        var color: String
    }
    struct Preferences: Codable, Equatable {
        var work: Style
        var life: Style
        var rules: ColumnRules
        var dates: DateOptions
        @MainActor static func capture() -> Self {
            func style(_ area: ItemArea) -> Style {
                Style(name: ColumnPreferences.name(for: area), color: ColumnPreferences.color(for: area).rawValue)
            }
            return Self(work: style(.work), life: style(.life), rules: ColumnRules.current, dates: DateOptions.current)
        }
        @MainActor func apply(_ defaults: UserDefaults) {
            for (area, style) in [(ItemArea.work, work), (.life, life)] {
                ColumnPreferences.setName(style.name ?? "", for: area, defaults: defaults)
                if let color = ColumnColor(rawValue: style.color) {
                    ColumnPreferences.setColor(color, for: area, defaults: defaults)
                }
            }
            rules.save(defaults)
            dates.save(defaults)
        }
    }
    private struct File: Codable {
        let format: String?
        let version: Int
        let created: Date?
        let preferences: Preferences?
        let items: [DeadlineItem]
    }
    enum Issue: LocalizedError {
        case invalid, empty, changed, conflict
        var errorDescription: String? {
            switch self {
            case .invalid: return L("文件损坏、版本不兼容或包含无效记录。未更改本机数据。", "Invalid backup, unsupported version or damaged records. Nothing was changed.")
            case .empty: return L("文件不含可恢复的本机事项或设置。", "No local items or preferences to restore.")
            case .changed: return L("预览后数据已变化，请重新选择备份。", "Data changed after the preview. Select the file again.")
            case .conflict: return L("备份与已关联日历的事项标识冲突，未覆盖任何记录。", "An ID conflicts with a linked event. No data was overwritten.")
            }
        }
    }

    struct Plan {
        let created: Date?
        let preferences: Preferences?
        let items: [DeadlineItem]
        let added, changed, unchanged, missing, ignored: Int
        fileprivate let before: [DeadlineItem]
        /// Existing external links and their local annotations are preserved.
        func result(current: [DeadlineItem], replace: Bool) throws -> [DeadlineItem] {
            guard current == before else { throw Issue.changed }
            let ids = Set(items.map(\.id))
            let kept = current.filter { !$0.isLocal || (!replace && !ids.contains($0.id)) }
            let result = kept + items
            try DeadlineStore.checkIDs(result)
            return result
        }
    }
    static let format = "Robin-Local-Backup"
    static func encode(_ items: [DeadlineItem], preferences: Preferences, now: Date = Date()) throws -> Data {
        let local = items.filter(\.isLocal)
        try DeadlineStore.checkIDs(local)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(File(format: format, version: 1, created: now, preferences: preferences, items: local))
        _ = try preview(data, against: items)
        return data
    }

    static func preview(_ data: Data, against current: [DeadlineItem]) throws -> Plan {
        guard data.count <= 64 * 1024 * 1024, let file = try? JSONDecoder().decode(File.self, from: data),
              file.items.count <= 100_000 else { throw Issue.invalid }
        if let tag = file.format {
            guard tag == format, file.version == 1, file.created != nil, let p = file.preferences,
                  p.rules.issue == nil, [p.work, p.life].allSatisfy({
                      ($0.name?.count ?? 0) <= 256 && ColumnColor(rawValue: $0.color) != nil
                  }), file.items.allSatisfy(\.isLocal) else { throw Issue.invalid }
        } else {
            // Manual backups made with 1.0.0 are plain deadlines.json files.
            guard (1...2).contains(file.version), file.preferences == nil, file.created == nil else { throw Issue.invalid }
        }
        // Check the whole input before discarding external records. A local
        // row sharing an ID with a linked row is not a safe restore source.
        guard Set(file.items.map(\.id)).count == file.items.count else { throw Issue.invalid }
        let local = file.items.filter(\.isLocal)
        guard !local.isEmpty || file.preferences != nil else { throw Issue.empty }
        for row in local {
            let dates = [row.due, row.end, row.completedAt, row.repeatRule?.until].compactMap { $0 }
            guard row.lunarLinks == nil, row.importedSeries == nil, row.title.count <= 16384,
                  !row.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  row.allDay != true || row.end != nil,
                  dates.allSatisfy({ (-62135596800...253402300799).contains($0.timeIntervalSince1970) }) else { throw Issue.invalid }
        }
        try DeadlineStore.checkIDs(local)
        try DeadlineStore.checkIDs(current)
        let existing = Dictionary(uniqueKeysWithValues: current.map { ($0.id, $0) })
        let ids = Set(local.map(\.id))
        guard !current.contains(where: { !$0.isLocal && ids.contains($0.id) }) else { throw Issue.conflict }
        let added = local.filter { existing[$0.id] == nil }.count
        let unchanged = local.filter { existing[$0.id] == $0 }.count
        return Plan(created: file.created, preferences: file.preferences, items: local, added: added,
                    changed: local.count - added - unchanged, unchanged: unchanged,
                    missing: current.filter { $0.isLocal && !ids.contains($0.id) }.count,
                    ignored: file.items.count - local.count, before: current)
    }

    @MainActor static func write(_ store: DeadlineStore, automatic: Bool = false) throws -> URL {
        try store.verifyCurrentSnapshot()
        let data = try encode(store.items, preferences: .capture())
        let folder = store.fileURL.deletingLastPathComponent().appendingPathComponent("Backups", isDirectory: true)
        let manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let values = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else { throw Issue.invalid }
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let name = (automatic ? "Before-Restore-" : "Robin-") + stamp.string(from: Date()) + "-" + UUID().uuidString.prefix(6)
        let path = folder.appendingPathComponent(String(name)).appendingPathExtension("json")
        try data.write(to: path, options: .withoutOverwriting)
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path.path)
        guard try Data(contentsOf: path) == data else { throw Issue.invalid }
        return path
    }
}
