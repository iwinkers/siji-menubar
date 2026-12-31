import Foundation

/// 一个节日：未来一年里落到的某一天
struct Holiday: Identifiable, Equatable {
    let name: String
    let emoji: String
    let date: Date          // 当天 00:00
    let lunar: String       // 「正月初一」这样的农历写法
    let major: Bool         // 大节（春节、中秋、国庆…）用重色

    var id: String { "\(name)@\(Int(date.timeIntervalSince1970))" }

    /// 距参考时间还有几天（按自然日，今天为 0）
    func daysLeft(from now: Date) -> Int {
        let cal = Calendar.current
        return cal.dateComponents([.day],
                                  from: cal.startOfDay(for: now),
                                  to: cal.startOfDay(for: date)).day ?? 0
    }
}

/// 节日表：公历固定 + 农历固定（除夕、清明另算），窗口是「今天起 12 个月」，
/// 所以 12 月看到的是到明年 12 月为止的节日，1 月看到的是到后年 1 月为止的节日。
@MainActor
enum Holidays {
    private struct SolarRule {
        let name: String, emoji: String, month: Int, day: Int, major: Bool
    }
    private struct LunarRule {
        let name: String, emoji: String, month: Int, day: Int, major: Bool
    }

    private static let solarRules: [SolarRule] = [
        .init(name: "元旦", emoji: "🎊", month: 1, day: 1, major: true),
        .init(name: "劳动节", emoji: "🛠️", month: 5, day: 1, major: true),
        .init(name: "国庆节", emoji: "🎆", month: 10, day: 1, major: true),
    ]

    /// 农历固定节日。闰月不参与（闰五月不是端午）
    private static let lunarRules: [LunarRule] = [
        .init(name: "春节", emoji: "🧧", month: 1, day: 1, major: true),
        .init(name: "元宵节", emoji: "🏮", month: 1, day: 15, major: true),
        .init(name: "端午", emoji: "🐉", month: 5, day: 5, major: true),
        .init(name: "七夕", emoji: "💞", month: 7, day: 7, major: false),
        .init(name: "中秋", emoji: "🌕", month: 8, day: 15, major: true),
        .init(name: "重阳", emoji: "🍁", month: 9, day: 9, major: false),
        .init(name: "腊八", emoji: "🥣", month: 12, day: 8, major: false),
    ]

    private static let qingmingIndex = Catalog.all.firstIndex { $0.name == "清明" } ?? 6

    // 一天只算一次：面板每秒 tick，农历换算不能跟着每秒跑
    private static var cacheDay: Date?
    private static var cacheItems: [Holiday] = []

    /// 从 now 起 horizonDays 天（默认 366，即「今天 → 明年今天」）内的节日，按日期升序
    static func upcoming(from now: Date, horizonDays: Int = 366) -> [Holiday] {
        let greg = Calendar.current
        let today = greg.startOfDay(for: now)
        if cacheDay == today, !cacheItems.isEmpty { return cacheItems }
        guard let end = greg.date(byAdding: .day, value: horizonDays, to: today) else { return [] }

        var chinese = Calendar(identifier: .chinese)
        chinese.timeZone = .current

        var items: [Holiday] = []
        var d = today
        while d <= end {
            let g = greg.dateComponents([.month, .day], from: d)
            for r in solarRules where r.month == g.month && r.day == g.day {
                items.append(Holiday(name: r.name, emoji: r.emoji, date: d,
                                     lunar: Fmt.lunar(d), major: r.major))
            }
            let l = chinese.dateComponents([.month, .day, .isLeapMonth], from: d)
            if l.isLeapMonth != true {
                for r in lunarRules where r.month == l.month && r.day == l.day {
                    items.append(Holiday(name: r.name, emoji: r.emoji, date: d,
                                         lunar: Fmt.lunar(d), major: r.major))
                }
            }
            guard let next = greg.date(byAdding: .day, value: 1, to: d) else { break }
            d = next
        }

        // 除夕：下一个春节的前一天（腊月廿九或三十，跟着农历月份大小走）
        if let spring = items.first(where: { $0.name == "春节" }),
           let eve = greg.date(byAdding: .day, value: -1, to: spring.date),
           eve >= today, eve <= end {
            items.append(Holiday(name: "除夕", emoji: "🧨", date: eve,
                                 lunar: Fmt.lunar(eve), major: true))
        }

        // 清明按节气时刻定，不在固定公历日
        let year = greg.component(.year, from: today)
        for y in [year - 1, year, year + 1, year + 2] {
            guard let moment = SolarTerms.moment(index: qingmingIndex, year: y) else { continue }
            let day = greg.startOfDay(for: moment)
            if day >= today, day <= end {
                items.append(Holiday(name: "清明", emoji: "🌧️", date: day,
                                     lunar: Fmt.lunar(day), major: true))
            }
        }

        var seen = Set<String>()
        let result = items.sorted { $0.date < $1.date }.filter { seen.insert($0.id).inserted }
        cacheDay = today
        cacheItems = result
        return result
    }

    /// 非主线程（通知排程）里取节日表：Holidays 的缓存挂在主 actor 上，这里显式声明在主线程执行
    nonisolated static func snapshot(from now: Date, horizonDays: Int = 366) -> [Holiday] {
        guard Thread.isMainThread else { return [] }
        return MainActor.assumeIsolated { upcoming(from: now, horizonDays: horizonDays) }
    }

    /// 节日名字清单（通知排程 / 旧格式清理都要在非主线程用，所以单独留一份不依赖主 actor 的名单）
    nonisolated static let knownNames: Set<String> = [
        "元旦", "劳动节", "国庆节", "春节", "元宵节", "端午", "七夕", "中秋", "重阳", "腊八", "除夕", "清明",
    ]

    nonisolated static func isKnownName(_ name: String) -> Bool { knownNames.contains(name) }

    /// 面板底部说明用：窗口截止日
    static func windowEnd(from now: Date, horizonDays: Int = 366) -> Date? {
        let greg = Calendar.current
        let today = greg.startOfDay(for: now)
        return greg.date(byAdding: .day, value: horizonDays, to: today)
    }
}
