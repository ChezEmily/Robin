// SPDX-License-Identifier: GPL-3.0-only
import Foundation

struct WeekBlock: Identifiable {
    let item: DeadlineItem
    var id: UUID { item.id }
    let top: CGFloat
    let height: CGFloat
    let column: Int
    let columns: Int
    let continuesBefore: Bool
    let continuesAfter: Bool
}

struct WeekDay: Identifiable {
    let date: Date
    var id: Date { date }
    let allDay: [DeadlineItem]
    let blocks: [WeekBlock]
}

struct WeekLayout {
    static let dayCounts = 5...9

    let start: Date
    let days: [WeekDay]

    private static var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        return cal
    }

    static func monday(containing date: Date) -> Date {
        initialStart(containing: date, dayCount: 7)
    }

    static func boundedDayCount(_ count: Int) -> Int {
        min(dayCounts.upperBound, max(dayCounts.lowerBound, count))
    }

    /// Start on Monday unless a short view would leave the requested day off-screen.
    static func initialStart(containing date: Date, dayCount: Int) -> Date {
        let cal = calendar
        let sinceMonday = (cal.component(.weekday, from: date) + 5) % 7
        let offset = min(sinceMonday, boundedDayCount(dayCount) - 1)
        return cal.startOfDay(for: cal.date(byAdding: .day, value: -offset, to: date)!)
    }

    /// A fixed 24-hour grid follows local clock labels, even on 23- and 25-hour days.
    static func minute(_ date: Date) -> Double {
        let time = calendar.dateComponents([.hour, .minute, .second, .nanosecond], from: date)
        let seconds = Double(time.second!) + Double(time.nanosecond!) / 1_000_000_000
        return Double(time.hour! * 60 + time.minute!) + seconds / 60
    }

    static func slot(on day: Date, minute: Double) -> Date {
        let cal = calendar
        let start = cal.startOfDay(for: day)
        let snapped = Int(min(1425, max(0, minute))) / 15 * 15
        guard let slot = cal.date(bySettingHour: snapped / 60, minute: snapped % 60,
                                  second: 0, of: start, matchingPolicy: .nextTime,
                                  repeatedTimePolicy: .first, direction: .forward),
              cal.isDate(slot, inSameDayAs: start) else { return start }
        return slot
    }

    init(start: Date, items: [DeadlineItem], hourHeight: CGFloat, dayCount: Int = 7,
         includeNeighbors: Bool = false) {
        let cal = Self.calendar
        self.start = cal.startOfDay(for: start)
        // While panning, paint one extra lane on either edge. The selected
        // range and calendar queries still refer to the visible days alone.
        let first = includeNeighbors ? cal.date(byAdding: .day, value: -1, to: self.start)! : self.start
        let open = items.filter { $0.completedAt == nil }.map { $0.occurrence(onOrAfter: first) }
        var day = first
        var result: [WeekDay] = []
        let count = Self.boundedDayCount(dayCount) + (includeNeighbors ? 2 : 0)
        for _ in 0..<count {
            let end = cal.dateInterval(of: .day, for: day)!.end
            var banner: [DeadlineItem] = []
            var spans: [Span] = []
            for item in open where item.intersects(day, until: end) {
                if item.allDay == true || item.special != nil {
                    banner.append(item)
                } else {
                    spans.append(Span(item: item, day: day, end: end, hourHeight: hourHeight))
                }
            }
            banner.sort { a, b in
                if (a.displaySpecial != nil) != (b.displaySpecial != nil) { return a.displaySpecial != nil }
                return Self.earlier(a, b)
            }
            result.append(WeekDay(date: day, allDay: banner, blocks: Self.arrange(spans)))
            day = end
        }
        days = result
    }

    private static func earlier(_ a: DeadlineItem, _ b: DeadlineItem) -> Bool {
        if a.due != b.due { return a.due < b.due }
        if a.title != b.title { return a.title.localizedStandardCompare(b.title) == .orderedAscending }
        return a.id.uuidString < b.id.uuidString
    }

    private struct Span {
        let item: DeadlineItem
        let top: CGFloat
        let bottom: CGFloat
        let continuesBefore: Bool
        let continuesAfter: Bool
        var column = 0

        init(item: DeadlineItem, day: Date, end: Date, hourHeight: CGFloat) {
            self.item = item
            continuesBefore = item.due < day
            continuesAfter = item.end.map { $0 > end } ?? false
            let total = 24 * hourHeight
            let minimum = min(20, total)
            let y = item.due <= day ? 0 : CGFloat(WeekLayout.minute(item.due)) * hourHeight / 60
            let finish = item.end ?? item.due
            let edge = finish >= end ? total : CGFloat(WeekLayout.minute(finish)) * hourHeight / 60
            // A late deadline must stay selectable without extending into tomorrow.
            top = min(y, total - minimum)
            bottom = min(total, max(edge, top + minimum))
        }
    }

    /// Pack actual painted spans, including the minimum height of point events.
    /// A new group starts when every column is free. Adjacent events can share
    /// a column and a later group reclaims the entire day width.
    private static func arrange(_ entries: [Span]) -> [WeekBlock] {
        var spans = entries.sorted { a, b in
            if a.top != b.top { return a.top < b.top }
            if a.bottom != b.bottom { return a.bottom > b.bottom }
            return earlier(a.item, b.item)
        }
        var result: [WeekBlock] = []
        var first = 0
        while first < spans.count {
            var next = first
            var limit = spans[first].bottom
            var occupiedUntil: [CGFloat] = []
            repeat {
                let span = spans[next]
                if let free = occupiedUntil.firstIndex(where: { $0 <= span.top }) {
                    spans[next].column = free
                    occupiedUntil[free] = span.bottom
                } else {
                    spans[next].column = occupiedUntil.count
                    occupiedUntil.append(span.bottom)
                }
                limit = max(limit, span.bottom)
                next += 1
            } while next < spans.count && spans[next].top < limit

            for span in spans[first..<next] {
                result.append(WeekBlock(item: span.item, top: span.top, height: span.bottom - span.top,
                                         column: span.column, columns: occupiedUntil.count,
                                         continuesBefore: span.continuesBefore, continuesAfter: span.continuesAfter))
            }
            first = next
        }
        return result
    }
}
