// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// A local preview of one date and one wall-clock interval. Unspecified
/// fields stay nil, so the editor can distinguish them from midnight.
struct PhraseTime {
    var day: Date?
    var start: Date?
    var end: Date?
    var allDay = false
    var remainder: String
    var warnings: [String] = []
    var needsConfirmation: Bool { !warnings.isEmpty }
    private(set) var durationMinutes: Int?
    private(set) var needsDateConfirmation = false
    static let repeatReview = "未应用重复规则，请核对首次日期、重复频率和结束条件。"

    // Keep lunar tokens out of the Gregorian parser, even when a date
    // is incomplete or the surrounding text is a meeting notice.
    private static let lunarPrefix = #"(?:农历|農曆|阴历|陰曆|(?i:\blunar\b(?=\s*(?:leap\b|[0-9０-９]))))"#
    private static let lunarStart = #"(?:[正冬腊臘]月|[闰閏](?=[正冬腊臘一二三四五六七八九十0-9月])|(?<![一二三四五六七八九十0-9])[一二三四五六七八九十0-9]{1,2}月(?:初[一二三四五六七八九十]|廿|卅))"#
    static var lunarHint: String { #"\#(lunarPrefix)|\#(lunarStart)"# }

    /// Read the original month, day and leap preference without normalizing
    /// a thirtieth day or a leap month to this year's actual calendar.
    static func lunarFields(in text: String) -> (month: Int, day: Int, leap: Bool, remainder: String)? {
        var s = text.folding(options: .widthInsensitive, locale: Locale(identifier: "zh_CN"))
        let prefix = #"(?:\#(lunarPrefix)\s*|(?=\#(lunarStart)))"#
        let month = #"(正|冬|腊|臘|[0-9]{1,2}|十[一二]?|[一二三四五六七八九])"#
        let day = #"(初?(?:[一二三四五六七八九]|十)|十[一二三四五六七八九]|(?:二十|廿)[一二三四五六七八九]?|三十|卅|[0-9]{1,2})"#
        let pattern = #"(?i)\#(prefix)(闰|閏|leap\b)?\s*\#(month)\s*[月/.]\s*\#(day)(?![0-9初廿卅一二三四五六七八九十])(?:日|号|號)?"#
        let tokens = matches(pattern, s)
        guard tokens.count == 1, let date = tokens.first else { return nil }
        remove(tokens, from: &s)
        // A second partial date must not become part of a person's name.
        let extraDate = #"\#(lunarHint)|[公阳陽][历曆]|[0-9一二三四五六七八九十]\s*(?:[年月日号]|[/.]\s*[0-9])|初[一二三四五六七八九十]|廿|卅|[和及或、/至到-]\s*[0-9一二三四五六七八九十]"#
        guard matches(extraDate, s).isEmpty else { return nil }
        let m = ["正": 1, "冬": 11, "腊": 12, "臘": 12][date[2]] ?? number(date[2])
        let d = date[3].replacingOccurrences(of: "初", with: "")
            .replacingOccurrences(of: "廿", with: "二十").replacingOccurrences(of: "卅", with: "三十")
        return (m, number(d), !date[1].isEmpty, s)
    }

    static func parse(_ text: String, now: Date, calendar: Calendar) -> Self {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = calendar.timeZone
        let today = cal.startOfDay(for: now)
        var result = PhraseTime(remainder: text)
        guard text.utf16.count <= 16_384 else {
            result.warnings.append("通知较长，请只保留一场会议的日期和时间。")
            return result
        }
        var s = text.folding(options: .widthInsensitive, locale: Locale(identifier: "zh_CN"))
        if !matches(lunarHint, s).isEmpty {
            result.warnings.append("请核对农历月日，每次只填写一个日期。")
            return result
        }
        if !matches(#"(?:每|隔)(?:个|两|一)?(?:周|星期|礼拜|月|日|天)|每逢|工作日|双周|单周|(?i:\b(?:weekly|monthly|daily|every(?:\s+other)?\s+(?:week|month|day|monday|tuesday|wednesday|thursday|friday|saturday|sunday))\b)"#, s).isEmpty {
            result.warnings.append(Self.repeatReview)
        }
        if !matches(#"周末|月底|月末|月初|下旬|上旬|中旬|下个?月(?![0-9零一二三四五六七八九十])"#, s).isEmpty {
            result.warnings.append("日期范围不明确，请指定哪一天。")
        }
        // Remove UTC offsets before parsing times, or +08:00 can become a
        // spurious second time. Do not silently substitute a foreign zone.
        let offsets = matches(#"(?i)(?:GMT|UTC)\s*([+\-−])\s*([0-9]{1,2})(?::?([0-9]{2}))?(?![0-9])"#, s)
        let beijing = #"(?:中国标准时间|中国时间|北京时间)(?:\s*[-–—]\s*(?:北京|上海)(?![大学]))?|(?i:China Standard Time|Beijing Time|Asia/Shanghai)"#
        let china = !matches(beijing, s).isEmpty
        remove(offsets, from: &s)
        replace(beijing, in: &s)
        let foreign = #"(?i)\b(?:UTC|GMT|[PEMC][DS]T|BST|CET|CEST|JST|KST|HKT|(?:Pacific|Eastern|Central|Mountain|London|Tokyo|Toronto|Sydney|New York|Hong Kong|Singapore|Japan)(?: Standard| Daylight)? Time)\b|(?:多伦多|美东|美西|纽约|美国|东京|日本|英国|伦敦|当地|太平洋|欧洲中部|北美东部)时间"#
        var wrongZone = !matches(foreign, s).isEmpty
        replace(foreign, in: &s)
        replace(#"[(（]\s*[)）]"#, in: &s)

        // Duration is read before dotted dates so that 1.5小时 stays 90 min.
        // Only normalize number words in a duration, never in a title such as "Table for two".
        let words = ["one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7,
                     "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "fifteen": 15,
                     "twenty": 20, "thirty": 30, "forty": 40, "forty-five": 45, "sixty": 60]
        let english = matches(#"(?i)\bfor\s+(?:([0-9]{1,3}(?:\.[0-9]{1,2})?)\s*|([a-z-]+)\s+)(hours?|hrs?|minutes?|mins?)\b"#, s)
        // Two independent "for" clauses are ambiguous, even if they would
        // produce a valid combined duration after conversion to 小时 and 分钟.
        if english.count > 1 {
            result.warnings.append("请核对时长或提醒时间。")
        } else if let m = english.first {
            let value = m[1].isEmpty ? words[m[2].lowercased()].map(String.init) : m[1]
            let unit = m[3].lowercased().hasPrefix("h") ? "小时" : "分钟"
            if let value, unit == "小时" || !value.contains(".") {
                s = (s as NSString).replacingCharacters(in: m.range, with: "\(value)\(unit)")
            }
        }
        let duration = result.takeDuration(&s)
        result.durationMinutes = duration
        for (word, date) in [("今", "今天"), ("明", "明天"), ("后", "后天")] {
            s = s.replacingOccurrences(of: word + "早", with: date + "上午")
                .replacingOccurrences(of: word + "晚", with: date + "晚上")
        }
        let allDay = #"全天|(?i:\ball[ -]day\b)"#
        result.allDay = !matches(allDay, s).isEmpty
        replace(allDay, in: &s)
        let invalidDay = result.takeDay(&s, today: today, cal: cal)
        let base = result.day ?? today
        let zone = cal.timeZone.secondsFromGMT(for: base)
        for offset in offsets {
            let value = (number(offset[2]) * 60 + number(offset[3])) * 60 * (offset[1] == "+" ? 1 : -1)
            if value != zone || number(offset[3]) >= 60 { wrongZone = true }
        }
        if wrongZone || (china && zone != 28800) {
            result.warnings.append("通知时区与本地时间不同或不明确，请换算后填写。")
            wrongZone = true
        }
        result.needsDateConfirmation = result.needsConfirmation
        result.takeTime(&s, day: base, cal: cal, duration: duration)
        if result.start == nil, result.day != nil, !matches(#"(?:周[一二三四五六日天]|[日号天])\s*(?:以|之)?前(?!往|去)"#, text).isEmpty {
            result.warnings.append("请确认截止日是否包含当天，并补充截止时刻。")
        }
        if wrongZone || invalidDay {
            result.start = nil
            result.end = nil
        }
        replace(#"[(（]\s*[)）]|\s+"#, in: &s)
        replace(#"[,，;；]\s*(?:打|开)?\s*$"#, in: &s)
        result.remainder = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return result
    }

    private static let digits = #"[零〇一二三四五六七八九十两0-9]{1,3}"#
    private static let period = #"(?:凌晨|清晨|早上|上午|中午|下午|傍晚|晚上|今晚|晚间|早|晚)"#
    private static let separator = #"(?:至|到|[-~～—–－→]+|(?i:\bto\b))"#

    // Shared with the recurrence extractor. Keep all ranges in UTF-16 so
    // replacing date tokens also works after an emoji or an accented title.
    struct Match {
        let range: NSRange
        let groups: [String]
        subscript(_ i: Int) -> String { groups[i] }
    }
    static func matches(_ expression: String, _ text: String) -> [Match] {
        let s = text as NSString
        let regex = try! NSRegularExpression(pattern: expression)
        return regex.matches(in: text, range: NSRange(location: 0, length: s.length)).map { match in
            Match(range: match.range, groups: (0..<match.numberOfRanges).map { i in
                let range = match.range(at: i)
                return range.location == NSNotFound ? "" : s.substring(with: range)
            })
        }
    }
    static func remove(_ matches: [Match], from text: inout String) {
        for m in matches.reversed() { text = (text as NSString).replacingCharacters(in: m.range, with: " ") }
    }
    private static func replace(_ pattern: String, in s: inout String, with value: String = " ") {
        s = s.replacingOccurrences(of: pattern, with: value, options: .regularExpression)
    }
    static func number(_ raw: String) -> Int {
        if raw.isEmpty { return 0 }
        if let value = Int(raw) { return value }
        let s = raw.replacingOccurrences(of: "两", with: "二").replacingOccurrences(of: "〇", with: "零")
        let tens = s.components(separatedBy: "十")
        if tens.count == 2 {
            let left = tens[0].isEmpty ? 1 : number(tens[0])
            return left * 10 + number(tens[1])
        }
        return s.reduce(0) { $0 * 10 + ($1.wholeNumberValue ?? 99) }
    }

    /// Return true for a stated but invalid date. This differs from a time
    /// without a date, for which the caller can supply the day selected.
    private mutating func takeDay(_ s: inout String, today: Date, cal: Calendar) -> Bool {
        let d = Self.digits
        let months = "Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec".lowercased().components(separatedBy: " ")
        let ymd = #"(?<![0-9])(?:([0-9]{4})\s*[年./\-]\s*)?(\#(d))\s*[月./\-]\s*(\#(d))(?:日|号|(?![0-9]))"#
        let english = #"(?i)\b(?:on\s+)?(Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|Jun(?:e)?|Jul(?:y)?|Aug(?:ust)?|Sep(?:t(?:ember)?)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?)\.?\s+([0-9]{1,2})(?:st|nd|rd|th)?(?:,?\s+([0-9]{4}))?\b(?!:)"#
        let relative = #"大后天|后天|明天|今天|明日|今日|昨天|(?i:\b(?:yesterday|today|(?:the\s+)?day\s+after\s+tomorrow|tomorrow)\b(?!['’]s\b))"#
        let weekday = #"((?:下下|下|本|这|上)个?)?(?:周|星期|礼拜)([一二三四五六日天1-7])|(?i:\b(?:on\s+)?(?:(next|this|last)\s+)?(mon(?:day)?|tue(?:sday)?|wed(?:nesday)?|thu(?:rsday)?|fri(?:day)?|sat(?:urday)?|sun(?:day)?)\b(?!\.[a-z]))"#
        let week = Self.matches(weekday, s).filter { match in
            // Short names can be ordinary title words, e.g. “Here Comes the Sun”.
            guard match[4].count == 3, match[3].isEmpty else { return true }
            let tail = (s as NSString).substring(from: NSMaxRange(match.range))
            return tail.range(of: #"(?i)^\s*,?\s*(?:(?:at|from)\s+)?[0-9]{1,2}(?::|\s*(?:am|pm)\b)"#,
                              options: .regularExpression) != nil
        }
        Self.remove(week, from: &s)
        let rel = Self.matches(relative, s)
        Self.remove(rel, from: &s)
        let eng = Self.matches(english, s)
        Self.remove(eng, from: &s)
        // Bare X-Y is more likely an interval than a date. Require either
        // the year or a slash, dot or Chinese month marker.
        let numeric = Self.matches(ymd, s).filter { !$0[1].isEmpty || !$0[0].contains("-") }
        Self.remove(numeric, from: &s)
        let count = numeric.count + rel.count + eng.count
        if count > 1 || week.count > 1 {
            warnings.append("识别到多个日期，请一次只填写一件事。")
            return true
        }
        if let r = rel.first {
            let delta = ["昨天": -1, "今天": 0, "今日": 0, "明天": 1, "明日": 1, "后天": 2, "大后天": 3,
                         "yesterday": -1, "today": 0, "tomorrow": 1][r[0].lowercased()] ?? 2
            day = cal.date(byAdding: .day, value: delta, to: today)
        } else if let m = numeric.first ?? eng.first {
            let year = eng.isEmpty ? Int(m[1]) : Int(m[3])
            let month = eng.isEmpty ? Self.number(m[2]) : ((months.firstIndex(of: String(m[1].lowercased().prefix(3))) ?? -1) + 1)
            let date = eng.isEmpty ? Self.number(m[3]) : Self.number(m[2])
            let first = year ?? cal.component(.year, from: today)
            for y in first...(first + (year == nil ? 8 : 0)) {
                let c = DateComponents(year: y, month: month, day: date)
                if y > 0, let candidate = cal.date(from: c), cal.date(candidate, matchesComponents: c),
                   year != nil || candidate >= today {
                    day = cal.startOfDay(for: candidate)
                    break
                }
            }
            if day == nil { warnings.append("日期无效，请核对年月日。"); return true }
        }
        if let w = week.first {
            let weekdays = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]
            let index = weekdays.firstIndex(of: String(w[4].lowercased().prefix(3))) ??
                (["天","日"].contains(w[2]) ? 6 : Self.number(w[2]) - 1)
            func mondayOffset(_ date: Date) -> Int { (cal.component(.weekday, from: date) + 5) % 7 }
            let prefix = w[1].replacingOccurrences(of: "个", with: "") + w[3].lowercased()
            var delta = index - mondayOffset(today)
            if let shift = ["下下": 2, "下": 1, "上": -1, "这": 0, "本": 0, "next": 1, "last": -1, "this": 0][prefix] { delta += 7 * shift }
            else if delta < 0 { delta += 7 }
            if let existing = day {
                if mondayOffset(existing) != index || (!prefix.isEmpty && cal.date(byAdding: .day, value: delta, to: today) != existing) {
                    warnings.append("日期与星期不一致，请核对。")
                }
            } else { day = cal.date(byAdding: .day, value: delta, to: today) }
        }
        return false
    }

    private mutating func takeDuration(_ s: inout String) -> Int? {
        let d = Self.digits
        let pattern = #"(?:(?:时长|持续|共|大约|约|用时)\s*|(?<![0-9点时]))(?:(\#(d)(?:\.[0-9]{1,2})?)\s*个?(半)?小时(半)?(?:\s*(\#(d))分钟)?|(半)个?小时|(\#(d))分钟)"#
        let durations = Self.matches(pattern, s)
        guard let m = durations.first else { return nil }
        if durations.count > 1 || !Self.matches(#"提前|倒计时|分钟后|小时后|分钟提醒|小时提醒"#, s).isEmpty {
            warnings.append("请核对时长或提醒时间。")
            return nil
        }
        Self.remove(durations, from: &s)
        let hours = Double(m[1]) ?? Double(Self.number(m[1]))
        let extra = [m[2], m[3], m[5]].contains("半") ? 30 : 0
        let minutes = Int((hours * 60).rounded()) + extra + Self.number(m[4]) + Self.number(m[6])
        guard (1...1440).contains(minutes) else { warnings.append("请核对行程时长。"); return nil }
        return minutes
    }

    private mutating func takeTime(_ s: inout String, day: Date, cal: Calendar, duration: Int?) {
        let p = Self.period, d = Self.digits, sep = Self.separator
        // Supply the omitted unit in forms like 下午2-4 and 7到9点.
        Self.replace(#"(\#(p))\s*(\#(d))\s*\#(sep)\s*(\#(d))(?![0-9:点时])"#, in: &s, with: "$1$2点到$3点")
        Self.replace(#"(?<![0-9:])(\#(d))\s*\#(sep)\s*(\#(d))(?=\s*(?:点|时|:|(?i:AM|PM)\b))"#, in: &s, with: "$1点到$2")
        let pattern = #"(?<![0-9:])(?i:\b(?:at|from)\s+)?(\#(p))?\s*(\#(d))\s*(?::\s*([0-9]{1,2})(?::[0-9]{2})?(?![0-9])|(?:点钟?|时(?!间))(半|一刻|三刻|\#(d)分?)?|(?=(?i:AM|PM)\b))\s*((?i:AM|PM)\b)?"#
        let times = Self.matches(pattern, s)
        if times.count > 2 {
            warnings.append("检测到多个时段，请一次填写一场。")
            return
        }
        let loose = Self.matches(#"凌晨|清晨|早上|上午|中午|下午|傍晚|晚上|晚间"#, s).first?[0]
        var tomorrow = false
        if times.count == 2 {
            let from = NSMaxRange(times[0].range)
            let between = (s as NSString).substring(with: NSRange(location: from, length: times[1].range.location - from))
            guard !Self.matches(#"^\s*\#(sep)\s*(次日|翌日|第二天)?\s*$"#, between).isEmpty else {
                warnings.append("时间不止一个，请确认起止时刻。")
                return
            }
            tomorrow = !Self.matches("次日|翌日|第二天", between).isEmpty
            s = (s as NSString).replacingCharacters(in: NSUnionRange(times[0].range, times[1].range), with: " ")
        } else { Self.remove(times, from: &s) }
        Self.replace(#"凌晨|清晨|早上|上午|中午|下午|傍晚|晚上|晚间"#, in: &s)
        guard let first = times.first else {
            if loose != nil { warnings.append("只识别到大致时段，请补充具体时间。") }
            if let duration { warnings.append("时长为 \(duration) 分钟，请补充开始时间。") }
            return
        }
        if allDay { allDay = false; warnings.append("同时出现全天和具体时间，请核对。") }
        var firstPeriod = first[1].isEmpty ? (first[5].isEmpty ? loose ?? "" : first[5].uppercased()) : first[1]
        // A single trailing marker often applies to an entire range, e.g. “2–3 PM”.
        if firstPeriod.isEmpty, times.count == 2, !times[1][5].isEmpty,
           (1...12).contains(Self.number(first[2])), (1...12).contains(Self.number(times[1][2])) {
            let suffix = times[1][5].uppercased()
            firstPeriod = Self.number(first[2]) % 12 <= Self.number(times[1][2]) % 12
                ? suffix : (suffix == "PM" ? "AM" : "PM")
        }
        func minutes(_ m: Match, inherit: String, isEnd: Bool) -> Int? {
            var h = Self.number(m[2])
            let min = ["半":30,"一刻":15,"三刻":45][m[4]] ?? Self.number(m[3] + m[4].replacingOccurrences(of: "分", with: ""))
            let period = !m[5].isEmpty ? m[5].uppercased() : (!m[1].isEmpty ? m[1] : inherit)
            guard min < 60, h < 24 || (isEnd && h == 24 && min == 0) else { return nil }
            if !m[5].isEmpty && !(1...12).contains(h) { return nil }
            if ["下午","晚上","傍晚","晚","晚间","PM"].contains(period), h < 12, h != 0 { h += 12 }
            if ["凌晨","AM"].contains(period), h == 12 { h = 0 }
            if period == "中午" && (1...5).contains(h) { h += 12 }
            return h * 60 + min
        }
        func wallClock(_ minute: Int) -> Date? {
            guard let base = cal.date(byAdding: .day, value: minute / 1440, to: day) else { return nil }
            var c = cal.dateComponents([.year, .month, .day], from: base)
            c.hour = minute / 60 % 24
            c.minute = minute % 60
            guard let value = cal.date(from: c), cal.date(value, matchesComponents: c) else { return nil }
            return value
        }
        guard let a = minutes(first, inherit: firstPeriod, isEnd: false), let initial = wallClock(a) else {
            warnings.append("开始时间无效，请重新填写。"); return
        }
        start = initial
        if firstPeriod.isEmpty && first[3].isEmpty && a < 12 * 60 {
            warnings.append("未注明上午或下午，请确认时间。")
        }
        if times.count == 2 {
            let last = times[1]
            let period = tomorrow || Self.number(last[2]) == 0 ? "" : firstPeriod
            guard var b = minutes(last, inherit: period, isEnd: true) else {
                warnings.append("结束时间无效，请重新填写。"); return
            }
            if tomorrow || (a >= 18 * 60 && b <= 6 * 60) { b += 1440 }
            guard b > a, let finish = wallClock(b) else {
                warnings.append("结束时间早于或等于开始时间，请确认是否跨天。"); return
            }
            end = finish
            if let duration, duration != b - a { warnings.append("时长与起止时间不一致，请核对。") }
        } else if let duration { end = initial.addingTimeInterval(Double(duration) * 60) }
    }
}
