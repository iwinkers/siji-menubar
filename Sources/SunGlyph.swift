import AppKit

/// 那颗「太阳」：和地球、月相同一规格的星球圆盘——光球本体 + 米粒组织（granulation）
/// + 临边昏暗（limb darkening），外圈再来一层向内渐隐的日冕光晕，不画硬描边。
///
/// 说明：菜单栏里太阳用的是「日弧」（SunArc，全天高度曲线），
/// 这里画的是圆盘版，给通知缩略图这种需要「一颗球」的地方用。
enum SunGlyph {
    private static var cache: [String: NSImage] = [:]

    /// 太阳光球本身几乎不变，只在尺寸不同时重画
    static func stamp(size: CGFloat) -> String {
        String(format: "%.1f", size)
    }

    static func image(size: CGFloat) -> NSImage {
        let key = stamp(size: size)
        if let hit = cache[key] { return hit }
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
            draw(size: size)
            return true
        }
        cache[key] = image
        return image
    }

    // MARK: - 配色

    private static let coreColor = (r: 1.00, g: 0.98, b: 0.90)     // 盘心：偏白的暖黄
    private static let midColor = (r: 1.00, g: 0.79, b: 0.26)      // 中部：金黄
    private static let limbColor = (r: 0.97, g: 0.46, b: 0.10)     // 临边：橙

    private static func draw(size: CGFloat) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        let scale = max(1.0, NSScreen.main?.backingScaleFactor ?? 2)
        let px = max(24, Int((size * scale * 2).rounded()))   // 2 倍超采样，缩下去自带抗锯齿
        let center = Double(px) / 2
        // 球体缩进 6%，给日冕留一圈余量，否则光晕被画布边缘切成方角
        let radius = center * 0.94
        var pixels = [UInt8](repeating: 0, count: px * px * 4)

        for j in 0..<px {
            let v = (Double(j) + 0.5 - center) / radius
            for i in 0..<px {
                let u = (Double(i) + 0.5 - center) / radius
                let r2 = u * u + v * v
                guard r2 <= 1 else { continue }
                let mu = (1 - r2).squareRoot()          // 1 在盘心，0 在边缘

                // 临边昏暗：I(mu) = 1 - u*(1 - mu)，u 取 0.70，边缘明显压暗成橙赭色，球才立起来
                var limb = 1 - 0.62 * (1 - mu)
                // 最外面 12% 再压一道，球缘收得干净，不至于糊成一团光
                if mu < 0.12 { limb *= 0.72 + 0.28 * (mu / 0.12) }
                var base: (r: Double, g: Double, b: Double)
                if mu > 0.6 {
                    base = mix(midColor, coreColor, (mu - 0.6) / 0.4)
                } else {
                    base = mix(limbColor, midColor, mu / 0.6)
                }

                // 米粒组织：三层噪声，幅度随临边衰减（真实光球边缘的米粒本来就淡下去）
                let n1 = noise(u * 4.6, v * 4.6, seed: 11)
                let n2 = noise(u * 11.0, v * 11.0, seed: 37)
                let n3 = noise(u * 23.0, v * 23.0, seed: 71)
                let grain = 1 + (n1 * 0.5 + n2 * 0.34 + n3 * 0.16 - 0.5) * 0.20 * (0.35 + 0.65 * mu)

                let k = limb * grain
                let o = (j * px + i) * 4
                pixels[o] = channel(base.r * k)
                pixels[o + 1] = channel(base.g * k)
                pixels[o + 2] = channel(base.b * k)
                pixels[o + 3] = 255
            }
        }

        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(width: px, height: px, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: px * 4, space: space,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true,
                                  intent: .defaultIntent) else { return }

        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))

        // 日冕：只留薄薄一圈、贴着球缘往外渐隐，不描硬边，也不糊成一团光雾
        let rim = size / 2 * 0.94
        let glow = max(0.7, size * 0.055)
        if let grd = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                colors: [NSColor(srgbRed: 1.00, green: 0.70, blue: 0.26, alpha: 0.34).cgColor,
                                         NSColor(srgbRed: 1.00, green: 0.74, blue: 0.32, alpha: 0.10).cgColor,
                                         NSColor(srgbRed: 1.00, green: 0.72, blue: 0.30, alpha: 0.00).cgColor] as CFArray,
                                locations: [0, 0.45, 1]) {
            let mid = CGPoint(x: size / 2, y: size / 2)
            ctx.drawRadialGradient(grd,
                                   startCenter: mid, startRadius: rim * 0.97,
                                   endCenter: mid, endRadius: rim + glow,
                                   options: [])
        }
    }

    // MARK: - 小工具

    private static func mix(_ a: (r: Double, g: Double, b: Double),
                           _ b: (r: Double, g: Double, b: Double),
                           _ t: Double) -> (r: Double, g: Double, b: Double) {
        let k = max(0, min(1, t))
        return (r: a.r + (b.r - a.r) * k, g: a.g + (b.g - a.g) * k, b: a.b + (b.b - a.b) * k)
    }

    private static func channel(_ x: Double) -> UInt8 {
        UInt8(max(0, min(255, x * 255)))
    }

    /// 值噪声：整点格随机值 + 平滑插值，够米粒组织用，不必引入纹理图
    private static func noise(_ x: Double, _ y: Double, seed: UInt32) -> Double {
        let xi = Int(floor(x)), yi = Int(floor(y))
        let tx = x - floor(x), ty = y - floor(y)
        let sx = tx * tx * (3 - 2 * tx), sy = ty * ty * (3 - 2 * ty)
        let a = hash(xi, yi, seed), b = hash(xi + 1, yi, seed)
        let c = hash(xi, yi + 1, seed), d = hash(xi + 1, yi + 1, seed)
        let top = a + (b - a) * sx
        let bottom = c + (d - c) * sx
        return top + (bottom - top) * sy
    }

    /// 稳定的整数哈希 → 0…1，同一个像素每次出图都一样
    private static func hash(_ x: Int, _ y: Int, _ seed: UInt32) -> Double {
        var h = UInt32(truncatingIfNeeded: x &* 73856093) ^ UInt32(truncatingIfNeeded: y &* 19349663) ^ (seed &* 83492791)
        h ^= h >> 13
        h = h &* 1274126177
        h ^= h >> 16
        return Double(h % 10000) / 10000.0
    }
}
