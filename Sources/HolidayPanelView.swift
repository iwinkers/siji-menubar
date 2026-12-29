import SwiftUI

/// 「节日」页：下一个节日的大卡 + 未来一年（今天 → 明年今天）的节日倒计时列表
struct HolidayPanelView: View {
    @ObservedObject var model: AppModel
    @Environment(\.colorScheme) private var scheme
    @State private var hover: String?

    /// 喜庆的暖红，和节气页按季节换色不同，这一页始终是这一个主色
    private let base = Color(red: 0.90, green: 0.34, blue: 0.32)

    private func ink(_ color: Color) -> Color {
        guard scheme == .dark else { return color }
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? NSColor.systemRed
        let lifted = ns.blended(withFraction: 0.42, of: .white) ?? ns
        return Color(nsColor: lifted)
    }

    private var accent: Color { ink(base) }

    var body: some View {
        let items = Holidays.upcoming(from: model.now)
        VStack(alignment: .leading, spacing: 11) {
            if let next = items.first {
                header(next: next)
            }
            list(items: items)
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .frame(width: 384)
        .background(background)
        .onAppear { model.startTicking() }
        .onDisappear { model.stopTicking() }
    }

    // MARK: - 背景（同节气页：液态玻璃 + 一层极淡的暖色晕）

    private var background: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor).opacity(model.glassVeil)
            RadialGradient(colors: [accent.opacity(0.13), accent.opacity(0)],
                           center: .topLeading, startRadius: 2, endRadius: 240)
            RadialGradient(colors: [accent.opacity(0.07), accent.opacity(0)],
                           center: .bottomTrailing, startRadius: 2, endRadius: 200)
        }
    }

    // MARK: - 下一个节日

    private func header(next: Holiday) -> some View {
        let days = next.daysLeft(from: model.now)
        return VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center, spacing: 11) {
                ZStack {
                    Circle().fill(accent.opacity(0.16))
                    Circle().strokeBorder(accent.opacity(0.26), lineWidth: 1.5)
                    Text(next.emoji).font(.system(size: 20))
                }
                .frame(width: 46, height: 46)

                VStack(alignment: .leading, spacing: 1) {
                    Text("下一个节日")
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 7) {
                        Text(next.name)
                            .font(.system(size: 27, weight: .bold, design: .rounded))
                            .foregroundStyle(.primary)
                        if days == 0 {
                            Text("今天")
                                .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2.5)
                                .background(Capsule().fill(accent))
                        }
                    }
                }
                Spacer(minLength: 0)

                VStack(alignment: .trailing, spacing: 0) {
                    Text("还有")
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text("\(max(0, days))")
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(accent)
                        Text("天")
                            .font(.system(size: 10.5, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            HStack(spacing: 6) {
                Text("\(Fmt.dayOnly(next.date, reference: model.now)) 周\(Fmt.weekdayShort(next.date))")
                    .font(.system(size: 11.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                Text("·").foregroundStyle(.tertiary)
                Text(next.lunar)
                    .font(.system(size: 11.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text(daysWord(next.name, days: days))
                    .font(.system(size: 10.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(LinearGradient(colors: [accent.opacity(0.17), accent.opacity(0.05)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(accent.opacity(0.30), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
        )
    }

    /// 大卡右下角那句随口的话：按距离远近换一句，不重复「还有 N 天」
    private func daysWord(_ name: String, days: Int) -> String {
        switch days {
        case 0: return "就是今天"
        case 1: return "就在明天"
        case 2...7: return "这周就到了"
        case 8...30: return "不到一个月"
        case 31...60: return "一个多月后"
        default: return "还早，先记着"
        }
    }

    // MARK: - 未来一年的节日

    private func list(items: [Holiday]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("未来一年")
                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .foregroundStyle(.secondary)
                Spacer()
                if let end = Holidays.windowEnd(from: model.now) {
                    Text("到 \(Fmt.dayOnly(end, reference: model.now))")
                        .font(.system(size: 9.5, weight: .medium, design: .rounded))
                        .foregroundStyle(.tertiary)
                }
            }

            VStack(spacing: 3) {
                // 大卡已经放过第一个了，列表从第二个开始，避免同一件事说两遍
                ForEach(Array(items.dropFirst())) { item in
                    row(item)
                }
            }
        }
    }

    private func row(_ item: Holiday) -> some View {
        let days = item.daysLeft(from: model.now)
        let tint = item.major ? accent : accent.opacity(0.55)
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let isHover = hover == item.id
        let lunarText = item.lunar.hasPrefix("农历") ? String(item.lunar.dropFirst(2)) : item.lunar

        return HStack(spacing: 8) {
            Text(item.emoji)
                .font(.system(size: 11.5))
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 1) {
                Text(item.name)
                    .font(.system(size: 12.5, weight: item.major ? .semibold : .medium, design: .rounded))
                    .foregroundStyle(Color.primary.opacity(item.major ? 0.92 : 0.78))
                Text("\(Fmt.dayOnly(item.date, reference: model.now)) 周\(Fmt.weekdayShort(item.date)) · \(lunarText)")
                    .font(.system(size: 9.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(days == 0 ? "今天" : "\(days)")
                    .font(.system(size: days == 0 ? 10.5 : 13, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(days == 0 ? Color.white : tint)
                if days > 0 {
                    Text("天")
                        .font(.system(size: 9.5, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, days == 0 ? 7 : 0)
            .padding(.vertical, days == 0 ? 2 : 0)
            .background(
                Group {
                    if days == 0 { Capsule().fill(accent) }
                }
            )
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(shape.fill(Color.primary.opacity(isHover ? 0.09 : 0.045)))
        .overlay(shape.strokeBorder(item.major ? accent.opacity(0.16) : accent.opacity(0.07),
                                    lineWidth: 1))
        .contentShape(shape)
        .onHover { inside in
            hover = inside ? item.id : (hover == item.id ? nil : hover)
        }
        .help("\(item.name) · \(Fmt.dayOnly(item.date, reference: model.now)) 周\(Fmt.weekdayShort(item.date)) · \(item.lunar)")
    }
}
