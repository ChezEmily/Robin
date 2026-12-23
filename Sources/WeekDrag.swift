// SPDX-License-Identifier: GPL-3.0-only
import Foundation

enum WeekDragKind {
    case move, start, end
}

enum WeekDrag {
    static let stepMinutes = 15

    /// Both deltas are relative to the original mouse-down snapshot. A nil
    /// result means there is no valid change to preview or write.
    static func adjusted(_ item: DeadlineItem, kind: WeekDragKind, days: Int, steps: Int,
                         timeZone: TimeZone = .current) -> DeadlineItem? {
        guard item.special == nil, item.completedAt == nil, days != 0 || steps != 0,
              item.due.timeIntervalSinceReferenceDate.isFinite,
              item.end?.timeIntervalSinceReferenceDate.isFinite != false else { return nil }
        let duration = item.end.map { $0.timeIntervalSince(item.due) }
        if let duration, duration <= 0 { return nil }
        var result = item
        if item.allDay == true {
            // Keep the exclusive end at the same civil boundary on 23/25-hour days.
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = timeZone
            guard kind == .move, days != 0, let end = item.end,
                  let start = cal.date(byAdding: .day, value: days, to: item.due),
                  let finish = cal.date(byAdding: .day, value: days, to: end),
                  finish > start else { return nil }
            result.due = start
            result.end = finish
        } else if kind == .move {
            guard let start = shift(item.due, days: days, steps: steps, in: timeZone) else { return nil }
            result.due = start
            result.end = duration.map { start.addingTimeInterval($0) }
        } else {
            guard steps != 0, let end = item.end, let duration else { return nil }
            let minimum = min(Double(stepMinutes * 60), duration)
            if kind == .start {
                guard let start = shift(item.due, days: 0, steps: steps, in: timeZone) else { return nil }
                result.due = min(start, end.addingTimeInterval(-minimum))
            } else {
                guard let finish = shift(end, days: 0, steps: steps, in: timeZone) else { return nil }
                result.end = max(finish, item.due.addingTimeInterval(minimum))
            }
        }
        return result.due == item.due && result.end == item.end ? nil : result
    }

    /// WeekLayout uses 24 equal wall-clock rows. Resolve the target using
    /// the original UTC offset first, preserving fractions and the occurrence
    /// of a repeated hour. Reject drops into a nonexistent spring-forward time.
    private static func shift(_ date: Date, days: Int, steps: Int, in zone: TimeZone) -> Date? {
        let delta = Double(days) * 86_400 + Double(steps) * Double(stepMinutes * 60)
        let tentative = date.addingTimeInterval(delta)
        let offset = zone.secondsFromGMT(for: tentative)
        let correction = zone.secondsFromGMT(for: date) - offset
        let target = tentative.addingTimeInterval(Double(correction))
        return zone.secondsFromGMT(for: target) == offset ? target : nil
    }
}
