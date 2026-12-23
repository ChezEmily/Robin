// SPDX-License-Identifier: GPL-3.0-only
import Foundation

@main struct QuickEntryTests {
    static func main() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        func date(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
            cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
        }
        func parse(_ source: String) -> QuickEntry {
            precondition(QuickEntry.shouldRecognize(source), source)
            return QuickEntry.parse(source, selected: date(30, 10), now: date(23, 11), calendar: cal)
        }
        for plain in ["Jazz 舞蹈课", "论文讨论", "示例丙", "❤️", "周会讨论", "填报项目材料"] {
            precondition(!QuickEntry.shouldRecognize(plain))
        }
        for plain in ["Team meeting", "Tomorrowland tickets", "Tomorrow’s Cities", "Annual retreat", "Monday.com update"] {
            precondition(!QuickEntry.shouldRecognize(plain), plain)
        }
        let team = parse("Tomorrow 14:00–15:00 Team meeting")
        precondition(team.item.title == "Team meeting" && team.warnings.isEmpty && team.reveal)
        precondition(team.item.due == date(24,14) && team.item.end == date(24,15))
        for title in ["Here Comes the Sun", "Friends: a reunion", "Tomorrow’s Cities"] {
            precondition(parse("Tomorrow 2–3 PM " + title).item.title == title, title)
        }
        let english = parse("Team sync next Wednesday from 2 PM to 3:30 pm")
        precondition(english.item.title == "Team sync" && english.warnings.isEmpty)
        precondition(english.item.due == date(30,14) && english.item.end == date(30,15,30))
        let report = parse("Grant report due tomorrow at 5 pm")
        precondition(report.item.title == "Grant report" && report.item.displayDeadline && report.item.due == date(24,17))
        let seminar = parse("""
        Subject: The Future of Work
        Date and Time: Next Wednesday from 10 AM to 11 AM
        Where: Seminar Room 207
        Speaker: Example Presenter
        """)
        precondition(seminar.item.title == "The Future of Work" && seminar.warnings.isEmpty)
        precondition(seminar.item.due == date(30,10) && seminar.item.end == date(30,11))
        precondition(seminar.item.meeting?.location == "Seminar Room 207")
        print("PASS English event, deadline and seminar previews")

        let discussion = parse("下周二下午两点半到四点和示例老师讨论论文")
        precondition(discussion.warnings.isEmpty && discussion.reveal)
        precondition(discussion.item.due == date(29, 14, 30) && discussion.item.end == date(29, 16))
        precondition(discussion.item.title == "和示例老师讨论论文" && discussion.item.area == .work)
        let venue = parse("下周二下午两点半到四点在示例楼 B002 和示例老师讨论论文")
        precondition(venue.item.title == discussion.item.title && venue.item.meeting?.location == "示例楼 B002")
        precondition(parse("下周一上午10点到11点在示例楼201开组会").item.meeting?.location == "示例楼201")
        precondition(parse("下周三14:00-15:00读书会，地点在示例楼 B002").item.meeting?.location == "示例楼 B002")
        precondition(parse("周五前完成报销").item.displayDeadline && !parse("周五前完成报销").warnings.isEmpty)
        let deadline = parse("周五下午五点前提交结题报告")
        precondition(deadline.warnings.isEmpty && deadline.item.due == date(25, 17))
        precondition(deadline.item.displayDeadline && deadline.item.end == nil && deadline.item.title == "提交结题报告")
        let sport = parse("明晚七点半打羽毛球，两个小时")
        precondition(sport.item.title == "打羽毛球" && sport.item.area == .life && sport.item.end == date(24,21,30))
        let badminton = parse("Badminton tomorrow at 7:30 pm for two hours")
        precondition(badminton.item.title == "Badminton" && badminton.item.due == date(24,19,30))
        precondition(badminton.item.end == date(24,21,30) && badminton.warnings.isEmpty)
        print("PASS English release example, two-hour interval and title")
        let birthday = parse("每年3月12日是示例甲的生日")
        precondition(birthday.item.title == "示例甲" && birthday.item.special == .birthday && birthday.item.area == .life)
        precondition(parse("每年12月25日结婚纪念日").item.special == .anniversary)
        precondition(parse("明晚七点到九点生日聚餐").item.special == nil)
        let noDay = parse("14:30–16:00 课题组会")
        precondition(noDay.item.due == date(30,14,30) && noDay.item.end == date(30,16))
        precondition(!noDay.warnings.isEmpty && !noDay.reveal)
        precondition(!parse("明天下午和老师开组会").warnings.isEmpty)
        precondition(!parse("明早九点组会").warnings.isEmpty)
        precondition(!parse("每周三下午两点到三点开会").warnings.isEmpty)
        print("PASS point and interval drafts, annual types, manual input, grid fallback and review")
        let talk = parse("""
        【学术讲座通知】
        报告题目：城市规划与交通设计
        报告人：示例教授
        报告时间：下周二 14:30–16:00
        地点：示例楼 B001
        #腾讯会议：000-000-001
        https://meeting.tencent.com/dm/ExampleOnly
        会议密码：example-only
        """)
        precondition(talk.warnings.isEmpty && talk.item.title == "城市规划与交通设计")
        precondition(talk.item.due == date(29,14,30) && talk.item.end == date(29,16))
        precondition(talk.item.meeting?.meetingID == "000000001" && talk.item.meeting?.location == "示例楼 B001")
        precondition(talk.item.shareMeeting == nil && talk.item.meeting?.platform == "腾讯会议")
        let persisted = String(decoding: try! JSONEncoder().encode(talk.item), as: UTF8.self)
        precondition(!persisted.contains("example-only") && !persisted.contains("示例教授") && !persisted.contains("通知"))
        let zoom = parse("""
        Topic: Reading Group
        Time: Dec 28, 2026 02:00 PM - 03:30 PM China Standard Time
        Join Zoom Meeting
        https://example-4.zoom.us/j/00000000004?pwd=Example
        Meeting ID: 000 0000 0004
        """)
        precondition(zoom.warnings.isEmpty && zoom.item.title == "Reading Group")
        precondition(zoom.item.due == date(28, 14) && zoom.item.end == date(28,15,30))
        precondition(zoom.item.meeting?.meetingID == "00000000004" && zoom.item.meeting?.platform == "Zoom")
        precondition(zoom.item.meeting?.meetingURL.hasSuffix("pwd=Example") == true)
        let conflict = parse("明天14:00至16:00组会 Zoom 会议号 000-000-001 https://zoom.us/j/000000002")
        precondition(!conflict.warnings.isEmpty && conflict.item.meeting?.meetingID == "000000002")
        precondition(parse("https://zoom.us/j/000000001").item.title.isEmpty)
        precondition(parse("明天下午三点组会 https://zoom.us.example.org/j/000000001").item.meeting?.meetingURL != "https://zoom.us.example.org/j/000000001")
        print("PASS local structured meeting fields, no raw notification, no standalone passcode, Zoom and Tencent")
    }
}
