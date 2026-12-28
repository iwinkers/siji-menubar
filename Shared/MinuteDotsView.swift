import SwiftUI

/// 一天一格：每个点代表 5 分钟，从 0:00 到 23:59 依次排。
/// 过去的点灰色、还没到的绿色、当前这 5 分钟橙色；满一天后从第二天 0:00 重新开始。
struct MinuteDotsView: View {
    /// 以哪一刻为准（小组件按时间线给，预览也能指定）
    let date: Date
    /// 一行几个点：18 列 × 16 行正好 288 个点（每个点 5 分钟），接近正方形
    var columns: Int = 18

    @Environment(\.colorScheme) private var colorScheme

    private var palette: MinuteDotsPalette { MinuteDotsPalette(colorScheme) }

    /// 每个点代表几分钟
    private let minutesPerDot = 5

    /// 一整天的点数
    private let dotsInDay = 24 * 60 / 5

    private var rows: Int { Int(ceil(Double(dotsInDay) / Double(columns))) }

    /// 现在落在今天的第几个点（0 起）
    private var currentDot: Int {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        return minute / minutesPerDot
    }

    private func color(for dot: Int) -> Color {
        if dot < currentDot { return palette.past }
        if dot == currentDot { return palette.now }
        return palette.future
    }

    var body: some View {
        GeometryReader { geo in
            let pad = min(geo.size.width, geo.size.height) * 0.075
            let cell = min((geo.size.width - pad * 2) / Double(columns),
                           (geo.size.height - pad * 2) / Double(rows))
            let dot = max(1.2, cell * 0.46)
            let gap = cell - dot
            let gridWidth = Double(columns) * dot + Double(columns - 1) * gap
            let gridHeight = Double(rows) * dot + Double(rows - 1) * gap

            VStack(spacing: gap) {
                ForEach(0 ..< rows, id: \.self) { row in
                    HStack(spacing: gap) {
                        ForEach(0 ..< columns, id: \.self) { column in
                            let index = row * columns + column
                            if index < dotsInDay {
                                Circle()
                                    .fill(color(for: index))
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

/// 浅色/深色两套配色：浅色白底，深色近黑底；未到的点绿色、当前橙色
struct MinuteDotsPalette {
    let colorScheme: ColorScheme

    init(_ colorScheme: ColorScheme) { self.colorScheme = colorScheme }

    private var isDark: Bool { colorScheme == .dark }

    var background: Color { isDark ? Color(white: 0.12) : Color.white }
    var past: Color { isDark ? Color(white: 0.45) : Color(white: 0.80) }
    var future: Color { isDark ? Color(red: 0.22, green: 0.78, blue: 0.36)
                               : Color(red: 0.13, green: 0.66, blue: 0.30) }
    var now: Color { isDark ? Color(red: 1.00, green: 0.78, blue: 0.18)
                            : Color(red: 0.95, green: 0.58, blue: 0.08) }
}
