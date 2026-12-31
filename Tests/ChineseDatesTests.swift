// SPDX-License-Identifier: GPL-3.0-only
import Foundation

@main struct ChineseDatesTests {
    @MainActor static func main() {
        let shanghai = TimeZone(identifier: "Asia/Shanghai")!
        func day(_ key: Int, zone: TimeZone = shanghai, hour: Int = 0) -> ChineseDay {
            var c = Calendar(identifier: .gregorian)
            c.timeZone = zone
            let date = c.date(from: DateComponents(year: key/10000, month: key/100%100, day: key%100, hour: hour))!
            return ChineseDay(date, timeZone: zone)
        }
        precondition(day(20250725).lunar == "闰六月初一")
        precondition(day(20261221).lunar == "冬月十三")
        for tz in ["Pacific/Honolulu", "Pacific/Kiritimati", "America/New_York", "Asia/Shanghai"] {
            for hour in [0, 12, 23] {
                let d = day(20270206, zone: TimeZone(identifier: tz)!, hour: hour)
                precondition(d.lunar == "正月初一" && d.isRest && d.holiday == "春节")
            }
        }
        for date in [20260101, 20270101] {
            precondition(day(date).holiday == "元旦" && day(date).isRest)
            precondition(day(date+2).holiday == nil && day(date+2).isRest)
        }
        for date in [20250128, 20260216, 20270205] {
            let d = day(date)
            precondition(d.holiday == "除夕" && d.lunar == "腊月廿九" && d.isRest)
            for i in 1...3 { precondition(day(date+i).holiday == "春节" && day(date+i).isRest) }
            precondition(day(date+4).holiday == nil && day(date+4).isRest)
        }
        for date in [20250404, 20260405, 20270405] { precondition(day(date).holiday == "清明节") }
        for date in [20250531, 20260619, 20270609] { precondition(day(date).holiday == "端午节") }
        for date in [20251006, 20260925, 20270915] { precondition(day(date).holiday == "中秋节") }
        precondition(day(20260104).isWork && day(20270214).isWork)
        precondition(!day(20270104).isWork && !day(20270610).isRest)
        precondition(day(20281003).detail.contains("中秋节、国庆节"))
        precondition(day(20280101).holiday == "元旦" && !day(20280101).isRest)
        let festivals = [
            20270115: "腊八节", 20270130: "北方小年", 20270131: "南方小年",
            20270205: "除夕", 20270206: "春节", 20270220: "元宵节",
            20270309: "龙抬头", 20270409: "上巳节", 20270609: "端午节",
            20270808: "七夕节", 20270816: "中元节", 20270915: "中秋节",
            20271008: "重阳节", 20271029: "寒衣节", 20271112: "下元节"
        ]
        for (date, name) in festivals {
            let d = day(date)
            precondition(d.festival == name && d.detail.contains(name), "\(date): \(d.detail)")
        }
        precondition(day(20270131).isWork && day(20270131).holiday == nil)
        for date in [20570928, 20970807] {
            let label = day(date).lunar
            precondition(label.hasSuffix("三十") || label.hasSuffix("初一"))
        }
        precondition(day(20230323).lunar == "闰二月初二" && day(20230323).festival == nil)
        precondition(day(20280627).lunar == "闰五月初五" && day(20280627).festival == nil)
        precondition(day(20240209).lunar == "腊月三十" && day(20240209).festival == "除夕")
        let overlap = day(20270808)
        precondition(overlap.holiday == nil && !overlap.isRest && !overlap.isWork)
        precondition(overlap.solarTerm == "立秋" && overlap.occasionLabel(compact: true) == "七夕·立秋")
        precondition(day(20260405).occasionLabel(compact: false) == "清明节")
        precondition(day(20281003).occasionLabel(compact: true) == "中秋·国庆")
        precondition(day(20260218).isRest && day(20260218).occasionLabel(compact: true) == "春节·雨水")
        for tz in ["Pacific/Honolulu", "Pacific/Kiritimati", "America/New_York"] {
            let d = day(20270808, zone: TimeZone(identifier: tz)!, hour: 23)
            precondition(d.festival == "七夕节" && d.solarTerm == "立秋")
        }
        let suite = "Robin.chineseDates.tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        AppLanguage.select(.english, defaults: defaults)
        precondition(overlap.detailLabel.contains("Qixi Festival") && overlap.detailLabel.contains("Beginning of Autumn"))
        precondition(day(20261222).detailLabel.contains("Winter Solstice"))
        AppLanguage.select(.chinese, defaults: defaults)
        precondition(overlap.detailLabel.contains("七夕节") && overlap.detailLabel.contains("立秋"))
        print("PASS 15 lunar festivals, no leap-month duplicates, two kinds of New Year’s Eve and multilingual overlaps")
        var c = Calendar(identifier: .gregorian)
        c.timeZone = shanghai
        // Hong Kong Observatory Gregorian–Lunar conversion table for 2027
        // https://www.hko.gov.hk/en/gts/time/calendar/pdf/files/2027e.pdf
        let terms = ["小寒","大寒","立春","雨水","惊蛰","春分","清明","谷雨","立夏","小满","芒种","夏至",
                     "小暑","大暑","立秋","处暑","白露","秋分","寒露","霜降","立冬","小雪","大雪","冬至"]
        let expected = [105,120,204,219,306,321,405,420,506,521,606,621,
                        707,723,808,823,908,923,1008,1023,1107,1122,1207,1222]
        for (term, md) in zip(terms, expected) { precondition(day(20270000 + md).solarTerm == term) }
        precondition(day(19171207).solarTerm == "大雪" && day(19790121).solarTerm == "大寒")
        precondition(day(19001222).solarTerm == nil && day(21010105).solarTerm == nil)
        for year in 1901...2100 {
            var visible = [String]()
            for month in 1...12 {
                for d in [3,4,5,6,7,8,9,18,19,20,21,22,23,24] {
                    if let term = day(year * 10_000 + month * 100 + d).solarTerm { visible.append(term) }
                }
            }
            precondition(visible == terms, "Solar terms missing or out of order in \(year)")
        }
        print("PASS 24 solar terms in each year from 1901 through 2100 and all 2027 dates")
        for (year, restCount, shiftCount) in [(2025,28,5),(2026,33,6),(2027,29,5)] {
            var rest = 0, work = 0, statutory = 0
            var date = c.date(from: DateComponents(year: year, month: 1, day: 1))!
            while c.component(.year, from: date) == year {
                let d = ChineseDay(date, timeZone: shanghai)
                precondition(!d.isRest || !d.isWork)
                if d.isRest { rest += 1 }
                if d.isWork { work += 1 }
                if d.holiday != nil {
                    statutory += 1
                    precondition(d.isRest, "\(date) did not match approved schedule")
                }
                date = c.date(byAdding: .day, value: 1, to: date)!
            }
            print(year, rest, work, statutory)
            precondition(rest == restCount && work == shiftCount && statutory == 13)
        }
        print("PASS Chinese calendar, local civil dates, leap month, statutory days, mainland holiday and work-day schedules")
    }
}
