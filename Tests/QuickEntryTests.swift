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
        let annual = parse("Every year on May 4 Alice’s birthday")
        precondition(annual.item.special == .birthday && annual.item.title == "Alice" && annual.warnings.isEmpty)
        precondition(annual.item.repeatRule == nil && annual.item.lunar == nil)
        precondition(parse("May 4 Wedding anniversary").item.special == .anniversary)
        precondition(parse("May 4 Alice’s birthday dinner").item.special == nil)
        precondition(parse("明晚七点到九点生日聚餐").item.special == nil)
        func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
            cal.date(from: DateComponents(year: y, month: m, day: d))!
        }
        for (input, name) in [("农历八月十五是妈妈生日", "妈妈"), ("妈妈生日 农历8月15日", "妈妈"),
                              ("Lunar 8/15 Mom's birthday", "Mom"), ("妈妈的生日是阴历８月１５日", "妈妈"),
                              ("农历八月十五妈妈生日", "妈妈"), ("Lunar 8/15 Mom’s birthday", "Mom")] {
            let draft = parse(input)
            precondition(draft.warnings.isEmpty && draft.reveal && draft.item.title == name, input)
            precondition(draft.item.special == .birthday && draft.item.lunar == LunarBirthday(month: 8, day: 15))
            precondition(draft.item.due == day(2027, 9, 15) && draft.item.end == day(2027, 9, 16))
            precondition(draft.item.allDay == true && draft.item.area == .life)
        }
        let lunarAnniversary = parse("每年农历腊月廿九结婚纪念日")
        precondition(lunarAnniversary.warnings.isEmpty && lunarAnniversary.item.title == "结婚纪念日")
        precondition(lunarAnniversary.item.special == .anniversary && lunarAnniversary.item.due == day(2027, 2, 5))
        precondition(lunarAnniversary.item.lunar == LunarBirthday(month: 12, day: 29))
        precondition(parse("十二月初三示例乙生日").item.lunar == LunarBirthday(month: 12, day: 3))
        let leapInput = "农历闰六月初三 示例乙生日"
        let leap = QuickEntry.parse(leapInput, selected: date(30, 10), now: day(2025, 7, 27).addingTimeInterval(43200), calendar: cal)
        precondition(leap.warnings.isEmpty && leap.reveal && leap.item.title == "示例乙" && leap.item.special == .birthday)
        precondition(leap.item.lunar == LunarBirthday(month: 6, day: 3, isLeapMonth: true) && leap.item.due == day(2025, 7, 27))
        let fallback = parse("Lunar leap 1/30 Wedding anniversary")
        precondition(fallback.item.lunar == LunarBirthday(month: 1, day: 30, isLeapMonth: true))
        precondition(fallback.item.special == .anniversary && fallback.item.title == "Wedding anniversary")
        for input in ["农历八月十五妈妈生日聚餐", "Lunar 8/15 Mom’s birthday party", "农历八月十五晚上七点示例乙生日"] {
            let event = parse(input)
            precondition(event.item.special == nil && event.item.lunar == nil && !event.warnings.isEmpty, input)
        }
        for input in ["农历8月31日妈妈生日", "农历13月初三 示例乙生日", "Lunar 8/150 Mom's birthday",
                      "农历8月15日和9月2日妈妈生日", "妈妈生日 农历八月十五或农历八月十六",
                      "农历八月十五和明天是妈妈生日", "农历八月十五或十六妈妈生日", "农历八月初十一妈妈生日", "农历生日"] {
            let uncertain = parse(input)
            precondition(!uncertain.reveal && !uncertain.warnings.isEmpty, input)
            precondition(uncertain.item.lunar == nil && uncertain.item.special == nil && uncertain.item.due == date(30, 10), input)
        }
        print("PASS lunar birthdays, anniversaries, leap dates, single events and ambiguous inputs")
        let noDay = parse("14:30–16:00 课题组会")
        precondition(noDay.item.due == date(30,14,30) && noDay.item.end == date(30,16))
        precondition(!noDay.warnings.isEmpty && !noDay.reveal)
        precondition(!parse("明天下午和老师开组会").warnings.isEmpty)
        precondition(!parse("明早九点组会").warnings.isEmpty)
        let weekly = parse("每周三下午两点到四点开组会，持续到6月底")
        precondition(weekly.warnings.isEmpty && weekly.reveal && weekly.item.title == "开组会")
        precondition(weekly.item.due == date(23,14) && weekly.item.end == date(23,16))
        precondition(weekly.item.repeatRule == RepeatRule(frequency: .weekly, weekdays: [4], until: day(2027,6,30)))
        for example in ["每周三下午两点到四点开组会，共8次", "Every Wednesday 2–4 PM Team meeting for 8 weeks"] {
            let preview = parse(example)
            precondition(preview.item.repeatRule == RepeatRule(frequency: .weekly, weekdays: [4], count: 8))
            precondition(preview.item.due == date(23,14) && preview.item.end == date(23,16) && preview.warnings.isEmpty)
        }
        for example in ["每周五下午五点交周报", "Every Friday 5 PM submit report"] {
            let preview = parse(example)
            precondition(preview.item.repeatRule == RepeatRule(frequency: .weekly, weekdays: [6]))
            precondition(preview.item.due == date(25,17) && preview.item.end == nil && preview.warnings.isEmpty)
        }
        let multi = parse("每周二、四、六打羽毛球")
        precondition(multi.item.title == "打羽毛球" && multi.item.due == date(24,10))
        precondition(multi.item.repeatRule?.weekdays == [3,5,7] && !multi.warnings.isEmpty)
        for pattern in ["每周二周四周六", "每周二四六", "每周二、每周四和每周六", "Every Tuesday, Thursday and Saturday "] {
            let days = parse(pattern + "14:00-16:00 打羽毛球")
            precondition(days.item.repeatRule == multi.item.repeatRule && days.item.title == multi.item.title, pattern)
            precondition(days.item.due == date(24,14) && days.item.end == date(24,16))
        }
        let vague = parse("每周三下午开组会")
        precondition(vague.item.repeatRule?.weekdays == [4] && !vague.warnings.isEmpty)
        let anchored = parse("从明天开始每周三下午两点到四点开组会，截止日期为6月30日")
        precondition(anchored.item.title == "开组会" && anchored.warnings.isEmpty)
        precondition(anchored.item.due == date(30,14) && anchored.item.repeatRule == weekly.item.repeatRule)
        let nextWeek = parse("从下周开始，每周一、三、五 14–16 点开会，直到明年六月底")
        precondition(nextWeek.item.title == "开会" && nextWeek.warnings.isEmpty)
        precondition(nextWeek.item.due == date(28,14) && nextWeek.item.end == date(28,16))
        precondition(nextWeek.item.repeatRule == RepeatRule(frequency: .weekly, weekdays: [2,4,6], until: day(2027,6,30)))
        let unspecified = parse("每周一次开组会")
        precondition(unspecified.item.repeatRule == RepeatRule(frequency: .weekly))
        precondition(unspecified.item.title == "开组会" && !unspecified.reveal && !unspecified.warnings.isEmpty)
        let biweekly = parse("每两周周五下午三点到四点组会，共十二次")
        precondition(biweekly.item.repeatRule == RepeatRule(frequency: .weekly, interval: 2, weekdays: [6], count: 12))
        precondition(biweekly.item.due == date(25,15) && biweekly.item.title == "组会")
        let weekday = parse("每个工作日早上八点到九点通勤")
        precondition(weekday.item.due == date(24,8) && weekday.item.end == date(24,9))
        precondition(weekday.item.repeatRule == RepeatRule(frequency: .weekly, weekdays: [2,3,4,5,6]))
        precondition(parse("每周一至周五早上八点到九点通勤").item.repeatRule == weekday.item.repeatRule)
        let daily = parse("每天早上八点跑步30分钟")
        precondition(daily.item.repeatRule == RepeatRule(frequency: .daily))
        precondition(daily.item.due == date(24,8) && daily.item.end == date(24,8,30))
        let monthly = parse("每月15号下午五点前提交报表")
        precondition(monthly.item.repeatRule == RepeatRule(frequency: .monthly))
        precondition(monthly.item.due == day(2027,1,15).addingTimeInterval(17 * 3600) && monthly.item.end == nil)
        let yearly = parse("每年2月29日全天聚会")
        precondition(yearly.item.allDay == true && yearly.item.repeatRule == RepeatRule(frequency: .yearly))
        precondition(yearly.item.due == day(2028,2,29) && yearly.item.end == day(2028,3,1))
        precondition(birthday.item.repeatRule == nil && lunarAnniversary.item.repeatRule == nil)
        let custom: [(String, RepeatRule)] = [
            ("每隔3天晚上8点运动1小时，共6次", .init(frequency: .daily, interval: 3, count: 6)),
            ("Every 3 weeks on Monday and Friday 12:00–13:00 Lunch", .init(frequency: .weekly, interval: 3, weekdays: [2,6])),
            ("每3个月15号下午4点打球，共十次", .init(frequency: .monthly, interval: 3, count: 10)),
            ("Every 2 years on May 17 all day Checkup", .init(frequency: .yearly, interval: 2)),
        ]
        for (input, rule) in custom { precondition(parse(input).item.repeatRule == rule, input) }
        let cutoff = parse("Every Wednesday from 2 pm to 4 pm Lab meeting until June 30")
        precondition(cutoff.item.repeatRule == weekly.item.repeatRule && cutoff.item.due == weekly.item.due)
        precondition(cutoff.item.title == "Lab meeting" && cutoff.warnings.isEmpty)
        let alternate = parse("Every other Friday 10–11 AM Reading group for 8 occurrences")
        precondition(alternate.item.repeatRule == RepeatRule(frequency: .weekly, interval: 2, weekdays: [6], count: 8))
        precondition(alternate.item.title == "Reading group" && alternate.item.due == date(25,10))
        let notice = parse("会议主题：讨论班\n时间：每周二、周四 14:00-15:00 至2027年6月30日\n地点：会议室")
        precondition(notice.item.title == "讨论班" && notice.item.meeting?.location == "会议室")
        precondition(notice.item.repeatRule == RepeatRule(frequency: .weekly, weekdays: [3,5], until: day(2027,6,30)))
        for bad in ["每周五下午2点组会，共0次", "每周一 15:00 开会截至2026年11月1日", "每周三培训一直到放假",
                    "每月最后一个周五聚餐", "Monthly on the first Tuesday at 4 PM Office hours", "每周八上午组会",
                    "每周末跑步", "每周一下午打球，共731次", "每周一下午打球，截止到6月31日", "每周一晨会，重复四周",
                    "每周二 10:00 上课，共8次，持续到6月底", "每周三和每月五号开会", "每月32日打球"] {
            let unresolved = parse(bad)
            precondition(unresolved.item.repeatRule == nil && unresolved.warnings.contains(PhraseTime.repeatReview), bad)
        }
        print("PASS repeated appointments and deadlines, weekdays, bilingual limits, invitations and ambiguity")
        let weeklyReport = parse("每周五提交周报，共12次")
        precondition(weeklyReport.item.end == nil && weeklyReport.item.title == "提交周报" && !weeklyReport.warnings.isEmpty)
        precondition(weeklyReport.item.repeatRule == RepeatRule(frequency: .weekly, weekdays: [6], count: 12))
        let classes = parse("Every Monday at 10 AM for 8 weeks Biology class")
        precondition(classes.item.repeatRule == RepeatRule(frequency: .weekly, weekdays: [2], count: 8))
        precondition(classes.item.title == "Biology class" && classes.item.due == date(28,10))
        let run = parse("从下周开始每周一三五晚上跑步一个半小时")
        precondition(run.item.title == "跑步" && !run.warnings.isEmpty)
        precondition(run.item.repeatRule?.weekdays == [2,4,6] && run.item.due == date(28,10))
        precondition(run.item.end == date(28,11,30))
        let rent = parse("每月15号前交房租")
        precondition(rent.item.title == "交房租" && !rent.warnings.isEmpty)
        precondition(rent.item.repeatRule == RepeatRule(frequency: .monthly) && rent.item.end == nil)
        precondition(rent.item.due == day(2027,1,15).addingTimeInterval(10 * 3600))
        let ambiguous = parse("Every other Monday at 10 AM for 8 weeks Physics class")
        precondition(ambiguous.item.repeatRule == nil && ambiguous.warnings.contains(PhraseTime.repeatReview))
        let duration = parse("Every Monday at 10 AM for two hours Biology class for 8 weeks")
        precondition(duration.item.repeatRule == classes.item.repeatRule && duration.item.end == date(28,12))
        precondition(duration.item.title == classes.item.title && duration.warnings.isEmpty)
        print("PASS bilingual recurring classes, deadlines, duration and ambiguous periods")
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
