import AppKit

/// 菜单栏里那颗实时月相小图标。
/// 用的是 NASA SVS「Moon Phase and Libration」plain 版渲染帧里的满月（真地形），
/// 再按当前相位角 + 亮边方位角自己裁出明暗形状：
/// - 以前是直接从 24 格里挑一格贴，受 15° 量化限制，而且每格自带那天（那个年份）的
///   天平动和倾角，和「今天此刻」的真实倾斜对不上——用户看着和苹果天气不一样就是这个原因；
/// - 现在固定用满月那一格当纹理，明暗界线按几何算，倾角取真实的「亮边位置角」，
///   形状和苹果天气一致，也不再来回跳；
/// - 帧只存「亮面的亮度当 alpha」，贴到哪儿都按当前菜单栏颜色染色；
/// - 用 drawingHandler 现画（不预渲染成位图），颜色跟着绘制上下文走；
/// - 染色后的位图按解析出来的 sRGB 分量缓存；
/// - 暗面仍然保留一层很淡的整圆 + 一圈轮廓，新月和细蛾眉月也能看出形状。
enum MoonGlyph {
    private static var cache: [String: NSImage] = [:]
    private static var tintCache: [String: CGImage] = [:]
    private static var sheet: CGImage?
    private static var sheetTried = false

    /// sprite 规格：24 格，每格 384×384（第 12 格是满月，拿它当纹理）
    private static let tileCount = 24
    private static let tileSide = 384
    private static let fullTile = 12

    /// 明暗任一侧至少留下的宽度（占直径比例）
    private static let minSliver: CGFloat = 0.18

    /// - Parameters:
    ///   - angle: 相位角，0 新月 … 180 满月 … 360 又回新月
    ///   - tilt: 亮边方位角（位置角，从北天极向「东」量，度）。竖直不倾斜时 90
    static func image(angle: Double, size: CGFloat, lit: NSColor, phaseName: String = "",
                      tilt: Double = 90) -> NSImage {
        let key = String(format: "%.1f-%.1f-%.1f-%@-%@", angle, size, tilt, lit.description, phaseName)
        if let hit = cache[key] { return hit }

        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
            draw(angle: angle, size: size, lit: lit, phaseName: phaseName, tilt: tilt)
            return true
        }
        cache[key] = image
        return image
    }

    private static func draw(angle: Double, size: CGFloat, lit: NSColor, phaseName: String,
                            tilt: Double) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let r = size / 2 - 0.5
        let c = CGPoint(x: size / 2, y: size / 2)
        let disc = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)

        // 暗面：一层很淡的整圆，没被照亮那侧也有形状
        ctx.setFillColor(lit.withAlphaComponent(0.20).cgColor)
        ctx.fillEllipse(in: disc)

        let litPath = litShape(angle: angle, phaseName: phaseName, tilt: tilt, r: r, c: c)
        let px = max(64, Int((size * 2).rounded(.up)))

        if let texture = tintedTile(index: fullTile, px: px, lit: lit) {
            ctx.saveGState()
            ctx.addEllipse(in: disc)
            ctx.clip()
            ctx.addPath(litPath)
            ctx.clip()
            ctx.interpolationQuality = .high
            ctx.draw(texture, in: disc)
            ctx.restoreGState()
        } else {
            // 取不到 sprite 时退回纯色亮面，功能不会因为少一张资源就崩
            ctx.addPath(litPath)
            ctx.setFillColor(lit.cgColor)
            ctx.fillPath()
        }

        // 一圈轮廓，新月时不至于完全看不见
        ctx.setStrokeColor(lit.withAlphaComponent(0.40).cgColor)
        ctx.setLineWidth(0.7)
        ctx.strokeEllipse(in: disc)
    }

    /// 亮面轮廓：先在「明暗界线竖直」的坐标系里按相位角算好，再整体转到亮边方位角上
    private static func litShape(angle: Double, phaseName: String, tilt: Double,
                                 r: CGFloat, c: CGPoint) -> CGPath {
        let theta = angle * .pi / 180
        let litIsRight = angle <= 180
        // 竖直方向时亮面中心在东（左）还是西（右）：亏月在东=90°，盈月在西=270°
        let baseLimb: Double = litIsRight ? 270 : 90
        let spin = tilt - baseLimb

        // 明暗交界线位置（>0 偏亮那侧半边多一点），-1…1 是占半径的比例
        var t = CGFloat(cos(theta))
        if !litIsRight { t = -t }
        let exact = (phaseName == "满月" || phaseName == "新月" || abs(t) >= 0.995)
        if !exact {
            let limit = 1 - minSliver
            if t > limit { t = limit }
            if t < -limit { t = -limit }
        }

        let steps = 96
        var points: [CGPoint] = []
        var leftEdge: [CGPoint] = []
        var rightEdge: [CGPoint] = []
        for i in 0...steps {
            let y = -r + (2 * r) * CGFloat(i) / CGFloat(steps)
            let half = max(0, (r * r - y * y)).squareRoot()
            let tx = half * t
            let x0 = litIsRight ? tx : -half
            let x1 = litIsRight ? half : tx
            guard x1 > x0 else { continue }
            leftEdge.append(CGPoint(x: c.x + x0, y: c.y + y))
            rightEdge.append(CGPoint(x: c.x + x1, y: c.y + y))
        }
        points = leftEdge + rightEdge.reversed()

        let path = CGMutablePath()
        guard let first = points.first else { return path }
        let a = spin * .pi / 180
        let ca = CGFloat(cos(a)), sa = CGFloat(sin(a))
        func spinPoint(_ p: CGPoint) -> CGPoint {
            let dx = p.x - c.x, dy = p.y - c.y
            return CGPoint(x: c.x + dx * ca - dy * sa, y: c.y + dx * sa + dy * ca)
        }
        path.move(to: spinPoint(first))
        for point in points.dropFirst() { path.addLine(to: spinPoint(point)) }
        path.closeSubpath()
        return path
    }

    /// 把 sprite 里某一格按当前颜色染成单色图（alpha 保留月面明暗），结果按颜色分量缓存
    private static func tintedTile(index: Int, px: Int, lit: NSColor) -> CGImage? {
        guard let rgb = lit.usingColorSpace(.sRGB) else { return nil }
        let key = String(format: "%d-%d-%.3f-%.3f-%.3f-%.3f",
                         index, px, rgb.redComponent, rgb.greenComponent, rgb.blueComponent, rgb.alphaComponent)
        if let hit = tintCache[key] { return hit }
        guard let sheetImage = sheetImage(),
              let tile = sheetImage.cropping(to: CGRect(x: index * tileSide, y: 0, width: tileSide, height: tileSide)),
              let layer = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }

        layer.interpolationQuality = .high
        layer.draw(tile, in: CGRect(x: 0, y: 0, width: px, height: px))
        layer.setBlendMode(.sourceIn)
        layer.setFillColor(rgb.cgColor)
        layer.fill(CGRect(x: 0, y: 0, width: px, height: px))

        guard let out = layer.makeImage() else { return nil }
        if tintCache.count > 96 { tintCache.removeAll(keepingCapacity: true) }
        tintCache[key] = out
        return out
    }

    private static func sheetImage() -> CGImage? {
        if let sheet { return sheet }
        if sheetTried { return nil }
        sheetTried = true
        guard let url = Bundle.main.url(forResource: "moon-phases", withExtension: "png"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              image.width >= tileSide * tileCount, image.height >= tileSide
        else { return nil }
        sheet = image
        return image
    }
}
