// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Labels for the same civil date the Mac displays, even when travelling.
/// Holiday names follow national statutory dates. Rest/work flags come only
/// from published mainland schedules and never from weekends or estimates.
struct ChineseDay {
    let lunar: String
    let holiday: String?
    let isRest: Bool
    let isWork: Bool
    let detail: String
    private let englishLunar: String
    private let englishDetail: String

    // Keep the calendar facts independent of the language chosen for display.
    var lunarLabel: String { L(lunar, englishLunar) }
    var holidayLabel: String? {
        holiday.map { L($0, Self.englishHoliday($0, short: true)) }
    }
    var detailLabel: String { L(detail, englishDetail) }
    var shiftLabel: String { isWork ? L("班", "Work") : isRest ? L("休", "Off") : "" }

    private static func englishHoliday(_ name: String, short: Bool = false) -> String {
        switch name {
        case "元旦": return short ? "New Year" : "New Year’s Day"
        case "春节": return short ? "Lunar NY" : "Lunar New Year"
        case "除夕": return short ? "LNY Eve" : "Lunar New Year’s Eve"
        case "清明节": return short ? "Qingming" : "Qingming Festival"
        case "劳动节": return "Labor Day"
        case "端午节": return short ? "Dragon Boat" : "Dragon Boat Festival"
        case "中秋节": return short ? "Mid-Autumn" : "Mid-Autumn Festival"
        case "国庆节": return "National Day"
        case "国庆节、中秋节": return "National Day and Mid-Autumn Festival"
        default: return name
        }
    }

    private static let months = ["正月","二月","三月","四月","五月","六月","七月","八月","九月","十月","冬月","腊月"]
    private static let days = [
        "初一","初二","初三","初四","初五","初六","初七","初八","初九","初十",
        "十一","十二","十三","十四","十五","十六","十七","十八","十九","二十",
        "廿一","廿二","廿三","廿四","廿五","廿六","廿七","廿八","廿九","三十"
    ]

    // 国务院办公厅关于部分节假日安排的通知（政府网站转载）
    // 2025 https://www.forestry.gov.cn/c/www/szxx/594663.jhtml
    // 2026 https://www.beijing.gov.cn/cs/gncs/zcwj/202603/t20260327_4568275.html
    // 2027 https://chinajob.mohrss.gov.cn/h5/c/2026-11-09/635850.shtml
    private struct Break {
        let label: String
        let dates: ClosedRange<Int>  // yyyymmdd, inclusive
        let shifts: [Int]
        init(_ label: String, _ dates: ClosedRange<Int>, _ shifts: [Int] = []) {
            self.label = label
            self.dates = dates
            self.shifts = shifts
        }
    }
    private static let breaks = [
        Break("元旦", 20250101...20250101),
        Break("春节", 20250128...20250204, [20250126, 20250208]),
        Break("清明节", 20250404...20250406),
        Break("劳动节", 20250501...20250505, [20250427]),
        Break("端午节", 20250531...20250602),
        Break("国庆节、中秋节", 20251001...20251008, [20250928, 20251011]),

        Break("元旦", 20260101...20260103, [20260104]),
        Break("春节", 20260215...20260223, [20260214, 20260228]),
        Break("清明节", 20260404...20260406),
        Break("劳动节", 20260501...20260505, [20260509]),
        Break("端午节", 20260619...20260621),
        Break("中秋节", 20260925...20260927),
        Break("国庆节", 20261001...20261007, [20260920, 20261010]),

        Break("元旦", 20270101...20270103),
        Break("春节", 20270205...20270213, [20270131, 20270214]),
        Break("清明节", 20270403...20270405),
        Break("劳动节", 20270501...20270505, [20270508]),
        Break("端午节", 20270609...20270609),
        Break("中秋节", 20270915...20270915),
        Break("国庆节", 20271001...20271007, [20270926, 20271009])
    ]

    // Qingming starts at an apparent solar longitude of 15 degrees.
    // Use the US Naval Observatory's approximate solar coordinates, evaluated
    // at the two China Standard Time midnights surrounding the local date.
    // https://aa.usno.navy.mil/faq/sun_approx
    // Limit this approximation to the April dates and years tested. It is
    // independent of official days off and is not used to predict their dates.
    private static func isQingming(year: Int, chinaNoon: Date) -> Bool {
        guard (2025...2040).contains(year) else { return false }
        let j2000 = 946_728_000.0  // 2000-01-01 12:00 UTC in Unix seconds
        let days = (chinaNoon.timeIntervalSince1970 - j2000) / 86_400
        func longitude(_ d: Double) -> Double {
            let anomaly = (357.529 + 0.98560028 * d) * .pi / 180
            let mean = 280.459 + 0.98564736 * d
            return (mean + 1.915 * sin(anomaly) + 0.020 * sin(2 * anomaly))
                .truncatingRemainder(dividingBy: 360)
        }
        // Solar longitude increases without crossing 0 degrees in early April.
        return longitude(days - 0.5) <= 15 && longitude(days + 0.5) > 15
    }

    init(_ date: Date) { self.init(date, timeZone: .autoupdatingCurrent) }

    init(_ date: Date, timeZone: TimeZone) {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = timeZone
        let local = gregorian.dateComponents([.year, .month, .day], from: date)
        let year = local.year!, md = local.month! * 100 + local.day!
        let key = year * 10000 + md

        // Matching China noon by local Y/M/D avoids moving a holiday to the
        // next or previous column when a user changes the system time zone.
        gregorian.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        var chinese = Calendar(identifier: .chinese)
        chinese.timeZone = gregorian.timeZone
        var components = local
        components.hour = 12
        let noon = gregorian.date(from: components)!
        let lunarDate = chinese.dateComponents([.month, .day, .isLeapMonth], from: noon)
        let m = lunarDate.month!, d = lunarDate.day!
        let leap = lunarDate.isLeapMonth == true
        lunar = (leap ? "闰" : "") + Self.months[m-1] + Self.days[d-1]
        englishLunar = (leap ? "Leap " : "Lunar ") + "\(m)/\(d)"

        // 全国年节及纪念日放假办法 第二条 (effective 2025-01-01)
        // https://xzfg.moj.gov.cn/front/law/detail?LawID=1737
        var names = [String]()
        if year >= 2025 {
            if !leap {
                switch (m, d) {
                case (1, 1...3): names.append("春节")
                case (5, 5): names.append("端午节")
                case (8, 15): names.append("中秋节")
                default: break
                }
            }
            if m == 12 && d >= 29, let tomorrow = gregorian.date(byAdding: .day, value: 1, to: noon) {
                let next = chinese.dateComponents([.month, .day, .isLeapMonth], from: tomorrow)
                if next.month == 1 && next.day == 1 && next.isLeapMonth != true { names.append("除夕") }
            }
            switch md {
            case 101: names.append("元旦")
            case 403...406 where Self.isQingming(year: year, chinaNoon: noon): names.append("清明节")
            case 501, 502: names.append("劳动节")
            case 1001...1003: names.append("国庆节")
            default: break
            }
        }
        holiday = names.first
        let rest = Self.breaks.first { $0.dates.contains(key) }
        let shift = Self.breaks.first { $0.shifts.contains(key) }
        isRest = rest != nil
        isWork = shift != nil
        var parts = ["农历" + lunar]
        if !names.isEmpty { parts.append(names.joined(separator: "、") + "（法定节假日）") }
        if let rest { parts.append(names.isEmpty ? rest.label + "假期" : "放假") }
        if let shift { parts.append(shift.label + "调休补班") }
        detail = parts.joined(separator: " · ")

        var translated = ["Lunar calendar, " + (leap ? "leap " : "") + "month \(m), day \(d)"]
        if !names.isEmpty {
            translated.append(names.map { Self.englishHoliday($0) }.joined(separator: ", ") + " (public holiday in China)")
        }
        if let rest { translated.append(names.isEmpty ? Self.englishHoliday(rest.label) + " break" : "Day off") }
        if let shift { translated.append("Make-up workday for " + Self.englishHoliday(shift.label)) }
        englishDetail = translated.joined(separator: " · ")
    }
}
