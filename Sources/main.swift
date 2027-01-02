import AppKit
import EventKit
import SwiftUI
import WidgetKit
import Combine

/// 验收渲染用：强制某个 appearance 的容器，SwiftUI 的颜色解析走 effectiveAppearance，
/// 直接在 NSApp 上设外观对离屏缓存绘制不生效
final class AppearBox: NSView {
    var forced: NSAppearance?
    override var effectiveAppearance: NSAppearance { forced ?? super.effectiveAppearance }
}


@MainActor

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private var cachedSunKey = ""
    private var menuTicker: Timer?
    private var cachedSymbolName: String?
    private var cachedSymbolSize: Double?
    /// 地球小图标按整点缓存，晨昏线一小时才挪一格
    private var cachedEarthKey: String?
    /// 自动更新已换好新版，等面板收起再重启，别读到一半被打断
    private var pendingRelaunch = false
    /// 自检用：留着刚弹出的那份菜单，方便截图核对
    private var shownMenu: NSMenu?
    /// 右键面板（跟左键面板同一种 NSPopover 呈现）
    private var contextPopover: NSPopover?
    /// 液态玻璃滑杆右侧的百分比文字
    private weak var glassPercentLabel: NSTextField?
    private var wordObservers = Set<AnyCancellable>()
    let model = AppModel()
    let words = WordsModel()

    override init() {
        super.init()
        wireWords()
    }

    /// 菜单栏「四级单词 / 每日成语」两种显示样式：文案跟着单词模型走
    private func wireWords() {
        model.wordTitleProvider = { [weak self] in self?.words.currentWord.w ?? "" }
        model.idiomTitleProvider = { [weak self] in self?.words.idiom?.w ?? "" }
        words.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                // 别在 SwiftUI/AttributeGraph 的更新里改状态栏，推到下一轮 runloop
                DispatchQueue.main.async { self?.refreshMenuBar() }
            }
            .store(in: &wordObservers)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 开机自启自愈：plist 在但被系统停用的，启动时自动修好
        if !CommandLine.arguments.contains(where: { $0.hasPrefix("--") }) {
            LaunchAtLogin.repairIfNeeded()
        }
        // 单实例：开机自启或手动重复打开时，launchd 可能再拉一份，这里让后来的直接退出。
        // 刚更新完那一秒，旧实例还在退出路上，先等一下再判定，别把刚拉起来的新实例也退掉。
        if let bundleID = Bundle.main.bundleIdentifier {
            let me = ProcessInfo.processInfo.processIdentifier
            func otherInstance() -> NSRunningApplication? {
                NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                    .first { $0.processIdentifier != me }
            }
            var waited = 0
            while let other = otherInstance(), waited < 15 {
                if waited == 14 {
                    other.activate(options: [])
                    NSApp.terminate(nil)
                    return
                }
                RunLoop.current.run(until: Date().addingTimeInterval(0.1))
                waited += 1
            }
        }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        // 记一个名字，⌘ 拖拽后的位置才会被系统记住；没有名字时拖完会弹回原位
        statusItem.autosaveName = "SijiMenuBar"
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(handleClick)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.imagePosition = .imageLeading
        }
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self

        model.onStateChange = { [weak self] in self?.refreshMenuBar() }
        model.onUpdateInstalled = { [weak self] in self?.finishAutoUpdate() }
        refreshMenuBar()
        // App 图标交给束内 Assets.car（浅色/深色两套），不要在运行时覆盖 applicationIconImage：
        // 覆盖后程序坞/启动台会拿到一张没有系统圆角遮罩的原图，深浅切换还会不同步。
        appearanceObservation = NSApp.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.refreshMenuBar() }
        }

        // 不再每 30 秒空转：只在下一次「菜单栏文字真会变」的时刻醒一次
        scheduleMenuBarRefresh()

        // 位置：日出日落、月出月落都按当地算，定位结果一变就重算一次
        placeCancellable = Place.shared.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async {
                self?.model.now = Date()
                // 换地方了，日出日落 / 月出月落的通知也跟着重排
                SkyNotify.shared.resync()
            }
        }
        Place.shared.start()

        // 开机/更新后重启：开关还开着就把未来几天的提醒重排一遍（首次还没授权时顺手问一次）。
        // 自检（--render-* / --widget-check / --notify-* 等）不碰通知中心：
        // 那些是从 /tmp 构建目录里的另一份二进制起来的，动一下授权就可能把系统里已授权的那份顶掉。
        if !CommandLine.arguments.contains(where: { $0.hasPrefix("--") }) {
            SkyNotify.shared.requestIfEnabled()
        }

        // 夜里跨天：到第二天重新排，别让队列只排到启动那天
        daySink = Timer.publish(every: 3600, on: .main, in: .common).autoconnect()
            .sink { _ in SkyNotify.shared.resync() }

        // 启动就把线上版本悄悄探好，之后点「检查更新」是秒回
        model.warmCheckForUpdates()

        // 睡眠期间定时器不走，唤醒后立刻补一次，别让菜单栏停在旧文字上
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.model.resync()
                self.refreshMenuBar()
                self.scheduleMenuBarRefresh()
                self.model.autoUpdateTick()
            }
        }

        model.startAutoUpdateLoop()

        // 单词：启动后台静默同步一次（当天没同步过才动）
        words.syncIfNeededAtLaunch()

        // 单词模型订阅已在 init 的 wireWords() 挂好，这里不要重复再挂一次

        // 每次启动写一份最新的两周快照给小组件。
        // 自检（--render-* / --widget-check / --notify-* 等）不碰日历：
        // 那些是从 /tmp 构建目录起来的另一份二进制，一读日历 TCC 就把它当成另一个副本重新问授权。
        if !CommandLine.arguments.contains(where: { $0.hasPrefix("--") }) {
            CalendarBridge.shared.start()
        }

        if CommandLine.arguments.contains("--demo-menu") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                self?.showContextMenu()
            }
        }

        if CommandLine.arguments.contains("--demo-context") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                self?.showContextPopover()
            }
        }

        // 只给验收用：把左键面板离屏渲染成 PNG，渲完就退出（锁屏时也能看真实排版）
        if let idx = CommandLine.arguments.firstIndex(of: "--render-panel"),
           CommandLine.arguments.count > idx + 1 {
            let path = CommandLine.arguments[idx + 1]
            let light = CommandLine.arguments.contains("--light")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
                guard let self else { return }
                let scheme: ColorScheme = light ? .light : .dark
                let host = NSHostingView(rootView:
                    PanelView(model: self.model).environment(\.colorScheme, scheme))
                let size = host.fittingSize
                let box = AppearBox(frame: NSRect(origin: .zero, size: size))
                box.forced = NSAppearance(named: light ? .aqua : .darkAqua)
                host.frame = NSRect(origin: .zero, size: size)
                box.addSubview(host)
                box.layoutSubtreeIfNeeded()
                host.layoutSubtreeIfNeeded()
                if let rep = box.bitmapImageRepForCachingDisplay(in: box.bounds) {
                    box.cacheDisplay(in: box.bounds, to: rep)
                    if let data = rep.representation(using: .png, properties: [:]) {
                        try? data.write(to: URL(fileURLWithPath: path))
                        print("panel \(Int(size.width))x\(Int(size.height)) -> \(path)")
                    }
                }
                exit(0)
            }
        }

        // 只给验收用：把潮汐图离屏渲染成 PNG（--at <epoch> 指定当天，--light 浅色）
        if let idx = CommandLine.arguments.firstIndex(of: "--render-tide"),
           CommandLine.arguments.count > idx + 1 {
            let path = CommandLine.arguments[idx + 1]
            let light = CommandLine.arguments.contains("--light")
            var fixed: Date? = nil
            if let i = CommandLine.arguments.firstIndex(of: "--at"),
               CommandLine.arguments.count > i + 1,
               let v = Double(CommandLine.arguments[i + 1]) {
                fixed = Date(timeIntervalSince1970: v)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
                guard let self else { return }
                let host = NSHostingView(rootView: TidePanelView(model: self.model, fixedNow: fixed)
                    .environment(\.colorScheme, light ? .light : .dark))
                let size = host.fittingSize
                let box = AppearBox(frame: NSRect(origin: .zero, size: size))
                box.forced = NSAppearance(named: light ? .aqua : .darkAqua)
                host.frame = NSRect(origin: .zero, size: size)
                box.addSubview(host)
                box.layoutSubtreeIfNeeded()
                host.layoutSubtreeIfNeeded()
                if let rep = box.bitmapImageRepForCachingDisplay(in: box.bounds) {
                    box.cacheDisplay(in: box.bounds, to: rep)
                    if let data = rep.representation(using: .png, properties: [:]) {
                        try? data.write(to: URL(fileURLWithPath: path))
                        let f = DateFormatter(); f.dateFormat = "MM-dd HH:mm"
                        print("tide \(f.string(from: fixed ?? self.model.now)) \(Int(size.width))x\(Int(size.height)) -> \(path)")
                    }
                }
                exit(0)
            }
        }

        // 只给验收用：把菜单栏那颗地球单独离屏渲染成 PNG（可指定时刻与尺寸）
        if let idx = CommandLine.arguments.firstIndex(of: "--render-earth"),
           CommandLine.arguments.count > idx + 1 {
            let path = CommandLine.arguments[idx + 1]
            var size: CGFloat = 64
            var when = Date()
            let args = CommandLine.arguments
            if let i = args.firstIndex(of: "--size"), args.count > i + 1, let v = Double(args[i + 1]) { size = v }
            if let i = args.firstIndex(of: "--at"), args.count > i + 1, let v = Double(args[i + 1]) {
                when = Date(timeIntervalSince1970: v)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                guard self != nil else { return }
                let side = Int((size * 3).rounded())
                guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
                                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                                 isPlanar: false, colorSpaceName: .deviceRGB,
                                                 bytesPerRow: 0, bitsPerPixel: 0) else { exit(1) }
                rep.size = NSSize(width: size, height: size)
                if let g = NSGraphicsContext(bitmapImageRep: rep) {
                    NSGraphicsContext.saveGraphicsState()
                    NSGraphicsContext.current = g
                    let lightBg = CommandLine.arguments.contains("--light")
                    (lightBg ? NSColor(srgbRed: 0.95, green: 0.95, blue: 0.95, alpha: 1)
                             : NSColor(srgbRed: 0.16, green: 0.16, blue: 0.17, alpha: 1)).setFill()
                    NSRect(x: 0, y: 0, width: size, height: size).fill()
                    EarthGlyph.image(size: size, now: when).draw(in: NSRect(x: 0, y: 0, width: size, height: size))
                    NSGraphicsContext.restoreGraphicsState()
                }
                if let data = rep.representation(using: .png, properties: [:]) {
                    try? data.write(to: URL(fileURLWithPath: path))
                    let f = DateFormatter(); f.dateFormat = "MM-dd HH:mm"
                    let ss = Sky.subsolarPoint(at: when)
                    print(String(format: "earth %@ %.0fpt 直射 %.1f/%.1f -> %@", f.string(from: when), size, ss.lat, ss.lon, path))
                }
                exit(0)
            }
        }

        // 只给验收用：把整条菜单栏标题按真实字号渲染成 PNG，叠在菜单栏底色上看排版
        if let idx = CommandLine.arguments.firstIndex(of: "--render-bar"),
           CommandLine.arguments.count > idx + 1 {
            let path = CommandLine.arguments[idx + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                guard let self else { return }
                self.model.now = Date()
                let font = NSFont.menuBarFont(ofSize: self.model.menuBarFontSize)
                let title = self.menuBarAttributedTitle(font: font)
                let scale: CGFloat = 2
                let pad: CGFloat = 8
                let h: CGFloat = 22
                let w = ceil(title.size().width) + pad * 2
                let side = NSSize(width: w * scale, height: h * scale)
                guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(side.width),
                                                 pixelsHigh: Int(side.height), bitsPerSample: 8,
                                                 samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { exit(1) }
                rep.size = NSSize(width: w, height: h)
                if let g = NSGraphicsContext(bitmapImageRep: rep) {
                    NSGraphicsContext.saveGraphicsState()
                    NSGraphicsContext.current = g
                    NSColor(srgbRed: 0.13, green: 0.13, blue: 0.14, alpha: 1).setFill()
                    NSRect(x: 0, y: 0, width: w, height: h).fill()
                    let box = title.boundingRect(with: NSSize(width: w, height: h),
                                                 options: [.usesLineFragmentOrigin, .usesFontLeading])
                    title.draw(at: NSPoint(x: pad, y: (h - box.height) / 2 + 1))
                    NSGraphicsContext.restoreGraphicsState()
                }
                if let data = rep.representation(using: .png, properties: [:]) {
                    try? data.write(to: URL(fileURLWithPath: path))
                    print("bar \(Int(w))x\(Int(h)) -> \(path)")
                }
                exit(0)
            }
        }

        if CommandLine.arguments.contains("--demo") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                self?.togglePopover()
            }
        }
    }

    /// 下一次菜单栏需要重画的时间点：节气名/图标只在交节时变，
    /// 倒计时则按当前显示单位（天/小时/分）各自的进位点对齐。
    private func nextMenuBarInterval() -> TimeInterval {
        let reference = Date()
        model.now = reference
        guard let snap = model.snapshot else { return 3600 }
        let remain = snap.next.date.timeIntervalSince(reference)
        // 节气要等交节，单词和成语要等跨 0 点，取更早的那个
        let cal = Calendar.current
        let tomorrow = cal.startOfDay(for: reference.addingTimeInterval(86_400))
        let midnight = max(1, tomorrow.timeIntervalSince(reference) + 0.5)
        // 太阳光点、昼夜地球都按整点推进：下一个整点就醒一次（时辰只在奇数整点变，多醒的那次不碍事）
        let hour = cal.component(.hour, from: reference)
        let hourBoundary = cal.startOfDay(for: reference).addingTimeInterval(TimeInterval(hour + 1) * 3600)
        let toHour = max(1, hourBoundary.timeIntervalSince(reference) + 0.5)
        return min(midnight, max(1, remain + 0.5), toHour)
    }

    private func scheduleMenuBarRefresh() {
        menuTicker?.invalidate()
        let interval = nextMenuBarInterval()
        let t = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.refreshMenuBar()
                self.scheduleMenuBarRefresh()
            }
        }
        t.tolerance = min(5, max(0.5, interval * 0.02))
        RunLoop.main.add(t, forMode: .common)
        menuTicker = t
    }

    // 面板关掉就彻底停掉节拍：不靠 SwiftUI 的 onDisappear 兜底，
    // 避免面板已经收起、定时器还在后台一秒一跳
    func popoverWillShow(_ notification: Notification) {
        model.startTicking()
    }

    func popoverDidClose(_ notification: Notification) {
        model.stopTicking()
        if pendingRelaunch {
            pendingRelaunch = false
            model.relaunch()
        }
    }

    private func refreshMenuBar() {
        guard let button = statusItem.button else { return }
        model.now = Date()
        let snap = model.snapshot
        // 图标按「节气 → 季节符号 + 尺寸」缓存，没换季节就不重新生成位图
        let symbolName = snap?.current.info.season.symbol ?? "circle.dashed"
        if symbolName != cachedSymbolName || model.menuBarIconSize != cachedSymbolSize {
            let config = NSImage.SymbolConfiguration(pointSize: model.menuBarIconSize, weight: .regular)
            let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "节气")?
                .withSymbolConfiguration(config)
            image?.isTemplate = true
            button.image = image
            cachedSymbolName = symbolName
            cachedSymbolSize = model.menuBarIconSize
        }
        // 文字没变就别碰状态栏，避免无谓的重新排版
        let font = NSFont.menuBarFont(ofSize: model.menuBarFontSize)
        if button.font?.pointSize != font.pointSize { button.font = font }
        let title = model.menuBarTitle()
        let sky = model.sky
        let sunKey = SunArc.stamp(now: model.now, sunrise: sky.sunrise, sunset: sky.sunset)
        let earthKey = EarthGlyph.stamp(now: model.now)
        if button.title != title || sunKey != cachedSunKey || earthKey != cachedEarthKey {
            button.attributedTitle = menuBarAttributedTitle(font: font)
            cachedSunKey = sunKey
            cachedEarthKey = earthKey
        }
        let word = words.currentWord
        let tip = "\(word.w)  \(word.us)\n\(word.m)\n\(sunTip())"
        if button.toolTip != tip { button.toolTip = tip }
    }

    /// 鼠标悬停提示里那行太阳数据
    private func sunTip() -> String {
        let sky = model.sky
        let alt = Sky.sunAltitude(at: model.now)
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm"
        let rise = sky.sunrise.map { fmt.string(from: $0) } ?? "--:--"
        let set = sky.sunset.map { fmt.string(from: $0) } ?? "--:--"
        let ss = Sky.subsolarPoint(at: model.now)
        let ns = ss.lat >= 0 ? "北纬" : "南纬"
        let ew = ss.lon >= 0 ? "东经" : "西经"
        let pole = String(format: "太阳直射点 %.1f°%@ %.1f°%@", abs(ss.lat), ns, abs(ss.lon), ew)
        return String(format: "太阳高度 %.1f° · 日出 %@ · 日落 %@\n%@", alt, rise, set, pole)
    }

    /// 十二时辰（规则见 Shichen）
    static func chineseHour(at date: Date) -> String { Shichen.name(at: date) }

    /// 菜单栏标题：节气 ·（实时月相图标）月相 · 单词 · 成语
    private func menuBarAttributedTitle(font: NSFont) -> NSAttributedString {
        let parts = model.menuBarParts()
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.labelColor]
        let out = NSMutableAttributedString()
        func append(_ text: String) {
            if out.length > 0 { out.append(NSAttributedString(string: " · ", attributes: attrs)) }
            out.append(NSAttributedString(string: text, attributes: attrs))
        }
        if let term = parts.term { append(term) }
        if model.sky.sunrise != nil || model.sky.sunset != nil {
            if out.length > 0 { out.append(NSAttributedString(string: " · ", attributes: attrs)) }
            let arcW: CGFloat = 32, arcH: CGFloat = 14
            let arc = SunArc.image(width: arcW, height: arcH, sunrise: model.sky.sunrise,
                                   sunset: model.sky.sunset, now: model.now,
                                   lit: NSColor.labelColor)
            let attachment = NSTextAttachment()
            attachment.image = arc
            attachment.bounds = CGRect(x: 0, y: font.descender + 1.2, width: arcW, height: arcH)
            out.append(NSAttributedString(attachment: attachment))
            // 昼夜地球夹在日轨和时辰之间：这一串读下来就是「太阳在哪、地球哪半亮、现在什么时辰」
            let globeSide = max(13, font.pointSize + 1.5)
            let earth = NSTextAttachment()
            earth.image = EarthGlyph.image(size: globeSide, now: model.now)
            earth.bounds = CGRect(x: 0, y: font.descender + 0.5, width: globeSide, height: globeSide)
            out.append(NSAttributedString(string: " ", attributes: attrs))
            out.append(NSAttributedString(attachment: earth))
            // 时辰贴在刻球后面，整组收尾
            out.append(NSAttributedString(string: " " + Self.chineseHour(at: model.now), attributes: attrs))
        }
        if let phase = parts.phase {
            if out.length > 0 { out.append(NSAttributedString(string: " · ", attributes: attrs)) }
            let side = max(12.5, font.pointSize + 1.5)
            let glyph = MoonGlyph.image(angle: parts.phaseAngle, size: side, lit: NSColor.labelColor,
                                       phaseName: phase, tilt: model.sky.brightLimb)
            let attachment = NSTextAttachment()
            attachment.image = glyph
            attachment.bounds = CGRect(x: 0, y: font.descender + 0.5, width: side, height: side)
            out.append(NSAttributedString(attachment: attachment))
            out.append(NSAttributedString(string: " " + phase, attributes: attrs))
        }
        if let word = parts.word { append(word) }
        if let idiom = parts.idiom { append(idiom) }
        return out
    }

    @objc private func handleClick() {
        if let event = NSApp.currentEvent, event.type == .rightMouseUp {
            showContextPopover()
            return
        }
        togglePopover()
    }

    /// 自检用：把面板直接打开
    func debugShowPopover() {
        if !popover.isShown { togglePopover() }
    }

    private func togglePopover() {
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        guard let button = statusItem.button else { return }
        let host = NSHostingController(rootView: RootPanelView(model: model, words: words))
        if #available(macOS 13.0, *) { host.sizingOptions = [.preferredContentSize] }
        popover.contentViewController = host
        model.now = Date()
        model.selectedIndex = nil
        if !popover.isShown { model.warmCheckForUpdates() }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// 右键面板：和左键面板一样是 NSPopover（同样的下落缩放动画），内容换成原来右键菜单那几项，
    /// 宽度固定 180pt，跟菜单版面板同宽
    private func showContextPopover() {
        if contextPopover?.isShown == true {
            contextPopover?.performClose(nil)
            return
        }
        guard let button = statusItem.button else { return }
        let host = NSHostingController(rootView: ContextPanelView(
            app: self, model: model, words: words,
            dismiss: { [weak self] in self?.contextPopover?.performClose(nil) }))
        if #available(macOS 13.0, *) { host.sizingOptions = [.preferredContentSize] }
        let panel = NSPopover()
        panel.behavior = .transient
        panel.animates = true
        panel.contentViewController = host
        contextPopover = panel
        panel.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func showContextMenu() {
        let menu = buildContextMenu()
        shownMenu = menu
        guard let button = statusItem.button else { return }
        // 不走 statusItem.menu：macOS 26 会把状态项菜单撑到与按钮同宽（标题串 346pt，面板就跟着 347pt），
        // 改成从按钮下方弹出，菜单宽度只由内容决定，右边缘与按钮对齐
        statusItem.menu = nil
        let width = menu.size.width + 16   // 系统会给菜单右侧补一段箭头/边距
        let x = max(0, button.bounds.width - width)
        menu.popUp(positioning: nil, at: NSPoint(x: x, y: -6), in: button)
    }

    /// 自检：菜单栏上现在到底是什么样子
    // 浅色/深色两套 App 图标：随系统外观切换运行时图标（Dock、检查更新弹窗都用它）
    private var appearanceObservation: NSKeyValueObservation?
    private var placeCancellable: AnyCancellable?
    /// 每小时醒一次，跨天后把日出日落通知重排
    private var daySink: AnyCancellable?

    /// 当前系统外观对应的 App 图标（深色模式用深灰底那版）；只用于弹窗图标，不覆盖 applicationIconImage
    func appearanceIcon() -> NSImage? {
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            || UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
        let name = dark ? "icon-dark" : "icon-light"
        if let url = Bundle.main.url(forResource: name, withExtension: "png"),
           let image = NSImage(contentsOf: url) { return image }
        return NSApp.applicationIconImage
    }

    func dumpBar() {
        let button = statusItem.button
        print("status-title: 「\(button?.title ?? "")」 width=\(Int(button?.frame.width ?? 0)) visible=\(statusItem.isVisible) hasImage=\(button?.image != nil)")
    }

    /// 右键菜单的完整结构（拆出来便于 --dump-menu 自检）
    func buildContextMenu() -> NSMenu {
        let menu = NSMenu()
        // 单词：换一个 / 同步今日（需要登录时弹窗口）
        let wordsItem = NSMenuItem(title: "今日单词", action: nil, keyEquivalent: "")
        let wordsMenu = NSMenu()
        let current = NSMenuItem(title: "当前：\(words.currentWord.w)", action: nil, keyEquivalent: "")
        current.isEnabled = false
        wordsMenu.addItem(current)
        let nextWord = NSMenuItem(title: "换一个", action: #selector(nextWordTapped), keyEquivalent: "")
        nextWord.target = self
        wordsMenu.addItem(nextWord)
        let syncWord = NSMenuItem(title: "同步今日单词（登录）", action: #selector(syncWordsTapped), keyEquivalent: "")
        syncWord.target = self
        // 后台静默同步在跑时也要能点：点了会顶掉它、直接弹登录窗口
        syncWord.isEnabled = true
        wordsMenu.addItem(syncWord)
        let openSite = NSMenuItem(title: "在网站中打开", action: #selector(openWordsSite), keyEquivalent: "")
        openSite.target = self
        wordsMenu.addItem(openSite)
        wordsItem.submenu = wordsMenu
        menu.addItem(wordsItem)

        menu.addItem(.separator())

        // 每次打开菜单都读一次系统真实状态，避免显示的还是启动时的旧值
        let login = NSMenuItem(title: "开机自启", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        login.target = self
        login.state = LaunchAtLogin.isEnabled ? .on : .off
        menu.addItem(login)

        if !CalendarBridge.shared.hasAccess {
            let grant = NSMenuItem(title: "授权读取日历", action: #selector(requestCalendarAccess), keyEquivalent: "")
            grant.target = self
            menu.addItem(grant)
        }
        if !CalendarBridge.shared.hasRemindersAccess {
            let grantReminders = NSMenuItem(title: "授权读取提醒事项", action: #selector(requestRemindersAccess), keyEquivalent: "")
            grantReminders.target = self
            menu.addItem(grantReminders)
        }

        // 日出日落 / 月升月落的系统通知：各一行开关
        let sunNotify = NSMenuItem(title: "日出日落提醒", action: #selector(toggleSunNotify), keyEquivalent: "")
        sunNotify.target = self
        sunNotify.state = SkyNotify.shared.sunEnabled ? .on : .off
        menu.addItem(sunNotify)

        let moonNotify = NSMenuItem(title: "月升月落提醒", action: #selector(toggleMoonNotify), keyEquivalent: "")
        moonNotify.target = self
        moonNotify.state = SkyNotify.shared.moonEnabled ? .on : .off
        menu.addItem(moonNotify)

        // 节日当天上午 9 点弹一条，清单跟「节日」页同一份
        let festNotify = NSMenuItem(title: "节日当天提醒", action: #selector(toggleFestivalNotify), keyEquivalent: "")
        festNotify.target = self
        festNotify.state = SkyNotify.shared.festivalEnabled ? .on : .off
        menu.addItem(festNotify)

        // 只是静默授权时，给一行「要横幅」的入口（点了才会弹系统的授权框）
        if SkyNotify.shared.provisionalOnly {
            let up = NSMenuItem(title: "开启横幅提醒…", action: #selector(upgradeNotifyAlerts), keyEquivalent: "")
            up.target = self
            menu.addItem(up)
        }

        // 发版重新签名后系统会把通知授权退回「未询问」，这里给一行直达入口，不再每次启动弹框
        if SkyNotify.shared.needsPermission {
            let fix = NSMenuItem(title: "通知权限失效，去系统设置打开…",
                                 action: #selector(openNotificationSettings), keyEquivalent: "")
            fix.target = self
            menu.addItem(fix)
        }
        // 液态玻璃：菜单里放一根滑杆，0% = 纯系统毛玻璃，100% = 最磨砂
        let glassItem = NSMenuItem(title: "液态玻璃", action: nil, keyEquivalent: "")
        glassItem.view = makeGlassSliderView()
        menu.addItem(glassItem)

        let check = NSMenuItem(title: "检查更新", action: #selector(checkUpdates), keyEquivalent: "")
        check.target = self
        check.isEnabled = model.downloadingVersion == nil
        menu.addItem(check)

        // 正在下载时给一行随时能停的入口，面板里也有「取消」按钮
        if let downloading = model.downloadingVersion {
            let stop = NSMenuItem(title: "取消下载 \(downloading)", action: #selector(cancelDownload), keyEquivalent: "")
            stop.target = self
            menu.addItem(stop)
        }

        let auto = NSMenuItem(title: "自动更新", action: #selector(toggleAutoUpdate), keyEquivalent: "")
        auto.target = self
        auto.state = model.autoUpdate ? .on : .off
        menu.addItem(auto)

        // 版本号：只读一行，紧贴「退出」上方
        let version = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.0.13"
        let versionItem = NSMenuItem(title: "版本 \(version)", action: nil, keyEquivalent: "")
        versionItem.isEnabled = false
        menu.addItem(versionItem)

        let quit = NSMenuItem(title: "退出", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        return menu
    }

    @objc func nextWordTapped() {
        words.next()
    }

    @objc func syncWordsTapped() {
        words.sync(interactive: true)
    }

    @objc func openWordsSite() {
        words.openSite()
    }

    /// 切换桌面小组件背景：写文件（小组件进程读它）后立刻让系统重载时间线

    /// 自检：强制走一轮自动更新（检查 → 下载 → 安装），打印结果后退出
    func runAutoUpdateOnce() {
        model.autoUpdate = true
        model.checkForUpdates { [weak self] status, url in
            guard let self else { return }
            switch status {
            case .newer(let version):
                print("auto-update: newer \(version)")
                guard let url else {
                    print("auto-update: 该版本没有 dmg 附件")
                    exit(1)
                }
                self.model.installUpdate(from: url, version: version) { outcome in
                    print("auto-update: install \(outcome)")
                    exit(outcome == .installed ? 0 : 1)
                }
            case .upToDate:
                print("auto-update: 已是最新 \(self.model.currentVersion)")
                exit(0)
            case .failed:
                print("auto-update: 检查失败（网络）")
                exit(1)
            default:
                print("auto-update: idle")
                exit(1)
            }
        }
    }

    /// 自检：确认菜单里的滑杆能改到玻璃浓度并写进 UserDefaults
    func selftestGlass() {
        model.glassVeil = 0
        let menu = buildContextMenu()
        guard let item = menu.items.first(where: { $0.title == "液态玻璃" }),
              let container = item.view,
              let slider = container.subviews.compactMap({ $0 as? NSSlider }).first else {
            print("selftest-glass: 菜单里没找到滑杆")
            exit(1)
        }
        print("selftest-glass: slider min=\(slider.minValue) max=\(slider.maxValue) value=\(slider.doubleValue)")
        slider.doubleValue = 0.42
        slider.sendAction(slider.action, to: slider.target)
        let saved = UserDefaults.standard.double(forKey: "glassVeil")
        print("selftest-glass: model=\(String(format: "%.2f", model.glassVeil)) saved=\(String(format: "%.2f", saved))")
        let ok = abs(model.glassVeil - 0.42) < 0.001 && abs(saved - 0.42) < 0.001
        print("selftest-glass: \(ok ? "ok" : "failed")")
        exit(ok ? 0 : 1)
    }

    /// 自检：下载开始后主动取消，确认状态清干净、回调是 cancelled
    func selftestCancel(_ urlString: String, after seconds: Double) {
        guard let url = URL(string: urlString) else {
            print("selftest-cancel: url 无效")
            exit(1)
        }
        model.installUpdate(from: url, version: "9.9.9") { outcome in
            print("selftest-cancel: outcome=\(outcome) downloading=\(self.model.downloadingVersion ?? "nil")")
            exit(outcome == .cancelled ? 0 : 1)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            guard self.model.downloadingVersion != nil else {
                print("selftest-cancel: 还没进入下载态就结束了")
                exit(1)
            }
            print("selftest-cancel: 取消前 progress=\(String(format: "%.3f", self.model.downloadProgress))")
            self.model.cancelUpdate()
        }
    }

    /// 自检：把弹出的右键菜单整块渲染成 PNG，用来核对滑杆标题和菜单项文字有没有对齐
    func snapshotMenu(to path: String) {
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.showContextMenu()
        }
        let timer = Timer(timeInterval: 2.0, repeats: false) { [weak self] _ in
            guard let self else { exit(1) }
            guard let glass = (self.shownMenu ?? self.buildContextMenu()).items.first(where: { $0.title == "液态玻璃" }),
                  let view = glass.view else { print("no view"); exit(1) }
            // 走 superview 链找到菜单内容视图本身的同级根视图
            var root: NSView = view
            while let sup = root.superview { root = sup }
            print("root=\(type(of: root)) frame=\(root.frame) size=\(root.frame.size)")
            // item.view 在根视图里的位置
            let inRoot = view.convert(view.bounds, to: root)
            print("glassView inRoot=\(inRoot)")
            for sub in view.subviews {
                print("  sub \(type(of: sub)) frame=\(sub.frame) text=\((sub as? NSTextField)?.stringValue ?? "")")
            }
            self.dumpMenuSiblings(root: root)
            guard let rep = root.bitmapImageRepForCachingDisplay(in: root.bounds) else {
                print("no rep"); exit(1)
            }
            root.cacheDisplay(in: root.bounds, to: rep)
            if let data = rep.representation(using: .png, properties: [:]) {
                try? data.write(to: URL(fileURLWithPath: path))
                print("wrote \(path) px=\(rep.pixelsWide)x\(rep.pixelsHigh)")
            }
            exit(0)
        }
        RunLoop.main.add(timer, forMode: .eventTracking)
    }

    /// 打印菜单视图里的文字行，看看标准菜单项的标题落在哪
    private func dumpMenuSiblings(root: NSView) {
        func walk(_ v: NSView, _ depth: Int) {
            let pad = String(repeating: "  ", count: depth)
            print("\(pad)\(type(of: v)) frame=\(v.frame)")
            for sub in v.subviews { walk(sub, depth + 1) }
        }
        walk(root, 0)
    }

    /// 自检：把右键菜单的标题按层级打印出来
    func dumpContextMenu() {
        func walk(_ menu: NSMenu, indent: String) {
            for item in menu.items {
                let mark = item.state == .on ? "✓ " : "  "
                print(indent + (item.isSeparatorItem ? "----" : mark + item.title + (item.isEnabled ? "" : "（只读）")))
                if let sub = item.submenu { walk(sub, indent: indent + "    ") }
            }
        }
        walk(buildContextMenu(), indent: "")
    }

    private func stepItem(_ title: String, _ action: Selector, _ enabled: Bool) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.isEnabled = enabled
        return item
    }





    @objc func checkUpdates() {
        model.checkForUpdates(fresh: true) { [weak self] status, download in
            guard let self else { return }
            switch status {
            case .newer(let version):
                if self.model.autoUpdate, let download {
                    self.model.installUpdate(from: download, version: version) { outcome in
                        if outcome == .failed {
                            self.inform("自动更新失败，可稍后重试或手动下载安装包。")
                        }
                    }
                    return
                }
                if let download {
                    NSWorkspace.shared.open(download)
                    self.inform("发现新版 \(version)，已开始下载安装包，下载完成后打开 DMG 把 App 拖进「应用程序」即可。")
                } else {
                    NSWorkspace.shared.open(AppModel.repoURL)
                    self.inform("发现新版 \(version)，该版本还没有安装包附件，已在浏览器打开仓库页面。")
                }
            case .upToDate:
                if self.model.currentVersion != self.model.runningVersion {
                    self.offerRestart(installed: self.model.currentVersion, running: self.model.runningVersion)
                } else {
                    self.inform("当前 \(self.model.currentVersion) 已是最新版本。")
                }
            case .failed:
                self.inform("检查失败，请确认网络后重试。")
            default:
                break
            }
        }
    }

    @objc func cancelDownload() {
        model.cancelUpdate()
    }

    @objc func toggleAutoUpdate() {
        model.autoUpdate.toggle()
        if model.autoUpdate { model.startAutoUpdateLoop() } else { model.cancelAutoUpdateLoop() }
    }

    /// 新版已经换到「应用程序」：面板开着就等收起，否则立刻重启
    private func finishAutoUpdate() {
        if popover.isShown {
            pendingRelaunch = true
        } else {
            model.relaunch()
        }
    }

    @objc func toggleLaunchAtLogin() {
        // 以系统真实状态为准：现在没开就开，开着才关，避免"看着是勾、一点反而关掉"
        let turningOn = !LaunchAtLogin.isEnabled
        model.launchAtLogin = turningOn
        if turningOn {
            if LaunchAtLogin.isEnabled {
                inform("已开启开机自启，下次登录 macOS 时会自动启动「四季」。")
            } else {
                inform("没能开启开机自启。可以到「系统设置 › 通用 › 登录项与扩展」里查看「四季」是否被停用。")
            }
        } else {
            inform("已关闭开机自启。")
        }
    }

    @objc func openNotificationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc func toggleSunNotify() {
        toggleSkyNotify(.sun, name: "日出日落")
    }

    @objc func toggleMoonNotify() {
        toggleSkyNotify(.moon, name: "月升月落")
    }

    @objc func upgradeNotifyAlerts() {
        SkyNotify.shared.upgradeToAlerts { [weak self] granted in
            guard let self else { return }
            self.refreshMenuBar()
            if !granted {
                self.inform("没拿到横幅授权。可以到「系统设置 › 通知 › 四季」里打开允许通知后再点一次。")
            }
        }
    }

    @objc func toggleFestivalNotify() {
        let turningOn = !SkyNotify.shared.festivalEnabled
        SkyNotify.shared.enable(.festival) { [weak self] granted in
            guard let self else { return }
            if turningOn && !granted {
                self.inform("没拿到通知权限，节日提醒不会弹。可以到「系统设置 › 通知 › 四季」里打开允许通知后再点一次。")
            } else if turningOn {
                self.inform("已开启节日提醒，未来一年的节日都排在当天 9 点。")
            }
        }
    }

    private func toggleSkyNotify(_ kind: SkyNotify.Kind, name: String) {
        let turningOn = (kind == .sun ? !SkyNotify.shared.sunEnabled : !SkyNotify.shared.moonEnabled)
        SkyNotify.shared.enable(kind) { [weak self] granted in
            guard let self else { return }
            if turningOn && !granted {
                self.inform("没拿到通知权限，\(name)提醒不会弹。可以到「系统设置 › 通知 › 四季」里打开允许通知后再点一次。")
            } else if turningOn {
                self.inform("已开启\(name)提醒，接下来 7 天的时刻都已经排好。")
            }
        }
    }

    @objc func requestRemindersAccess() {
        CalendarBridge.shared.requestRemindersAccess { [weak self] granted in
            if !granted {
                self?.inform("没有拿到提醒事项权限。可以到「系统设置 › 隐私与安全性 › 提醒事项」里给「四季」打勾后再试。")
            } else {
                NotificationCenter.default.post(name: .sijiRemindersGranted, object: nil)
            }
        }
    }

    @objc func requestCalendarAccess() {
        CalendarBridge.shared.requestAccess { [weak self] granted in
            if !granted {
                self?.inform("没有拿到日历权限。可以到「系统设置 › 隐私与安全性 › 日历」里给「节气」打勾后再试。")
            }
        }
    }

    /// 菜单项里的滑杆视图：标题 + 百分比 + 一根连续滑杆
    /// 菜单里勾选栏占的宽度：标题从这儿开始才和其他菜单项的文字对齐
    private static let menuTextIndent: CGFloat = 29

    private func makeGlassSliderView() -> NSView {
        // 菜单宽度完全由这一行的视图撑开，所以别再给满宽：够放下标题、百分比和一根滑杆就行
        let width: CGFloat = 180
        let container = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 56))

        let title = NSTextField(labelWithString: "液态玻璃")
        title.font = NSFont.systemFont(ofSize: 13)
        title.textColor = .labelColor
        title.frame = NSRect(x: Self.menuTextIndent, y: 32, width: width - Self.menuTextIndent - 62 - 4, height: 18)
        container.addSubview(title)

        let percent = NSTextField(labelWithString: glassPercentText())
        // 字号跟菜单里的其它文字一致（13pt），只是数字用等宽避免百分比跳动
        percent.font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        percent.textColor = .secondaryLabelColor
        percent.alignment = .right
        percent.frame = NSRect(x: width - 62, y: 32, width: 48, height: 18)
        container.addSubview(percent)
        glassPercentLabel = percent

        let slider = NSSlider(value: model.glassVeil,
                              minValue: 0,
                              maxValue: GlassLevel.maxVeil,
                              target: self,
                              action: #selector(glassSliderChanged(_:)))
        slider.isContinuous = true
        slider.controlSize = .small
        slider.frame = NSRect(x: Self.menuTextIndent, y: 6, width: width - Self.menuTextIndent - 14, height: 22)
        container.addSubview(slider)
        return container
    }

    private func glassPercentText() -> String {
        String(format: "%.0f%%", model.glassVeil / GlassLevel.maxVeil * 100)
    }

    @objc private func glassSliderChanged(_ sender: NSSlider) {
        model.glassVeil = sender.doubleValue
        glassPercentLabel?.stringValue = glassPercentText()
    }

    /// 覆盖安装后进程还在跑旧代码：提示重启，而不是谎报「已是最新」
    private func offerRestart(installed: String, running: String) {
        let alert = NSAlert()
        if let icon = appearanceIcon() { alert.icon = icon }
        alert.messageText = "四季"
        alert.informativeText = "已安装 \(installed)，当前运行的还是 \(running)。重启后生效。"
        alert.addButton(withTitle: "立即重启")
        alert.addButton(withTitle: "稍后")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            let path = Bundle.main.bundlePath
            NSApp.terminate(nil)
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            p.arguments = ["-n", path]
            try? p.run()
        }
    }

    private func inform(_ text: String) {
        let alert = NSAlert()
        if let icon = appearanceIcon() { alert.icon = icon }
        alert.messageText = "四季"
        alert.informativeText = text
        alert.addButton(withTitle: "好")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    @objc func quit() {
        NSApp.terminate(nil)
    }
}

// MARK: - 预览渲染（开发自检用）

@MainActor
func renderPreview(to path: String) {
    for (index, appearanceName) in [NSAppearance.Name.aqua, .darkAqua].enumerated() {
        NSApp.appearance = NSAppearance(named: appearanceName)
        let model = AppModel()
        if let raw = ProcessInfo.processInfo.environment["JIEQI_SELECT"], let idx = Int(raw) {
            model.selectedIndex = idx
        }
        let panel = PanelView(model: model)
        let probe = NSHostingView(rootView: panel)
        let measured = probe.fittingSize
        let content = ZStack {
            LinearGradient(colors: appearanceName == .aqua
                           ? [Color(white: 0.97), Color(white: 0.93)]
                           : [Color(white: 0.20), Color(white: 0.15)],
                           startPoint: .top, endPoint: .bottom)
            panel
        }
        .frame(width: max(measured.width, 372), height: max(measured.height, 200))

        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        guard let image = renderer.cgImage else { continue }
        let url = URL(fileURLWithPath: index == 0 ? path : path.replacingOccurrences(of: ".png", with: "-dark.png"))
        let rep = NSBitmapImageRep(cgImage: image)
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: url)
            print("rendered", url.path)
        }
    }
}

// MARK: - 面板整体自检（离屏渲染成 PNG，用来核验合并后的排版）

@MainActor
func renderRootPanel(to path: String, tab: String) {
    UserDefaults.standard.set(tab, forKey: "panelTab")
    if CommandLine.arguments.contains("--demo-events") {
        let cal = Calendar.current
        let base = cal.date(bySettingHour: 19, minute: 0, second: 0, of: Date()) ?? Date()
        func at(_ hour: Int, _ minute: Int) -> Date {
            cal.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date()
        }
        let todayDemo: [CalendarBridge.TodayEvent] = [
            .init(id: "a", title: "夜班", calendarTitle: "工作",
                  location: "檀渎（在建）", start: base,
                  end: at(21, 0), allDay: false, colorHex: "#2B4E8C",
                  travelSeconds: 25 * 60),
            .init(id: "b", title: "交接班会", calendarTitle: "工作",
                  location: "车站会议室", start: at(18, 30),
                  end: at(18, 45), allDay: false, colorHex: "#5B5BD6",
                  travelSeconds: 70 * 60),
            .init(id: "c", title: "年度体检预约", calendarTitle: "个人",
                  location: "", start: at(9, 0), end: at(9, 0),
                  allDay: false, colorHex: "#E5484D")
        ]
        CalendarBridge.demoOverride = todayDemo
        // 「近 4 天」验收：明天、大后天有日程，后天留空
        func atDay(_ plus: Int, _ hour: Int, _ minute: Int) -> Date {
            let d = cal.date(byAdding: .day, value: plus, to: Date()) ?? Date()
            return cal.date(bySettingHour: hour, minute: minute, second: 0, of: d) ?? d
        }
        let dayNum = { (plus: Int) -> Int in
            let d = cal.date(byAdding: .day, value: plus, to: Date()) ?? Date()
            return cal.component(.day, from: d)
        }
        CalendarBridge.demoEventsByDay = [
            dayNum(0): todayDemo,
            dayNum(1): [
                .init(id: "d1a", title: "白班", calendarTitle: "工作",
                      location: "檀渎站", start: atDay(1, 7, 0),
                      end: atDay(1, 15, 0), allDay: false, colorHex: "#2B4E8C",
                      travelSeconds: 25 * 60),
                .init(id: "d1b", title: "接女儿放学", calendarTitle: "家庭",
                      location: "阳光幼儿园", start: atDay(1, 16, 30),
                      end: atDay(1, 17, 0), allDay: false, colorHex: "#8E44AD")
            ],
            dayNum(3): [
                .init(id: "d3a", title: "站长竞聘笔试", calendarTitle: "工作",
                      location: "分公司培训楼 302", start: atDay(3, 9, 0),
                      end: atDay(3, 11, 0), allDay: false, colorHex: "#5D4037",
                      travelSeconds: 40 * 60)
            ]
        ]
        let daysAgo = { (n: Int, h: Int, m: Int) -> Date in
            let d = cal.date(byAdding: .day, value: -n, to: Date()) ?? Date()
            return cal.date(bySettingHour: h, minute: m, second: 0, of: d) ?? d
        }
        CalendarBridge.demoMonthDots = [
            1: ["#2E5AAC"], 3: ["#2E5AAC"], 4: ["#2E5AAC"], 8: ["#2E5AAC"],
            9: ["#2E5AAC", "#8E44AD"], 12: ["#2E5AAC"], 15: ["#C0392B", "#E67E22"],
            16: ["#2E5AAC"], 18: ["#2E5AAC"], 20: ["#2E5AAC", "#8E44AD"],
            22: ["#8E44AD", "#5D4037"], 24: ["#2E5AAC"], 25: ["#C0392B"],
            27: ["#C0392B", "#5D4037"], 30: ["#C0392B", "#2E5AAC"]
        ]
        CalendarBridge.demoReminders = [
            .init(id: "r1", title: "控制体重", listTitle: "事项",
                  due: daysAgo(27, 12, 30), dueHasTime: true,
                  overdue: true, repeats: true, repeatText: "每周",
                  hasAlarm: false, notes: "", colorHex: "#3B82F6"),
            .init(id: "r2", title: "大休起床", listTitle: "作息",
                  due: daysAgo(2, 9, 30), dueHasTime: true,
                  overdue: true, repeats: true, repeatText: "每 4 天",
                  hasAlarm: true,
                  notes: "后续车站交接班会值班站长培训安排，值班站长大体当天需要提前梳理后续一套班白班、夜班分别要培训什么内容、准备怎么讲，梳理出来发给远站。",
                  colorHex: "#3B82F6"),
            .init(id: "r3", title: "上班打卡", listTitle: "作息", due: at(18, 45),
                  dueHasTime: true, overdue: false, repeats: true, repeatText: "每 4 天",
                  hasAlarm: true, notes: "", colorHex: "#3B82F6"),
            .init(id: "r4", title: "巡站", listTitle: "作息", due: at(22, 10),
                  dueHasTime: true, overdue: false, repeats: true, repeatText: "每 4 天",
                  hasAlarm: true, notes: "", colorHex: "#3B82F6"),
            .init(id: "r5", title: "关站", listTitle: "作息", due: at(22, 55),
                  dueHasTime: true, overdue: false, repeats: true, repeatText: "每 4 天",
                  hasAlarm: true, notes: "关垂梯、母婴室", colorHex: "#3B82F6")
        ]
    }
    if let index = CommandLine.arguments.firstIndex(of: "--month-offset"),
       index + 1 < CommandLine.arguments.count,
       let offset = Int(CommandLine.arguments[index + 1]) {
        UserDefaults.standard.set(offset, forKey: "debugMonthOffset")
    } else {
        UserDefaults.standard.removeObject(forKey: "debugMonthOffset")
    }
    let appModel = AppModel()
    let wordModel = WordsModel()
    let root = RootPanelView(model: appModel, words: wordModel)
    let host = NSHostingView(rootView: root)
    let dark = CommandLine.arguments.contains("--dark")
    NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    host.frame = NSRect(x: 0, y: 0, width: 384, height: 900)
    host.layoutSubtreeIfNeeded()
    // 等 onAppear 里的异步取数（日程/提醒）落地，再按真实内容算高度
    RunLoop.main.run(until: Date().addingTimeInterval(0.9))
    let fit = host.fittingSize
    let size = NSSize(width: 384, height: fit.height > 10 ? fit.height : 700)
    host.frame = NSRect(origin: .zero, size: size)
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.4))
    guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
        print("root-panel: 取不到位图"); exit(1)
    }
    host.cacheDisplay(in: host.bounds, to: rep)
    guard let data = rep.representation(using: .png, properties: [:]) else { exit(1) }
    try? data.write(to: URL(fileURLWithPath: path))
    print("root-panel: tab=\(tab) size=\(size) -> \(path)")
    exit(0)
}

// MARK: - 单词卡片自检（离屏渲染成 PNG）

@MainActor
func renderWordCard(to path: String) {
    let model = WordsModel()
    let card = CardController()
    let word = model.currentWord
    card.render(word, footer: model.footerText, nextTitle: model.nextTitle, idiom: model.idiom)
    let size = card.fittingSize
    guard size.width > 10, size.height > 10 else { print("word-card: 尺寸异常 \(size)"); exit(1) }
    card.view.frame = NSRect(origin: .zero, size: size)
    card.view.layoutSubtreeIfNeeded()
    guard let rep = card.view.bitmapImageRepForCachingDisplay(in: card.view.bounds) else {
        print("word-card: 取不到位图"); exit(1)
    }
    card.view.cacheDisplay(in: card.view.bounds, to: rep)
    guard let data = rep.representation(using: .png, properties: [:]) else { exit(1) }
    try? data.write(to: URL(fileURLWithPath: path))
    print("word-card: \(word.w) size=\(size) -> \(path)")
    print("word-card: 成语=\(model.idiom?.w ?? "—") 状态=\(model.status)")
    exit(0)
}

// MARK: - 日历小组件自检

/// 打印快照里这 14 天的农历、节气与日程
@MainActor
func dumpCalendar() {
    CalendarBridge.shared.refreshAndWrite()
    guard let snapshot = CalendarSnapshot.read() else {
        print("calendar: 没读到快照")
        exit(1)
    }
    let f = DateFormatter()
    f.locale = Locale(identifier: "zh_CN")
    f.dateFormat = "M月d日 EEE"
    let built = WidgetDays.build(from: snapshot)
    print("calendar: access=\(CalendarBridge.shared.hasAccess) title=\(built.title) days=\(built.days.count)")
    for day in built.days {
        let events = day.events.map { $0.title }.joined(separator: " / ")
        print("  \(f.string(from: day.date))  \(day.lunar)\(day.term.map { " · \($0)" } ?? "")"
              + (day.isToday ? "  ← 今天" : "")
              + (events.isEmpty ? "" : "  [\(events)]"))
    }
}

/// 离屏渲染小组件本体，两条：浅色 / 深色（尺寸按系统大号小组件来）
@MainActor
func renderCalendar(to path: String) {
    let snapshot = ProcessInfo.processInfo.environment["JIEQI_FAKE_SNAPSHOT"] == "1"
        ? CalendarSnapshot.demo()
        : CalendarSnapshot.read()
    for (index, appearanceName) in [NSAppearance.Name.aqua, .darkAqua].enumerated() {
        NSApp.appearance = NSAppearance(named: appearanceName)
        let card = CalendarWidgetView(snapshot: snapshot, maxEvents: 3)
            .frame(width: 330, height: 345)
            .background(Color(nsColor: .windowBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .environment(\.colorScheme, appearanceName == .aqua ? .light : .dark)
        let canvas = ZStack {
            LinearGradient(colors: appearanceName == .aqua
                           ? [Color(white: 0.90), Color(white: 0.82)]
                           : [Color(white: 0.26), Color(white: 0.18)],
                           startPoint: .top, endPoint: .bottom)
            card
        }
        .frame(width: 330, height: 345)
        .padding(22)

        let renderer = ImageRenderer(content: canvas)
        renderer.scale = 2
        guard let image = renderer.cgImage else { continue }
        let url = URL(fileURLWithPath: index == 0 ? path : path.replacingOccurrences(of: ".png", with: "-dark.png"))
        let rep = NSBitmapImageRep(cgImage: image)
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: url)
            print("rendered", url.path)
        }
    }
}

/// 自检：问系统这个 App 注册了哪些小组件配置，验证 appex 是否被 chronod 认到
@MainActor
func widgetCheck() {
    let sem = DispatchSemaphore(value: 0)
    WidgetCenter.shared.getCurrentConfigurations { result in
        switch result {
        case .success(let infos):
            print("widget-check: ok count=\(infos.count)")
            for info in infos { print("  kind=\(info.kind) family=\(info.family)") }
        case .failure(let error):
            print("widget-check: failed \(error)")
        }
        sem.signal()
    }
    _ = sem.wait(timeout: .now() + 12)
    exit(0)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)

    if let index = CommandLine.arguments.firstIndex(of: "--snapshot-menu"), index + 1 < CommandLine.arguments.count {
        delegate.snapshotMenu(to: CommandLine.arguments[index + 1])
        app.run()
    }

    if let index = CommandLine.arguments.firstIndex(of: "--set-widget-style"), index + 1 < CommandLine.arguments.count,
       let style = WidgetBackgroundStyle(rawValue: CommandLine.arguments[index + 1]) {
        WidgetStyleFile.write(style)
        WidgetCenter.shared.reloadAllTimelines()
        print("set-widget-style: \(style.rawValue) -> \(WidgetStyleFile.path)")
        exit(0)
    }
    if CommandLine.arguments.contains("--login-item-status") {
        print("login-item: \(LaunchAtLogin.statusText)")
        exit(0)
    }
    if let index = CommandLine.arguments.firstIndex(of: "--login-item"), index + 1 < CommandLine.arguments.count {
        let value = CommandLine.arguments[index + 1]
        if value == "on" { LaunchAtLogin.set(true) }
        if value == "off" { LaunchAtLogin.set(false) }
        if value == "repair" { LaunchAtLogin.repairIfNeeded() }
        print("login-item: \(value) -> \(LaunchAtLogin.statusText)")
        exit(0)
    }
    if CommandLine.arguments.contains("--sync-login") {
        // 先故意起一个静默同步，再手动登录，验证「手动能顶掉后台那次」
        SyncManager.shared.start(interactive: false) { print("sync-login: 静默那次结束 \($0)") }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            delegate.words.sync(interactive: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                let visible = NSApp.windows.filter { $0.isVisible && $0.level == .floating }.count
                print("sync-login: 登录窗口可见数量=\(visible) 状态=「\(delegate.words.status)」")
                exit(0)
            }
        }
    }

    if CommandLine.arguments.contains("--sync-debug") {
        SyncManager.shared.start(interactive: false) { result in
            switch result {
            case .success(let list): print("sync-debug: 成功 \(list.count) 个词，首个=\(list.first?.w ?? "-")")
            case .failure(let error): print("sync-debug: 失败 \(error.message)")
            }
            exit(0)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 40) {
            print("sync-debug: 40 秒没结果，退出")
            exit(2)
        }
    }

    if CommandLine.arguments.contains("--dump-bar") {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            delegate.dumpBar()
            exit(0)
        }
    }

    if CommandLine.arguments.contains("--menubar-title") {
        print("menubar-title: 「\(delegate.model.menuBarTitle())」")
        exit(0)
    }

    if let index = CommandLine.arguments.firstIndex(of: "--popover-weather"), index + 1 < CommandLine.arguments.count {
        let which = CommandLine.arguments[index + 1]
        let module: WeatherModule = which == "moon" ? .moon : .sunMoon
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            delegate.debugShowPopover()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                print("popover-weather: 面板已开，去跳 \(module.rawValue)")
                WeatherLink.open(module)
                DispatchQueue.main.asyncAfter(deadline: .now() + 12) { exit(0) }
            }
        }
    }

    if let index = CommandLine.arguments.firstIndex(of: "--weather"), index + 1 < CommandLine.arguments.count {
        let which = CommandLine.arguments[index + 1]
        let module: WeatherModule = which == "moon" ? .moon : .sunMoon
        print("weather: 跳转到 \(module.rawValue)，辅助功能已授权=\(AXIsProcessTrusted())")
        WeatherLink.open(module)
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { exit(0) }
    }

    if let index = CommandLine.arguments.firstIndex(of: "--render-now"), index + 1 < CommandLine.arguments.count {
        let out = CommandLine.arguments[index + 1]
        var at = Date()
        if let i = CommandLine.arguments.firstIndex(of: "--at"), i + 1 < CommandLine.arguments.count,
           let v = Double(CommandLine.arguments[i + 1]) {
            at = Date(timeIntervalSince1970: v)
        }
        let sky = Sky.today(at)
        print(String(format: "now %@ phase=%.1f illum=%.1f%% tilt=%.1f",
                     sky.phaseName, sky.phaseAngle, sky.illumination * 100, sky.brightLimb))
        let view = HStack(spacing: 20) {
            VStack(spacing: 8) {
                Image(nsImage: MoonGlyph.image(angle: sky.phaseAngle, size: 220,
                                               lit: NSColor.black, phaseName: sky.phaseName,
                                               tilt: sky.brightLimb))
                Text(String(format: "真实倾角 %.0f°", sky.brightLimb)).font(.system(size: 12))
            }
            VStack(spacing: 8) {
                Image(nsImage: MoonGlyph.image(angle: sky.phaseAngle, size: 220,
                                               lit: NSColor.black, phaseName: sky.phaseName,
                                               tilt: 90))
                Text("竖直（旧画法）").font(.system(size: 12))
            }
        }
        .padding(18)
        .background(Color.white)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        if let img = renderer.nsImage,
           let tiff = img.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: out))
            print("moon now -> \(out)")
        }
        exit(0)
    }

    if let index = CommandLine.arguments.firstIndex(of: "--render-glyph"), index + 1 < CommandLine.arguments.count {
        let out = CommandLine.arguments[index + 1]
        let angles: [Double] = [0, 45, 90, 135, 180, 225, 270, 315]
        func strip(_ color: Color, _ bg: Color) -> some View {
            HStack(spacing: 10) {
                ForEach(angles, id: \.self) { angle in
                    Image(nsImage: MoonGlyph.image(angle: angle, size: 13, lit: NSColor(color)))
                }
            }
            .padding(10)
            .background(bg)
        }
        let view = VStack(spacing: 8) {
            strip(.white, Color.black)
            strip(.black, Color.white)
        }
        let renderer = ImageRenderer(content: view)
        renderer.scale = 4
        if let img = renderer.nsImage,
           let tiff = img.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: out))
            print("glyph strip -> \(out)")
        }
        exit(0)
    }

    if let index = CommandLine.arguments.firstIndex(of: "--render-moon"), index + 1 < CommandLine.arguments.count {
        let out = CommandLine.arguments[index + 1]
        let angles: [Double] = [0, 45, 90, 135, 180, 225, 270, 315]
        let view = HStack(spacing: 6) {
            ForEach(angles, id: \.self) { angle in
                VStack(spacing: 4) {
                    MoonPhaseView(angle: angle).frame(width: 64, height: 64)
                    Text("\(Int(angle))°").font(.system(size: 9)).foregroundStyle(.secondary)
                }
            }
        }
        .padding(12)
        .background(Color(nsColor: .windowBackgroundColor))
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        if let img = renderer.nsImage,
           let tiff = img.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: out))
            print("moon strip -> \(out)")
        }
        exit(0)
    }

    if CommandLine.arguments.contains("--appicon-now") {
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let img = delegate.appearanceIcon() ?? NSImage()
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 256, pixelsHigh: 256,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        img.draw(in: NSRect(x: 0, y: 0, width: 256, height: 256))
        NSGraphicsContext.restoreGraphicsState()
        let out = NSTemporaryDirectory() + "appicon-now.png"
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out))
        print("appearance:", dark ? "dark" : "light", "->", out)
        exit(0)
    }

    if let index = CommandLine.arguments.firstIndex(of: "--appicon-probe"), index + 1 < CommandLine.arguments.count {
        let apName: NSAppearance.Name = CommandLine.arguments[index + 1] == "dark" ? .darkAqua : .aqua
        NSApp.appearance = NSAppearance(named: apName)
        NSAppearance.current = NSAppearance(named: apName)
        let img = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 256, pixelsHigh: 256,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        img.draw(in: NSRect(x: 0, y: 0, width: 256, height: 256))
        NSGraphicsContext.restoreGraphicsState()
        let out = NSTemporaryDirectory() + "appicon-\(CommandLine.arguments[index + 1]).png"
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out))
        print("appicon: \(out)")
        exit(0)
    }

    if CommandLine.arguments.contains("--dump-menu") {
        delegate.dumpContextMenu()
        exit(0)
    }

    if CommandLine.arguments.contains("--widget-check") {
        widgetCheck()
    }

    if CommandLine.arguments.contains("--dump-today") {
        dumpToday()
        exit(0)
    }
    if let i = CommandLine.arguments.firstIndex(of: "--dump-out"), i + 1 < CommandLine.arguments.count {
        dumpToday(to: CommandLine.arguments[i + 1])
        exit(0)
    }
    if let i = CommandLine.arguments.firstIndex(of: "--dump-reminders"), i + 1 < CommandLine.arguments.count {
        dumpReminders(to: CommandLine.arguments[i + 1], ask: CommandLine.arguments.contains("--ask"))
        exit(0)
    }

    if let i = CommandLine.arguments.firstIndex(of: "--selftest-complete") {
        let out = CommandLine.arguments.count > i + 1 ? CommandLine.arguments[i + 1] : ""
        MainActor.assumeIsolated { selftestComplete(to: out) }
        exit(0)
    }

    if CommandLine.arguments.contains("--dump-calendar") {
        dumpCalendar()
        exit(0)
    }

    if let index = CommandLine.arguments.firstIndex(of: "--render-calendar"), index + 1 < CommandLine.arguments.count {
        renderCalendar(to: CommandLine.arguments[index + 1])
        exit(0)
    }

    if let index = CommandLine.arguments.firstIndex(of: "--render-context"), index + 1 < CommandLine.arguments.count {
        // 自检：把右键面板离屏渲染成 PNG，核对新增的两行开关排版
        let path = CommandLine.arguments[index + 1]
        NSApp.appearance = NSAppearance(named: CommandLine.arguments.contains("--light") ? .aqua : .darkAqua)
        let host = NSHostingView(rootView: ContextPanelView(
            app: delegate, model: delegate.model, words: delegate.words, dismiss: {}))
        host.frame = NSRect(x: 0, y: 0, width: 224, height: 420)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        let fit = host.fittingSize
        let size = NSSize(width: 224, height: fit.height > 10 ? fit.height : 420)
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
            print("context-panel: 取不到位图")
            exit(1)
        }
        host.cacheDisplay(in: host.bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else { exit(1) }
        try? data.write(to: URL(fileURLWithPath: path))
        print("context-panel: size=\(size) -> \(path)")
        exit(0)
    }

    if CommandLine.arguments.contains("--notify-status") {
        // 自检：只读打印系统里的通知授权状态，不发起请求
        SkyNotify.shared.describeStatus { exit(0) }
        app.run()
    }

    if CommandLine.arguments.contains("--notify-plan") {
        // 自检：只算不发，看看未来 7 天排了哪些时刻（不需要通知权限）
        SkyNotify.shared.dumpPlan()
        exit(0)
    }

    if CommandLine.arguments.contains("--notify-sync") {
        // 自检：按当前开关重排，再把队列里排到的条目打印出来
        SkyNotify.shared.resync()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { SkyNotify.shared.dumpPending() }
        app.run()
    }

    if CommandLine.arguments.contains("--notify-pending-all") {
        // 自检：不按前缀筛，打印队列里全部条目（含旧版本残留），只读
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { SkyNotify.shared.dumpPendingAll() }
        app.run()
    }

    if CommandLine.arguments.contains("--notify-delivered-all") {
        // 自检：列出通知中心已投递的条目，标出旧格式（带 emoji 的老标题），只读
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { SkyNotify.shared.dumpDeliveredAll() }
        app.run()
    }

    if let index = CommandLine.arguments.firstIndex(of: "--render-sky-badges"),
       index + 1 < CommandLine.arguments.count {
        // 自检：把四种通知缩略图各出一张 PNG，肉眼核对「真实地球 / 月相 + 升落箭头」
        let dir = CommandLine.arguments[index + 1]
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let made = SkyBadge.renderSheet(to: dir)
        print("sky-badges \(made.count) -> \(dir)")
        exit(0)
    }

    if CommandLine.arguments.contains("--notify-test") {
        // 自检：4 秒后弹一条带缩略图的通知，肉眼核对横幅里的图标
        SkyNotify.shared.postTest()
        app.run()
    }

    if CommandLine.arguments.contains("--selftest-glass") {
        delegate.selftestGlass()
    }

    if CommandLine.arguments.contains("--auto-update-once") {
        delegate.runAutoUpdateOnce()
        app.run()
    }

    if let index = CommandLine.arguments.firstIndex(of: "--selftest-install"), index + 1 < CommandLine.arguments.count {
        // 自检：拿一个本地 DMG 走一遍「安装 → 退出 → 重新拉起」，用来核对更新后能不能自动回来
        let dmg = CommandLine.arguments[index + 1]
        print("selftest-install: dmg=\(dmg)")
        // 等 App 真正跑起来再装，否则 NSApp 还没 run，终止/重启那步不会生效
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            delegate.model.installUpdate(from: URL(string: "https://example.invalid/none.dmg")!,
                                         version: "selftest") { outcome in
                print("selftest-install: outcome=\(outcome)")
                if outcome != .installed { exit(3) }
            }
        }
        app.run()
    }

    if let index = CommandLine.arguments.firstIndex(of: "--selftest-cancel"), index + 1 < CommandLine.arguments.count {
        let wait = Double(ProcessInfo.processInfo.environment["JIEQI_CANCEL_AFTER"] ?? "") ?? 3
        delegate.selftestCancel(CommandLine.arguments[index + 1], after: wait)
        app.run()
    }

    if CommandLine.arguments.contains("--test-window") {
        if CommandLine.arguments.contains("--demo-events") {
            let cal = Calendar.current
            func at(_ day: Int, _ hour: Int, _ minute: Int) -> Date {
                var c = cal.dateComponents([.year, .month], from: Date())
                c.day = day; c.hour = hour; c.minute = minute
                return cal.date(from: c) ?? Date()
            }
            CalendarBridge.demoMonthDots = [
                1: ["#2E5AAC"], 2: ["#2E5AAC", "#3F7CBF"], 3: ["#2B4E8C"], 4: ["#3F7CBF"],
                5: ["#2E5AAC", "#3F7CBF"], 6: ["#3F7CBF"], 7: ["#8E44AD"], 9: ["#2B4E8C"],
                10: ["#2B4E8C"], 11: ["#2B4E8C"], 12: ["#3F7CBF"], 13: ["#2B4E8C"],
                14: ["#2B4E8C"], 15: ["#2B4E8C"], 17: ["#8E44AD"], 18: ["#2B4E8C"],
                19: ["#2B4E8C"], 20: ["#2B4E8C"], 21: ["#2B4E8C"],
                22: ["#8E44AD", "#5D4037"], 23: ["#2B4E8C"], 24: ["#5D4037"],
                25: ["#5D4037", "#5D4037"], 26: ["#2B4E8C"], 27: ["#2B4E8C"],
                29: ["#2B4E8C"], 30: ["#2B4E8C"], 31: ["#2B4E8C", "#5D4037"]
            ]
            CalendarBridge.demoEventsByDay = [
                22: [
                    .init(id: "d22a", title: "交接班会", calendarTitle: "工作",
                          location: "车站会议室", start: at(22, 18, 30),
                          end: at(22, 18, 45), allDay: false, colorHex: "#5D4037",
                          travelSeconds: 15 * 60),
                    .init(id: "d22b", title: "女儿幼儿园家长会", calendarTitle: "家庭",
                          location: "阳光幼儿园", start: at(22, 15, 0),
                          end: at(22, 16, 30), allDay: false, colorHex: "#8E44AD",
                          travelSeconds: 20 * 60)
                ],
                27: [
                    .init(id: "d27a", title: "夜班", calendarTitle: "工作",
                          location: "檀渎（在建）2号线", start: at(27, 19, 0),
                          end: at(27, 23, 59), allDay: false, colorHex: "#2B4E8C",
                          travelSeconds: 25 * 60)
                ],
                // 「近 4 天」验收用：28、30 有日程，29 留空
                28: [
                    .init(id: "d28a", title: "白班", calendarTitle: "工作",
                          location: "檀渎站", start: at(28, 7, 0),
                          end: at(28, 15, 0), allDay: false, colorHex: "#2B4E8C",
                          travelSeconds: 25 * 60),
                    .init(id: "d28b", title: "接女儿放学", calendarTitle: "家庭",
                          location: "阳光幼儿园", start: at(28, 16, 30),
                          end: at(28, 17, 0), allDay: false, colorHex: "#8E44AD")
                ],
                30: [
                    .init(id: "d30a", title: "站长竞聘笔试", calendarTitle: "工作",
                          location: "分公司培训楼 302", start: at(30, 9, 0),
                          end: at(30, 11, 0), allDay: false, colorHex: "#5D4037",
                          travelSeconds: 40 * 60)
                ]
            ]
        }
        showTestWindow()
        app.run()
    }

    if let index = CommandLine.arguments.firstIndex(of: "--render-root"), index + 1 < CommandLine.arguments.count {
        let tab = CommandLine.arguments.count > index + 2 ? CommandLine.arguments[index + 2] : "节气"
        renderRootPanel(to: CommandLine.arguments[index + 1], tab: tab)
    }

    if let index = CommandLine.arguments.firstIndex(of: "--render-wordcard"), index + 1 < CommandLine.arguments.count {
        renderWordCard(to: CommandLine.arguments[index + 1])
    }

    if let index = CommandLine.arguments.firstIndex(of: "--render"), index + 1 < CommandLine.arguments.count {
        renderPreview(to: CommandLine.arguments[index + 1])
        exit(0)
    }

    app.run()
}

@MainActor
func dumpToday(to path: String? = nil) {
    var out = ""
    func emit(_ line: String) { print(line); out += line + "\n" }
    defer { if let p = path { try? out.write(toFile: p, atomically: true, encoding: .utf8) } }
    let store = EKEventStore()
    emit("auth: \(EKEventStore.authorizationStatus(for: .event).rawValue)")
    let cal = Calendar.current
    let start = cal.startOfDay(for: Date())
    let end = cal.date(byAdding: .day, value: 1, to: start) ?? start
    let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
    for event in store.events(matching: predicate) {
        emit("—— \(event.title ?? "nil")")
        emit("   location: \(event.location ?? "nil")")
        emit("   notes: \(event.notes ?? "nil")")
        emit("   start: \(event.startDate) end: \(event.endDate) allDay: \(event.isAllDay)")
        if event.responds(to: NSSelectorFromString("travelTime")) {
            let value = event.value(forKey: "travelTime")
            emit("   travelTime: \(String(describing: value))  type: \(type(of: value))")
        }
        if event.responds(to: NSSelectorFromString("startDateIncludingTravel")) {
            emit("   startDateIncludingTravel: \(String(describing: event.value(forKey: "startDateIncludingTravel")))")
        }
        if event.responds(to: NSSelectorFromString("durationIncludingTravel")) {
            emit("   durationIncludingTravel: \(String(describing: event.value(forKey: "durationIncludingTravel")))")
        }
        if event.responds(to: NSSelectorFromString("travelRoutingMode")) {
            emit("   travelRoutingMode: \(String(describing: event.value(forKey: "travelRoutingMode")))")
        }
    }
}

@MainActor
func dumpReminders(to path: String, ask: Bool) {
    var out = ""
    func emit(_ line: String) { print(line); out += line + "\n" }
    func write() { try? out.write(toFile: path, atomically: true, encoding: .utf8) }
    let store = EKEventStore()
    let before = EKEventStore.authorizationStatus(for: .reminder).rawValue
    emit("reminder auth before: \(before)")
    let group = DispatchGroup()
    if ask {
        group.enter()
        if #available(macOS 14.0, *) {
            store.requestFullAccessToReminders { granted, error in
                emit("request granted: \(granted) error: \(String(describing: error))")
                group.leave()
            }
        } else {
            store.requestAccess(to: .reminder) { granted, error in
                emit("request granted: \(granted) error: \(String(describing: error))")
                group.leave()
            }
        }
        _ = group.wait(timeout: .now() + 120)
    }
    emit("reminder auth after: \(EKEventStore.authorizationStatus(for: .reminder).rawValue)")
    let done = DispatchSemaphore(value: 0)
    store.fetchReminders(matching: store.predicateForReminders(in: nil)) { reminders in
        let all = reminders ?? []
        emit("reminders total: \(all.count)")
        let cal = Calendar.current
        let start = cal.startOfDay(for: Date())
        for r in all {
            let comps = r.dueDateComponents.map { String(describing: $0) } ?? "nil"
            let date = r.dueDateComponents.flatMap { cal.date(from: $0) }.map { String(describing: $0) } ?? "nil"
            emit("—— \(r.title ?? "nil") | done=\(r.isCompleted) | due=\(comps) -> \(date) | today?\(r.dueDateComponents.flatMap { cal.date(from: $0) }.map { cal.startOfDay(for: $0) == start } ?? false) | repeat=\((r.recurrenceRules ?? []).count) | list=\(r.calendar?.title ?? "nil") | prio=\(r.priority)")
        }
        done.signal()
    }
    _ = done.wait(timeout: .now() + 30)
    write()
}


// MARK: - 勾选提醒事项自检（自己建一条、勾掉、再删掉，不动用户原有数据）

@MainActor
func selftestComplete(to path: String) {
    var out = ""
    func emit(_ line: String) {
        print(line)
        out += line + "\n"
        if !path.isEmpty { try? out.write(toFile: path, atomically: true, encoding: .utf8) }
    }
    let store = EKEventStore()
    emit("auth: \(EKEventStore.authorizationStatus(for: .reminder).rawValue)")
    guard let list = store.defaultCalendarForNewReminders() else {
        emit("没有可写列表"); return
    }
    let item = EKReminder(eventStore: store)
    item.calendar = list
    item.title = "四季自测-可删除"
    item.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: Date())
    do {
        try store.save(item, commit: true)
    } catch {
        emit("建条目失败: \(error)"); return
    }
    let id = item.calendarItemIdentifier
    emit("created: \(id)")

    let writeResult = CalendarBridge.shared.completeReminder(id: id)
    emit("completeReminder -> \(writeResult)")

    let after = store.calendarItem(withIdentifier: id) as? EKReminder
    emit("isCompleted -> \(String(describing: after?.isCompleted))")
    emit("completionDate -> \(String(describing: after?.completionDate))")

    if let after { try? store.remove(after, commit: true) }
    let gone = store.calendarItem(withIdentifier: id) as? EKReminder
    emit("cleaned -> \(gone == nil)")
}


final class TestWindowKeeper {
    static let shared = TestWindowKeeper()
    var window: NSWindow?
}

// MARK: - 真窗口自检（Liquid Glass 这类材质只能截真窗口才看得到）

@MainActor
func showTestWindow() {
    UserDefaults.standard.set("年轮", forKey: "panelTab")
    let appModel = AppModel()
    let wordModel = WordsModel()
    let host = NSHostingView(rootView: RootPanelView(model: appModel, words: wordModel))
    if CommandLine.arguments.contains("--dark") {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        host.appearance = NSAppearance(named: .darkAqua)
    }
    let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 384, height: 1010),
                       styleMask: [.titled, .fullSizeContentView, .closable],
                       backing: .buffered, defer: false)
    win.titlebarAppearsTransparent = true
    win.titleVisibility = .hidden
    win.isMovableByWindowBackground = false
    win.contentView = host
    win.setFrameTopLeftPoint(NSPoint(x: 240, y: (NSScreen.main?.frame.height ?? 900) - 80))
    win.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    TestWindowKeeper.shared.window = win

}
