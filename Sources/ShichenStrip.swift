import SwiftUI

/// 十二时辰：6×2 的胶囊格，当前时辰高亮。
/// 现在挂在「潮汐」页底部；传 now = nil 时不点亮任何一格（翻到别的日期时用）。
struct ShichenStrip: View {
    var now: Date?
    var accent: Color

    @State private var hovering: Int?
    @Environment(\.colorScheme) private var scheme

    /// 十二时辰各自的低饱和淡彩，顺着一天的冷暖走：
    /// 深夜靛蓝 → 拂晓紫粉 → 上午青绿 → 正午暖黄 → 黄昏橘粉 → 入夜紫蓝
    private static let palette: [(r: Double, g: Double, b: Double)] = [
        (0.36, 0.40, 0.62),  // 子 · 深夜靛
        (0.42, 0.39, 0.66),  // 丑 · 夜蓝紫
        (0.55, 0.50, 0.78),  // 寅 · 拂晓紫
        (0.88, 0.55, 0.60),  // 卯 · 晨粉
        (0.93, 0.73, 0.53),  // 辰 · 晨橙
        (0.40, 0.72, 0.58),  // 巳 · 青绿
        (0.88, 0.74, 0.30),  // 午 · 正午黄
        (0.92, 0.58, 0.42),  // 未 · 午后杏
        (0.36, 0.66, 0.80),  // 申 · 晴空蓝
        (0.85, 0.47, 0.42),  // 酉 · 日落橘
        (0.52, 0.47, 0.72),  // 戌 · 入夜紫
        (0.36, 0.42, 0.68),  // 亥 · 夜蓝
    ]

    /// 把某个时辰的基色往白（深色模式提亮）或黑（浅色模式压深）里调
    private func tuned(_ idx: Int, towardWhite: Double) -> (Double, Double, Double) {
        let c = Self.palette[idx % Self.palette.count]
        func mix(_ v: Double, _ target: Double) -> Double { v + (target - v) * towardWhite }
        return (mix(c.r, 1), mix(c.g, 1), mix(c.b, 1))
    }

    /// 胶囊底色：浅色是柔和的淡彩，深色是压暗后的同色系
    private func chipFill(_ idx: Int, current: Bool) -> Color {
        let dark = scheme == .dark
        let c = tuned(idx, towardWhite: dark ? 0.46 : 0.56)
        let alpha = dark
            ? (current ? 0.21 : (hovering == idx ? 0.17 : 0.12))
            : (current ? 0.33 : (hovering == idx ? 0.26 : 0.20))
        return Color(red: c.0, green: c.1, blue: c.2).opacity(alpha)
    }

    /// 字色：浅色模式用同色系压深、深色模式用同色系提亮，保住色相又不失可读
    private func chipInk(_ idx: Int, current: Bool) -> Color {
        let dark = scheme == .dark
        let c = tuned(idx, towardWhite: dark ? 0.80 : 0)
        let base = dark ? Color(red: c.0, green: c.1, blue: c.2)
                        : Color(red: c.0 * 0.62, green: c.1 * 0.62, blue: c.2 * 0.62)
        return base.opacity(current ? 1 : 0.92)
    }

    private var current: Int? {
        guard let now else { return nil }
        return Shichen.index(at: now)
    }

    var body: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 5), count: 6)
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        let rangeIndex = current ?? Shichen.index(at: Date())

        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("十二时辰")
                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(Shichen.range(at: rangeIndex))
                    .font(.system(size: 9.5, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
            }
            LazyVGrid(columns: columns, spacing: 5) {
                ForEach(0..<12, id: \.self) { idx in
                    let isCurrent = idx == current
                    Text(Shichen.names[idx])
                        .font(.system(size: 11.5,
                                      weight: isCurrent ? .bold : .medium,
                                      design: .rounded))
                        .foregroundStyle(chipInk(idx, current: isCurrent))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .frame(maxWidth: .infinity, minHeight: 26)
                        .background(
                            shape.fill(chipFill(idx, current: isCurrent))
                        )
                        .overlay(
                            shape.strokeBorder(accent.opacity(isCurrent ? 0.55 : 0), lineWidth: 1.2)
                        )
                        .contentShape(shape)
                        .onHover { inside in
                            if inside { hovering = idx }
                            else if hovering == idx { hovering = nil }
                        }
                        .help("\(Shichen.names[idx]) · \(Shichen.range(at: idx))")
                }
            }
        }
    }
}
