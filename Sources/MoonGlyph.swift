import AppKit

/// 菜单栏里那颗实时月相小图标。
/// 现在用的是 NASA SVS「Moon Phase and Libration」plain 版渲染帧（真地形、真明暗界线），
/// 一个朔望月等分 24 帧，打成一张 24×256 的横条 sprite 放在 Support/moon-phases.png。
/// 几点约定：
/// - 帧只存「亮面的亮度当 alpha」，贴到哪儿都按当前菜单栏颜色染色，
///   深浅菜单栏都不会出现一块黑底方图，也不会反色发糊；
/// - 用 drawingHandler 现画（不预渲染成位图），颜色跟着绘制上下文走；
/// - 染色后的位图按「解析出来的 sRGB 分量」缓存，不按 NSColor.description 缓存：
///   动态色（labelColor）在深浅外观下 description 相同，只用它做键会把浅色染的图贴到深色菜单栏上；
/// - 暗面仍然保留一层很淡的整圆 + 一圈轮廓，新月和细蛾眉月也能看出形状；
/// - 取不到 sprite 时退回原来按相位角画的矢量月亮，功能不会因为少一张资源就崩。
enum MoonGlyph {
    private static var cache: [String: NSImage] = [:]
    private static var tintCache: [String: CGImage] = [:]
    private static var sheet: CGImage?
    private static var sheetTried = false

    /// sprite 规格：24 格，每格 256×256
    private static let tileCount = 24
    private static let tileSide = 256

    /// 矢量兜底：明暗任一侧至少留下的宽度（占直径比例）
    private static let minSliver: CGFloat = 0.18

    static func image(angle: Double, size: CGFloat, lit: NSColor, phaseName: String = "") -> NSImage {
        let key = String(format: "%.1f-%.1f-%@-%@", angle, size, lit.description, phaseName)
        if let hit = cache[key] { return hit }

        // 不能自己先栅格化进 NSBitmapImageRep：那样 labelColor 会按 App 当前外观定死
        // （浅色 App 里解析成黑色），贴到深色菜单栏上就成了一个黑月亮。
        // 用 drawingHandler，每次重画时按「画它的那个上下文」解析颜色，深浅菜单栏都对。
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
            draw(angle: angle, size: size, lit: lit, phaseName: phaseName)
            return true
        }
        cache[key] = image
        return image
    }

    /// 相位角 → sprite 格号：0° 新月、90° 上弦（右亮）、180° 满月、270° 下弦（左亮）
    private static func tileIndex(angle: Double) -> Int {
        var deg = angle.truncatingRemainder(dividingBy: 360)
        if deg < 0 { deg += 360 }
        let index = Int((deg / 360 * Double(tileCount)).rounded()) % tileCount
        return index
    }

    private static func draw(angle: Double, size: CGFloat, lit: NSColor, phaseName: String) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let r = size / 2 - 0.5
        let c = CGPoint(x: size / 2, y: size / 2)
        let disc = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)

        // 暗面：一层很淡的整圆，没被照亮那侧也有形状
        ctx.setFillColor(lit.withAlphaComponent(0.20).cgColor)
        ctx.fillEllipse(in: disc)

        let px = max(64, Int((size * 2).rounded(.up)))
        if let texture = tintedTile(index: tileIndex(angle: angle), px: px, lit: lit) {
            ctx.saveGState()
            ctx.interpolationQuality = .high
            ctx.draw(texture, in: disc)
            ctx.restoreGState()
        } else {
            drawVector(angle: angle, size: size, lit: lit, phaseName: phaseName, disc: disc, r: r, c: c, ctx: ctx)
        }

        // 一圈轮廓，新月时不至于完全看不见
        ctx.setStrokeColor(lit.withAlphaComponent(0.40).cgColor)
        ctx.setLineWidth(0.7)
        ctx.strokeEllipse(in: disc)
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

    /// 矢量兜底：取不到 sprite 时按相位角自己画
    private static func drawVector(angle: Double, size: CGFloat, lit: NSColor, phaseName: String,
                                   disc: CGRect, r: CGFloat, c: CGPoint, ctx: CGContext) {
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
    }
}
