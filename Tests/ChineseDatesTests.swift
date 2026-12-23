// SPDX-License-Identifier: GPL-3.0-only
import Foundation

@main struct ChineseDatesTests {
    static func main() {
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
        for date in [20250404, 20260405, 20270405, 20380405] {
            precondition(day(date).holiday == "清明节")
        }
        for year in 2024...2041 {
            let keys = (403...406).map { year * 10000 + $0 }
            let expected = keys.filter { day($0).holiday == "清明节" }
            precondition(expected.count == ((2025...2040).contains(year) ? 1 : 0))
            for zone in ["Pacific/Honolulu", "Pacific/Kiritimati"] {
                for hour in [0, 23] {
                    let local = keys.filter { day($0, zone: TimeZone(identifier: zone)!, hour: hour).holiday == "清明节" }
                    precondition(local == expected)
                }
            }
            if year > 2027 { precondition(keys.allSatisfy { !day($0).isRest && !day($0).isWork }) }
        }
        print("PASS Qingming crossing, civil dates across time zones, range and schedule independence")
        for date in [20250531, 20260619, 20270609] { precondition(day(date).holiday == "端午节") }
        for date in [20251006, 20260925, 20270915] { precondition(day(date).holiday == "中秋节") }
        precondition(day(20260104).isWork && day(20270214).isWork)
        precondition(!day(20270104).isWork && !day(20270610).isRest)
        precondition(day(20281003).detail.contains("中秋节、国庆节"))
        precondition(day(20280101).holiday == "元旦" && !day(20280101).isRest)
        var c = Calendar(identifier: .gregorian)
        c.timeZone = shanghai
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
