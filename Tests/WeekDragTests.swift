// SPDX-License-Identifier: GPL-3.0-only
import Foundation

@main
struct WeekDragTests {
    static func main() {
        moveAndResize()
        restrictedChanges()
        daylightSaving()
        print("PASS weekly moves, edge resizing, source identity, short events, DDL, all-day and DST")
    }

    private static func moveAndResize() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let start = calendar.date(from: DateComponents(year: 2026, month: 12, day: 31,
                                                       hour: 23, minute: 7, second: 12))!.addingTimeInterval(0.25)
        let end = start.addingTimeInterval(4_020)
        var original = DeadlineItem(title: "跨年行程", due: start, end: end, source: "模拟日历")
        original.area = .life
        original.targetID = "target"
        original.syncEnabled = true
        original.calendarLink = MemoCalendarLink(calendarID: "target", eventID: "event", externalID: "same",
            lastTitle: original.title, lastStart: start, lastEnd: end, lastAllDay: false, lastSpecial: nil)
        let changed = WeekDrag.adjusted(original, kind: .move, days: 2, steps: 5)!
        var expected = original
        expected.due = calendar.date(from: DateComponents(year: 2027, month: 1, day: 3,
                                                        hour: 0, minute: 22, second: 12))!.addingTimeInterval(0.25)
        expected.end = expected.due.addingTimeInterval(4_020)
        precondition(changed == expected && original.due == start && original.end == end)
        precondition(WeekDrag.adjusted(changed, kind: .move, days: -2, steps: -5) == original)
        precondition(WeekDrag.adjusted(original, kind: .move, days: 0, steps: 0) == nil)
        precondition(WeekDrag.adjusted(original, kind: .move, days: -1, steps: 96) == nil)

        // A resize ignores horizontal pointer drift and keeps the opposite edge fixed.
        let earlier = WeekDrag.adjusted(original, kind: .start, days: 1, steps: -2)!
        let later = WeekDrag.adjusted(original, kind: .end, days: -2, steps: 3)!
        precondition(earlier.due == start.addingTimeInterval(-1_800) && earlier.end == end)
        precondition(later.due == start && later.end == end.addingTimeInterval(2_700))
        precondition(WeekDrag.adjusted(original, kind: .start, days: 0, steps: 12)?.due == end.addingTimeInterval(-900))
        precondition(WeekDrag.adjusted(original, kind: .end, days: 0, steps: -12)?.end == start.addingTimeInterval(900))
        precondition(WeekDrag.adjusted(original, kind: .end, days: 4, steps: 0) == nil)
        let short = DeadlineItem(title: "短行程", due: start, end: start.addingTimeInterval(300))
        precondition(WeekDrag.adjusted(short, kind: .start, days: 0, steps: 1) == nil)
        precondition(WeekDrag.adjusted(short, kind: .end, days: 0, steps: -1) == nil)
        precondition(WeekDrag.adjusted(short, kind: .end, days: 0, steps: 1)?.end == start.addingTimeInterval(1_200))
        let moved = WeekDrag.adjusted(short, kind: .move, days: 0, steps: -1)!
        precondition(moved.end?.timeIntervalSince(moved.due) == 300 && !moved.syncEnabled)
    }

    private static func restrictedChanges() {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let point = DeadlineItem(title: "提交", due: start)
        let changed = WeekDrag.adjusted(point, kind: .move, days: 0, steps: 3)!
        precondition(changed.due == start.addingTimeInterval(2_700) && changed.end == nil)
        precondition(WeekDrag.adjusted(point, kind: .start, days: 0, steps: -1) == nil)
        precondition(WeekDrag.adjusted(point, kind: .end, days: 0, steps: 1) == nil)
        var annual = DeadlineItem(title: "年度提醒", due: start, end: start.addingTimeInterval(86_400), allDay: true)
        for kind in SpecialDay.allCases {
            annual.special = kind
            precondition(WeekDrag.adjusted(annual, kind: .move, days: 2, steps: 0) == nil)
        }
        let reversed = DeadlineItem(title: "无效", due: start, end: start)
        precondition(WeekDrag.adjusted(reversed, kind: .move, days: 1, steps: 1) == nil)
    }

    private static func daylightSaving() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        func date(_ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
            cal.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
        }
        func move(_ item: DeadlineItem, _ days: Int, _ steps: Int = 0) -> DeadlineItem? {
            WeekDrag.adjusted(item, kind: .move, days: days, steps: steps, timeZone: cal.timeZone)
        }
        let spring = DeadlineItem(title: "夏令时", due: date(3, 7, 1, 30), end: date(3, 7, 3, 30))
        let next = move(spring, 1)!
        precondition(next.due == date(3, 8, 1, 30) && next.end == date(3, 8, 4, 30))
        precondition(move(next, 0, 4) == nil) // 02:30 is skipped.
        precondition(move(next, 0, 8)?.due == date(3, 8, 3, 30))
        let fall = DeadlineItem(title: "重复小时", due: date(11, 2, 1, 15))
        let second = move(fall, -1)!
        precondition(second.due == date(11, 1, 2, 15).addingTimeInterval(-3_600))
        precondition(move(second, 0, 1)?.due == second.due.addingTimeInterval(900))
        for (month, first) in [(3, 7), (10, 31)] {
            let d = date(month, first)
            let day = cal.date(byAdding: .day, value: 1, to: d)!
            let nextDay = cal.date(byAdding: .day, value: 1, to: day)!
            let all = DeadlineItem(title: "全天", due: d, end: day, allDay: true)
            let result = move(all, 1, 6)!
            precondition(result.due == day && result.end == nextDay)
            precondition(move(all, 0, 9) == nil)
            precondition(WeekDrag.adjusted(all, kind: .end, days: 1, steps: 3) == nil)
        }
    }
}
