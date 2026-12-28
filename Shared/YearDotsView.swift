import SwiftUI

/// 一年一格：每个点就是一年里的一天，按日历顺序从左到右、从上到下排。
/// 过去的点黑色、还没到的灰色、今天橙色；过了 12 月 31 日就从下一年的 1 月 1 日重新开始。
struct YearDotsView: View {
    /// 以哪一刻为准（小组件按时间线给，面板/预览也能指定）
    let date: Date
    /// 一行几个点：19 列 × 20 行正好装下 365/366 天，和最接近正方形的观感一致
    var columns: Int = 19

    @Environment(\.colorScheme) private var colorScheme

    private var calendar: Calendar { Calendar.current }

    /// 今年的天数（闰年 366）
    private var daysInYear: Int {
        guard let range = calendar.range(of: .day, in: .year, for: date) else { return 365 }
        return range.count
    }

    /// 今天是今年的第几天（1 起）
    private var dayOfYear: Int {
        calendar.ordinality(of: .day, in: .year, for: date) ?? 1
    }

    private var rows: Int {
        Int(ceil(Double(daysInYear) / Double(columns)))
    }

    private var palette: YearDotsPalette { YearDotsPalette(colorScheme) }

    private func color(for day: Int) -> Color {
        if day < dayOfYear { return palette.past }
        if day == dayOfYear { return palette.today }
        return palette.future
    }

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let pad = side * 0.085
            let cell = min((geo.size.width - pad * 2) / Double(columns),
                           (geo.size.height - pad * 2) / Double(rows))
            let dot = max(1.2, cell * 0.44)
            let gap = cell - dot
            let gridWidth = Double(columns) * dot + Double(columns - 1) * gap
            let gridHeight = Double(rows) * dot + Double(rows - 1) * gap

            VStack(spacing: gap) {
                ForEach(0 ..< rows, id: \.self) { row in
                    HStack(spacing: gap) {
                        ForEach(0 ..< columns, id: \.self) { column in
                            let index = row * columns + column
                            if index < daysInYear {
                                Circle()
                                    .fill(color(for: index + 1))
                                    .frame(width: dot, height: dot)
                            } else {
                                Color.clear.frame(width: dot, height: dot)
                            }
                        }
                    }
                }
            }
            .frame(width: gridWidth, height: gridHeight)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .background(palette.background)
    }
}

/// 浅色/深色两套配色：浅色是白底黑点，深色是深底浅点，当天都是橙色
struct YearDotsPalette {
    let colorScheme: ColorScheme

    init(_ colorScheme: ColorScheme) { self.colorScheme = colorScheme }

    private var isDark: Bool { colorScheme == .dark }

    var background: Color { isDark ? Color(white: 0.13) : Color.white }
    var past: Color { isDark ? Color(white: 0.93) : Color(white: 0.11) }
    var future: Color { isDark ? Color(white: 0.34) : Color(white: 0.87) }
    var today: Color { isDark ? Color(red: 0.96, green: 0.63, blue: 0.24) : Color(red: 0.90, green: 0.58, blue: 0.19) }
}
