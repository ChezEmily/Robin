// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import os

struct DateOptions: Codable, Equatable, Sendable {
    enum Surface { case note, week, month }
    var lunar = true
    var festivals = true
    var terms = true
    var holidays = true
    var shifts = true
    var note = true
    var week = true
    var month = true

    static let key = "date.options.v1"
    private static let storage = OSAllocatedUnfairLock(initialState: DateOptions())
    static var current: Self { storage.withLock { $0 } }
    static func load(_ defaults: UserDefaults) {
        let value = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? Self()
        storage.withLock { $0 = value }
    }
    func save(_ defaults: UserDefaults) {
        defaults.set(try? JSONEncoder().encode(self), forKey: Self.key)
        Self.storage.withLock { $0 = self }
    }
    func forSurface(_ surface: Surface) -> Self {
        let visible = surface == .note ? note : (surface == .week ? week : month)
        return visible ? self : Self(lunar: false, festivals: false, terms: false, holidays: false, shifts: false)
    }
}


/// Labels for the same civil date the Mac displays, even when travelling.
/// Keep traditional festivals and solar terms separate from statutory
/// holidays. Rest/work flags come only
/// from published mainland schedules and never from weekends or estimates.
struct ChineseDay {
    let lunar: String
    let holiday: String?
    let festival: String?
    private let term: SolarTerms.Name?
    var solarTerm: String? { term?.zh }
    private let observances: [String]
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

    var hasFestival: Bool { !observances.isEmpty }
    var hasOccasion: Bool { hasFestival || term != nil }

    // Qingming is both a festival and a solar term. Use one heading but
    // retain both meanings in the full date description.
    func occasionLabel(compact: Bool) -> String? {
        guard hasOccasion else { return nil }
        var labels = observances.map { L($0, Self.englishHoliday($0, short: true)) }
        if let term, !observances.contains("清明节") {
            labels.append(L(term.zh, compact ? term.brief : term.en))
        }
        if compact && labels.count > 1 {
            if AppLanguage.isEnglish { return labels[0] + " +" }
            return labels.map { name in
                if name.hasSuffix("小年") { return "小年" }
                return name.count == 3 && name.hasSuffix("节") ? String(name.dropLast()) : name
            }.joined(separator: "·")
        }
        return labels.joined(separator: " · ")
    }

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
        case "元宵节": return short ? "Lantern" : "Lantern Festival"
        case "龙抬头": return short ? "Longtaitou" : "Dragon Head-Raising Festival"
        case "上巳节": return short ? "Shangsi" : "Shangsi Festival"
        case "七夕节": return short ? "Qixi" : "Qixi Festival"
        case "中元节": return short ? "Zhongyuan" : "Ghost Festival"
        case "重阳节": return short ? "Chongyang" : "Double Ninth Festival"
        case "寒衣节": return short ? "Hanyi" : "Winter Clothing Festival"
        case "下元节": return short ? "Xiayuan" : "Xiayuan Festival"
        case "腊八节": return short ? "Laba" : "Laba Festival"
        case "北方小年": return short ? "Xiaonian N" : "Little New Year (North)"
        case "南方小年": return short ? "Xiaonian S" : "Little New Year (South)"
        default: return name
        }
    }

    // Traditional month/day pairs apply only to the regular month.
    // https://www.beijing.gov.cn/tsbj/zjhd/202010/t20201022_2117746.html
    // https://wlt.hubei.gov.cn/hbsfwzwhycw/mtgz/xwdt/202402/t20240202_5073054.shtml
    private static let lunarFestivals = [
        101: "春节", 115: "元宵节", 202: "龙抬头", 303: "上巳节", 505: "端午节",
        707: "七夕节", 715: "中元节", 815: "中秋节", 909: "重阳节", 1001: "寒衣节",
        1015: "下元节", 1208: "腊八节", 1223: "北方小年", 1224: "南方小年"
    ]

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

    init(_ date: Date) { self.init(date, timeZone: .autoupdatingCurrent) }

    init(_ date: Date, on surface: DateOptions.Surface) {
        self.init(date, timeZone: .autoupdatingCurrent, options: DateOptions.current.forSurface(surface))
    }

    init(_ date: Date, timeZone: TimeZone, options: DateOptions = DateOptions()) {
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
        var lunarDate = chinese.dateComponents([.month, .day, .isLeapMonth], from: noon)
        // Some macOS releases return a day zero near a midnight new moon
        // (2057-09-28, 2097-08-07). Preserve the sequence 29, 30, 1.
        if lunarDate.day == 0, let yesterday = gregorian.date(byAdding: .day, value: -1, to: noon) {
            lunarDate = chinese.dateComponents([.month, .day, .isLeapMonth], from: yesterday)
            lunarDate.day = (lunarDate.day ?? 29) + 1
        }
        let m = lunarDate.month!, d = min(30, max(1, lunarDate.day!))
        let leap = lunarDate.isLeapMonth == true
        lunar = !options.lunar ? "" : (leap ? "闰" : "") + Self.months[m-1] + Self.days[d-1]
        englishLunar = !options.lunar ? "" : (leap ? "Leap " : "Lunar ") + "\(m)/\(d)"
        let rawTerm = SolarTerms.term(year: year, month: local.month!, day: local.day!)
        term = options.terms ? rawTerm : nil
        let qingming = rawTerm?.zh == "清明"
        if m == 12, d >= 29, let tomorrow = gregorian.date(byAdding: .day, value: 1, to: noon) {
            let next = chinese.dateComponents([.month, .day, .isLeapMonth], from: tomorrow)
            festival = next.month == 1 && next.day == 1 && next.isLeapMonth != true ? "除夕" : nil
        } else {
            festival = leap ? nil : Self.lunarFestivals[m * 100 + d]
        }

        // 全国年节及纪念日放假办法 第二条 (effective 2025-01-01)
        // https://xzfg.moj.gov.cn/front/law/detail?LawID=1737
        var names = [String]()
        if year >= 2025 {
            if !leap && m == 1 && d <= 3 { names.append("春节") }
            if let festival, ["端午节", "中秋节", "除夕"].contains(festival) { names.append(festival) }
            if qingming { names.append("清明节") }
            switch md {
            case 101: names.append("元旦")
            case 501, 502: names.append("劳动节")
            case 1001...1003: names.append("国庆节")
            default: break
            }
        }
        if !options.holidays { names.removeAll() }
        holiday = names.first
        let folk = (options.festivals ? festival : nil).flatMap { names.contains($0) ? nil : $0 }
        observances = names + [folk].compactMap { $0 }
        let rest = options.shifts ? Self.breaks.first { $0.dates.contains(key) } : nil
        let shift = options.shifts ? Self.breaks.first { $0.shifts.contains(key) } : nil
        isRest = rest != nil
        isWork = shift != nil
        var parts = options.lunar ? ["农历" + lunar] : []
        if let folk { parts.append(folk) }
        if let term, !names.contains("清明节") { parts.append(term.zh + "（节气）") }
        if !names.isEmpty {
            parts.append(names.joined(separator: "、") + (qingming && options.terms ? "（节气、法定节假日）" : "（法定节假日）"))
        }
        if let rest { parts.append(names.isEmpty ? rest.label + "假期" : "放假") }
        if let shift { parts.append(shift.label + "调休补班") }
        detail = parts.joined(separator: " · ")

        var translated = options.lunar ? ["Lunar calendar, " + (leap ? "leap " : "") + "month \(m), day \(d)"] : []
        if let folk { translated.append(Self.englishHoliday(folk)) }
        if let term, !names.contains("清明节") { translated.append(term.en + " (solar term)") }
        if !names.isEmpty {
            translated.append(names.map { Self.englishHoliday($0) }.joined(separator: ", ")
                + (qingming && options.terms ? " (solar term and public holiday in China)" : " (public holiday in China)"))
        }
        if let rest { translated.append(names.isEmpty ? Self.englishHoliday(rest.label) + " break" : "Day off") }
        if let shift { translated.append("Make-up workday for " + Self.englishHoliday(shift.label)) }
        englishDetail = translated.joined(separator: " · ")
    }
}

/// Each successive term occurs at apparent solar longitude (285 + 15*i)°.
/// Dates are China civil dates (UTC+8), not the instant in the device zone.
/// https://www.hko.gov.hk/en/gts/time/24solarterms.htm
private enum SolarTerms {
    struct Name {
        let zh, en, brief: String
        init(_ chinese: String, _ english: String, _ compact: String? = nil) {
            zh = chinese
            en = english
            brief = compact ?? english
        }
    }

    static let names = [
        Name("小寒", "Minor Cold"), Name("大寒", "Major Cold"),
        Name("立春", "Beginning of Spring", "Lichun"), Name("雨水", "Rain Water"),
        Name("惊蛰", "Awakening of Insects", "Jingzhe"), Name("春分", "Spring Equinox", "Chunfen"),
        Name("清明", "Qingming"), Name("谷雨", "Grain Rain"),
        Name("立夏", "Beginning of Summer", "Lixia"), Name("小满", "Grain Buds"),
        Name("芒种", "Grain in Ear"), Name("夏至", "Summer Solstice", "Xiazhi"),
        Name("小暑", "Minor Heat"), Name("大暑", "Major Heat"),
        Name("立秋", "Beginning of Autumn", "Liqiu"), Name("处暑", "End of Heat"),
        Name("白露", "White Dew"), Name("秋分", "Autumn Equinox", "Qiufen"),
        Name("寒露", "Cold Dew"), Name("霜降", "Frost’s Descent", "First Frost"),
        Name("立冬", "Beginning of Winter", "Lidong"), Name("小雪", "Minor Snow"),
        Name("大雪", "Major Snow"), Name("冬至", "Winter Solstice", "Dongzhi")
    ]

    // Generated with Astronomy Engine 2.1.19, SearchSunLongitude at each of
    // the above 24 angles in 1901...2100. For each year, the day of term i
    // minus its lower bound fits in two bits starting at bit (2*i).
    // Checked 2025...2040 and all crossings within four minutes of midnight
    // against https://www.hko.gov.hk/sc/gts/time/conversion.htm. Adopted the
    // Observatory's 1917-12-07 and 1979-01-21 on the two disputed dates.
    private static let firstDay = [4,19, 3,18, 4,19, 4,19, 4,20, 4,20,
                                   6,22, 6,22, 6,22, 7,22, 6,21, 6,21]
    private static let packed: [UInt64] = [
        0x6aaaa6aa9a5a, 0xaaaaaabaaa6a, 0xaaabbabbafaa, 0x5aa665a65aab, 0x6aaaa6aa9a5a, // 1901–1905
        0xaaaaaaaaaa6a, 0xaaabbabbafaa, 0x5aa665a65aab, 0x6aaaa6aa9a5a, 0xaaaaaaaaaa6a, // 1906–1910
        0xaaabbabbafaa, 0x56a665a65aab, 0x6aa6a6aa9a56, 0xaaaaaaaa9a5a, 0xaaabaabaaeaa, // 1911–1915
        0x569665a65aaa, 0x5aa6a6a69a56, 0x6aaaaaaa9a5a, 0xaaabaabaaeaa, 0x569665a65aaa, // 1916–1920
        0x5aa6a6a65a56, 0x6aaaaaaa9a5a, 0xaaabaabaaa6a, 0x569665a65aaa, 0x5aa6a6a65a56, // 1921–1925
        0x6aaaa6aa9a5a, 0xaaabaabaaa6a, 0x555665a65aaa, 0x5aa665a65a56, 0x6aaaa6aa9a5a, // 1926–1930
        0xaaaaaabaaa6a, 0x555665665aaa, 0x5aa665a65a56, 0x6aaaa6aa9a5a, 0xaaaaaaaaaa6a, // 1931–1935
        0x555665665aaa, 0x5aa665a65a56, 0x6aaaa6aa9a5a, 0xaaaaaaaaaa6a, 0x555665665aaa, // 1936–1940
        0x5aa665a65a56, 0x6aaaa6aa9a5a, 0xaaaaaaaaaa6a, 0x555665655aaa, 0x569665a65a56, // 1941–1945
        0x6aa6a6aa9a56, 0xaaaaaaaa9a5a, 0x5556556559aa, 0x569665a65a55, 0x6aa6a6a65a56, // 1946–1950
        0xaaaaaaaa9a5a, 0x5556556559aa, 0x569665a65a55, 0x5aa6a6a65a56, 0x6aaaa6aa9a5a, // 1951–1955
        0x5556556555aa, 0x569665a65a55, 0x5aa665a65a56, 0x6aaaa6aa9a5a, 0x55555565556a, // 1956–1960
        0x555665665a55, 0x5aa665a65a56, 0x6aaaa6aa9a5a, 0x55555565556a, 0x555665665a55, // 1961–1965
        0x5aa665a65a56, 0x6aaaa6aa9a5a, 0x55555555556a, 0x555665665a55, 0x5aa665a65a56, // 1966–1970
        0x6aaaa6aa9a5a, 0x55555555556a, 0x555665655a55, 0x5aa665a65a56, 0x6aa6a6aa9a5a, // 1971–1975
        0x55555555456a, 0x555655655a55, 0x5a9665a65a56, 0x6aa6a6a69a5a, 0x55555555456a, // 1976–1980
        0x555655655a55, 0x569665a65a56, 0x6aa6a6a65a56, 0x55555155455a, 0x555655655955, // 1981–1985
        0x569665a65a55, 0x5aa6a5a65a56, 0x15555155455a, 0x555555655555, 0x569665665a55, // 1986–1990
        0x5aa665a65a56, 0x15555155455a, 0x555555655515, 0x555665665a55, 0x5aa665a65a56, // 1991–1995
        0x15555155455a, 0x555555555515, 0x555665665a55, 0x5aa665a65a56, 0x15555155455a, // 1996–2000
        0x555555555515, 0x555665665a55, 0x5aa665a65a56, 0x15555155455a, 0x555555555515, // 2001–2005
        0x555655655a55, 0x5aa665a65a56, 0x15515155455a, 0x555555554515, 0x555655655a55, // 2006–2010
        0x5a9665a65a56, 0x15515151455a, 0x555551554515, 0x555655655a55, 0x569665a65a56, // 2011–2015
        0x155151510556, 0x555551554505, 0x555655655955, 0x569665665a55, 0x155110510556, // 2016–2020
        0x155551554505, 0x555555655555, 0x569665665a55, 0x055110510556, 0x155551554505, // 2021–2025
        0x555555555515, 0x555665665a55, 0x055110510556, 0x155551554505, 0x555555555515, // 2026–2030
        0x555665665a55, 0x055110510556, 0x155551554505, 0x555555555515, 0x555655655a55, // 2031–2035
        0x055110510556, 0x155551554505, 0x555555555515, 0x555655655a55, 0x055110510556, // 2036–2040
        0x155151514505, 0x555555554515, 0x555655655a55, 0x054110510556, 0x155151510505, // 2041–2045
        0x555551554515, 0x555655655a55, 0x014110110556, 0x155110510501, 0x555551554505, // 2046–2050
        0x555555655555, 0x014110110555, 0x155110510501, 0x555551554505, 0x555555555555, // 2051–2055
        0x014110110555, 0x055110510501, 0x155551554505, 0x555555555555, 0x000110110555, // 2056–2060
        0x055110510501, 0x155551554505, 0x555555555515, 0x000110110555, 0x055110510501, // 2061–2065
        0x155551554505, 0x555555555515, 0x000100100555, 0x055110510501, 0x155151514505, // 2066–2070
        0x555555555515, 0x000100100555, 0x054110510501, 0x155151514505, 0x555551554515, // 2071–2075
        0x000100100555, 0x054110510501, 0x155150510505, 0x555551554515, 0x000100100555, // 2076–2080
        0x014110110501, 0x155110510505, 0x555551554505, 0x000000100055, 0x014110110500, // 2081–2085
        0x155110510501, 0x555551554505, 0x000000000055, 0x014110110500, 0x055110510501, // 2086–2090
        0x155551554505, 0x000000000055, 0x000110110500, 0x055110510501, 0x155551554505, // 2091–2095
        0x000000000015, 0x000100110500, 0x055110510501, 0x155551554505, 0x555555555515, // 2096–2100
    ]

    static func term(year: Int, month: Int, day: Int) -> Name? {
        let row = year - 1901
        guard packed.indices.contains(row) else { return nil }
        let i = 2 * (month - 1) + (day > 15 ? 1 : 0)
        let offset = Int((packed[row] >> (2 * i)) & 3)
        return firstDay[i] + offset == day ? names[i] : nil
    }
}
