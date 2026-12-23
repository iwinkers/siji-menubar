import SwiftUI

/// 节气面板里的「今日天象」：只留两行时间——日出/日落、月出/月落。
/// 点哪一行就跳到系统「天气」里对应的模块（日出日落 / 月相）。
struct SkyCard: View {
    var sky: SkyToday
    var now: Date
    var accent: Color
    var ink: (Color) -> Color

    @State private var hovering: WeatherModule?

    var body: some View {
        VStack(spacing: 0) {
            row(.sunMoon,
                left: ("sunrise.fill", "日出", sky.sunrise),
                right: ("sunset.fill", "日落", sky.sunset))
            Divider()
                .opacity(0.45)
                .padding(.horizontal, 10)
            row(.moon,
                left: ("moonrise.fill", "月出", sky.moonrise),
                right: ("moonset.fill", "月落", sky.moonset))
        }
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
    }

    private func row(_ module: WeatherModule,
                     left: (String, String, Date?),
                     right: (String, String, Date?)) -> some View {
        Button {
            WeatherLink.open(module)
        } label: {
            HStack(spacing: 0) {
                timeItem(icon: left.0, title: left.1, date: left.2)
                Spacer(minLength: 8)
                timeItem(icon: right.0, title: right.1, date: right.2)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(accent.opacity(hovering == module ? 0.12 : 0))
            )
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { inside in
            if inside { hovering = module } else if hovering == module { hovering = nil }
        }
        .help(module == .sunMoon ? "在「天气」中查看日出日落" : "在「天气」中查看月相与月出月落")
    }

    private func timeItem(icon: String, title: String, date: Date?) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(ink(.orange).opacity(0.9))
                .frame(width: 14)
            Text(title)
                .font(.system(size: 10.5, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
            Text(clock(date))
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.primary)
        }
    }

    private func clock(_ date: Date?) -> String {
        guard let date else { return "--:--" }
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }
}

/// 按相位角画出真实的月相形状（右侧亮 = 盈，左侧亮 = 亏）
struct MoonPhaseView: View {
    /// 0 = 新月，180 = 满月，360 = 又回到新月
    var angle: Double

    var body: some View {
        Canvas { ctx, size in
            let r = min(size.width, size.height) / 2 - 1
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let disc = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))

            // 暗面
            ctx.fill(disc, with: .radialGradient(
                Gradient(colors: [Color(white: 0.22), Color(white: 0.10)]),
                center: CGPoint(x: c.x - r * 0.25, y: c.y - r * 0.25),
                startRadius: 0, endRadius: r * 1.5))

            // 亮面：逐行算出被照亮的横向区间，拼成多边形
            let theta = radians(angle)
            let litIsRight = angle <= 180
            // 终线（明暗界线）横半轴：新月/满月时为 0，上下弦时为 r
            // 盈月明暗界线在 cos 一侧，亏月要镜像过来
            let terminator = (litIsRight ? cos(theta) : -cos(theta)) * r

            var leftEdge: [CGPoint] = []
            var rightEdge: [CGPoint] = []
            let steps = 180
            for i in 0...steps {
                let y = -r + (2 * r) * Double(i) / Double(steps)
                let halfWidth = sqrt(max(0, r * r - y * y))
                let tx = (halfWidth / r) * terminator
                let x0 = litIsRight ? tx : -halfWidth
                let x1 = litIsRight ? halfWidth : tx
                guard x1 > x0 else { continue }
                leftEdge.append(CGPoint(x: c.x + x0, y: c.y + y))
                rightEdge.append(CGPoint(x: c.x + x1, y: c.y + y))
            }

            var lit = Path()
            if let first = leftEdge.first {
                lit.move(to: first)
                for point in leftEdge.dropFirst() { lit.addLine(to: point) }
                for point in rightEdge.reversed() { lit.addLine(to: point) }
                lit.closeSubpath()
            }

            ctx.clip(to: disc)
            ctx.fill(lit, with: .linearGradient(
                Gradient(colors: [Color(white: 1.0), Color(white: 0.88)]),
                startPoint: CGPoint(x: c.x - r, y: c.y - r),
                endPoint: CGPoint(x: c.x + r, y: c.y + r)))

            // 一点月海/环形山的质感
            let craters: [(Double, Double, Double)] = [
                (-0.28, -0.22, 0.20), (0.16, -0.34, 0.13), (0.30, 0.10, 0.17),
                (-0.10, 0.28, 0.12), (-0.42, 0.18, 0.10), (0.06, 0.02, 0.08)
            ]
            for (dx, dy, scale) in craters {
                let cr = r * scale
                let rect = CGRect(x: c.x + dx * r - cr, y: c.y + dy * r - cr, width: cr * 2, height: cr * 2)
                ctx.fill(Path(ellipseIn: rect), with: .color(.black.opacity(0.07)))
            }

            // 球面感：边缘压暗；高光只压在亮面上，别糊到暗面去
            ctx.fill(disc, with: .radialGradient(
                Gradient(colors: [Color.clear, Color.black.opacity(0.20)]),
                center: c, startRadius: r * 0.58, endRadius: r))
            ctx.drawLayer { layer in
                layer.clip(to: lit)
                layer.fill(disc, with: .radialGradient(
                    Gradient(colors: [Color.white.opacity(0.55), Color.clear]),
                    center: CGPoint(x: c.x - r * 0.35, y: c.y - r * 0.45),
                    startRadius: 0, endRadius: r * 1.05))
            }

            // 边缘：先压一道极淡的暗边，再压一圈高光，跟系统图标一样有体积感
            ctx.stroke(disc, with: .color(.black.opacity(0.18)), lineWidth: 0.8)
            ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r + 0.5, y: c.y - r + 0.5,
                                              width: r * 2 - 1, height: r * 2 - 1)),
                       with: .color(.white.opacity(0.30)), lineWidth: 0.6)
        }
        .shadow(color: .black.opacity(0.16), radius: 3, y: 1)
        .accessibilityLabel("月相")
    }

    private func radians(_ deg: Double) -> Double { deg * .pi / 180 }
}
