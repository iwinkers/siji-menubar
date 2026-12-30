import AppKit

/// 菜单栏里那颗「昼夜地球」：一颗小球，白天那半是亮的蓝绿，夜里那半压暗，
/// 明暗交界线（晨昏线）随太阳直射点一起走——早上亮面从右边升起来，
/// 傍晚再从左边退下去，一眼能看出此刻地球这边是白天还是夜里。
///
/// 画法：按像素把球面每一点换算回地球固连坐标，判断它在不在被太阳照到的那半球，
/// 再按经纬度查一张 2° 的陆地掩膜上色（掩膜由 Natural Earth 110m 陆地数据栅格化而来，
/// 180×90 个格子、2700 字符 base64，塞在源码里不碍事）。
/// 视角固定看着东亚（北纬 22°、东经 110°），所以变的是晨昏线，不是大陆在转盘。
enum EarthGlyph {
    private static var cache: [String: NSImage] = [:]

    /// 每小时一格：太阳直射点一小时走 15°，再密也看不出来
    static func stamp(now: Date) -> String {
        "\(Int(now.timeIntervalSince1970 / 3600))"
    }

    static func image(size: CGFloat, now: Date) -> NSImage {
        let key = String(format: "%.1f-%@", size, stamp(now: now))
        if let hit = cache[key] { return hit }
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
            draw(size: size, now: now)
            return true
        }
        cache[key] = image
        if cache.count > 90 { cache.removeAll() }
        return image
    }

    // MARK: - 视角

    /// 视线落点：东亚上方一点，纬度抬高一些才看得见北极圈被照亮、被遮住
    private static let camLat: Double = 22
    private static let camLon: Double = 110

    // MARK: - 配色

    private static let ocean = (r: 0.10, g: 0.34, b: 0.63)
    private static let land = (r: 0.31, g: 0.53, b: 0.31)
    private static let nightOcean = (r: 0.05, g: 0.08, b: 0.17)
    private static let nightLand = (r: 0.10, g: 0.15, b: 0.14)

    private static func draw(size: CGFloat, now: Date) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        let scale = max(1.0, NSScreen.main?.backingScaleFactor ?? 2)
        let px = max(24, Int((size * scale * 2).rounded()))   // 再乘 2 超采样，缩下去自带抗锯齿
        let ss = Sky.subsolarPoint(at: now)
        let sunLat = ss.lat * .pi / 180
        let sunLon = ss.lon * .pi / 180
        let sun = (x: cos(sunLat) * cos(sunLon), y: cos(sunLat) * sin(sunLon), z: sin(sunLat))

        let cl = camLat * .pi / 180, cn = camLon * .pi / 180
        // 相机三个基向量（都写在地球固连坐标里）
        let view = (x: cos(cl) * cos(cn), y: cos(cl) * sin(cn), z: sin(cl))      // 地心 → 相机
        let east = (x: -sin(cn), y: cos(cn), z: 0.0)                             // 屏幕向右
        let north = (x: -sin(cl) * cos(cn), y: -sin(cl) * sin(cn), z: cos(cl))   // 屏幕上

        var pixels = [UInt8](repeating: 0, count: px * px * 4)

        for j in 0..<px {
            let v = 1 - (Double(j) + 0.5) / Double(px) * 2      // 屏幕向上为正
            for i in 0..<px {
                let u = (Double(i) + 0.5) / Double(px) * 2 - 1  // 屏幕向右为正
                let r2 = u * u + v * v
                guard r2 <= 1 else { continue }
                let w = (1 - r2).squareRoot()

                // 球面法向（相机系）→ 地球固连坐标
                let p = (x: u * east.x + v * north.x + w * view.x,
                         y: u * east.y + v * north.y + w * view.y,
                         z: u * east.z + v * north.z + w * view.z)

                let lat = asin(max(-1, min(1, p.z))) * 180 / .pi
                let lon = atan2(p.y, p.x) * 180 / .pi

                // 白天比例：晨昏线附近一点点柔和过渡，别是一条硬边
                let ndotl = p.x * sun.x + p.y * sun.y + p.z * sun.z
                let daylight = smoothstep(-0.02, 0.07, ndotl)

                var f = landFactor(lat: lat, lon: lon)
                // 极区积雪：南极洲整块、格陵兰和高纬陆地淡入白，北极海冰也盖到海面上
                if lat > 62 || lat < -58 {
                    let polar = smoothstep(62, 76, lat) + smoothstep(-58, -68, lat)
                    f = min(1, max(f, polar))
                }
                let base = mix(ocean, land, f)
                let night = mix(nightOcean, nightLand, f)
                let surface = mix(night, base, daylight)

                // 照明：正对太阳的地方最亮，往晨昏线方向渐暗；再加上边缘压暗，球才立起来
                let sunShade = 0.80 + 0.34 * max(0, min(1, ndotl))
                let limb = 0.64 + 0.36 * pow(w, 0.42)
                let shade = limb * (1 - daylight + daylight * sunShade)
                // 夜面几乎不透明：深浅菜单栏上都读得出「这边是夜里」，不会变成一团灰
                let alpha = 0.92 + 0.08 * daylight

                let o = (j * px + i) * 4
                pixels[o] = channel(surface.r * shade * alpha)
                pixels[o + 1] = channel(surface.g * shade * alpha)
                pixels[o + 2] = channel(surface.b * shade * alpha)
                pixels[o + 3] = channel(alpha)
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

        // 大气光晕：不再是一条硬描边，而是骑在球体边缘、内外两侧都渐隐的一条带
        let rim = size / 2 - 0.2
        let glow = max(0.65, size * 0.05)
        if let grd = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                colors: [NSColor(srgbRed: 0.55, green: 0.75, blue: 1.0, alpha: 0).cgColor,
                                         NSColor(srgbRed: 0.62, green: 0.82, blue: 1.0, alpha: 0.26).cgColor,
                                         NSColor(srgbRed: 0.55, green: 0.75, blue: 1.0, alpha: 0).cgColor] as CFArray,
                                locations: [0, 0.5, 1]) {
            let mid = CGPoint(x: size / 2, y: size / 2)
            ctx.drawRadialGradient(grd,
                                   startCenter: mid, startRadius: rim - glow,
                                   endCenter: mid, endRadius: rim + glow,
                                   options: [])
        }
    }

    // MARK: - 小工具

    private typealias RGB = (r: Double, g: Double, b: Double)

    private static func mix(_ a: RGB, _ b: RGB, _ t: Double) -> RGB {
        let k = max(0, min(1, t))
        return (r: a.r + (b.r - a.r) * k, g: a.g + (b.g - a.g) * k, b: a.b + (b.b - a.b) * k)
    }

    private static func channel(_ x: Double) -> UInt8 {
        UInt8(max(0, min(255, x * 255)))
    }

    private static func smoothstep(_ a: Double, _ b: Double, _ x: Double) -> Double {
        let t = max(0, min(1, (x - a) / (b - a)))
        return t * t * (3 - 2 * t)
    }

    // MARK: - 陆地掩膜

    private static let maskW = 180      // 2° 一格，横向 360°
    private static let maskH = 90       // 纵向 180°

    /// 180×90 的二值陆地掩膜：按行从北极到南极、每行自西向东，位序高位在前。
    /// 数据由 Natural Earth 110m 陆地多边形做 8 倍超采样后按覆盖率取 0/1 得到。
    private static let maskBase64 = """
        AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAf8Af/AAAAA
        AAAAAAAAAAAAAAAAAAA//////+AAAABgAADgAAAAAAAAAAAAN//////4AB/AAAAAB8AAAAAAAAAABxC34////wAAYAAAEAAPgAAAAAAAAAAP
        m/wAf//wAAAAADgAf/4AHAAAAAAAH8338AP//gAAAAAMBD///8DAAAgDwACfw3/gP//gAAA4AMH///////wAAf////79n4H/+AAAP/gB////
        //////8P//////h+H/gAAAf/7///////////M///////n8D8A+AB+/f///////////AP/////4g8D4AAAH9/////////////Af/////gHgA4
        AAAP5///////////P4AHgP///gH0AAAAAH4//////////2MAADQB///8H+AAAAGCx/////////8A8AAIAA////v/gAAAPDr/////////wA4A
        AAAAf///v/wAAAbv///////////AwAAAAAP/////wAAAH////////////AAAAAAAH////8YAAAD///////////9AAAAAAAD////8MAAAB///
        ////////9AAAAAAAD////+AAAAB//7////////5AAAAAAAD////gAAAAf5vwP///////jgAAAAAAD////gAAAAfi/////////+CAAAAAAAD/
        //+AAAAAfCLf//////+MCAAAAAAAB///8AAAAAOeRP///////mOAAAAAAAB///8AAAAAH/AA///////G8AAAAAAAAf//wAAAAAf/gB//////
        /hgAAAAAAAAP//wAAAAAf//////////gAAAAAAAAAP/owAAAAA/////f/////gAAAAAAAAAF/AQAAAAB///+/v/////AAAAAAAAAAC+AAAAA
        AD/////2/////gAAAAAAAAAAeAwAAAAD////f/D///8gAAAAAAAAAAfGGAAAAH////v/B/z/wAAAAAAAAAAAPMBwAAAD////v+A/h+gAAAAA
        AAAAAAH8AAAAAD////38A+B/AgAAAAAAAAAAAfAAAAAH////3wAcAfggAAAAAAAAAAAHAAAAAH////+AAcAfgwAAAAAAAAAAABD4AAAD////
        9wAMAXAYAAAAAAAAAAAA//AAAB/////gAOAQAYAAAAAAAAAAAAH/gAAA/////gACAIAYAAAAAAAAAAAAH/8AAAfH///AAAAsGAAAAAAAAAAA
        AAH/+AAAAB///AAAA8OAAAAAAAAAAAAAP/+AAAAD//8AAAAc+wAAAAAAAAAAAAf//gAAAD//4AAAAMeggAAAAAAAAAAAP//8AAAB//wAAAAG
        dg+AAAAAAAAAAAf///AAAA//wAAAACAQPkAAAAAAAAAAP///gAAA//wAAAABwAHwAAAAAAAAAAP///gAAA//wAAAAAAoDYAAAAAAAAAAH///
        AAAAf/wAAAAAAAAAAAAAAAAAAAH//+AAAA//4gAAAAABxAAAAAAAAAAAD//+AAAA//xgAAAAAPxgAAAAAAAAAAA//+AAAA//zgAAAAAf/gAA
        AAAAAAAAAf/8AAAA//DgAAAAA//wAAAAAAAAAAAf/8AAAAf/DAAAAAD//4CAAAAAAAAAAf/4AAAAf/DAAAAAH//8AAAAAAAAAAAf/AAAAAf+
        DAAAAAH//8AAAAAAAAAAA//AAAAAf+AAAAAAH//+AAAAAAAAAAA//AAAAAP8AAAAAAH//+AAAAAAAAAAA/+AAAAAH4AAAAAAH//+AAAAAAAA
        AAA/8AAAAAHwAAAAAAD4f8AAAAAAAAAAA/4AAAAAAAAAAAAACAH8AAAAAAAAAAB/wAAAAAAAAAAAAAAAD4AEAAAAAAAAB/AAAAAAAAAAAAAA
        AABAAGAAAAAAAAB+AAAAAAAAAAAAAAAAAwAMAAAAAAAAB8AAAAAAAAAAAAAAAAAQAYAAAAAAAAB4AAAAAAAAAAAAAAAAAABwAAAAAAAAD4AA
        AAAAAAAAAAAAAAAAAAAAAAAAAAD4AAAAAAAAAACAAAAAAAAAAAAAAAAADwAAAAAAAAAAAAAAAAAAAAAAAAAAAABwAAAAAAAAAAAAAAAAAAAA
        AAAAAAAAA4AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
        AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACAAAAAAAAAAAAAAAAAAAAAAAAAAAAAMAAAAAAAAA/AB/////gAAAAAAAA
        AAAsAAAAAAADv/+H//////gAAAAAAAAAB+AAAAPf////8////////gAAAAAAPeB/AAAD///////////////gAABf/////8AAAH//////////
        ////+AAB///////AAAH///////////////8AAM//////8ABw////////////////+AAAf///////Hj////////////////4AAAf/////////
        /////////////////A//////////////////////////////////////////////////////////////////////////////////////////
        """

    private static let maskBits: [UInt8] = {
        guard let data = Data(base64Encoded: maskBase64, options: .ignoreUnknownCharacters) else { return [] }
        return [UInt8](data)
    }()

    /// 格子里是陆地就 1、海面 0；按经纬度做双线性插值，海岸线才不是锯齿
    private static func landFactor(lat: Double, lon: Double) -> Double {
        let bits = maskBits
        guard !bits.isEmpty else { return 0 }
        var fx = (lon + 180) / 2 - 0.5
        let fy = max(0, min(Double(maskH - 1), (90 - lat) / 2 - 0.5))
        if fx < 0 { fx += Double(maskW) }
        if fx >= Double(maskW) { fx -= Double(maskW) }
        let x0 = Int(fx)
        let x1 = (x0 + 1) % maskW
        let y0 = Int(fy)
        let y1 = min(maskH - 1, y0 + 1)
        let tx = fx - Double(x0)
        let ty = fy - Double(y0)
        let a0 = bit(x0, y0), a1 = bit(x1, y0)
        let b0 = bit(x0, y1), b1 = bit(x1, y1)
        let top = a0 * (1 - tx) + a1 * tx
        let bottom = b0 * (1 - tx) + b1 * tx
        return top * (1 - ty) + bottom * ty
    }

    private static func bit(_ x: Int, _ y: Int) -> Double {
        let i = y * maskW + x
        let byte = maskBits[i >> 3]
        let shift = UInt8(7 - (i & 7))
        return (byte >> shift) & 1 == 1 ? 1 : 0
    }
}
