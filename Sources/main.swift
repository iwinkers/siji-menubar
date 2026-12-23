import AppKit
import SwiftUI
import WidgetKit
import Combine

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private var menuTicker: Timer?
    private var cachedSymbolName: String?
    private var cachedSymbolSize: Double?
    /// 自动更新已换好新版，等面板收起再重启，别读到一半被打断
    private var pendingRelaunch = false
    /// 自检用：留着刚弹出的那份菜单，方便截图核对
    private var shownMenu: NSMenu?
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
        // 单实例：开机自启或手动重复打开时，launchd 可能再拉一份，这里让后来的直接退出
        if let bundleID = Bundle.main.bundleIdentifier {
            let me = ProcessInfo.processInfo.processIdentifier
            let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .filter { $0.processIdentifier != me }
            if let other = others.first {
                other.activate(options: [])
                NSApp.terminate(nil)
                return
            }
        }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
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

        // 不再每 30 秒空转：只在下一次「菜单栏文字真会变」的时刻醒一次
        scheduleMenuBarRefresh()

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

        wireWords()

        // 每次启动写一份最新的两周快照给小组件
        CalendarBridge.shared.start()

        if CommandLine.arguments.contains("--demo-menu") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                self?.showContextMenu()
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
        // 单词 / 成语只在跨天时换一条，先把「下一个 0 点」算出来
        let cal = Calendar.current
        let tomorrow = cal.startOfDay(for: reference.addingTimeInterval(86_400))
        let midnight = max(1, tomorrow.timeIntervalSince(reference) + 0.5)
        // 显示节气就等交节，显示单词 / 成语就等跨天，两者都要时取更早的那个
        var wait = midnight
        if model.barItems.contains(.name) { wait = min(wait, max(1, remain + 0.5)) }
        return wait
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
        let title = model.menuBarTitle()
        if button.title != title { button.title = title }
        let word = words.currentWord
        let tip = "\(word.w)  \(word.us)\n\(word.m)"
        if button.toolTip != tip { button.toolTip = tip }
        let font = NSFont.systemFont(ofSize: model.menuBarFontSize, weight: .regular)
        if button.font?.pointSize != font.pointSize { button.font = font }
    }

    @objc private func handleClick() {
        if let event = NSApp.currentEvent, event.type == .rightMouseUp {
            showContextMenu()
            return
        }
        togglePopover()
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
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func showContextMenu() {
        let menu = buildContextMenu()
        // 临时挂载菜单再触发，避免 statusItem 长按菜单行为残留
        statusItem.menu = menu
        shownMenu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    /// 自检：菜单栏上现在到底是什么样子
    func dumpBar() {
        let button = statusItem.button
        print("status-title: 「\(button?.title ?? "")」 width=\(Int(button?.frame.width ?? 0)) visible=\(statusItem.isVisible) hasImage=\(button?.image != nil)")
    }

    /// 右键菜单的完整结构（拆出来便于 --dump-menu 自检）
    func buildContextMenu() -> NSMenu {
        let menu = NSMenu()
        // 显示样式
        let styleItem = NSMenuItem(title: "显示样式", action: nil, keyEquivalent: "")
        let styleMenu = NSMenu()
        for option in MenuBarStyle.allCases {
            let item = NSMenuItem(title: option.label, action: #selector(toggleStyle(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = option.rawValue
            item.state = model.barItems.contains(option) ? .on : .off
            styleMenu.addItem(item)
        }
        // 多选时才给排序：跟下一项换位置，两三项两下就调好
        if model.barItems.count > 1 {
            styleMenu.addItem(.separator())
            for index in 0..<(model.barItems.count - 1) {
                let a = model.barItems[index].label
                let b = model.barItems[index + 1].label
                let swap = NSMenuItem(title: "交换顺序：\(a) ↔ \(b)",
                                      action: #selector(swapStyle(_:)), keyEquivalent: "")
                swap.target = self
                swap.representedObject = index
                styleMenu.addItem(swap)
            }
        }
        styleItem.submenu = styleMenu
        menu.addItem(styleItem)

        // 菜单栏大小
        let sizeItem = NSMenuItem(title: "菜单栏大小", action: nil, keyEquivalent: "")
        let sizeMenu = NSMenu()
        let fontLabel = NSMenuItem(title: String(format: "字号 %.1f", model.menuBarFontSize), action: nil, keyEquivalent: "")
        fontLabel.isEnabled = false
        sizeMenu.addItem(fontLabel)
        sizeMenu.addItem(stepItem("增大字号", #selector(biggerFont),
                                  model.menuBarFontSize < AppModel.fontRange.upperBound - 0.001))
        sizeMenu.addItem(stepItem("减小字号", #selector(smallerFont),
                                  model.menuBarFontSize > AppModel.fontRange.lowerBound + 0.001))
        sizeMenu.addItem(.separator())
        let iconLabel = NSMenuItem(title: String(format: "图标 %.0f", model.menuBarIconSize), action: nil, keyEquivalent: "")
        iconLabel.isEnabled = false
        sizeMenu.addItem(iconLabel)
        sizeMenu.addItem(stepItem("放大图标", #selector(biggerIcon),
                                  model.menuBarIconSize < AppModel.iconRange.upperBound - 0.001))
        sizeMenu.addItem(stepItem("缩小图标", #selector(smallerIcon),
                                  model.menuBarIconSize > AppModel.iconRange.lowerBound + 0.001))
        sizeItem.submenu = sizeMenu
        menu.addItem(sizeItem)

        // 小组件背景：桌面小组件的四档背景（面板里的选择在这版系统存不住，改由这里落盘）
        let widgetItem = NSMenuItem(title: "小组件背景", action: nil, keyEquivalent: "")
        let widgetMenu = NSMenu()
        let currentWidgetStyle = WidgetStyleFile.read() ?? .auto
        for option in WidgetBackgroundStyle.allCases {
            let item = NSMenuItem(title: option.label, action: #selector(setWidgetBackground(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = option.rawValue
            item.state = currentWidgetStyle == option ? .on : .off
            widgetMenu.addItem(item)
        }
        widgetItem.submenu = widgetMenu
        menu.addItem(widgetItem)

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
        syncWord.isEnabled = !words.busy
        wordsMenu.addItem(syncWord)
        let openSite = NSMenuItem(title: "在网站中打开", action: #selector(openWordsSite), keyEquivalent: "")
        openSite.target = self
        wordsMenu.addItem(openSite)
        wordsItem.submenu = wordsMenu
        menu.addItem(wordsItem)

        menu.addItem(.separator())

        let login = NSMenuItem(title: "开机自启", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        login.target = self
        login.state = model.launchAtLogin ? .on : .off
        menu.addItem(login)

        if !CalendarBridge.shared.hasAccess {
            let grant = NSMenuItem(title: "授权读取日历", action: #selector(requestCalendarAccess), keyEquivalent: "")
            grant.target = self
            menu.addItem(grant)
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

    @objc private func nextWordTapped() {
        words.next()
    }

    @objc private func syncWordsTapped() {
        words.sync(interactive: true)
    }

    @objc private func openWordsSite() {
        words.openSite()
    }

    /// 切换桌面小组件背景：写文件（小组件进程读它）后立刻让系统重载时间线
    @objc private func setWidgetBackground(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let option = WidgetBackgroundStyle(rawValue: raw) else { return }
        WidgetStyleFile.write(option)
        WidgetCenter.shared.reloadAllTimelines()
        sender.menu?.items.forEach { item in
            item.state = ((item.representedObject as? String) == raw) ? .on : .off
        }
        print("widget-style: \(option.rawValue) -> \(WidgetStyleFile.path)")
    }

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

    @objc private func toggleStyle(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let style = MenuBarStyle(rawValue: raw) else { return }
        model.toggleBarItem(style)
        refreshMenuBar()
        scheduleMenuBarRefresh()
    }

    @objc private func swapStyle(_ sender: NSMenuItem) {
        guard let index = sender.representedObject as? Int else { return }
        model.moveBarItemDown(index)
        refreshMenuBar()
        scheduleMenuBarRefresh()
    }

    @objc private func biggerFont() {
        model.menuBarFontSize = min(AppModel.fontRange.upperBound, model.menuBarFontSize + 0.5)
    }

    @objc private func smallerFont() {
        model.menuBarFontSize = max(AppModel.fontRange.lowerBound, model.menuBarFontSize - 0.5)
    }

    @objc private func biggerIcon() {
        model.menuBarIconSize = min(AppModel.iconRange.upperBound, model.menuBarIconSize + 1)
    }

    @objc private func smallerIcon() {
        model.menuBarIconSize = max(AppModel.iconRange.lowerBound, model.menuBarIconSize - 1)
    }

    @objc private func checkUpdates() {
        model.checkForUpdates { [weak self] status, download in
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

    @objc private func cancelDownload() {
        model.cancelUpdate()
    }

    @objc private func toggleAutoUpdate() {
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

    @objc private func toggleLaunchAtLogin() {
        model.launchAtLogin.toggle()
    }

    @objc private func requestCalendarAccess() {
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
        let width: CGFloat = 236
        let container = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 56))

        let title = NSTextField(labelWithString: "液态玻璃")
        title.font = NSFont.systemFont(ofSize: 13)
        title.textColor = .labelColor
        title.frame = NSRect(x: Self.menuTextIndent, y: 32, width: 130, height: 18)
        container.addSubview(title)

        let percent = NSTextField(labelWithString: glassPercentText())
        percent.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        percent.textColor = .secondaryLabelColor
        percent.alignment = .right
        percent.frame = NSRect(x: width - 68, y: 33, width: 54, height: 16)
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
        alert.messageText = "节气"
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
        alert.messageText = "节气"
        alert.informativeText = text
        alert.addButton(withTitle: "好")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    @objc private func quit() {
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
    let appModel = AppModel()
    let wordModel = WordsModel()
    let root = RootPanelView(model: appModel, words: wordModel)
    let host = NSHostingView(rootView: root)
    NSApp.appearance = NSAppearance(named: .aqua)
    host.appearance = NSAppearance(named: .aqua)
    host.frame = NSRect(x: 0, y: 0, width: 384, height: 900)
    host.layoutSubtreeIfNeeded()
    let fit = host.fittingSize
    let size = NSSize(width: 384, height: fit.height > 10 ? fit.height : 700)
    host.frame = NSRect(origin: .zero, size: size)
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.6))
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
    if CommandLine.arguments.contains("--swap-check") {
        delegate.model.setBarItems([.name, .word])
        print("swap-check 调整前：\(delegate.model.menuBarTitle())")
        delegate.model.moveBarItemDown(0)
        print("swap-check 调整后：\(delegate.model.menuBarTitle())")
        let saved = UserDefaults.standard.array(forKey: "menuBarItems") as? [String] ?? []
        print("swap-check 已存盘：\(saved)")
        exit(0)
    }

    if CommandLine.arguments.contains("--dump-bar") {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            delegate.dumpBar()
            exit(0)
        }
    }

    if CommandLine.arguments.contains("--menubar-title") {
        let combos: [[MenuBarStyle]] = [[.name], [.word], [.idiom],
                                        [.name, .word], [.word, .idiom],
                                        [.name, .word, .idiom]]
        for combo in combos {
            delegate.model.setBarItems(combo)
            let name = combo.map(\.label).joined(separator: " + ")
            print("menubar-title: \(name) -> 「\(delegate.model.menuBarTitle())」")
        }
        exit(0)
    }

    if CommandLine.arguments.contains("--dump-menu") {
        delegate.dumpContextMenu()
        exit(0)
    }

    if CommandLine.arguments.contains("--widget-check") {
        widgetCheck()
    }

    if CommandLine.arguments.contains("--dump-calendar") {
        dumpCalendar()
        exit(0)
    }

    if let index = CommandLine.arguments.firstIndex(of: "--render-calendar"), index + 1 < CommandLine.arguments.count {
        renderCalendar(to: CommandLine.arguments[index + 1])
        exit(0)
    }

    if CommandLine.arguments.contains("--selftest-glass") {
        delegate.selftestGlass()
    }

    if CommandLine.arguments.contains("--auto-update-once") {
        delegate.runAutoUpdateOnce()
        app.run()
    }

    if let index = CommandLine.arguments.firstIndex(of: "--selftest-cancel"), index + 1 < CommandLine.arguments.count {
        let wait = Double(ProcessInfo.processInfo.environment["JIEQI_CANCEL_AFTER"] ?? "") ?? 3
        delegate.selftestCancel(CommandLine.arguments[index + 1], after: wait)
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
