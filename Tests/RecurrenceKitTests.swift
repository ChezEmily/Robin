// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import EventKit

// All rules and events stay in memory. No account queries or calendar writes.
@main
struct RecurrenceKitTests {
    private static func localCalendar(_ id: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: id)!
        return calendar
    }

    private static func civil(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0,
                              in c: Calendar) -> Date {
        c.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private static func roundTrips(_ c: Calendar) throws {
        let start = civil(2027, 1, 6, 15, in: c) // Wednesday
        let last = civil(2027, 6, 30, in: c)
        let store = EKEventStore()
        let event = EKEvent(eventStore: store)
        for rule in [
            RepeatRule(frequency: .daily), RepeatRule(frequency: .daily, interval: 999, count: 730),
            RepeatRule(frequency: .weekly, interval: 2, weekdays: [1, 2, 4], count: 8),
            RepeatRule(frequency: .weekly, weekdays: [2, 3, 4, 5, 6], until: last),
            RepeatRule(frequency: .weekly, interval: 2, until: last),
            RepeatRule(frequency: .monthly, interval: 2), RepeatRule(frequency: .yearly, count: 2)
        ] {
            let outbound = try rule.eventKitRule(start: start, allDay: false, calendar: c)
            event.isAllDay = false
            event.timeZone = c.timeZone
            event.startDate = start
            event.endDate = start.addingTimeInterval(3600)
            event.recurrenceRules = [outbound]
            let returned = event.recurrenceRules!.first!
            precondition(RepeatRule(eventKit: returned, start: start, calendar: c) == rule)
            if let until = rule.until {
                let expected = c.dateInterval(of: .day, for: until)!.end.addingTimeInterval(-1)
                precondition(returned.recurrenceEnd?.endDate == expected)
            }
            if let count = rule.count { precondition(returned.recurrenceEnd?.occurrenceCount == count) }
        }
        let today = civil(2027, 3, 14, in: c)
        let fullDay = RepeatRule(frequency: .daily, until: today)
        let stored = try fullDay.eventKitRule(start: c.startOfDay(for: start), allDay: true, calendar: c)
        let end = stored.recurrenceEnd!.endDate!
        precondition(c.isDate(end, inSameDayAs: today))
        let utc = localCalendar("GMT")
        precondition(utc.isDate(end, inSameDayAs: civil(2027, 3, 14, in: utc)))
        precondition(RepeatRule(eventKit: stored, start: today, calendar: c) == fullDay)
        let beforeLast = EKRecurrenceRule(recurrenceWith: .daily, interval: 1,
                                        end: EKRecurrenceEnd(end: civil(2027, 6, 30, 14, 59, in: c)))
        let bounded = RepeatRule(eventKit: beforeLast, start: start, calendar: c)
        precondition(bounded?.until == civil(2027, 6, 29, in: c))
    }

    private static func restrictions(_ c: Calendar) {
        let start = civil(2027, 1, 6, 15, in: c)
        for invalid in [
            RepeatRule(frequency: .daily, interval: 0), RepeatRule(frequency: .daily, interval: 1000),
            RepeatRule(frequency: .monthly, weekdays: [4]), RepeatRule(frequency: .yearly, count: 1),
            RepeatRule(frequency: .weekly, weekdays: [2]), RepeatRule(frequency: .weekly, weekdays: [4, 4]),
            RepeatRule(frequency: .weekly, weekdays: [4, 8]), RepeatRule(frequency: .weekly, weekdays: [0]),
            RepeatRule(frequency: .daily, until: civil(2027, 1, 5, in: c)),
            RepeatRule(frequency: .daily, count: 731),
            RepeatRule(frequency: .daily, until: civil(2027, 6, 30, in: c), count: 3)
        ] { precondition((try? invalid.eventKitRule(start: start, allDay: false, calendar: c)) == nil) }
        func imported(_ type: EKRecurrenceFrequency, days: [EKRecurrenceDayOfWeek]? = nil,
                      monthDays: [NSNumber]? = nil, months: [NSNumber]? = nil, yearDays: [NSNumber]? = nil,
                      positions: [NSNumber]? = nil, count: Int? = nil) -> RepeatRule? {
            let raw = EKRecurrenceRule(recurrenceWith: type, interval: 1, daysOfTheWeek: days,
                daysOfTheMonth: monthDays, monthsOfTheYear: months, weeksOfTheYear: nil,
                daysOfTheYear: yearDays, setPositions: positions, end: count.map(EKRecurrenceEnd.init(occurrenceCount:)))
            return RepeatRule(eventKit: raw, start: start, calendar: c)
        }
        precondition(imported(.monthly, monthDays: [6]) == RepeatRule(frequency: .monthly))
        precondition(imported(.yearly, monthDays: [6], months: [1]) == RepeatRule(frequency: .yearly))
        precondition(imported(.yearly, months: [1]) == RepeatRule(frequency: .yearly))
        precondition(imported(.monthly, monthDays: [6, 13]) == nil)
        precondition(imported(.yearly, months: [1, 3]) == nil)
        precondition(imported(.yearly, monthDays: [6]) == nil)
        precondition(imported(.monthly, days: [EKRecurrenceDayOfWeek(.wednesday, weekNumber: 1)]) == nil)
        precondition(imported(.monthly, monthDays: [6], positions: [-1]) == nil)
        precondition(imported(.yearly, yearDays: [6]) == nil)
        precondition(imported(.weekly, days: [EKRecurrenceDayOfWeek(.saturday)]) == nil)
        precondition(imported(.daily, count: 731) == nil)
    }

    private static func shiftsAndCounts(_ c: Calendar) {
        func date(_ day: Int) -> Date { civil(2027, 1, day, 13, in: c) }
        let alternate = RepeatRule(frequency: .weekly, interval: 2, weekdays: [1, 2, 4], count: 5)
        // Start Wed 6, Sun 10, Mon 18, Wed 20, Sun 24. Week begins Monday.
        for (n, day) in [6, 10, 18, 20, 24].enumerated() {
            precondition(alternate.remaining(from: date(6), including: date(day), calendar: c)?.count == 5 - n)
        }
        for day in [4, 7, 11, 13, 17, 25] {
            precondition(alternate.remaining(from: date(6), including: date(day), calendar: c) == nil)
        }
        let old = date(20), proposed = civil(2027, 1, 21, 16, 45, in: c)
        precondition(RepeatRule.shiftedStart(of: date(6), from: old, to: proposed, calendar: c) ==
                     civil(2027, 1, 7, 16, 45, in: c))
        precondition(alternate.shiftedWeekdays(from: old, to: proposed, calendar: c).weekdays == [2, 3, 5])
        let on31 = RepeatRule(frequency: .monthly, count: 3)
        precondition(on31.remaining(from: date(31), including: civil(2027, 2, 28, 13, in: c), calendar: c) == nil)
        precondition(on31.remaining(from: date(31), including: civil(2027, 5, 31, 13, in: c), calendar: c)?.count == 1)
        let leap = RepeatRule(frequency: .yearly, count: 4)
        precondition(leap.remaining(from: civil(2096, 2, 29, in: c), including: civil(2104, 2, 29, in: c), calendar: c)?.count == 3)
        let limited = RepeatRule(frequency: .daily, interval: 3, until: date(12))
        precondition(limited.remaining(from: date(6), including: date(12), calendar: c) == limited)
        precondition(limited.remaining(from: date(6), including: date(15), calendar: c) == nil)
    }

    static func main() throws {
        for id in ["Asia/Shanghai", "America/Toronto", "Pacific/Kiritimati", "Pacific/Honolulu"] {
            let c = localCalendar(id)
            try roundTrips(c)
            restrictions(c)
            shiftsAndCounts(c)
        }
        let ca = localCalendar("America/Toronto")
        let first = civil(2027, 3, 7, 2, 30, in: ca), later = civil(2027, 3, 21, 2, 30, in: ca)
        let sunday = RepeatRule(frequency: .weekly, count: 3)
        precondition(sunday.remaining(from: first, including: later, calendar: ca)?.count == 2)
        precondition(RepeatRule.shiftedStart(of: civil(2027, 3, 14, 8, in: ca),
            from: civil(2027, 3, 21, 8, in: ca), to: later, calendar: ca) == nil)
        print("PASS EventKit recurrence conversion, inclusive limits and protected complex rules in 4 time zones")
        print("PASS recurring series moves, partial weeks, count splits, short months, leap dates and DST")
    }
}
