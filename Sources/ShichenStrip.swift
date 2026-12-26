import SwiftUI

/// 十二时辰：6×2 的胶囊格，当前时辰高亮。
/// 现在挂在「潮汐」页底部；传 now = nil 时不点亮任何一格（翻到别的日期时用）。
struct ShichenStrip: View {
    var now: Date?
    var accent: Color

    @State private var hovering: Int?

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
                        .foregroundStyle(isCurrent ? accent : Color.primary.opacity(0.86))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .frame(maxWidth: .infinity, minHeight: 26)
                        .background(
                            shape.fill(accent.opacity(hovering == idx ? 0.22
                                                      : (isCurrent ? 0.18 : 0.09)))
                        )
                        .overlay(
                            shape.strokeBorder(accent.opacity(isCurrent ? 0.5 : 0), lineWidth: 1.2)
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
