import AppKit

/// 菜单栏里那条实时太阳高度曲线：日出→日落的高度剖面 + 当前时刻的光点。
/// 和月相图标一样用 drawingHandler 现画，颜色跟着绘制上下文走，深浅菜单栏都正确。
enum SunArc {
    private static var cache: [String: NSImage] = [:]
    private static let samples = 33

    /// 当前时刻所在的 5 分钟格子 + 当天日出日落，决定图标要不要重画
    static func stamp(now: Date, sunrise: Date?, sunset: Date?) -> String {
        let bucket = Int(now.timeIntervalSince1970 / 300)
        let rise = sunrise.map { String(Int($0.timeIntervalSince1970)) } ?? "-"
        let set = sunset.map { String(Int($0.timeIntervalSince1970)) } ?? "-"
        return "\(bucket)|\(rise)|\(set)"
    }

    static func image(width: CGFloat, height: CGFloat, sunrise: Date?, sunset: Date?, now: Date, lit: NSColor) -> NSImage {
        let key = "\(width)-\(height)-\(stamp(now: now, sunrise: sunrise, sunset: sunset))-\(lit.description)"
        if let hit = cache[key] { return hit }
        let image = NSImage(size: NSSize(width: width, height: height), flipped: false) { _ in
            draw(width: width, height: height, sunrise: sunrise, sunset: sunset, now: now, lit: lit)
            return true
        }
        cache[key] = image
        if cache.count > 400 { cache.removeAll() }
        return image
    }

    private static func draw(width: CGFloat, height: CGFloat, sunrise: Date?, sunset: Date?, now: Date, lit: NSColor) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        let base: CGFloat = 1.2          // 地平线
        let top = height - 2.0
        let daylight: Bool
        if let rise = sunrise, let set = sunset, set > rise {
            daylight = now >= rise && now <= set
        } else {
            daylight = false
        }

        // 地平线：一整条细线，只当参照
        ctx.setStrokeColor(lit.withAlphaComponent(0.30).cgColor)
        ctx.setLineWidth(0.8)
        ctx.move(to: CGPoint(x: 0, y: base))
        ctx.addLine(to: CGPoint(x: width, y: base))
        ctx.strokePath()

        guard let rise = sunrise, let set = sunset, set > rise else { return }
        let span = set.timeIntervalSince(rise)

        // 按当天真实太阳高度采样，峰值铺满高度
        var alts: [Double] = []
        var maxAlt = 1.0
        for i in 0..<samples {
            let t = Double(i) / Double(samples - 1)
            let a = Sky.sunAltitude(at: rise.addingTimeInterval(t * span))
            alts.append(a)
            maxAlt = max(maxAlt, a)
        }

        var points: [CGPoint] = []
        points.reserveCapacity(samples)
        for (i, a) in alts.enumerated() {
            let x = width * CGFloat(i) / CGFloat(samples - 1)
            let n = CGFloat(max(0, a) / maxAlt)
            points.append(CGPoint(x: x, y: base + n * (top - base)))
        }

        // 曲线：白天亮，夜里压暗（说明太阳已经在地平线下）
        ctx.setStrokeColor(lit.withAlphaComponent(daylight ? 0.85 : 0.42).cgColor)
        ctx.setLineWidth(1.0)
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)
        ctx.addLines(between: points)
        ctx.strokePath()

        // 当前时刻的光点
        let dot: CGFloat = 1.7
        let x: CGFloat
        let y: CGFloat
        if daylight {
            let p = CGFloat(now.timeIntervalSince(rise) / span)
            let alt = Sky.sunAltitude(at: now)
            x = min(max(p * width, dot + 0.3), width - dot - 0.3)
            y = base + CGFloat(max(0, alt) / maxAlt) * (top - base)
            ctx.setFillColor(lit.withAlphaComponent(0.22).cgColor)
            ctx.fillEllipse(in: CGRect(x: x - dot * 1.9, y: y - dot * 1.9, width: dot * 3.8, height: dot * 3.8))
            ctx.setFillColor(lit.cgColor)
            ctx.fillEllipse(in: CGRect(x: x - dot, y: y - dot, width: dot * 2, height: dot * 2))
        } else {
            // 夜里：空心点停在对应一端的地平线上
            x = now < rise ? dot + 0.3 : width - dot - 0.3
            y = base
            ctx.setStrokeColor(lit.withAlphaComponent(0.55).cgColor)
            ctx.setLineWidth(0.9)
            ctx.strokeEllipse(in: CGRect(x: x - dot, y: y - dot, width: dot * 2, height: dot * 2))
        }
    }
}
