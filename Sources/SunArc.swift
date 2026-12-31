import AppKit

/// 菜单栏里那条实时太阳高度曲线：日出→日落的高度剖面 + 当前时刻的光点。
/// 和月相图标一样用 drawingHandler 现画，颜色跟着绘制上下文走，深浅菜单栏都正确。
///
/// 画法照日历那个日落卡片：一条地平线横穿，曲线从左边地平线以下升起来、
/// 在正午附近到顶、再从右边沉回地平线以下；地平线以下的线压暗，
/// 一眼能看出太阳已经落下去、也能看出离日落还有多久。
enum SunArc {
    private static var cache: [String: NSImage] = [:]
    private static let samples = 97

    /// 当前时刻所在的整点（每小时一格）+ 当天日出日落，决定图标要不要重画
    static func stamp(now: Date, sunrise: Date?, sunset: Date?) -> String {
        let bucket = Int(now.timeIntervalSince1970 / 3600)
        let rise = sunrise.map { String(Int($0.timeIntervalSince1970)) } ?? "-"
        let set = sunset.map { String(Int($0.timeIntervalSince1970)) } ?? "-"
        return "\(bucket)|\(rise)|\(set)"
    }

    /// pin：把光点钉在这一天里的某个时刻（0…1），不按整点走。通知缩略图用它把光点
    /// 精确压在日出 / 日落那一刻的地平线交点上；dot：光点半径，菜单栏用默认 1.6。
    static func image(width: CGFloat, height: CGFloat, sunrise: Date?, sunset: Date?, now: Date, lit: NSColor,
                      pin: CGFloat? = nil, dot: CGFloat = 1.6) -> NSImage {
        let key = "\(width)-\(height)-\(stamp(now: now, sunrise: sunrise, sunset: sunset))-\(lit.description)-\(pin.map { String(format: "%.4f", Double($0)) } ?? "-")-\(dot)"
        if let hit = cache[key] { return hit }
        let image = NSImage(size: NSSize(width: width, height: height), flipped: false) { _ in
            draw(width: width, height: height, sunrise: sunrise, sunset: sunset, now: now, lit: lit, pin: pin, dot: dot)
            return true
        }
        cache[key] = image
        if cache.count > 200 { cache.removeAll() }
        return image
    }

    private static func draw(width: CGFloat, height: CGFloat, sunrise: Date?, sunset: Date?, now: Date, lit: NSColor, pin: CGFloat?, dot: CGFloat) {
        guard let ctx = NSGraphicsContext.current?.cgContext,
              let rise = sunrise, let set = sunset, set > rise else { return }

        let horizon = height * 0.44               // 地平线稍偏上，下面留给「掉到地平线下」的那段
        let upSpan = horizon - 1.1
        let downSpan = height - horizon - 0.7

        // 地平线：一整条细线
        ctx.setStrokeColor(lit.withAlphaComponent(0.34).cgColor)
        ctx.setLineWidth(0.7)
        ctx.move(to: CGPoint(x: 0, y: horizon))
        ctx.addLine(to: CGPoint(x: width, y: horizon))
        ctx.strokePath()

        // 横轴：整天 0 点到 24 点。太阳高度本来就是一整条波，
        // 只画白天那段就变成一个拱形；整天画才看得出它夜里掉到地平线以下、再升上来。
        let dayStart = Calendar.current.startOfDay(for: rise)
        let start = dayStart
        let end = dayStart.addingTimeInterval(24 * 3600)
        let span = end.timeIntervalSince(start)

        var alts: [Double] = []
        var maxAlt = 1.0
        for i in 0..<samples {
            let t = Double(i) / Double(samples - 1)
            let a = Sky.sunAltitude(at: start.addingTimeInterval(t * span))
            alts.append(a)
            maxAlt = max(maxAlt, a)
        }

        func yPosition(_ a: Double) -> CGFloat {
            if a >= 0 {
                return horizon + CGFloat(min(1, a / maxAlt)) * upSpan
            }
            // tanh 压深度：夜里太阳在 -70° 也不会被死死截在底边，
            // 曲线一路弯下去，是整条波而不是一段抛物线
            return horizon - CGFloat(tanh(-a / (maxAlt * 0.9))) * downSpan
        }

        var points: [CGPoint] = []
        points.reserveCapacity(samples)
        for i in 0..<samples {
            let x = width * CGFloat(i) / CGFloat(samples - 1)
            points.append(CGPoint(x: x, y: yPosition(alts[i])))
        }

        // 光点按整点定位：每小时走一格，落在不早不晚的钟点上
        let hourMark = Calendar.current.dateInterval(of: .hour, for: now)?.start ?? now
        let daylight = hourMark >= rise && hourMark <= set

        // 地平线以上亮线、以下压暗：太阳在地平线下就该看出来
        ctx.setLineWidth(1.0)
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)

        ctx.saveGState()
        ctx.clip(to: CGRect(x: 0, y: horizon, width: width, height: height - horizon))
        ctx.setStrokeColor(lit.withAlphaComponent(daylight ? 0.95 : 0.6).cgColor)
        ctx.addLines(between: points)
        ctx.strokePath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.clip(to: CGRect(x: 0, y: 0, width: width, height: horizon))
        ctx.setStrokeColor(lit.withAlphaComponent(0.22).cgColor)
        ctx.setLineWidth(0.9)
        ctx.addLines(between: points)
        ctx.strokePath()
        ctx.restoreGState()

        // 当前时刻的光点
        let r: CGFloat = dot
        let x: CGFloat
        let y: CGFloat
        var alt = Sky.sunAltitude(at: hourMark)
        var isDay = alt >= 0 && hourMark >= rise && hourMark <= set
        if let pin {
            // 钉在指定时刻：通知缩略图用，正好落在日出 / 日落那个地平线交点上
            alt = 0
            isDay = true
            x = min(max(pin * width, r + 0.2), width - r - 0.2)
            y = horizon
        } else if hourMark >= start && hourMark <= end {
            let t = CGFloat(hourMark.timeIntervalSince(start) / span)
            x = min(max(t * width, r + 0.2), width - r - 0.2)
            y = yPosition(alt)
        } else {
            x = hourMark < start ? r + 0.2 : width - r - 0.2
            y = horizon - downSpan
        }

        if isDay {
            // 白天：实心亮点 + 光晕
            ctx.setFillColor(lit.withAlphaComponent(0.20).cgColor)
            ctx.fillEllipse(in: CGRect(x: x - r * 1.7, y: y - r * 1.7, width: r * 3.4, height: r * 3.4))
            ctx.setFillColor(lit.cgColor)
            ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
        } else {
            // 太阳已在地平线下：空心小圈
            ctx.setStrokeColor(lit.withAlphaComponent(0.5).cgColor)
            ctx.setLineWidth(0.9)
            ctx.strokeEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
        }
    }
}
