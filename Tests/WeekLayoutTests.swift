// SPDX-License-Identifier: GPL-3.0-only
import Foundation

@main
struct WeekLayoutTests {
    private static func date(_ year: Int, _ month: Int, _ day: Int,
                             _ hour: Int = 0, _ minute: Int = 0, _ second: Int = 0) -> Date {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c.date(from: DateComponents(year: year, month: month, day: day, hour: hour,
                                           minute: minute, second: second))!
    }

    static func main() {
        clockAndSlots()
        flexibleRanges()
        weeklyBoundaries()
        annualEvents()
        layoutColumns()
        print("PASS weekly clock, 15-minute slots, 5–9 day ranges, midnight and annual boundaries, dense overlaps")
    }

    private static func clockAndSlots() {
        let sample = date(2026, 12, 22, 14, 46)
        precondition(WeekLayout.monday(containing: sample) == date(2026, 12, 21))
        precondition(WeekLayout.monday(containing: date(2027, 1, 3, 23, 59)) == date(2026, 12, 28))
        precondition(WeekLayout.monday(containing: date(2027, 1, 4, 1)) == date(2027, 1, 4))
        precondition(WeekLayout.minute(sample) == 886)
        precondition(WeekLayout.minute(sample.addingTimeInterval(30)) == 886.5)
        precondition(WeekLayout.minute(date(2026, 12, 22)) == 0)
        let red = WeekLayout.minute(sample) * 48 / 60
        precondition(abs(red - (14 * 48 + 36.8)) < 0.001)
        precondition(WeekLayout.slot(on: sample, minute: 886) == date(2026, 12, 22, 14, 45))
        precondition(WeekLayout.slot(on: sample, minute: 15) == date(2026, 12, 22, 0, 15))
        precondition(WeekLayout.slot(on: sample, minute: 14.999) == date(2026, 12, 22))
        precondition(WeekLayout.slot(on: sample, minute: -1) == date(2026, 12, 22))
        precondition(WeekLayout.slot(on: sample, minute: 1440) == date(2026, 12, 22, 23, 45))
        // Absolute elapsed hours and fixed local clock rows differ across DST transitions.
        for day in [date(2026, 3, 8), date(2026, 11, 1), date(2026, 3, 29), date(2026, 10, 25)] {
            let calendar = Calendar(identifier: .gregorian)
            let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: day)!
            precondition(WeekLayout.slot(on: day, minute: 720) == noon && WeekLayout.minute(noon) == 720)
            let week = WeekLayout(start: noon, items: [], hourHeight: 48)
            precondition(week.start == day && week.days.count == 7)
            precondition(week.days.allSatisfy { WeekLayout.minute($0.date) == 0 })
        }
    }

    private static func flexibleRanges() {
        let friday = date(2026, 12, 25, 12)
        let rollover = DeadlineItem(title: "跨年", due: date(2026, 12, 31, 22), end: date(2027, 1, 1, 2))
        let banner = DeadlineItem(title: "元旦", due: date(2027, 1, 1), end: date(2027, 1, 2), allDay: true)
        let last = DeadlineItem(title: "最后一天", due: date(2027, 1, 2, 23, 59))
        let outside = DeadlineItem(title: "范围外", due: date(2027, 1, 3))
        let expected = (25...31).map { date(2026, 12, $0) } + [date(2027, 1, 1), date(2027, 1, 2)]
        for count in 5...9 {
            let grid = WeekLayout(start: friday, items: [rollover, banner, last, outside],
                                  hourHeight: 48, dayCount: count)
            precondition(grid.days.map(\.date) == Array(expected.prefix(count)))
            precondition(grid.days.flatMap(\.allDay) == (count >= 8 ? [banner] : []))
            let timed = grid.days.flatMap(\.blocks)
            let expectedIDs = [rollover.id, rollover.id, last.id].prefix(max(0, count - 6))
            precondition(timed.map(\.id) == Array(expectedIDs))
            if count >= 7 { precondition(grid.days[6].blocks.first?.continuesAfter == true) }
            if count >= 8 { precondition(grid.days[7].blocks.first?.continuesBefore == true) }

            // Today on a weekend must be visible even with fewer than seven columns.
            for d in 21...27 {
                let today = date(2026, 12, d, 23, 59)
                let first = WeekLayout.initialStart(containing: today, dayCount: count)
                precondition(first == date(2026, 12, max(21, d - count + 1)))
            }
        }
        precondition(WeekLayout(start: friday, items: [], hourHeight: 48, dayCount: 0).days.count == 5)
        precondition(WeekLayout(start: friday, items: [], hourHeight: 48, dayCount: 10).days.count == 9)
    }

    private static func weeklyBoundaries() {
        let begin = date(2026, 12, 31, 14)
        let overnight = DeadlineItem(title: "跨年", due: date(2026, 12, 31, 23), end: date(2027, 1, 1, 1))
        let endsAtMidnight = DeadlineItem(title: "午夜结束", due: date(2027, 1, 1, 18), end: date(2027, 1, 2))
        let long = DeadlineItem(title: "多日安排", due: date(2027, 1, 2, 10), end: date(2027, 1, 4, 1))
        let late = DeadlineItem(title: "午夜前", due: date(2027, 1, 5, 23, 59))
        let point = DeadlineItem(title: "零点截止", due: date(2027, 1, 6))
        let past = DeadlineItem(title: "上一天", due: date(2026, 12, 30, 21), end: date(2026, 12, 31))
        let future = DeadlineItem(title: "下一周", due: date(2027, 1, 7))
        var completed = DeadlineItem(title: "完成", due: begin)
        completed.completedAt = begin
        let grid = WeekLayout(start: begin, items: [overnight, endsAtMidnight, long, late, point, past,
                                                    future, completed], hourHeight: 48)
        precondition(grid.start == date(2026, 12, 31) && grid.days.last?.date == date(2027, 1, 6))
        precondition(grid.days.map { $0.blocks.count } == [1, 2, 1, 1, 1, 1, 1])
        let a = grid.days[0].blocks[0]
        let b = grid.days[1].blocks[0]
        precondition(a.id == overnight.id && a.top == 23 * 48 && a.height == 48 && !a.continuesBefore && a.continuesAfter)
        precondition(b.id == overnight.id && b.top == 0 && b.height == 48 && b.continuesBefore && !b.continuesAfter)
        precondition(grid.days[1].blocks[1].height == 288 && !grid.days[1].blocks[1].continuesAfter)
        let middle = grid.days[3].blocks[0]
        precondition(middle.top == 0 && middle.height == 24 * 48 && middle.continuesBefore && middle.continuesAfter)
        let bottom = grid.days[5].blocks[0]
        precondition(bottom.height == 20 && bottom.top + bottom.height == 24 * 48 && bottom.item.end == nil)
        precondition(grid.days[6].blocks[0].id == point.id && grid.days[6].blocks[0].top == 0)
    }

    private static func annualEvents() {
        var born = DeadlineItem(title: "闰日", due: date(2000, 2, 29), end: date(2000, 3, 1), allDay: true)
        born.special = .birthday
        var annual = DeadlineItem(title: "纪念日", due: date(2010, 3, 1), end: date(2010, 3, 2), allDay: true)
        annual.special = .anniversary
        var external = annual
        external.id = UUID()
        external.source = "外部"
        let away = DeadlineItem(title: "全天", due: date(2028, 2, 28), end: date(2028, 3, 1), allDay: true)
        let items = [away, external, annual, born]
        let leap = WeekLayout(start: date(2028, 2, 28), items: items, hourHeight: 60)
        precondition(leap.days.flatMap(\.blocks).isEmpty && leap.days[0].allDay == [away])
        precondition(leap.days[1].allDay.map(\.id) == [born.id, away.id])
        precondition(leap.days[1].allDay[0].due == date(2028, 2, 29))
        precondition(leap.days[2].allDay.map(\.id) == [annual.id])
        let regular = WeekLayout(start: date(2027, 2, 28), items: items, hourHeight: 60)
        precondition(regular.days.flatMap(\.allDay).map(\.id) == [annual.id])
    }

    private static func layoutColumns() {
        let day = date(2026, 12, 22)
        func event(_ title: String, _ minute: Int, _ length: Int? = nil) -> DeadlineItem {
            let start = day.addingTimeInterval(Double(minute) * 60)
            return DeadlineItem(title: title, due: start, end: length.map { start.addingTimeInterval(Double($0) * 60) })
        }
        let group = [event("A", 60, 90), event("B", 70, 40), event("C", 80, 70),
                     event("D", 110, 60), event("E", 170, 60), event("F", 230)]
        let blocks = WeekLayout(start: day, items: group.reversed(), hourHeight: 60).days[0].blocks
        precondition(blocks.map(\.column) == [0, 1, 2, 1, 0, 0])
        precondition(blocks.map(\.columns) == [3, 3, 3, 3, 1, 1])
        let short = [event("短行程", 575, 5), event("截止", 580), event("下一个", 600, 60)]
        let cards = WeekLayout(start: day, items: short, hourHeight: 60).days[0].blocks
        precondition(cards.map(\.height) == [20, 20, 60] && cards.map(\.columns) == [2, 2, 1])
        let crowd = (0..<80).map { event("活动\($0)", 840, 75) }
        let dense = WeekLayout(start: day, items: crowd, hourHeight: 48).days[0].blocks
        precondition(dense.allSatisfy { $0.columns == 80 && $0.top == 672 && $0.height == 60 })
        precondition(dense.map(\.column) == Array(0..<80))
        let reverse = WeekLayout(start: day, items: crowd.reversed(), hourHeight: 48).days[0].blocks
        precondition(dense.map(\.id) == reverse.map(\.id))
    }
}
