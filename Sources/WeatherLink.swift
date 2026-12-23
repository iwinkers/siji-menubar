import AppKit
import ApplicationServices

/// 点天象卡上的时间，要去「天气」里的哪个模块
enum WeatherModule: String {
    /// 日出日落（带弧线的那块）—— 天气里点「日落 17:03」那张卡
    case sunMoon
    /// 月相 + 月出月落 —— 天气里点「满月 / 月出 17:09」那张卡
    case moon

    var cardKeys: [String] {
        switch self {
        case .sunMoon: return ["日出", "日落"]
        case .moon: return ["月出"]
        }
    }
}

/// 打开系统「天气」并停到对应模块上。
/// 天气没有对外深链参数，只能拉起 App 再去按那块卡片；
/// 卡片只认真实鼠标点击（AXPress 对它无效），所以位置和前后层级都得核过。
enum WeatherLink {
    static let debugLog = ProcessInfo.processInfo.environment["SIJI_DEBUG_WEATHER"] == "1"
    private static var prompting = false

    static func open(_ module: WeatherModule) {
        guard AXIsProcessTrusted() else {
            requestTrust()
            launchWeather()
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            // 最多两轮：第一轮用当前天气，没点成就重开一次天气再来
            for pass in 0..<2 {
                if pass > 0 { restartWeather() } else { launchWeather() }
                guard waitActive(seconds: 3), let app = weatherApp() else { continue }
                var axApp = AXUIElementCreateApplication(app.processIdentifier)
                // 天气停在某个详情页时内容区的辅助功能树会残缺，重开回首页最稳
                if !isMainPage(axApp) {
                    restartWeather()
                    guard waitActive(seconds: 3), let fresh = weatherApp() else { continue }
                    axApp = AXUIElementCreateApplication(fresh.processIdentifier)
                }
                if clickCard(module, axApp: axApp) { return }
            }
        }
    }

    // MARK: - 天气 App 本身

    private static func weatherApp() -> NSRunningApplication? {
        NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == "com.apple.weather" }
    }

    private static func launchWeather() {
        if let url = URL(string: "weather://") {
            NSWorkspace.shared.open(url)
        } else {
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Weather.app"))
        }
    }

    private static func restartWeather() {
        guard let app = weatherApp() else {
            launchWeather()
            Thread.sleep(forTimeInterval: 1.2)
            return
        }
        app.terminate()
        for _ in 0..<25 {
            if weatherApp() == nil { break }
            Thread.sleep(forTimeInterval: 0.1)
        }
        launchWeather()
        Thread.sleep(forTimeInterval: 1.2)
    }

    /// 等天气真正来到前面：后台 App 光靠 activate() 常常顶不上来，
    /// 得配合辅助功能的 frontmost 和 raise
    private static func waitActive(seconds: Double) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            guard let app = weatherApp() else {
                Thread.sleep(forTimeInterval: 0.15)
                continue
            }
            if app.isActive { return true }
            let axApp = AXUIElementCreateApplication(app.processIdentifier)
            app.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
            AXUIElementSetAttributeValue(axApp, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
            var ref: CFTypeRef?
            if AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &ref) == .success,
               let windows = ref as? [AXUIElement], let window = windows.first {
                AXUIElementPerformAction(window, kAXRaiseAction as CFString)
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
        return weatherApp()?.isActive ?? false
    }

    // MARK: - 点卡片

    private static func clickCard(_ module: WeatherModule, axApp: AXUIElement) -> Bool {
        for attempt in 0..<8 {
            if attempt > 0 { Thread.sleep(forTimeInterval: 0.25) }
            guard let app = weatherApp(), app.isActive else { return false }
            guard let card = findCard(in: axApp, module: module) else { return false }
            let frame = elementFrame(card)
            guard frame.width > 1, frame.height > 1 else { return false }
            let point = CGPoint(x: frame.midX, y: frame.midY)
            // 只在「这一点最上面确实是天气窗口」时才按下去，
            // 否则这一下会点到压在上面的别的 App 里
            guard isTopmost(point: point, pid: app.processIdentifier) else { return false }
            if debugLog { print("weather-link: 点击 \(module.rawValue) @ \(point)") }
            click(at: point)
            return true
        }
        return false
    }

    private static func findCard(in root: AXUIElement, module: WeatherModule) -> AXUIElement? {
        var stack: [(AXUIElement, Int)] = [(root, 0)]
        while let (el, depth) = stack.popLast() {
            if depth > 30 { continue }
            if stringValue(el, kAXRoleAttribute) == "AXButton" {
                // 天气的模块卡把文字放在 description 里，value/title 常常是空的
                let text = [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute]
                    .map { stringValue(el, $0) }
                    .joined(separator: " ")
                if module.cardKeys.allSatisfy({ text.contains($0) }) { return el }
            }
            var childrenRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &childrenRef) == .success,
               let children = childrenRef as? [AXUIElement] {
                for child in children { stack.append((child, depth + 1)) }
            }
        }
        return nil
    }

    /// 首页才有「每小时天气预报」，详情页没有
    private static func isMainPage(_ root: AXUIElement) -> Bool {
        var stack: [(AXUIElement, Int)] = [(root, 0)]
        while let (el, depth) = stack.popLast() {
            if depth > 30 { continue }
            for attribute in [kAXDescriptionAttribute, kAXTitleAttribute, kAXValueAttribute] {
                if stringValue(el, attribute).contains("每小时天气预报") { return true }
            }
            var childrenRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &childrenRef) == .success,
               let children = childrenRef as? [AXUIElement] {
                for child in children { stack.append((child, depth + 1)) }
            }
        }
        return false
    }

    // MARK: - 辅助功能 / 坐标小工具

    private static func stringValue(_ el: AXUIElement, _ attribute: String) -> String {
        var ref: CFTypeRef?
        if AXUIElementCopyAttributeValue(el, attribute as CFString, &ref) == .success,
           let text = ref as? String { return text }
        return ""
    }

    private static func elementFrame(_ el: AXUIElement) -> CGRect {
        var point = CGPoint.zero
        var size = CGSize.zero
        var pRef: CFTypeRef?, sRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(el, kAXPositionAttribute as CFString, &pRef) == .success, let pRef {
            AXValueGetValue(pRef as! AXValue, .cgPoint, &point)
        }
        if AXUIElementCopyAttributeValue(el, kAXSizeAttribute as CFString, &sRef) == .success, let sRef {
            AXValueGetValue(sRef as! AXValue, .cgSize, &size)
        }
        return CGRect(origin: point, size: size)
    }

    /// 这个点最上面那一层正常窗口是不是天气的
    private static func isTopmost(point: CGPoint, pid: pid_t) -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[String: Any]] else { return false }
        for info in list {
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0 else { continue }
            guard let bounds = info[kCGWindowBounds as String] as? [String: NSNumber] else { continue }
            let rect = CGRect(x: bounds["X"]?.doubleValue ?? 0,
                              y: bounds["Y"]?.doubleValue ?? 0,
                              width: bounds["Width"]?.doubleValue ?? 0,
                              height: bounds["Height"]?.doubleValue ?? 0)
            guard rect.contains(point) else { continue }
            let owner = info[kCGWindowOwnerPID as String] as? Int32 ?? 0
            return owner == pid
        }
        return false
    }

    private static func click(at point: CGPoint) {
        let source = CGEventSource(stateID: .hidSystemState)
        CGEvent(mouseEventSource: source, mouseType: .mouseMoved,
                mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
        Thread.sleep(forTimeInterval: 0.12)
        CGEvent(mouseEventSource: source, mouseType: .leftMouseDown,
                mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
        Thread.sleep(forTimeInterval: 0.06)
        CGEvent(mouseEventSource: source, mouseType: .leftMouseUp,
                mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
    }

    // MARK: - 没有辅助功能权限时引导一次

    private static func requestTrust() {
        DispatchQueue.main.async {
            guard !prompting else { return }
            prompting = true
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
        }
    }
}
