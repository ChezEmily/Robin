// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Local presentation rules only. Never change an event's title, date, recurrence or sync draft.
struct EventClassification {
    let suggestedArea: ItemArea?
    let anniversary: Bool
    let deadlineHint: Bool

    // SwiftUI reads a row many times per frame. Keep a bounded memory-only cache.
    private final class Result: NSObject {
        let value: EventClassification
        init(_ value: EventClassification) { self.value = value }
    }
    private static let cache: NSCache<NSString, Result> = {
        let result = NSCache<NSString, Result>()
        result.countLimit = 512
        return result
    }()

    static func forTitle(_ title: String) -> Self {
        let key = title as NSString
        if let hit = cache.object(forKey: key) { return hit.value }
        let result = classify(title)
        cache.setObject(Result(result), forKey: key)
        return result
    }

    static func area(for title: String) -> ItemArea? { ColumnRules.match(title) ?? forTitle(title).suggestedArea }

    private static func classify(_ title: String) -> Self {
        let name = title.folding(options: [.widthInsensitive, .caseInsensitive],
                                 locale: Locale(identifier: "en_US_POSIX"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let compact = name.filter { !$0.isWhitespace }
        // Keep a heart or ring shortcut for anniversary styling only. Other
        // emoji can be activities, weather, or arbitrary calendar shorthand.
        if !compact.isEmpty && compact.allSatisfy({ $0 == "❤️" || $0 == "❤" || $0 == "💍" }) {
            return Self(suggestedArea: .life, anniversary: true, deadlineHint: false)
        }
        // Match whole English words, including words joined to a date or Chinese text.
        let words = name.split { !($0.isASCII && $0.isLetter) }
        let tokens = Set(words)
        let phrase = " " + words.joined(separator: " ") + " "
        func includes(_ matches: [String]) -> Bool { matches.contains { compact.contains($0) } }
        let due = tokens.contains("ddl") || tokens.contains("deadline") ||
            (tokens.contains("due") && !phrase.contains(" due to ")) || includes(["截止", "截稿", "截至日期"])
        let area: ItemArea?
        // Use activities, never a person's name, a project code or a column label.
        // Explicit work travel takes priority over tickets and other travel details.
        if includes(["学术会议", "学术年会", "参会", "出差", "公务出行", "客户拜访", "拜访客户"])
            || tokens.contains("conference") || phrase.contains(" business trip ") {
            area = .work
        } else if includes(["通勤", "羽毛球", "羽球", "🏸", "演唱会", "音乐剧", "音樂劇", "话剧", "歌剧",
                            "脱口秀", "舞台剧", "音乐会", "演出", "购票", "抢票", "门票", "抽票",
                            "剧院", "爵士舞", "街舞", "舞蹈", "舞课", "健身", "瑜伽", "散步", "锻炼",
                            "游泳", "跑步", "电影", "看展", "聚餐", "生日", "纪念日", "家长会",
                            "体检", "复诊", "看牙", "取快递", "买菜", "家务", "回家", "午饭", "晚饭", "早饭"])
            || !tokens.isDisjoint(with: ["commute", "commuting", "jazz", "hiphop", "badminton",
                                         "concert", "musical", "gym", "yoga", "dance", "cinema",
                                         "swimming", "workout", "groceries", "dentist", "birthday", "anniversary"])
            || phrase.contains(" hip hop ") || ["休息", "吃饭", "lunch", "dinner", "breakfast"].contains(name) {
            area = .life
        } else if includes(["例会", "组会", "周会", "晨会", "项目会议", "线上会议", "部门会议", "客户会议",
                            "项目汇报", "项目评审", "需求评审", "工作汇报", "面试", "报销", "团建",
                            "读书会", "讀書會", "讨论班", "讨论会", "讲座", "课题", "学术", "论文",
                            "数据分析", "审稿", "投稿", "答辩", "教学", "授课", "备课", "基金申请", "项目申报"])
            || !tokens.isDisjoint(with: ["seminar", "workshop", "readinggroup", "standup", "interview", "slides"])
            || phrase.contains(" reading group ") || phrase.contains(" team meeting ")
            || phrase.contains(" client meeting ") || phrase.contains(" team sync ")
            || phrase.contains(" project review ") || phrase.contains(" code review ") {
            area = .work
        } else {
            area = nil
        }
        return Self(suggestedArea: area, anniversary: false, deadlineHint: due)
    }
}

import os

/// User-supplied column rules. Matching is local, literal, and independent of
/// the column names. Names can be translated or changed without remapping data.
struct ColumnRules: Equatable, Codable, Sendable {
    var first: [String] = []
    var second: [String] = []
    static let key = "columns.rules.v1"

    private struct Matcher: Sendable {
        let rules: ColumnRules
        let matches: [(String, ItemArea, NSRegularExpression?)]
        init(_ value: ColumnRules) {
            rules = value
            matches = (value.first.map { ($0, ItemArea.work) } + value.second.map { ($0, ItemArea.life) })
                .map { word, area in
                    let normalized = ColumnRules.fold(word)
                    let escaped = NSRegularExpression.escapedPattern(for: normalized)
                    let latin = normalized.contains { $0.isASCII && $0.isLetter }
                    let pattern = latin ? try? NSRegularExpression(pattern: "(?<![a-z])" + escaped + "(?![a-z])") : nil
                    return (normalized, area, pattern)
                }
                .sorted { $0.0.count > $1.0.count }
        }
    }

    private static let storage = OSAllocatedUnfairLock(initialState: Matcher(ColumnRules()))
    static var current: Self { storage.withLock { $0.rules } }
    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    static func split(_ text: String) -> [String] {
        var seen = Set<String>()
        return text.components(separatedBy: CharacterSet(charactersIn: ",，、;；\n\r"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert(fold($0)).inserted }
    }
    var issue: String? {
        let both = first + second
        if first.count > 100 || second.count > 100 || both.contains(where: { $0.count > 64 || Self.fold($0).isEmpty }) {
            return L("每栏最多 100 个关键词，每个不超过 64 个字。", "Use up to 100 keywords per column and 64 characters per keyword.")
        }
        if Set(both.map(Self.fold)).count != both.count {
            return L("两栏不能使用相同的关键词。", "A keyword can belong to only one column.")
        }
        return nil
    }
    func save(_ defaults: UserDefaults) {
        guard issue == nil, let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.key)
        let matcher = Matcher(self)
        Self.storage.withLock { $0 = matcher }
    }
    static func load(_ defaults: UserDefaults) {
        let value = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? Self()
        let matcher = Matcher(value.issue == nil ? value : Self())
        storage.withLock { $0 = matcher }
    }
    static func match(_ title: String) -> ItemArea? {
        let entries = storage.withLock { $0.matches }
        guard !entries.isEmpty else { return nil }
        let text = fold(title)
        let range = NSRange(text.startIndex..., in: text)
        for (word, area, expression) in entries where text.contains(word) {
            if let expression, expression.firstMatch(in: text, range: range) == nil { continue }
            return area
        }
        return nil
    }
}
