// SPDX-License-Identifier: GPL-3.0-only
import EventKit
import Foundation

private enum RepeatConversionError: Error { case invalidRule }

extension RepeatRule {
    /// A weekly draft can choose days after the original selection. The caller
    /// must move DTSTART first: RFC 5545 leaves a mismatched DTSTART undefined.
    func eventKitRule(start: Date, allDay: Bool,
                      calendar: Calendar = Calendar(identifier: .gregorian)) throws -> EKRecurrenceRule {
        guard calendar.identifier == .gregorian, isValid(for: start, calendar: calendar),
              firstStart(onOrAfter: start, calendar: calendar) == start else {
            throw RepeatConversionError.invalidRule
        }
        let type: EKRecurrenceFrequency
        switch frequency {
        case .daily: type = .daily
        case .weekly: type = .weekly
        case .monthly: type = .monthly
        case .yearly: type = .yearly
        }
        let end: EKRecurrenceEnd?
        if let count {
            end = EKRecurrenceEnd(occurrenceCount: count)
        } else if let until {
            guard let day = calendar.dateInterval(of: .day, for: until) else {
                throw RepeatConversionError.invalidRule
            }
            // UNTIL includes the last start. For a floating all-day event keep
            // the bound on that date both locally and if reduced to a UTC date.
            var last = day.end.addingTimeInterval(-1)
            if allDay {
                var utc = Calendar(identifier: .gregorian)
                utc.timeZone = TimeZone(secondsFromGMT: 0)!
                let date = calendar.dateComponents([.year, .month, .day], from: until)
                guard let midnight = utc.date(from: date),
                      let utcDay = utc.dateInterval(of: .day, for: midnight) else {
                    throw RepeatConversionError.invalidRule
                }
                last = min(last, utcDay.end.addingTimeInterval(-1))
            }
            guard last >= start else { throw RepeatConversionError.invalidRule }
            end = EKRecurrenceEnd(end: last)
        } else { end = nil }
        guard !weekdays.isEmpty else {
            return EKRecurrenceRule(recurrenceWith: type, interval: interval, end: end)
        }
        let days = weekdays.sorted().compactMap { EKWeekday(rawValue: $0) }.map { EKRecurrenceDayOfWeek($0) }
        guard days.count == weekdays.count else { throw RepeatConversionError.invalidRule }
        return EKRecurrenceRule(recurrenceWith: type, interval: interval, daysOfTheWeek: days,
            daysOfTheMonth: nil, monthsOfTheYear: nil, weeksOfTheYear: nil, daysOfTheYear: nil,
            setPositions: nil, end: end)
    }

    /// Returning nil keeps rules which cannot be round-tripped read-only.
    init?(eventKit rule: EKRecurrenceRule, start: Date,
          calendar: Calendar = Calendar(identifier: .gregorian)) {
        guard calendar.identifier == .gregorian, rule.calendarIdentifier == "gregorian",
              start.timeIntervalSinceReferenceDate.isFinite,
              rule.setPositions?.isEmpty != false, rule.daysOfTheYear?.isEmpty != false,
              rule.weeksOfTheYear?.isEmpty != false else { return nil }
        let days = rule.daysOfTheWeek ?? []
        let monthDays = rule.daysOfTheMonth ?? []
        let months = rule.monthsOfTheYear ?? []
        let frequency: Frequency
        switch rule.frequency {
        case .daily:
            guard days.isEmpty, monthDays.isEmpty, months.isEmpty else { return nil }
            frequency = .daily
        case .weekly:
            guard monthDays.isEmpty, months.isEmpty, days.allSatisfy({ $0.weekNumber == 0 }),
                  rule.interval == 1 || [0, 2].contains(rule.firstDayOfTheWeek) else { return nil }
            frequency = .weekly
        case .monthly, .yearly:
            let annual = rule.frequency == .yearly
            // YEARLY with BYMONTHDAY alone can recur in several months.
            guard days.isEmpty, annual || months.isEmpty,
                  !annual || monthDays.isEmpty || !months.isEmpty,
                  months.isEmpty || months == [NSNumber(value: calendar.component(.month, from: start))],
                  monthDays.isEmpty || monthDays == [NSNumber(value: calendar.component(.day, from: start))]
            else { return nil }
            frequency = annual ? .yearly : .monthly
        @unknown default: return nil
        }
        self.init(frequency: frequency, interval: rule.interval, weekdays: days.map { $0.dayOfTheWeek.rawValue }.sorted())
        if let end = rule.recurrenceEnd {
            if let limit = end.endDate {
                guard end.occurrenceCount == 0, limit.timeIntervalSinceReferenceDate.isFinite,
                      limit >= start else { return nil }
                // An imported timed rule may end before its usual start on
                // the last day. Expanding that civil day must not add an event.
                let day = calendar.startOfDay(for: limit)
                if Self.clock(limit, calendar) < Self.clock(start, calendar) {
                    guard let previous = calendar.date(byAdding: .day, value: -1, to: day) else { return nil }
                    until = calendar.startOfDay(for: previous)
                } else { until = day }
            } else { count = end.occurrenceCount }
        }
        guard isValid(for: start, calendar: calendar),
              firstStart(onOrAfter: start, calendar: calendar) == start else { return nil }
    }

    private static func clock(_ date: Date, _ calendar: Calendar) -> (Int, Int, Int) {
        let parts = calendar.dateComponents([.hour, .minute, .second], from: date)
        return (parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0)
    }

    /// Move the first date by the same number of civil days as the selected
    /// occurrence. Preserve the proposed wall clock across a DST boundary.
    static func shiftedStart(of start: Date, from occurrence: Date, to proposed: Date,
                             calendar: Calendar = Calendar(identifier: .gregorian)) -> Date? {
        guard [start, occurrence, proposed].allSatisfy({ $0.timeIntervalSinceReferenceDate.isFinite }),
              let delta = calendar.dateComponents([.day], from: calendar.startOfDay(for: occurrence),
                                                  to: calendar.startOfDay(for: proposed)).day,
              let day = calendar.date(byAdding: .day, value: delta, to: calendar.startOfDay(for: start)) else {
            return nil
        }
        if occurrence == proposed { return start }
        if calendar.isDate(day, inSameDayAs: proposed) { return proposed }
        let time = clock(proposed, calendar)
        var fields = calendar.dateComponents([.year, .month, .day], from: day)
        (fields.hour, fields.minute, fields.second) = time
        guard let result = calendar.date(from: fields), calendar.date(result, matchesComponents: fields)
        else { return nil }
        return result
    }

    func shiftedWeekdays(from occurrence: Date, to proposed: Date,
                         calendar: Calendar = Calendar(identifier: .gregorian)) -> RepeatRule {
        guard frequency == .weekly, !weekdays.isEmpty else { return self }
        let delta = calendar.component(.weekday, from: proposed) - calendar.component(.weekday, from: occurrence)
        guard delta != 0 else { return self }
        var copy = self
        copy.weekdays = weekdays.map { ($0 - 1 + delta + 7) % 7 + 1 }.sorted()
        return copy
    }

    /// Count matching recurrence slots from DTSTART, not visible events:
    /// exclusions still consume their slot. A remainder of one is a single event.
    func remaining(from start: Date, including occurrence: Date,
                   calendar c: Calendar = Calendar(identifier: .gregorian)) -> RepeatRule? {
        guard isValid(for: start, calendar: c), firstStart(onOrAfter: start, calendar: c) == start,
              occurrence.timeIntervalSinceReferenceDate.isFinite, occurrence >= start,
              Self.clock(start, c) == Self.clock(occurrence, c),
              until.map({ c.compare(occurrence, to: $0, toGranularity: .day) != .orderedDescending }) ?? true
        else { return nil }
        let unit: Calendar.Component
        var offsets = [0], step = interval
        switch frequency {
        case .daily: unit = .day
        case .weekly:
            unit = .day
            step *= 7
            if !weekdays.isEmpty {
                // EventKit uses Monday as WKST for multi-week intervals.
                let mondayIndex = (c.component(.weekday, from: start) + 5) % 7
                offsets = weekdays.map { ($0 + 5) % 7 - mondayIndex }.sorted()
            }
        case .monthly: unit = .month
        case .yearly: unit = .year
        }
        let origin = c.startOfDay(for: start), target = c.startOfDay(for: occurrence)
        guard let distance = c.dateComponents([unit], from: origin, to: target).value(for: unit),
              distance >= 0, offsets.contains(where: { (distance - $0).isMultiple(of: step) }),
              let check = c.date(byAdding: unit, value: distance, to: start), c.isDate(check, inSameDayAs: target)
        else { return nil }
        let day = c.component(.day, from: start)
        if unit != .day && c.component(.day, from: target) != day { return nil }
        guard let count else { return self }
        var left = count
        // A weekday before the original weekday uses a negative offset in
        // its Monday-based week. Include the last such week, even if partial.
        let lastBase = distance - (offsets.first ?? 0)
        let usualTime = Self.clock(start, c)
        for base in stride(from: 0, through: lastBase, by: step) {
            for offset in offsets {
                let index = base + offset
                guard index >= 0, index < distance else { continue }
                guard let date = c.date(byAdding: unit, value: index, to: start) else { return nil }
                // RFC 5545: skip missing local times, February 29 in common
                // years, and the 31st of short months, without using a slot.
                if unit != .day && c.component(.day, from: date) != day { continue }
                if Self.clock(date, c) != usualTime { continue }
                left -= 1
                guard left > 0 else { return nil }
            }
        }
        var result = self
        result.count = left
        return result
    }
}
