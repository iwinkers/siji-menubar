import AppKit
import SwiftUI

enum UpdateStatus: Equatable {
    case idle          // 还没查
    case checking
    case upToDate      // 已是最新
    case newer(String) // 远端发现更新版本
    case failed
}

/// 面板液态玻璃浓度：系统 popover 自带毛玻璃，这里只在上面叠一层可调浓度
enum GlassLevel: String, CaseIterable, Identifiable {
    case clear
    case standard
    case frosted

    var id: String { rawValue }

    var label: String {
        switch self {
        case .clear: return "更通透"
        case .standard: return "标准"
        case .frosted: return "更磨砂"
        }
    }

    /// 滑杆上限：再往上就盖过系统毛玻璃了
    static let maxVeil: Double = 0.6

    /// 覆盖在毛玻璃上的底色浓度：0 = 纯系统毛玻璃
    var veil: Double {
        switch self {
        case .clear: return 0
        case .standard: return 0.22
        case .frosted: return 0.46
        }
    }
}

/// 安装更新的三种结局：装好 / 失败 / 用户取消
enum InstallOutcome: Equatable {
    case installed
    case failed
    case cancelled
}

/// 下载进度回调：进度比例、已下字节、总字节
final class DownloadDelegate: NSObject, URLSessionDownloadDelegate {
    private let onProgress: (Double, Int64, Int64) -> Void
    private let onFinish: (Result<URL, Error>) -> Void
    private var settled = false

    init(onProgress: @escaping (Double, Int64, Int64) -> Void,
         onFinish: @escaping (Result<URL, Error>) -> Void) {
        self.onProgress = onProgress
        self.onFinish = onFinish
    }

    private func settle(_ result: Result<URL, Error>) {
        guard !settled else { return }
        settled = true
        onFinish(result)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        let total = totalBytesExpectedToWrite > 0
            ? totalBytesExpectedToWrite
            : (downloadTask.response?.expectedContentLength ?? 0)
        let fraction = total > 0 ? min(1, Double(totalBytesWritten) / Double(total)) : 0
        onProgress(fraction, totalBytesWritten, total)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        // 这个回调返回后临时文件就被删了，必须当场挪走
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("jieqi-dl-\(UUID().uuidString).dmg")
        do {
            try FileManager.default.moveItem(at: location, to: tmp)
            settle(.success(tmp))
        } catch {
            settle(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { settle(.failure(error)) }
        else { settle(.failure(URLError(.unknown))) }
    }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var now: Date = Date()

    /// 当天的日月数据（日出日落、月出月落、月相），按「天 + 位置」缓存
    private var skyCache: (day: Date, lat: Double, lon: Double, sky: SkyToday)?
    var sky: SkyToday {
        let day = Calendar.current.startOfDay(for: now)
        let spot = Place.shared.spot
        if let cache = skyCache, cache.day == day,
           cache.lat == spot.lat, cache.lon == spot.lon {
            return cache.sky
        }
        let value = Sky.today(now, latitude: spot.lat, longitude: spot.lon)
        skyCache = (day, spot.lat, spot.lon, value)
        return value
    }
    @Published var selectedIndex: Int?
    @Published var launchAtLogin: Bool {
        didSet { LaunchAtLogin.set(launchAtLogin) }
    }
    /// 自动更新：后台查新版、自己下 DMG 换掉「应用程序」里的 App，装好后重启
    @Published var autoUpdate: Bool {
        didSet {
            UserDefaults.standard.set(autoUpdate, forKey: "autoUpdate")
            if autoUpdate { startAutoUpdateLoop() } else { cancelAutoUpdateLoop() }
        }
    }
    /// 菜单栏文字字号
    @Published var menuBarFontSize: Double {
        didSet {
            UserDefaults.standard.set(menuBarFontSize, forKey: "menuBarFontSize")
            onStateChange?()
        }
    }
    /// 菜单栏图标字号
    @Published var menuBarIconSize: Double {
        didSet {
            UserDefaults.standard.set(menuBarIconSize, forKey: "menuBarIconSize")
            onStateChange?()
        }
    }

    static let fontRange: ClosedRange<Double> = 10...17
    /// 系统菜单栏本身的字号（NSFont.menuBarFont）
    static var systemMenuBarFontSize: Double { Double(NSFont.menuBarFont(ofSize: 0).pointSize) }
    static let iconRange: ClosedRange<Double> = 10...20

    /// 仓库地址（检查更新 / 下载新版）
    static let repoURL = URL(string: "https://github.com/iwinkers/siji-menubar")!
    /// 国内直连 GitHub Release 只有几 KB/s（实测 1.9 KB/s），下载一律走加速前缀；
    /// Release 说明里写了「镜像：<url>」时优先用那个直链（应用存储 CDN，实测 1.6 MB/s）
    static let acceleratorPrefix = "https://gh-proxy.com/"
    private static let versionProbe = URL(
        string: "https://raw.githubusercontent.com/iwinkers/siji-menubar/main/build.sh")!
    /// 最新 Release，用来取安装包附件的直链
    private static let releaseAPI = URL(
        string: "https://api.github.com/repos/iwinkers/siji-menubar/releases/latest")!

    /// 本次查询到的安装包直链（Release 里的 .dmg 附件），没有就是 nil
    private(set) var downloadURL: URL?

    /// 后台预探结果缓存（版本号 + 探测时间），让点「检查更新」能秒回
    private var cachedRemote: (version: String, at: Date)?

    /// 面板玻璃浓度：滑杆值 0…0.6，0 = 纯系统毛玻璃，0.6 = 最磨砂
    @Published var glassVeil: Double {
        didSet {
            UserDefaults.standard.set(glassVeil, forKey: "glassVeil")
            onStateChange?()
        }
    }

    /// 正在下载的新版本号；nil 表示没有在下载
    @Published private(set) var downloadingVersion: String?
    @Published private(set) var downloadProgress: Double = 0
    @Published private(set) var downloadReceived: Double = 0
    @Published private(set) var downloadTotal: Double = 0

    private var downloadTask: URLSessionDownloadTask?
    private var downloadSession: URLSession?
    private var downloadDelegate: DownloadDelegate?
    /// 当前这轮更新用的参数（换源重试时要复用）
    private var updateTarget: URL?
    private var updateDest: URL?
    private var updateVersion: String?
    /// Release 里的 GitHub 原始地址：镜像/加速源失败时退回它
    private var updateFallback: URL?
    private var updateRetried = false
    private var lastByteAt = Date()
    private var stallTimer: Timer?
    private var userCancelled = false
    private var installCompletion: ((InstallOutcome) -> Void)?

    @Published var updateStatus: UpdateStatus = .idle

    var onStateChange: (() -> Void)?

    private var ticker: Timer?

    init() {
        launchAtLogin = LaunchAtLogin.isEnabled
        if let saved = UserDefaults.standard.object(forKey: "glassVeil") as? Double {
            glassVeil = min(max(saved, 0), GlassLevel.maxVeil)
        } else {
            // 老版本存的是三档字符串，换算成浓度
            let legacy = UserDefaults.standard.string(forKey: "glassLevel") ?? ""
            glassVeil = GlassLevel(rawValue: legacy)?.veil ?? 0
        }
        let fs = UserDefaults.standard.double(forKey: "menuBarFontSize")
        // 默认跟系统菜单栏文字同字号（13pt），这样一串文字跟旁边其它 App、时钟对齐
        menuBarFontSize = fs > 0 ? min(max(fs, Self.fontRange.lowerBound), Self.fontRange.upperBound) : Self.systemMenuBarFontSize
        let isz = UserDefaults.standard.double(forKey: "menuBarIconSize")
        menuBarIconSize = isz > 0 ? min(max(isz, Self.iconRange.lowerBound), Self.iconRange.upperBound) : 15
        autoUpdate = UserDefaults.standard.bool(forKey: "autoUpdate")
        // 预览自检用：假装正在下载，方便看进度卡长什么样
        if ProcessInfo.processInfo.environment["JIEQI_FAKE_DOWNLOAD"] == "1" {
            downloadingVersion = "1.0.20"
            downloadProgress = 0.42
            downloadReceived = 1_510_000
            downloadTotal = 3_600_000
        }
        // 截图自检用：JIEQI_GLASS=0.3 临时把玻璃浓度顶上去，不写盘
        if let raw = ProcessInfo.processInfo.environment["JIEQI_GLASS"], let value = Double(raw) {
            glassVeil = min(max(value, 0), GlassLevel.maxVeil)
        }
    }

    /// 本进程启动时加载的版本（进程内不会变）
    var runningVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    }

    /// 磁盘上安装包的版本：覆盖安装后进程还在跑旧代码时，靠它识别「已装新版」
    var currentVersion: String {
        let plist = Bundle.main.bundleURL.appendingPathComponent("Contents/Info.plist")
        if let data = try? Data(contentsOf: plist),
           let obj = try? PropertyListSerialization.propertyList(from: data, format: nil),
           let dict = obj as? [String: Any],
           let v = dict["CFBundleShortVersionString"] as? String, !v.isEmpty {
            return v
        }
        return runningVersion
    }

    /// 并发探测线上版本：build.sh 里的 VERSION 与 Release 的 tag 同时拉，取较大者
    private func probeRemoteVersion(timeout: TimeInterval = 8, _ done: @escaping (String?) -> Void) {
        let lock = NSLock()
        var buildVersion: String?
        var tagVersion: String?
        let group = DispatchGroup()

        func store(_ body: (inout String?, inout String?) -> Void) {
            lock.lock()
            body(&buildVersion, &tagVersion)
            lock.unlock()
        }

        var req = URLRequest(url: Self.versionProbe)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = timeout
        group.enter()
        URLSession.shared.dataTask(with: req) { data, _, _ in
            defer { group.leave() }
            guard let data, let text = String(data: data, encoding: .utf8),
                  let head = text.range(of: "VERSION=\"") else { return }
            let rest = text[head.upperBound...]
            guard let end = rest.firstIndex(of: "\"") else { return }
            let value = String(rest[..<end]).trimmingCharacters(in: .whitespaces)
            if !value.isEmpty { store { b, _ in b = value } }
        }.resume()

        var rel = URLRequest(url: Self.releaseAPI)
        rel.cachePolicy = .reloadIgnoringLocalCacheData
        rel.timeoutInterval = timeout
        rel.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        group.enter()
        URLSession.shared.dataTask(with: rel) { data, _, _ in
            defer { group.leave() }
            guard let data,
                  let obj = try? JSONSerialization.jsonObject(with: data),
                  let json = obj as? [String: Any],
                  let tag = json["tag_name"] as? String, !tag.isEmpty else { return }
            let cleaned = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
            store { _, t in t = cleaned }
        }.resume()

        group.notify(queue: .global()) {
            lock.lock()
            let build = buildVersion
            let tag = tagVersion
            lock.unlock()
            var remote = build ?? tag
            if let build, let tag, Self.isNewer(tag, than: build) { remote = tag }
            done(remote)
        }
    }

    /// 后台悄悄探一次，把结果缓存下来，点「检查更新」时就能立刻出结果
    func warmCheckForUpdates() {
        guard updateStatus != .checking else { return }
        probeRemoteVersion(timeout: 8) { [weak self] remote in
            Task { @MainActor in
                guard let self, let remote else { return }
                self.cachedRemote = (remote, Date())
            }
        }
    }

    /// - Parameter fresh: 手动点「检查更新」时传 true，绕过缓存直连线上，
    ///   否则刚发完版会被上一次探测的旧结果挡住（1 分钟内探过就复用缓存）
    func checkForUpdates(fresh: Bool = false,
                         completion: ((UpdateStatus, URL?) -> Void)? = nil) {
        guard updateStatus != .checking else { return }

        // 短时间内探过就先用缓存秒回，同时后台补一次；手动检查不吃这一套
        if !fresh, let cache = cachedRemote, Date().timeIntervalSince(cache.at) < 60 {
            warmCheckForUpdates()
            finishCheck(remote: cache.version, completion: completion)
            return
        }

        updateStatus = .checking
        downloadURL = nil
        probeRemoteVersion { [weak self] remote in
            Task { @MainActor in
                guard let self else { return }
                if let remote { self.cachedRemote = (remote, Date()) }
                self.finishCheck(remote: remote, completion: completion)
            }
        }
    }

    private func finishCheck(remote: String?, completion: ((UpdateStatus, URL?) -> Void)?) {
        guard let remote else {
            updateStatus = .failed
            completion?(updateStatus, nil)
            return
        }
        guard Self.isNewer(remote, than: currentVersion) else {
            updateStatus = .upToDate
            completion?(updateStatus, nil)
            return
        }
        // 只在新版本时才去拿安装包直链，失败也不影响「有新版本」的结论
        updateStatus = .newer(remote)
        resolveDownloadURL { url in
            self.downloadURL = url
            completion?(.newer(remote), url)
        }
    }

    /// 从最新 Release 里挑下载地址：说明里的「镜像：<url>」优先，
    /// 没有镜像就把 GitHub 附件地址套上国内加速前缀；原始地址留着兜底
    private func resolveDownloadURL(_ done: @escaping (URL?) -> Void) {
        var request = URLRequest(url: Self.releaseAPI)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 12
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        URLSession.shared.dataTask(with: request) { data, _, _ in
            var asset: URL?
            var mirror: URL?
            if let data,
               let obj = try? JSONSerialization.jsonObject(with: data),
               let json = obj as? [String: Any] {
                if let body = json["body"] as? String {
                    mirror = Self.mirrorURL(in: body)
                }
                for item in (json["assets"] as? [[String: Any]]) ?? [] {
                    guard let name = item["name"] as? String,
                          name.lowercased().hasSuffix(".dmg"),
                          let link = item["browser_download_url"] as? String,
                          let url = URL(string: link) else { continue }
                    asset = url
                    break
                }
            }
            Task { @MainActor in
                self.updateFallback = asset
                if let mirror { done(mirror); return }
                if let asset { done(Self.accelerated(asset)); return }
                done(nil)
            }
        }.resume()
    }

    /// Release 说明里的一行「镜像：https://…」
    private static func mirrorURL(in body: String) -> URL? {
        for raw in body.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.contains("镜像") || line.uppercased().contains("MIRROR") else { continue }
            guard let start = line.range(of: "https://") else { continue }
            let link = line[start.lowerBound...]
                .trimmingCharacters(in: CharacterSet(charactersIn: " >)）】"))
            if let url = URL(string: link) { return url }
        }
        return nil
    }

    /// 给 GitHub 地址套国内加速前缀（已经是别的域名就原样返回）
    static func accelerated(_ url: URL) -> URL {
        guard url.host == "github.com" else { return url }
        return URL(string: acceleratorPrefix + url.absoluteString) ?? url
    }

    static func isNewer(_ candidate: String, than current: String) -> Bool {
        func parts(_ s: String) -> [Int] {
            s.split(whereSeparator: { $0 == "." || $0 == "-" }).map { Int($0) ?? 0 }
        }
        let a = parts(candidate), b = parts(current)
        for i in 0..<max(a.count, b.count) {
            let l = i < a.count ? a[i] : 0
            let r = i < b.count ? b[i] : 0
            if l != r { return l > r }
        }
        return false
    }

    // MARK: - 自动更新

    /// 后台检查的定时器：查完再排 6 小时后的下一次
    private var autoUpdateTimer: Timer?
    /// 已经换好新版、等面板收起后重启
    private(set) var installedVersion: String?
    /// 新版换好后交给 AppDelegate 决定何时重启
    var onUpdateInstalled: (() -> Void)?

    func startAutoUpdateLoop() {
        guard autoUpdate else { return }
        scheduleAutoUpdate(after: 30)
    }

    func cancelAutoUpdateLoop() {
        autoUpdateTimer?.invalidate()
        autoUpdateTimer = nil
    }

    /// 下一次自动检查的时间：查成一次就睡 6 小时，网络或安装失败 15 分钟后再试
    private func scheduleAutoUpdate(after delay: TimeInterval) {
        autoUpdateTimer?.invalidate()
        let t = Timer(timeInterval: max(1, delay), repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.autoUpdate else { return }
                self.autoUpdateTick()
            }
        }
        t.tolerance = min(600, max(5, delay * 0.05))
        RunLoop.main.add(t, forMode: .common)
        autoUpdateTimer = t
    }

    /// 睡醒 / 到点各查一次：查到新版就直接装，不弹网页
    func autoUpdateTick() {
        guard autoUpdate, updateStatus != .checking, installedVersion == nil else { return }
        checkForUpdates { [weak self] status, url in
            guard let self else { return }
            switch status {
            case .newer(let version):
                guard let url else {
                    self.scheduleAutoUpdate(after: 6 * 3600)
                    return
                }
                self.installUpdate(from: url, version: version) { outcome in
                    // 装好就等重启，成功不再排下一轮；失败 15 分钟后再试，用户取消就不再打扰
                    switch outcome {
                    case .installed: break
                    case .failed: self.scheduleAutoUpdate(after: 15 * 60)
                    case .cancelled: break
                    }
                }
            case .upToDate:
                self.scheduleAutoUpdate(after: 6 * 3600)
            case .failed:
                self.scheduleAutoUpdate(after: 15 * 60)
            default:
                self.scheduleAutoUpdate(after: 6 * 3600)
            }
        }
    }

    private static let updateSession: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 30
        cfg.timeoutIntervalForResource = 900
        cfg.waitsForConnectivity = false
        return URLSession(configuration: cfg)
    }()

    nonisolated private static func dbg(_ text: String) {
        guard ProcessInfo.processInfo.environment["JIEQI_DEBUG"] == "1" else { return }
        FileHandle.standardError.write(Data(("[jieqi] " + text + "\n").utf8))
    }

    /// 取消正在进行的下载
    func cancelUpdate() {
        guard downloadTask != nil else { return }
        Self.dbg("用户取消下载")
        userCancelled = true
        downloadTask?.cancel()
    }

    /// 下载 DMG 并替换「应用程序」里的 App；只在本体就在「应用程序」里时动手
    func installUpdate(from url: URL, version: String, completion: @escaping (InstallOutcome) -> Void) {
        // 默认换「应用程序」里的那一份（名字跟着当前 bundle 走，别再写死旧名）；JIEQI_UPDATE_DEST 仅供自检时指向临时目录
        let hereURL = Bundle.main.bundleURL.resolvingSymlinksInPath().standardizedFileURL
        let destPath = ProcessInfo.processInfo.environment["JIEQI_UPDATE_DEST"] ?? hereURL.path
        let dest = URL(fileURLWithPath: destPath).resolvingSymlinksInPath()
        let here = hereURL
        Self.dbg("bundle=\(here.path) dest=\(dest.standardizedFileURL.path)")
        guard here == dest.standardizedFileURL, here.deletingLastPathComponent().path == "/Applications" else {
            Self.dbg("本体不在「应用程序」，跳过自动安装")
            completion(.failed)
            return
        }
        // 安装包不大但链路上可能很慢：单个请求 30 秒、整体给到 15 分钟
        let cacheDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("com.iwinkers.jieqi", isDirectory: true)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        let target = cacheDir.appendingPathComponent("jieqi-\(version).dmg")

        // 自检用：JIEQI_UPDATE_DMG 指向本地 DMG，跳过下载直接走安装
        if let local = ProcessInfo.processInfo.environment["JIEQI_UPDATE_DMG"] {
            Self.dbg("使用本地 DMG 自检：\(local)")
            try? FileManager.default.removeItem(at: target)
            let okCopy = (try? FileManager.default.copyItem(at: URL(fileURLWithPath: local), to: target)) != nil
            let ok = okCopy && Self.install(dmg: target, into: dest)
            if ok {
                installedVersion = version
                onUpdateInstalled?()
            }
            completion(ok ? .installed : .failed)
            return
        }

        guard downloadTask == nil else { return }
        installCompletion = completion
        updateTarget = target
        updateDest = dest
        updateVersion = version
        updateRetried = false
        userCancelled = false
        downloadingVersion = version
        downloadProgress = 0
        downloadReceived = 0
        downloadTotal = 0
        startDownload(from: url)
    }

    /// 真正发起下载：带一个「10 秒没新字节就放弃」的看门狗，卡住就换下一个源
    private func startDownload(from url: URL) {
        let target = updateTarget
        let dest = updateDest
        let version = updateVersion
        guard let target, let dest, let version else { return }
        lastByteAt = Date()
        let delegate = DownloadDelegate(
            onProgress: { [weak self] fraction, received, total in
                Task { @MainActor in
                    guard let self, self.downloadingVersion != nil else { return }
                    self.downloadProgress = fraction
                    self.downloadReceived = Double(received)
                    self.downloadTotal = Double(total)
                    self.lastByteAt = Date()
                }
            },
            onFinish: { [weak self] result in
                Task { @MainActor in
                    self?.finishDownload(result, target: target, dest: dest, version: version)
                }
            })

        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 30
        cfg.timeoutIntervalForResource = 900
        cfg.waitsForConnectivity = false
        let session = URLSession(configuration: cfg, delegate: delegate, delegateQueue: nil)
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        let task = session.downloadTask(with: request)
        downloadDelegate = delegate
        downloadSession = session
        downloadTask = task
        Self.dbg("开始下载 \(url.absoluteString)")
        task.resume()
        stallTimer?.invalidate()
        let watchdog = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.downloadTask != nil else { return }
                guard Date().timeIntervalSince(self.lastByteAt) > 10 else { return }
                Self.dbg("下载 10 秒没动静，换源")
                self.stallTimer?.invalidate()
                self.downloadTask?.cancel()
            }
        }
        RunLoop.main.add(watchdog, forMode: .common)
        stallTimer = watchdog
    }

    /// 下载收尾：取消/失败只清状态，成功就先落盘再换包
    private func finishDownload(_ result: Result<URL, Error>, target: URL, dest: URL, version: String) {
        let completion = installCompletion
        stallTimer?.invalidate()
        stallTimer = nil
        installCompletion = nil
        downloadTask = nil
        downloadSession?.finishTasksAndInvalidate()
        downloadSession = nil
        downloadDelegate = nil
        downloadingVersion = nil
        downloadProgress = 0

        switch result {
        case .failure(let error):
            let cancelled = (error as? URLError)?.code == .cancelled && userCancelled
            Self.dbg("下载失败：\(error.localizedDescription) cancelled=\(cancelled)")
            // 镜像/加速源卡住或断了：换 Release 里的原始地址再试一次
            if !cancelled, !updateRetried, let fallback = updateFallback {
                updateRetried = true
                Self.dbg("换源重试：\(fallback.absoluteString)")
                installCompletion = completion
                downloadingVersion = version
                downloadProgress = 0
                downloadReceived = 0
                downloadTotal = 0
                startDownload(from: fallback)
                return
            }
            userCancelled = false
            completion?(cancelled ? .cancelled : .failed)
        case .success(let tmp):
            let fm = FileManager.default
            try? fm.removeItem(at: target)
            guard (try? fm.moveItem(at: tmp, to: target)) != nil else {
                completion?(.failed)
                return
            }
            Task.detached { [weak self] in
                let ok = Self.install(dmg: target, into: dest)
                await MainActor.run {
                    guard let self else { return }
                    if ok {
                        self.installedVersion = version
                        self.onUpdateInstalled?()
                    }
                    completion?(ok ? .installed : .failed)
                }
            }
        }
    }

    /// 挂载 DMG，把新包 ditto 到临时目录再整体替换；任何一步失败都回滚旧包
    nonisolated private static func install(dmg: URL, into dest: URL) -> Bool {
        let fm = FileManager.default
        var succeeded = false
        // 任一步失败都清掉缓存里的安装包，避免下次同名覆盖前残留旧 DMG
        defer { if !succeeded { try? fm.removeItem(at: dmg) } }
        let mount = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("jieqi-mnt")
        try? fm.removeItem(at: mount)
        try? fm.createDirectory(at: mount, withIntermediateDirectories: true)
        func run(_ tool: String, _ args: [String]) -> Bool {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: tool)
            p.arguments = args
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            do { try p.run() } catch { return false }
            p.waitUntilExit()
            return p.terminationStatus == 0
        }
        dbg("dmg=\(dmg.path) size=\(((try? fm.attributesOfItem(atPath: dmg.path))?[.size] as? Int) ?? -1)")
        guard run("/usr/bin/hdiutil", ["attach", dmg.path, "-nobrowse", "-readonly", "-mountpoint", mount.path]) else {
            dbg("hdiutil attach 失败")
            return false
        }
        defer { _ = run("/usr/bin/hdiutil", ["detach", mount.path, "-quiet"]) }
        // 安装包里的 App 名字随版本可能变（节气 → 四季），按目录里实际的 .app 找
        let inner = (try? fm.contentsOfDirectory(at: mount, includingPropertiesForKeys: nil))?
            .first { $0.pathExtension == "app" }
        guard let src = inner, fm.fileExists(atPath: src.path) else {
            dbg("DMG 里没有 .app")
            return false
        }
        let stage = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("jieqi-stage.app")
        try? fm.removeItem(at: stage)
        guard run("/usr/bin/ditto", [src.path, stage.path]) else {
            dbg("ditto 到临时目录失败")
            return false
        }
        let backup = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("jieqi-backup.app")
        try? fm.removeItem(at: backup)
        let movedOld = (try? fm.moveItem(at: dest, to: backup)) != nil
        do {
            try fm.moveItem(at: stage, to: dest)
        } catch {
            dbg("替换失败：\(error.localizedDescription)")
            if movedOld { _ = try? fm.moveItem(at: backup, to: dest) }
            return false
        }
        try? fm.removeItem(at: backup)
        try? fm.removeItem(at: dmg)
        // 万一这份 DMG 是浏览器下载的，包里会带隔离标记，装完就打不开：顺手清掉
        _ = run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", dest.path])
        succeeded = true
        return true
    }

    /// 新版已换到「应用程序」：等本进程真的退出，再让系统把新的一版拉起来。
    /// 原来固定 sleep 1 秒会跟「单实例」判断抢跑——新实例起来时旧实例还在，
    /// 新实例就把自己退掉，旧实例随后也退出，看起来就是「更新完 App 没了」。
    func relaunch() {
        let path = Bundle.main.bundleURL.path
        let pid = ProcessInfo.processInfo.processIdentifier
        let script = """
        i=0
        while kill -0 \(pid) 2>/dev/null && [ $i -lt 200 ]; do sleep 0.1; i=$((i+1)); done
        sleep 0.4
        /usr/bin/open "\(path)"
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", script]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
        NSApp.terminate(nil)
    }

    var snapshot: (current: TermMoment, next: TermMoment)? {
        SolarTerms.current(now: now)
    }

    /// 面板里正在看的那一个节气：默认跟随“当前节气”
    var focused: (moment: TermMoment, isCurrent: Bool)? {
        guard let snap = snapshot else { return nil }
        if let idx = selectedIndex, let date = SolarTerms.nearest(index: idx, to: now) {
            return (TermMoment(index: idx, date: date), idx == snap.current.index)
        }
        return (snap.current, true)
    }

    /// 面板打开时才走节拍。面板里 天/小时/分 级别的倒计时按分钟对齐即可，
    /// 只有最后一小时内文案会显示秒，这时才逐秒刷新，省掉 59/60 的无谓重绘。
    func startTicking() {
        scheduleTick()
    }

    func stopTicking() {
        ticker?.invalidate()
        ticker = nil
    }

    /// 面板重新出现 / 唤醒后立即对一次时
    func resync() {
        now = Date()
        if ticker != nil { scheduleTick() }
    }

    private func scheduleTick() {
        ticker?.invalidate()
        now = Date()
        let interval = nextTickInterval(from: now)
        let t = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                self.now = Date()
                self.scheduleTick()
            }
        }
        // 给系统留合并唤醒的余地，别让每一次都精确到毫秒踩点
        t.tolerance = min(1.0, interval * 0.1)
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    /// 面板文案只到「天」，所以只在跨天（第 N 天 / 还有 N 天）、交节、过零点（「今天」标记）时醒一次
    private func nextTickInterval(from reference: Date) -> TimeInterval {
        guard let snap = snapshot else { return 3600 }
        var points: [Date] = [snap.next.date]
        let elapsed = reference.timeIntervalSince(snap.current.date)
        if elapsed >= 0 {
            let n = (elapsed / 86400).rounded(.down) + 1
            points.append(snap.current.date.addingTimeInterval(n * 86400))
        }
        if let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: reference),
           let midnight = Calendar.current.date(bySettingHour: 0, minute: 0, second: 5, of: tomorrow) {
            points.append(midnight)
        }
        let next = points.filter { $0 > reference }.min() ?? reference.addingTimeInterval(3600)
        return max(0.5, next.timeIntervalSince(reference) + 0.2)
    }

    /// 菜单栏文字要显示今天的单词 / 成语时，从这里取文案（由 AppDelegate 接到合并后的单词模型上）
    var wordTitleProvider: (() -> String)?
    var idiomTitleProvider: (() -> String)?

    /// 菜单栏固定显示：节气 · 实时月相 · 今天的单词 · 今天的成语
    struct MenuBarParts {
        var term: String?
        var phase: String?
        var phaseAngle: Double = 0
        var word: String?
        var idiom: String?
    }

    func menuBarParts() -> MenuBarParts {
        var parts = MenuBarParts()
        parts.term = snapshot?.current.info.name
        let today = sky
        parts.phaseAngle = today.phaseAngle
        parts.phase = today.phaseName.isEmpty ? nil : today.phaseName
        if let word = wordTitleProvider?(), !word.isEmpty { parts.word = word }
        if let idiom = idiomTitleProvider?(), !idiom.isEmpty { parts.idiom = idiom }
        return parts
    }

    func menuBarTitle() -> String {
        var parts: [String] = []
        if let name = snapshot?.current.info.name { parts.append(name) }
        let phase = sky.phaseName
        if !phase.isEmpty { parts.append(phase) }
        if let word = wordTitleProvider?(), !word.isEmpty { parts.append(word) }
        if let idiom = idiomTitleProvider?(), !idiom.isEmpty { parts.append(idiom) }
        return parts.joined(separator: " · ")
    }
}

/// 开机自启：用 ~/Library/LaunchAgents 里的 LaunchAgent。
/// 只写 plist 是不够的——macOS 会把这个后台项记成 disabled，登录时直接跳过、什么都不发生。
/// 所以开启时一定要 `launchctl enable` 清掉停用记录，再 `bootstrap` 真正加载进 gui 会话；
/// 启动时也自愈一次：用户明明开着自启、却被系统停用的，自动恢复。
enum LaunchAtLogin {
    static let label = "com.iwinkers.jieqi"

    private static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/com.iwinkers.jieqi.plist")
    }

    private static var domain: String { "gui/\(getuid())" }

    /// 已开启 = plist 在，且没被系统停用
    static var isEnabled: Bool {
        guard FileManager.default.fileExists(atPath: plistURL.path) else { return false }
        return !isDisabled()
    }

    static var statusText: String {
        let exists = FileManager.default.fileExists(atPath: plistURL.path)
        return "plist=\(exists ? "yes" : "no") disabled=\(isDisabled() ? "yes" : "no") loaded=\(isLoaded() ? "yes" : "no")"
    }

    /// 被系统停用？`launchctl print-disabled` 里能看到 "label" => disabled
    private static func isDisabled() -> Bool {
        let out = run(["/bin/launchctl", "print-disabled", domain])
        return out.contains("\"\(label)\" => disabled")
    }

    /// 服务是否已经在 gui 会话里加载
    private static func isLoaded() -> Bool {
        run(["/bin/launchctl", "print", "\(domain)/\(label)"]).contains("path = ")
    }

    /// 当前加载的实例 pid（没有则 0）
    private static func loadedPID() -> pid_t {
        for line in run(["/bin/launchctl", "print", "\(domain)/\(label)"]).components(separatedBy: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("pid = ") { return pid_t(Int(t.dropFirst(6).trimmingCharacters(in: .whitespaces)) ?? 0) }
        }
        return 0
    }

    /// 启动时自愈：plist 在但被停用 / 没加载，就修好，保证下次登录真的会起来
    static func repairIfNeeded() {
        guard FileManager.default.fileExists(atPath: plistURL.path) else { return }
        _ = run(["/bin/launchctl", "enable", "\(domain)/\(label)"])
        if !isLoaded() {
            _ = run(["/bin/launchctl", "bootstrap", domain, plistURL.path])
        }
    }

    static func set(_ enabled: Bool) {
        if enabled {
            writePlist()
            // 关键：清掉系统记下的 disabled，否则登录时 launchd 直接跳过
            _ = run(["/bin/launchctl", "enable", "\(domain)/\(label)"])
            if !isLoaded() {
                _ = run(["/bin/launchctl", "bootstrap", domain, plistURL.path])
            }
        } else {
            // 如果现在跑的正是这个 LaunchAgent 拉起来的实例，bootout 会把自己杀掉，跳过
            if loadedPID() != getpid() {
                _ = run(["/bin/launchctl", "bootout", "\(domain)/\(label)"])
            }
            try? FileManager.default.removeItem(at: plistURL)
        }
    }

    private static func writePlist() {
        let exec = Bundle.main.executablePath ?? ""
        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": [exec],
            "RunAtLoad": true,
            "ProcessType": "Interactive",
            "LimitLoadToSessionType": "Aqua"
        ]
        try? FileManager.default.createDirectory(
            at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
            try? data.write(to: plistURL)
        }
    }

    @discardableResult
    private static func run(_ args: [String]) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: args[0])
        p.arguments = Array(args.dropFirst())
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(data: data, encoding: .utf8) ?? ""
    }
}

/// 十二时辰：子时 23–01、丑时 01–03 …… 亥时 21–23，每两小时换一个
enum Shichen {
    static let names = ["子时", "丑时", "寅时", "卯时", "辰时", "巳时",
                        "午时", "未时", "申时", "酉时", "戌时", "亥时"]

    /// 某个时刻落在第几个时辰（0 = 子时）
    static func index(at date: Date) -> Int {
        (Calendar.current.component(.hour, from: date) + 1) % 24 / 2
    }

    static func name(at date: Date) -> String { names[index(at: date)] }

    /// 该时辰的钟点区间，如 子时 → 23:00–01:00
    static func range(at index: Int) -> String {
        let start = (index * 2 + 23) % 24
        return String(format: "%02d:00–%02d:00", start, (start + 2) % 24)
    }
}
