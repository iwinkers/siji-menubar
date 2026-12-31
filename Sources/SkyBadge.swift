import AppKit

/// 通知横幅右侧的那张小图：直接用菜单栏里真实绘制的太阳 / 月相，
/// 放进一枚深色圆角小片里（浅色横幅上也看得清），右下角标一个升 / 落箭头。
///
/// 说明：macOS 横幅最左边那个位置画的是 App 图标，系统不允许按条换，
/// 所以「通知前面的图标」只能落在附件缩略图这一格。
enum SkyBadge {
    enum Kind: String, CaseIterable {
        case sunrise, sunset, moonrise, moonset

        var title: String {
            switch self {
            case .sunrise: return "日出"
            case .sunset: return "日落"
            case .moonrise: return "月出"
            case .moonset: return "月落"
            }
        }

        static func of(title: String) -> Kind? {
            Kind.allCases.first { title.hasSuffix($0.title) }
        }
    }

    /// 渲染尺寸（点），导出时按 3 倍像素写 PNG
    private static let side: CGFloat = 44

    // MARK: - 对外

    /// 生成（必要时）并返回这条通知的缩略图文件，附件靠它显示
    static func pngURL(_ kind: Kind, at date: Date) -> URL? {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SijiNotify", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = "\(kind.rawValue)-\(Int(date.timeIntervalSince1970)).png"
        let url = dir.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: url.path) { return url }
        guard let data = png(kind, at: date) else { return nil }
        do {
            try data.write(to: url)
            return url
        } catch {
            return nil
        }
    }

    /// `--render-sky-badges <dir>` 自检用：把四种图各出一张，浅底深底对照看着挑
    static func renderSheet(to dir: String) -> [String] {
        var made: [String] = []
        let now = Date()
        for kind in Kind.allCases {
            guard let data = png(kind, at: now) else { continue }
            let path = (dir as NSString).appendingPathComponent("\(kind.rawValue).png")
            try? data.write(to: URL(fileURLWithPath: path))
            made.append(path)
        }
        return made
    }

    // MARK: - 画

    private static func png(_ kind: Kind, at date: Date) -> Data? {
        let scale: CGFloat = 3
        let pixels = Int((side * scale).rounded())
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                         isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = NSSize(width: side, height: side)
        guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx

        let full = CGRect(x: 0, y: 0, width: side, height: side)
        // 深色圆角小片：月相是白纹理、地球是彩色的，压在浅色横幅上才立得住
        let tile = NSBezierPath(roundedRect: full.insetBy(dx: 1, dy: 1),
                                xRadius: side * 0.24, yRadius: side * 0.24)
        tile.addClip()
        NSGradient(starting: NSColor(srgbRed: 0.13, green: 0.14, blue: 0.17, alpha: 1),
                   ending: NSColor(srgbRed: 0.05, green: 0.06, blue: 0.08, alpha: 1))?
            .draw(in: full, angle: -90)

        // 主体图标
        let inset = side * 0.15
        let art = full.insetBy(dx: inset, dy: inset)
        switch kind {
        case .sunrise, .sunset:
            // 1.7.66：日出日落改用太阳圆盘（和地球、月相同一规格的星球图标），不再借地球
            SunGlyph.image(size: art.width)
                .draw(in: art, from: .zero, operation: .sourceOver, fraction: 1)
        case .moonrise, .moonset:
            let phase = Sky.moonPhase(at: date)
            MoonGlyph.image(angle: phase.angle, size: art.width, lit: .white,
                            phaseName: phase.name, tilt: Sky.brightLimbAngle(at: date))
                .draw(in: art, from: .zero, operation: .sourceOver, fraction: 1)
        }

        NSGraphicsContext.restoreGraphicsState()
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx

        // 右下角箭头：日出 / 月出向上，日落 / 月落向下
        let up = (kind == .sunrise || kind == .moonrise)
        drawArrow(up: up, in: full)

        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }

    private static func drawArrow(up: Bool, in full: CGRect) {
        let r = full.width * 0.21
        let c = CGPoint(x: full.maxX - r - full.width * 0.07, y: full.minY + r + full.height * 0.07)
        let badge = NSBezierPath(ovalIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
        NSColor(srgbRed: 0.16, green: 0.17, blue: 0.20, alpha: 1).setFill()
        badge.fill()
        NSColor(white: 1, alpha: 0.16).setStroke()
        badge.lineWidth = full.width * 0.02
        badge.stroke()

        let len = r * 0.86
        NSColor(white: 1, alpha: 0.95).setStroke()
        let shaft = NSBezierPath()
        shaft.lineWidth = full.width * 0.055
        shaft.lineCapStyle = .round
        shaft.move(to: CGPoint(x: c.x, y: c.y - len * 0.62))
        shaft.line(to: CGPoint(x: c.x, y: c.y + len * 0.62))
        shaft.stroke()

        let head = NSBezierPath()
        head.lineWidth = full.width * 0.055
        head.lineCapStyle = .round
        head.lineJoinStyle = .round
        let wingY = c.y + (up ? len * 0.02 : -len * 0.02)
        let tipY = c.y + (up ? len * 0.62 : -len * 0.62)
        head.move(to: CGPoint(x: c.x - len * 0.42, y: wingY))
        head.line(to: CGPoint(x: c.x, y: tipY))
        head.line(to: CGPoint(x: c.x + len * 0.42, y: wingY))
        head.stroke()
    }
}
