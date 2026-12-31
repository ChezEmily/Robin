// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Extract repetition and its limit before parsing a single occurrence.
/// In “每周三下午两点到四点开组会，持续到6月底”, only 14:00–16:00
/// belongs to the event interval. The end of June belongs to its rule.
struct RepeatPhrase {
    let time: PhraseTime
    let rule: RepeatRule?

    private static let n = #"(?:[0-9]{1,3}|[零〇一二两三四五六七八九十]{1,3})"#
    private static let enDay = #"(?:mon(?:day)?|tue(?:sday)?|wed(?:nesday)?|thu(?:rsday)?|fri(?:day)?|sat(?:urday)?|sun(?:day)?)s?\b"#
    private static let week = #"(?:周|星期|礼拜)"#
    private static let unit = #"(?:工作日|天|日|周|星期|礼拜|月|年)"#
    static let hint = #"每(?:隔|逢)?\s*(?:\#(n)\s*)?个?\s*\#(unit)|双周|隔(?:天|日|周)|(?i:\b(?:daily|weekly|biweekly|monthly|yearly|annually|every\s+(?:(?:other|two|[0-9]+)\s+)?(?:weekdays?|weeks?|days?|months?|years?|\#(enDay)))\b)"#

    private static func frequency(_ s: inout String) -> RepeatRule? {
        let pattern = #"(?i)每(?:隔|逢)?\s*(\#(n))?\s*个?\s*(\#(unit))|(双周|隔天|隔日|隔周)|\b(?:every\s+(?:(other|two|[0-9]{1,3})\s+)?(weekdays?|weeks?|days?|months?|years?|(?=\#(enDay)))|(daily|weekly|biweekly|monthly|yearly|annually))\b"#
        guard let f = PhraseTime.matches(pattern, s).first else { return nil }
        let token = (f[2] + f[3] + f[5] + f[6]).lowercased()
        let amount = (f[1] + f[4]).lowercased()
        let interval = ["双周", "隔周", "隔天", "隔日", "biweekly"].contains(token) || ["other", "two"].contains(amount)
            ? 2 : amount.isEmpty ? 1 : PhraseTime.number(amount)
        guard (1...999).contains(interval) else { return nil }
        let kind: RepeatRule.Frequency
        var weekdays: [Int] = []
        let raw = s as NSString
        var tail = raw.substring(from: NSMaxRange(f.range))
        switch token {
        case "日", "天", "隔天", "隔日", "day", "days", "daily": kind = .daily
        case "工作日", "weekday", "weekdays":
            guard interval == 1 else { return nil }
            kind = .weekly
            weekdays = [2, 3, 4, 5, 6]
        case "月", "month", "months", "monthly": kind = .monthly
        case "年", "year", "years", "yearly", "annually": kind = .yearly
        default:
            kind = .weekly
            let chinese = #"(?:(?:每个?)?\#(week))?(?![一1]次)([一二三四五六日天]|[1-7](?![0-9:点时]|\s*(?:[-–—]|am\b|pm\b)))"#
            let dayToken = #"(?:\#(chinese)|(\#(enDay)))"#
            let days = ["日","一","二","三","四","五","六"]
            let english = ["sun","mon","tue","wed","thu","fri","sat"]
            // Adjacent day names are common in “周二周四” and “周一三五”.
            // In “周二三点” the second numeral belongs to the clock instead.
            let adjacent = #"(?=(?:\#(week))?[一二三四五六日天](?![点时年月号]))"#
            while weekdays.count < 7 {
                let join = weekdays.isEmpty ? #"^\s*(?:on\s+)?"# : #"^\s*(?:[、,，/和及与]|(?:,\s*)?and\s+|[至到]|through\s+|\#(adjacent))\s*"#
                guard let day = PhraseTime.matches("(?i)" + join + dayToken, tail).first else { break }
                guard let index = days.firstIndex(of: day[1] == "天" ? "日" : day[1]) ??
                    english.firstIndex(of: String(day[2].lowercased().prefix(3))) ?? Int(day[1]).map({ $0 % 7 })
                else { return nil }
                let next = index + 1
                if let previous = weekdays.last, day[0].range(of: #"(?i)[至到]|through"#, options: .regularExpression) != nil {
                    let distance = (next - previous + 7) % 7
                    guard distance > 0 else { return nil }
                    weekdays += (1...distance).map { (previous + $0 - 1) % 7 + 1 }
                } else { weekdays.append(next) }
                tail = (tail as NSString).substring(from: NSMaxRange(day.range))
            }
            guard Set(weekdays).count == weekdays.count,
                  PhraseTime.matches(#"(?i)^\s*(?:末|[、和及与/]\s*(?:\#(week))?[八九0-9]|[八九089](?![0-9:点时]|\s*(?:[-–—]|am\b|pm\b)))"#, tail).isEmpty
            else { return nil }
            weekdays.sort()
        }
        tail = tail.replacingOccurrences(of: #"^\s*(?:重复)?一次"#, with: "", options: .regularExpression)
        s = raw.substring(to: f.range.location) + " " + tail
        guard PhraseTime.matches(hint, s).isEmpty else { return nil }
        return RepeatRule(frequency: kind, interval: interval, weekdays: weekdays)
    }

    private static let monthName = #"(?:jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)"#

    private static func takeLimit(_ s: inout String, rule: inout RepeatRule, now: Date, cal: Calendar) -> Bool {
        let counts = PhraseTime.matches(#"(?i)(?:一共|总共|合计|共|重复|连续)\s*(?:开|上|举行)?\s*(\#(n))\s*次|\bfor\s+([0-9]{1,3})\s+(?:times?|occurrences?|sessions?)\b"#, s)
        let ymd = #"(?:(?:[0-9]{4}\s*[年./-]|[今明]年)\s*)?\#(n)\s*(?:月(?:底|末)|[月./-]\s*\#(n)(?:号|日)?)"#
        let en = #"(?:\#(monthName)\.?\s+[0-9]{1,2}(?:st|nd|rd|th)?(?:,?\s+[0-9]{4})?|(?:the\s+)?end\s+of\s+\#(monthName)(?:\s+[0-9]{4})?)\b"#
        let until = #"(?i)(?:(?:持续|重复|截止|截至|一?直)?(?:到|至)|(?:截止|截至)(?:日期)?(?:为|是|:)?|\b(?:until|through|ending(?:\s+on)?)\s+)\s*(\#(ymd)|(?:本|这个|下个?)?月[底末]|(?:今|明)?年[底末]|\#(en))(?![0-9:点时])(?:为止)?"#
        let endDates = PhraseTime.matches(until, s)
        let weeks = PhraseTime.matches(#"(?i)\bfor\s+([0-9]{1,3})\s+weeks?\b"#, s)
        guard counts.count + endDates.count + weeks.count <= 1 else { return false }
        if let m = weeks.first {
            // "For 8 weeks" means eight dates only when there is one event per week.
            guard rule.frequency == .weekly, rule.interval == 1, rule.weekdays.count <= 1 else { return false }
            rule.count = PhraseTime.number(m[1])
            PhraseTime.remove(weeks, from: &s)
        } else if let count = counts.first {
            rule.count = PhraseTime.number(count[1] + count[2])
            PhraseTime.remove(counts, from: &s)
        } else if let match = endDates.first {
            var value = match[1].lowercased()
            PhraseTime.remove(endDates, from: &s)
            if value.contains("月") && (value.hasPrefix("今年") || value.hasPrefix("明年")) {
                let year = cal.component(.year, from: now) + (value.hasPrefix("明") ? 1 : 0)
                value = String(year) + value.dropFirst()
            }
            if let enEnd = PhraseTime.matches(#"^(?:the\s+)?end\s+of\s+(\#(monthName))(?:\s+([0-9]{4}))?$"#, value).first {
                let suffix = enEnd[2].isEmpty ? "" : ", " + enEnd[2]
                // Without a year, this month's end is still ahead on its final day.
                let anchor = cal.dateInterval(of: .month, for: now)?.start ?? now
                guard let base = PhraseTime.parse(enEnd[1] + " 1" + suffix, now: anchor, calendar: cal).day else { return false }
                rule.until = monthEnd(base, cal: cal)
            } else if value.hasSuffix("底") || value.hasSuffix("末") {
                var anchor = cal.dateInterval(of: .month, for: now)?.start ?? now
                if value.contains("年") && !value.contains("月") {
                    guard let year = cal.date(byAdding: .year, value: value.contains("明") ? 1 : 0, to: now),
                          let end = cal.dateInterval(of: .year, for: year)?.end else { return false }
                    rule.until = cal.date(byAdding: .day, value: -1, to: end)
                } else {
                    if value.contains("下") {
                        guard let next = cal.date(byAdding: .month, value: 1, to: anchor) else { return false }
                        anchor = next
                    } else if value.count > 2 && !value.contains("本") && !value.contains("这") {
                        value.removeLast()
                        guard let first = PhraseTime.parse(value + "1日", now: anchor, calendar: cal).day else { return false }
                        anchor = first
                    }
                    rule.until = monthEnd(anchor, cal: cal)
                }
            } else {
                let date = PhraseTime.parse(value, now: now, calendar: cal)
                guard !date.needsConfirmation else { return false }
                rule.until = date.day
            }
            guard rule.until != nil else { return false }
        }
        // Do not silently turn a malformed or unsupported limit into forever.
        return PhraseTime.matches(#"(?:持续|直|截止|重复)[到至]|截至|截止日期|共\s*.{0,6}次|(?:连续|持续|重复|一共)\s*\#(n)\s*个?\s*\#(unit)|(?i:\b(?:until|through|ending|for\s+\d+\s+(?:times|days|weeks|months|years))\b)"#, s).isEmpty
    }

    private static func monthEnd(_ date: Date, cal: Calendar) -> Date? {
        guard let next = cal.dateInterval(of: .month, for: date)?.end else { return nil }
        return cal.date(byAdding: .day, value: -1, to: next)
    }

    static func parse(_ text: String, selected: Date, now: Date, calendar cal: Calendar) -> RepeatPhrase? {
        var s = text.folding(options: .widthInsensitive, locale: Locale(identifier: "zh_CN"))
        guard !PhraseTime.matches(hint, s).isEmpty else { return nil }
        func uncertain() -> RepeatPhrase {
            var draft = PhraseTime.parse(s, now: now, calendar: cal)
            if !draft.warnings.contains(PhraseTime.repeatReview) { draft.warnings.append(PhraseTime.repeatReview) }
            return RepeatPhrase(time: draft, rule: nil)
        }
        guard var rule = frequency(&s), takeLimit(&s, rule: &rule, now: now, cal: cal) else { return uncertain() }
        // An explicit starting week anchors the first selected weekday.
        s = s.replacingOccurrences(of: #"(?:从\s*)?(下下|下)个?\#(week)(?:开始|起)"#,
                                   with: "$1周一", options: .regularExpression)
        // An ordinal weekday (e.g. last Friday) cannot be expressed by a
        // fixed day of the month. Never turn it into a different schedule.
        if rule.frequency == .monthly || rule.frequency == .yearly {
            let ordinal = #"(?i)(?:第\s*\#(n)|最后\s*一?|倒数\s*\#(n))\s*个?\s*(?:\#(week)|工作日|天)|\b(?:first|second|third|fourth|fifth|last|[1-5](?:st|nd|rd|th))\s+(?:\#(enDay)|day\b)"#
            guard PhraseTime.matches(ordinal, s).isEmpty else { return uncertain() }
        }

        // Monthly rules follow the first occurrence's day of month. Skip
        // months in which the requested day doesn't exist, including Feb 29.
        var dayOfMonth: Int?
        if rule.frequency == .monthly {
            let days = PhraseTime.matches(#"(?i)(?<![年月0-9])(\#(n))\s*[号日]|\bon\s+(?:the\s+)?([0-9]{1,2})(?:st|nd|rd|th)?\b"#, s)
            if let m = days.first {
                guard days.count == 1 else { return uncertain() }
                dayOfMonth = PhraseTime.number(m[1] + m[2])
                PhraseTime.remove(days, from: &s)
            }
        }
        var draft = PhraseTime.parse(s, now: now, calendar: cal)
        let today = cal.startOfDay(for: now)
        let pastClock = draft.start.map { $0 < now } == true
        let base = cal.date(byAdding: .day, value: pastClock ? 1 : 0, to: today) ?? today
        guard !draft.needsDateConfirmation else { return uncertain() }
        if let d = dayOfMonth {
            guard draft.day == nil, (1...31).contains(d) else { return uncertain() }
            draft.day = cal.nextDate(after: base.addingTimeInterval(-1),
                                    matching: DateComponents(day: d, hour: 0), matchingPolicy: .strict)
            guard draft.day != nil else { return uncertain() }
        }
        if draft.day == nil && rule.frequency != .daily && rule.weekdays.isEmpty {
            // No anchor was stated. QuickEntry keeps the selected date in
            // the editor and explicitly asks for confirmation in this case.
            guard rule.isValid(for: selected, calendar: cal) else { return uncertain() }
            return RepeatPhrase(time: draft, rule: rule)
        }
        if draft.day != nil {
            draft.remainder = draft.remainder.replacingOccurrences(
                of: #"(?i)^(?:从\s*)?(?:开始|起)(?:[\s,，]+|$)|从\s+(?:开始|起)$|^(?:starting|beginning)\b\s*"#,
                with: "", options: .regularExpression)
        }
        guard let first = rule.firstStart(onOrAfter: draft.day ?? base, calendar: cal),
              rule.isValid(for: first, calendar: cal) else { return uncertain() }
        draft.day = cal.startOfDay(for: first)
        return RepeatPhrase(time: draft, rule: rule)
    }
}
