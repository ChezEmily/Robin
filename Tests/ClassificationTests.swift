// SPDX-License-Identifier: GPL-3.0-only
import Foundation

@main
struct ClassificationTests {
    static func main() {
        expect(.life, [
            "通勤", "早高峰通勤", "地铁通勤", "🚇 通勤",
            "Jazz", "jAzZ 基本功", "Ｊａｚｚ新手小班课", "Hip-hop", "HIPHOP", "Hip Hop",
            "羽毛球", "🏸", "🏸年终总决赛", "演唱会", "音乐剧《测试剧目》", "🎵 音乐剧", "签到抽票",
            "家长会", "周末体检", "取快递", "买菜", "生日聚餐", "🎂生日",
            "Buy groceries", "Dentist appointment", "Birthday dinner", "Swimming", "Yoga class"
        ])
        expect(.work, [
            "学术会议出差", "学术会议往返高铁", "✈️ 学术会议接机", "出差购票",
            "读书会", "📚 读书会", "reading group", "Reading Group", "ＲＥＡＤＩＮＧ　ＧＲＯＵＰ",
            "部门例会", "项目汇报", "拜访客户", "审稿", "论文答辩", "需求评审",
            "Team meeting", "Team sync", "Client meeting", "Code review", "PROJECT-REVIEW",
            "Job interview", "Conference2026 返程", "2027ＳＥＭＩＮＡＲ 航班", "Business trip"
        ])

        // An unfamiliar code, name, route, or symbol should keep its source's default.
        expect(nil, [
            "", "   ", "示例甲", "示例老师", "Example Guest", "12345", "2026-12-23", "工作", "生活", "Work", "Life",
            "航班", "乘坐高铁", "甲城✈️乙城", "甲城🚄丙城", "地铁", "订酒店",
            "ZXCV2027", "ＡＢＣＤ", "workshopping", "gymnasium", "attendance",
            "🐶", "☂️", "👸", "🎂 🎉", "👩🏽‍💻", "👨‍👩‍👧‍👦", "🇨🇳", "1️⃣",
            "#", "*", "1", "０", "9:30", "10 🐶", "🐶 2", "☂️ 周末", "\u{FE0F}", "\u{200D}"
        ])
        print("PASS general Chinese and English column suggestions, Unicode variants and unclassified titles")

        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var row = DeadlineItem(title: "ZXCV2027", due: start)
        row.fallbackArea = .life
        precondition(row.area == .life && row.manualArea == nil)
        row.title = "Project review"
        precondition(row.area == .work && row.manualArea == nil)
        row.manualArea = .life
        row.title = "部门例会"
        precondition(row.area == .life && row.suggestedArea == .work)
        row.manualArea = nil
        precondition(row.area == .work && row.fallbackArea == .life && row.displayDeadline)
        print("PASS manual overrides, title changes, source defaults and automatic reset")

        for title in ["❤️", "❤", "💍", "  💍 ❤️  "] {
            var event = DeadlineItem(title: title, due: start, end: start.addingTimeInterval(3600))
            precondition(event.area == .life && event.displaySpecial == .anniversary)
            precondition(event.special == nil && event.title == title && event.due == start &&
                         event.end == start.addingTimeInterval(3600))
            event.manualArea = .work
            precondition(event.area == .work && event.displaySpecial == nil)
        }
        for title in ["ＤＤＬ", "审稿due", "Report deadline", "Fee due", "报名截止", "❤️ 截稿"] {
            let value = EventClassification.forTitle(title)
            precondition(value.deadlineHint && !value.anniversary, title)
        }
        for title in ["delay due to weather", "middle", "fondue", "line dancing", "💍❤️"] {
            precondition(!EventClassification.forTitle(title).deadlineHint, title)
        }
        print("PASS anniversary styling, manual override, and deadline hints independent of classification")
    }

    private static func expect(_ area: ItemArea?, _ titles: [String]) {
        for title in titles {
            let value = EventClassification.forTitle(title)
            precondition(value.suggestedArea == area,
                         "\(title.debugDescription) expected \(String(describing: area)), got \(String(describing: value.suggestedArea))")
            precondition(!value.anniversary, "False anniversary \(title.debugDescription)")
        }
    }
}
