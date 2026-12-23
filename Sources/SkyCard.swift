import SwiftUI

/// 节气面板里的「今日天象」：上排日出日落，下排月相与月出月落
struct SkyCard: View {
    var sky: SkyToday
    var now: Date
    var accent: Color
    var ink: (Color) -> Color

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            sunBlock
            Divider().opacity(0.55)
            moonBlock
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
    }

    // MARK: - 太阳

    private var sunBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "sunrise.fill")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(ink(.orange))
                Text("日出")
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }

            Text(clock(sky.sunrise))
                .font(.system(size: 26, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.primary)

            SunArc(sky: sky, now: now, accent: ink(.orange))
                .frame(height: 34)

            HStack(spacing: 5) {
                Image(systemName: "sunset.fill")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(ink(.orange).opacity(0.85))
                Text("日落")
                    .font(.system(size: 10.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                Text(clock(sky.sunset))
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
            }
        }
    }

    // MARK: - 月亮

    private var moonBlock: some View {
        HStack(alignment: .center, spacing: 12) {
            MoonPhaseView(angle: sky.phaseAngle)
                .frame(width: 54, height: 54)

            VStack(alignment: .leading, spacing: 2) {
                Text(sky.phaseName)
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)
                Text("照亮 \(Int((sky.illumination * 100).rounded()))%")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            VStack(alignment: .trailing, spacing: 4) {
                moonTimeLabel(icon: "moonrise.fill", title: "月升", date: sky.moonrise)
                moonTimeLabel(icon: "moonset.fill", title: "月落", date: sky.moonset)
            }
        }
    }

    private func moonTimeLabel(icon: String, title: String, date: Date?) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.tertiary)
            Text(title)
                .font(.system(size: 10.5, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
            Text(clock(date))
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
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

/// 日出到日落的那道弧线，白点标出现在走到哪
private struct SunArc: View {
    var sky: SkyToday
    var now: Date
    var accent: Color

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let baseline = h - 1
            let top = 4.0

            ZStack {
                // 地平线
                Path { p in
                    p.move(to: CGPoint(x: 0, y: baseline))
                    p.addLine(to: CGPoint(x: w, y: baseline))
                }
                .stroke(Color.primary.opacity(0.10), lineWidth: 0.8)

                // 弧
                Path { p in
                    p.move(to: CGPoint(x: 0, y: baseline))
                    p.addQuadCurve(to: CGPoint(x: w, y: baseline),
                                   control: CGPoint(x: w / 2, y: top - (baseline - top)))
                }
                .stroke(Color.primary.opacity(0.16), lineWidth: 1.6)

                // 已走过的部分：把整条弧按进度裁一段，避免刚开始时画出一根竖线
                Path { p in
                    p.move(to: CGPoint(x: 0, y: baseline))
                    p.addQuadCurve(to: CGPoint(x: w, y: baseline),
                                   control: CGPoint(x: w / 2, y: top - (baseline - top)))
                }
                .trimmedPath(from: 0, to: progress)
                .stroke(accent.opacity(0.7), lineWidth: 1.8)

                Circle()
                    .fill(.white)
                    .overlay(Circle().strokeBorder(accent.opacity(0.85), lineWidth: 1.2))
                    .shadow(color: .black.opacity(0.18), radius: 1.6, y: 0.5)
                    .frame(width: 8, height: 8)
                    .position(x: w * progress, y: arcY(at: progress * w, width: w, top: top, baseline: baseline))
            }
        }
    }

    private var progress: Double {
        guard let rise = sky.sunrise, let set = sky.sunset, set > rise else { return 0 }
        let p = now.timeIntervalSince(rise) / set.timeIntervalSince(rise)
        return min(1, max(0, p))
    }

    /// 二次贝塞尔上对应 x 的 y
    private func arcY(at x: CGFloat, width: CGFloat, top: Double, baseline: Double) -> Double {
        let t = width > 0 ? Double(x / width) : 0
        let p0 = baseline, p1 = top - (baseline - top), p2 = baseline
        return (1 - t) * (1 - t) * p0 + 2 * (1 - t) * t * p1 + t * t * p2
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

            // 外圈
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
