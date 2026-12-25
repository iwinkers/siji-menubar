import AppKit

/// 菜单栏里那颗实时月相小图标：按相位角画出当月真实形状。
/// 几点约定：
/// - 按 3 倍分辨率栅格化，13~15pt 在菜单栏上也不发糊；
/// - 亮面实心，暗面画一层很淡的整圆 + 一圈轮廓，新月/弦月也能看出形状；
/// - 凸月、娥眉月、残月把明暗界线往里收一点（至少留 18% 宽度给暗面或亮面）：
///   否则 98% 被照亮的「亏凸月」在 14pt 下和满月长得一模一样，看图分不出来。
enum MoonGlyph {
    private static var cache: [String: NSImage] = [:]

    /// 明暗任一侧至少留下的宽度（占直径比例）
    private static let minSliver: CGFloat = 0.18

    static func image(angle: Double, size: CGFloat, lit: NSColor, phaseName: String = "") -> NSImage {
        let key = String(format: "%.1f-%.1f-%@-%@", angle, size, lit.description, phaseName)
        if let hit = cache[key] { return hit }

        let scale: CGFloat = 3
        let px = max(8, Int((size * scale).rounded()))
        let image = NSImage(size: NSSize(width: size, height: size))
        if let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) {
            rep.size = NSSize(width: size, height: size)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            draw(angle: angle, size: size, lit: lit, phaseName: phaseName)
            NSGraphicsContext.restoreGraphicsState()
            image.addRepresentation(rep)
        }
        cache[key] = image
        return image
    }

    private static func draw(angle: Double, size: CGFloat, lit: NSColor, phaseName: String) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let r = size / 2 - 0.5
        let c = CGPoint(x: size / 2, y: size / 2)
        let theta = angle * .pi / 180
        let litIsRight = angle <= 180

        // 明暗交界线位置（>0 偏右半边，<0 偏左半边），-1…1 是占半径的比例
        var t = CGFloat(cos(theta))
        if !litIsRight { t = -t }
        // 满月、新月保持本来面目；其余相位收一下，保证一眼能分出凸月和满月
        let exact = (phaseName == "满月" || phaseName == "新月" || abs(t) >= 0.995)
        if !exact {
            let limit = 1 - minSliver
            if t > limit { t = limit }
            if t < -limit { t = -limit }
        }

        let disc = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)

        // 暗面：一层很淡的整圆，没被照亮那侧也有形状
        ctx.setFillColor(lit.withAlphaComponent(0.20).cgColor)
        ctx.fillEllipse(in: disc)

        // 亮面：逐行算被照亮的横向区间，拼成闭合路径
        let steps = 64
        var leftEdge: [CGPoint] = []
        var rightEdge: [CGPoint] = []
        for i in 0...steps {
            let y = -r + (2 * r) * CGFloat(i) / CGFloat(steps)
            let half = (r * r - y * y).squareRoot()
            let tx = half * t
            let x0 = litIsRight ? tx : -half
            let x1 = litIsRight ? half : tx
            guard x1 > x0 else { continue }
            leftEdge.append(CGPoint(x: c.x + x0, y: c.y + y))
            rightEdge.append(CGPoint(x: c.x + x1, y: c.y + y))
        }
        let points = leftEdge + rightEdge.reversed()
        if points.count > 2 {
            ctx.beginPath()
            ctx.move(to: points[0])
            for point in points.dropFirst() { ctx.addLine(to: point) }
            ctx.closePath()
            ctx.setFillColor(lit.cgColor)
            ctx.fillPath()
        }

        // 一圈轮廓，新月时不至于完全看不见
        ctx.setStrokeColor(lit.withAlphaComponent(0.40).cgColor)
        ctx.setLineWidth(0.7)
        ctx.strokeEllipse(in: disc)
    }
}
