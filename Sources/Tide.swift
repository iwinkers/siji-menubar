import Foundation

/// 舟山（沈家门站）潮汐。
///
/// 用的是调和预报：10 个分潮（M2 S2 N2 K2 K1 O1 P1 Q1 M4 MS4）的振幅与相位，
/// 由沈家门站 2026-12-26 ~ 2027-01-23 的逐日高低潮表做最小二乘拟合得到
/// （112 个高潮/低潮点，拟合残差 RMS 3 cm、最大 8 cm；
///  2026-12-26 当天高潮 11:37 4.71 m / 23:33 4.06 m、低潮 5:16 -0.17 m / 18:03 0.83 m 与之吻合）。
/// 潮高基准与该站潮汐表一致（理论最低潮面），所以读数就是「潮高 xx m」。
///
/// 调和模型本身可无限外推，但只按一个月资料拟合，离拟合窗口越远误差越大；
/// 一年内一般仍在十几分钟、十几厘米量级，够看曲线。
enum Tide {
    /// 站点
    static let stationName = "舟山 · 沈家门"
    static let latitude = 29.9497
    static let longitude = 122.3000

    /// 拟合基准时刻（UTC）：2026-01-01 00:00
    static let epoch = Date(timeIntervalSince1970: 1_767_225_600)

    private struct Constituent {
        let name: String
        /// 角速度（度/小时）
        let speed: Double
        /// 振幅（米）
        let amplitude: Double
        /// 相位（度）
        let phase: Double
    }

    private static let mean: Double = 2.261

    private static let constituents: [Constituent] = [
        .init(name: "M2", speed: 28.9841042, amplitude: 1.2737, phase: -2.493),
        .init(name: "S2", speed: 30.0000000, amplitude: 0.7937, phase: 106.665),
        .init(name: "N2", speed: 28.4397295, amplitude: 0.1936, phase: -21.445),
        .init(name: "K2", speed: 30.0821373, amplitude: 0.2354, phase: -90.012),
        .init(name: "K1", speed: 15.0410686, amplitude: 0.2568, phase: 89.515),
        .init(name: "O1", speed: 13.9430356, amplitude: 0.2199, phase: 24.871),
        .init(name: "P1", speed: 14.9589314, amplitude: 0.1282, phase: 101.683),
        .init(name: "Q1", speed: 13.3986609, amplitude: 0.0306, phase: 13.782),
        .init(name: "M4", speed: 57.9682084, amplitude: 0.1262, phase: -47.393),
        .init(name: "MS4", speed: 58.9841042, amplitude: 0.0290, phase: 18.267),
    ]

    /// 某时刻的潮高（米）
    static func level(at date: Date) -> Double {
        let hours = date.timeIntervalSince(epoch) / 3600
        var value = mean
        for c in constituents {
            let angle = c.speed * hours * Double.pi / 180 - c.phase * Double.pi / 180
            value += c.amplitude * cos(angle)
        }
        return value
    }

    struct Extreme {
        let date: Date
        let level: Double
        /// true = 高潮
        let high: Bool

        var clock: String {
            let f = DateFormatter()
            f.dateFormat = "HH:mm"
            return f.string(from: date)
        }
    }

    struct Day {
        let day: Date
        /// 当天 0 点到 24 点，每 5 分钟一个点（289 个）
        let samples: [Double]
        /// 当天内的高潮/低潮
        let extremes: [Extreme]
        let sunrise: Date?
        let sunset: Date?

        func level(at date: Date) -> Double { Tide.level(at: date) }
    }

    /// 把某天的潮高曲线、高低潮、日出日落一次算好
    static func day(_ date: Date, calendar: Calendar = .current,
                    sunLatitude: Double = Tide.latitude,
                    sunLongitude: Double = Tide.longitude) -> Day {
        let start = calendar.startOfDay(for: date)
        let step: TimeInterval = 5 * 60
        var samples: [Double] = []
        samples.reserveCapacity(289)
        for i in 0...288 {
            samples.append(level(at: start.addingTimeInterval(Double(i) * step)))
        }

        let extremes = Tide.extremes(from: start, to: start.addingTimeInterval(86_400))

        let sun = Sky.sunTimes(on: start, calendar: calendar,
                               latitude: sunLatitude, longitude: sunLongitude)
        return Day(day: start, samples: samples, extremes: extremes,
                   sunrise: sun.rise, sunset: sun.set)
    }

    /// [start, end) 区间内的全部高潮/低潮：逐分钟找拐点（5 分钟采样会差几分钟，画点得准一点）
    static func extremes(from start: Date, to end: Date) -> [Extreme] {
        var result: [Extreme] = []
        let minute: TimeInterval = 60
        var before = level(at: start.addingTimeInterval(-2 * minute))
        var prev = level(at: start.addingTimeInterval(-minute))
        var t = start
        while t < end {
            let cur = level(at: t)
            // prev 是 t-1min 那一刻；比左右两边都高/低就是拐点
            if prev > before, prev >= cur {
                result.append(Extreme(date: t.addingTimeInterval(-minute), level: prev, high: true))
            } else if prev < before, prev <= cur {
                result.append(Extreme(date: t.addingTimeInterval(-minute), level: prev, high: false))
            }
            before = prev
            prev = cur
            t = t.addingTimeInterval(minute)
        }
        return result
    }

    /// 离某时刻最近的一次高潮与最近的一次低潮（前后各看一天，取时间差最小的）
    static func nearestExtremes(around date: Date, calendar: Calendar = .current)
        -> (high: Extreme?, low: Extreme?) {
        let span: TimeInterval = 26 * 3600
        let all = extremes(from: date.addingTimeInterval(-span), to: date.addingTimeInterval(span))
        func closest(_ high: Bool) -> Extreme? {
            all.filter { $0.high == high }
                .min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
        }
        return (closest(true), closest(false))
    }
}
