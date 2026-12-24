import AppKit

/// 菜单栏里那颗实时月相小图标：按相位角画出当月真实形状，
/// 亮面用 labelColor，暗面留空，明暗界线跟面板里的月相图一致。
enum MoonGlyph {
    private static var cache: [String: NSImage] = [:]

    static func image(angle: Double, size: CGFloat, lit: NSColor) -> NSImage {
        let key = String(format: "%.1f-%.1f-%@", angle, size, lit.description)
        if let hit = cache[key] { return hit }

        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let r = min(rect.width, rect.height) / 2 - 0.5
            let c = CGPoint(x: rect.midX, y: rect.midY)
            let theta = angle * .pi / 180
            let litIsRight = angle <= 180
            let terminator = (litIsRight ? cos(theta) : -cos(theta)) * r

            // 亮面：逐行算被照亮的横向区间，拼成一条闭合路径
            var points: [CGPoint] = []
            let steps = 48
            var leftEdge: [CGPoint] = []
            var rightEdge: [CGPoint] = []
            for i in 0...steps {
                let y = -r + (2 * r) * CGFloat(i) / CGFloat(steps)
                let half = (r * r - y * y).squareRoot()
                let tx = half * CGFloat(terminator / r)
                let x0 = litIsRight ? tx : -half
                let x1 = litIsRight ? half : tx
                guard x1 > x0 else { continue }
                leftEdge.append(CGPoint(x: c.x + x0, y: c.y + y))
                rightEdge.append(CGPoint(x: c.x + x1, y: c.y + y))
            }
            points = leftEdge + rightEdge.reversed()

            // 暗面：一圈很淡的轮廓，让新月也不至于完全看不见
            ctx.setStrokeColor(lit.withAlphaComponent(0.35).cgColor)
            ctx.setLineWidth(0.8)
            ctx.strokeEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))

            if points.count > 2 {
                ctx.beginPath()
                ctx.move(to: points[0])
                for point in points.dropFirst() { ctx.addLine(to: point) }
                ctx.closePath()
                ctx.setFillColor(lit.cgColor)
                ctx.fillPath()
            }
            return true
        }
        cache[key] = image
        return image
    }
}
