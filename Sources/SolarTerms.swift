import Foundation

struct TermMoment: Equatable {
    let index: Int      // 在 Catalog.all 中的下标（0 = 小寒 … 23 = 冬至）
    let date: Date

    var info: TermInfo { Catalog.all[index] }
}

enum SolarTerms {
    static func moments(of year: Int) -> [TermMoment] {
        let offset = year - SolarTermData.firstYear
        guard offset >= 0, offset < SolarTermData.moments.count else { return [] }
        return SolarTermData.moments[offset].enumerated().map { position, stamp in
            TermMoment(index: position, date: Date(timeIntervalSince1970: TimeInterval(stamp)))
        }
    }

    /// 返回覆盖 now 的连续时间轴（前一年、当年、后一年）
    static func timeline(around now: Date) -> [TermMoment] {
        let year = Calendar(identifier: .gregorian).component(.year, from: now)
        return [year - 1, year, year + 1].flatMap { moments(of: $0) }.sorted { $0.date < $1.date }
    }

    /// 当前所处节气 + 下一个节气
    static func current(now: Date) -> (current: TermMoment, next: TermMoment)? {
        let line = timeline(around: now)
        guard let idx = line.lastIndex(where: { $0.date <= now }), idx + 1 < line.count else { return nil }
        return (line[idx], line[idx + 1])
    }

    /// 某个节气在指定年份的时刻
    static func moment(index: Int, year: Int) -> Date? {
        let list = moments(of: year)
        guard index >= 0, index < list.count else { return nil }
        return list[index].date
    }

    /// 距离 now 最近的一次该节气（跨年时自动取更近的那一年）
    static func nearest(index: Int, to now: Date) -> Date? {
        let year = Calendar(identifier: .gregorian).component(.year, from: now)
        let candidates = [year - 1, year, year + 1].compactMap { moment(index: index, year: $0) }
        return candidates.min { abs($0.timeIntervalSince(now)) < abs($1.timeIntervalSince(now)) }
    }

    /// 一个节气的长度（从上一个节气到它，约 15 天）
    static func termLength(before next: TermMoment) -> TimeInterval {
        let line = timeline(around: next.date)
        guard let pos = line.firstIndex(of: next), pos > 0 else { return 15 * 86400 }
        return next.date.timeIntervalSince(line[pos - 1].date)
    }
}

enum Fmt {
    static func point(_ date: Date, reference: Date, withYear: Bool = false) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.timeZone = .current
        let sameYear = Calendar.current.isDate(date, equalTo: reference, toGranularity: .year)
        f.dateFormat = (sameYear && !withYear) ? "M月d日 HH:mm" : "yyyy年M月d日 HH:mm"
        return f.string(from: date)
    }

    static func dayOnly(_ date: Date, reference: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.timeZone = .current
        f.dateFormat = Calendar.current.isDate(date, equalTo: reference, toGranularity: .year) ? "M月d日" : "yyyy年M月d日"
        return f.string(from: date)
    }

    /// 倒计时文案：天/小时/分，最后一小时内精确到秒
    static func countdown(_ interval: TimeInterval) -> String {
        let total = max(0, Int(interval))
        let days = total / 86400
        let hours = (total % 86400) / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if days > 0 {
            return hours > 0 ? "\(days) 天 \(hours) 小时 \(minutes) 分" : "\(days) 天 \(minutes) 分"
        }
        if hours > 0 {
            return "\(hours) 小时 \(minutes) 分 \(seconds) 秒"
        }
        if minutes > 0 {
            return "\(minutes) 分 \(seconds) 秒"
        }
        return "\(seconds) 秒"
    }

    /// 下一个农历正月初一（春节）。逐步比对农历月份与日，只走 400 天，性能无压力
    static func nextLunarNewYear(after date: Date) -> Date? {
        var lunar = Calendar(identifier: .chinese)
        lunar.timeZone = .current
        let greg = Calendar.current
        var d = greg.startOfDay(for: date)
        for _ in 0..<400 {
            let c = lunar.dateComponents([.month, .day], from: d)
            if c.month == 1, c.day == 1 { return d }
            guard let next = greg.date(byAdding: .day, value: 1, to: d) else { return nil }
            d = next
        }
        return nil
    }

    /// 离大年三十还有几天（除夕 = 春节前一天，按自然日算，今天为 0）
    static func daysToNewYearEve(from date: Date) -> Int? {
        let greg = Calendar.current
        guard let spring = nextLunarNewYear(after: date),
              let eve = greg.date(byAdding: .day, value: -1, to: spring) else { return nil }
        return greg.dateComponents([.day], from: greg.startOfDay(for: date), to: eve).day
    }

    /// 星期短名：一、二、三、四、五、六、日（周一起）
    static func weekdayShort(_ date: Date) -> String {
        let names = ["日", "一", "二", "三", "四", "五", "六"]
        let w = Calendar.current.component(.weekday, from: date)
        return names[((w - 1) % 7 + 7) % 7]
    }

    /// 农历：如「农历冬月初九」
    static func lunar(_ date: Date) -> String {
        var cal = Calendar(identifier: .chinese)
        cal.timeZone = .current
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.calendar = cal
        f.timeZone = cal.timeZone
        f.dateFormat = "MMMM"
        // ICU 的 zh_CN 月份名已带「闰」，无需自行判断闰月（isLeapMonth 需 macOS 14）
        let month = f.string(from: date)
        return "农历\(month)\(dayName(cal.component(.day, from: date)))"
    }

    /// 农历短写（日历格子用）：初一显示月名「冬月」，其余显示日名「初九」
    static func lunarShort(_ date: Date) -> String {
        var cal = Calendar(identifier: .chinese)
        cal.timeZone = .current
        let day = cal.component(.day, from: date)
        if day == 1 {
            let f = DateFormatter()
            f.locale = Locale(identifier: "zh_CN")
            f.calendar = cal
            f.timeZone = cal.timeZone
            f.dateFormat = "MMMM"
            return f.string(from: date)
        }
        return dayName(day)
    }

    /// 农历日期的中文写法：初九、十四、廿一、三十
    private static func dayName(_ d: Int) -> String {        let n = ["", "一", "二", "三", "四", "五", "六", "七", "八", "九", "十"]
        switch d {
        case 1...10: return "初" + n[d]
        case 11...19: return "十" + n[d - 10]
        case 20: return "二十"
        case 21...29: return "廿" + n[d - 20]
        case 30: return "三十"
        default: return "\(d)"
        }
    }

    /// 面板用的天级差：按日历天数算，像「还有 4 天」，不再逐分逐秒跳
    static func days(to target: Date, from reference: Date) -> String {
        let cal = Calendar.current
        let d = cal.dateComponents([.day],
                                   from: cal.startOfDay(for: reference),
                                   to: cal.startOfDay(for: target)).day ?? 0
        return "\(max(1, abs(d))) 天"
    }

    /// 菜单栏用的短倒计时
    static func shortCountdown(_ interval: TimeInterval) -> String {
        let total = max(0, Int(interval))
        if total >= 86400 {
            return "\(Int((Double(total) / 86400).rounded(.up)))天"
        }
        if total >= 3600 {
            return "\(total / 3600)小时"
        }
        return "\(max(1, total / 60))分"
    }
}
