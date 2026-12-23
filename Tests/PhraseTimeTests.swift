// SPDX-License-Identifier: GPL-3.0-only
import Foundation

@main
struct PhraseTimeTests {
    static func main() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        func date(_ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0, year: Int = 2026) -> Date {
            cal.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
        }
        let now = date(12, 23, 11)
        func parse(_ s: String) -> PhraseTime { PhraseTime.parse(s, now: now, calendar: cal) }

        let talk = parse("下周二下午两点半到四点和示例老师讨论论文")
        precondition(talk.day == date(12,29) && talk.start == date(12,29,14,30) && talk.end == date(12,29,16))
        precondition(talk.remainder == "和示例老师讨论论文" && !talk.needsConfirmation)
        let ddl = parse("周五下午五点前提交结题报告")
        precondition(ddl.start == date(12,25,17) && ddl.end == nil && ddl.remainder == "前提交结题报告")
        let game = parse("明晚七点半打羽毛球，两个小时")
        precondition(game.start == date(12,24,19,30) && game.end == date(12,24,21,30))
        precondition(game.remainder == "打羽毛球")
        let birthday = parse("每年3月12日是示例甲的生日")
        precondition(birthday.day == date(3,12,year:2027) && birthday.start == nil)
        let missing = parse("明天下午和老师开组会")
        precondition(missing.day == date(12,24) && missing.start == nil && missing.end == nil && missing.needsConfirmation)
        let untilFriday = parse("周五前交报告")
        precondition(untilFriday.day == date(12,25) && untilFriday.start == nil && untilFriday.needsConfirmation)
        print("PASS Chinese sentence previews, durations, missing fields and deadline boundary")

        for notice in ["2026/12/28 14:00-15:00 (GMT+08:00) 中国标准时间 - 北京",
                       "2026年12月28日（周一）下午2:00–3:00", "12.28 14：00～15：00",
                       "2026-12-28 14:00:00-15:00:00（北京时间）",
                       "2026年12月28日14点至15点", "Dec 28, 2026 2:00 PM - 3:00 PM China Standard Time",
                       "下星期一下午2-3点", "下周一下午两点开会，持续1小时"] {
            let r = parse(notice)
            precondition(r.start == date(12,28,14) && r.end == date(12,28,15), notice)
            precondition(!r.needsConfirmation, notice)
        }
        let tomorrow = parse("Tomorrow 14:00–15:00 Team meeting")
        precondition(tomorrow.start == date(12,24,14) && tomorrow.end == date(12,24,15))
        precondition(tomorrow.remainder == "Team meeting" && !tomorrow.needsConfirmation)
        precondition(parse("Today at 12 AM").start == date(12,23))
        precondition(parse("today at 12 PM").start == date(12,23,12))
        precondition(parse("day after tomorrow at 9 am").start == date(12,25,9))
        precondition(parse("This Friday at 2 pm for 90 minutes").end == date(12,25,15,30))
        precondition(parse("next Monday 9 am for 1.5 hours").end == date(12,28,10,30))
        precondition(parse("Tomorrow 9 am for THIRTY minutes").end == date(12,24,9,30))
        precondition(parse("Tomorrow 9 am for forty-five minutes").end == date(12,24,9,45))
        precondition(parse("Table for two tomorrow at 7 pm").remainder == "Table for two")
        precondition(parse("Tomorrow 9 am for two hours for 30 minutes").needsConfirmation)
        precondition(parse("Next Wed all-day").allDay)
        precondition(parse("next Friday all day").day == date(1,1,year:2027))
        for wording in ["next Wednesday from 2 pm to 3 pm", "December 30th at 2–3 PM",
                        "on Wednesday, Dec 30, 2026 2:00 PM – 3:00 PM", "Next Wed at 14:00 to 15:00"] {
            let result = parse(wording)
            precondition(result.start == date(12,30,14) && result.end == date(12,30,15), wording)
            precondition(!result.needsConfirmation, wording)
        }
        precondition(parse("tomorrow 11–12 pm").start == date(12,24,11))
        precondition(parse("today 15 AM").start == nil && parse("today 15 AM").needsConfirmation)
        precondition(parse("today and tomorrow at 2 PM").needsConfirmation)
        precondition(parse("Every Friday at 10 AM").needsConfirmation)
        print("PASS English relative dates, weekdays, AM/PM ranges, all-day and duration previews")

        let seminar = parse("2026年12月28日（周一）下午2:30–4:00")
        precondition(seminar.start == date(12,28,14,30) && seminar.end == date(12,28,16))
        let noDate = parse("10:00-11:00 读书会")
        precondition(noDate.day == nil && noDate.start == date(12,23,10) && noDate.end == date(12,23,11))
        precondition(parse("腾讯会议 000-000-001").start == nil && parse("会议室1901").start == nil)
        precondition(parse("腾讯会议 000-000-001").day == nil && parse("会议室1901").day == nil)
        print("PASS Tencent, Zoom and lecture formats, UTC offset, English month, disjoint meeting IDs")

        for duration in ["一个半小时", "1.5小时", "一小时三十分钟", "90分钟"] {
            precondition(parse("明早九点半开会，时长" + duration).end == date(12,24,11), duration)
        }
        let yearEnd = parse("12月31日 23:30–00:30")
        precondition(yearEnd.start == date(12,31,23,30) && yearEnd.end == date(1,1,0,30,year:2027))
        precondition(parse("明晚十点到次日凌晨一点").end == date(12,25,1))
        precondition(parse("下周五全天开会").day == date(1,1,year:2027) && parse("下周五全天开会").allDay)
        precondition(parse("2月29日生日").day == date(2,29,year:2028))
        precondition(parse("12月31日23:59前提交论文").remainder == "前提交论文")
        for unsafe in ["农历八月十五是妈妈生日", "明天开会，后天15:00讲座", "2026/02/29 14:30",
                       "2026-12-28 14:00–15:00 (GMT-05:00)", "Dec 28, 2026 02:00 PM Eastern Time",
                       "下周二 26:30", "下周二 19:75", "上午9点开会，下午三点打球"] {
            let r = parse(unsafe)
            precondition(r.needsConfirmation && r.start == nil && r.end == nil, unsafe)
        }
        for warning in ["每周一14:30开会", "2026年12月28日星期二", "明天15:00–14:00",
                        "明天上午9点组会，提前30分钟提醒", "明天14:00-16:00，共1小时"] {
            precondition(parse(warning).needsConfirmation, warning)
        }
        print("PASS overnight and year boundaries, invalid or ambiguous dates, times, zones and recurrence")
    }
}
