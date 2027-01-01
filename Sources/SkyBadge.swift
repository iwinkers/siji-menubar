import AppKit

/// 通知横幅右侧的那张小图：直接用菜单栏里真实绘制的太阳高度曲线 / 月相，
/// 透明背景，图形直接落在横幅底色上。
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

    /// 清掉当前排程用不到的旧缩略图，附件缓存只留这批事件对应的 png
    static func prune(keepNames: Set<String>) {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SijiNotify", isDirectory: true)
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return }
        for name in files where name.hasSuffix(".png") && !keepNames.contains(name) {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(name))
        }
    }

    /// `--render-sky-badges <dir>` 自检用：把四种图各出一张，浅底深底对照看着挑
    static func renderSheet(to dir: String) -> [String] {
        var made: [String] = []
        let now = Date()
        let sun = Sky.sunTimes(on: now, calendar: .current)
        let moon = Sky.moonTimes(on: now, calendar: .current)
        for kind in Kind.allCases {
            let at: Date
            switch kind {
            case .sunrise: at = sun.rise ?? now
            case .sunset: at = sun.set ?? now
            case .moonrise: at = moon.rise ?? now
            case .moonset: at = moon.set ?? now
            }
            guard let data = png(kind, at: at) else { continue }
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
        // 背景透明：图形直接画在横幅底色上，和菜单栏图标一致，不垫圆角底片

        // 主体图标
        let inset = side * 0.15
        let art = full.insetBy(dx: inset, dy: inset)
        switch kind {
        case .sunrise, .sunset:
            // 1.7.67：日出日落改用菜单栏那条太阳高度曲线（日出时光点贴左侧地平线、日落时贴右侧），
            // 和菜单栏看到的是同一张图，不再用太阳圆盘
            let sun = Sky.sunTimes(on: date, calendar: .current)
            // 光点钉在事件那一刻：日出贴左侧地平线、日落贴右侧，一眼分得出是哪个
            let dayStart = Calendar.current.startOfDay(for: date)
            let pin = CGFloat(date.timeIntervalSince(dayStart) / (24 * 3600))
            // 与菜单栏同款扁长比例（菜单栏 32×14）：在方片里垂直居中放一条扁长条，避免被拉成高拱
            let arcW = art.width
            let arcH = arcW * 14.0 / 32.0
            let arc = CGRect(x: art.minX, y: art.midY - arcH / 2, width: arcW, height: arcH)
            SunArc.image(width: arc.width, height: arc.height,
                         sunrise: sun.rise, sunset: sun.set, now: date,
                         lit: NSColor(srgbRed: 0.98, green: 0.74, blue: 0.32, alpha: 1),
                         pin: pin, dot: arc.width * 1.6 / 32.0)
                .draw(in: arc, from: .zero, operation: .sourceOver, fraction: 1)
        case .moonrise, .moonset:
            let phase = Sky.moonPhase(at: date)
            MoonGlyph.image(angle: phase.angle, size: art.width, lit: .white,
                            phaseName: phase.name, tilt: Sky.brightLimbAngle(at: date))
                .draw(in: art, from: .zero, operation: .sourceOver, fraction: 1)
        }

        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }
}
