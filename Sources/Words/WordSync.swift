import Cocoa
import WebKit

// MARK: - 账号同步（WKWebView 内 SSO 登录 + 页面上下文取数）

final class SyncManager: NSObject, WKNavigationDelegate {
    static let shared = SyncManager()

    private var webView: WKWebView?
    private var window: NSWindow?
    private var pollTimer: Timer?
    private var attempts = 0
    private var maxAttempts = 1
    private var finished = false
    private var completion: ((Result<[Word], SyncError>) -> Void)?

    var isBusy: Bool { completion != nil }

    func start(interactive: Bool, completion: @escaping (Result<[Word], SyncError>) -> Void) {
        if isBusy {
            // 手动登录优先：把还在后台等的静默同步顶掉，否则点了菜单什么都不会发生
            if interactive {
                finish(.failure(SyncError("已切换为手动登录")))
            } else {
                completion(.failure(SyncError("同步正在进行中")))
                return
            }
        }
        self.completion = completion
        self.finished = false
        self.attempts = 0
        self.maxAttempts = interactive ? 120 : 90  // 交互等 2 分钟；静默也给足 70 秒以上，避免冷启动必然超时

        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        cfg.preferences.javaScriptCanOpenWindowsAutomatically = true

        let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: 520, height: 760), configuration: cfg)
        wv.navigationDelegate = self
        webView = wv

        if interactive {
            let win = NSWindow(contentRect: wv.frame,
                               styleMask: [.titled, .closable],
                               backing: .buffered,
                               defer: false)
            win.title = "登录后自动同步（关闭窗口即取消）"
            win.contentView = wv
            win.isReleasedWhenClosed = false
            win.delegate = self
            win.center()
            win.level = .floating
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            window = win
        }

        wv.load(URLRequest(url: URL(string: siteURLString)!))
        startPolling(interval: interactive ? 1.5 : 1.0)
    }

    private func startPolling(interval: TimeInterval) {
        pollTimer?.invalidate()
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            self?.tick()
        }
        pollTimer = t
        RunLoop.main.add(t, forMode: .common)
    }

    private var debug: Bool { ProcessInfo.processInfo.environment["SIJI_DEBUG_SYNC"] != nil }

    private func tick() {
        guard !finished else { return }
        if debug, attempts % 5 == 0 { print("sync-debug: tick \(attempts) url=\(webView?.url?.absoluteString ?? "-")") }
        attempts += 1
        if attempts > maxAttempts {
            finish(.failure(SyncError(onSite
                ? "超时：页面已回到站点，但没拿到今日词表，稍后再试"
                : "还没登录：请在弹出的窗口里完成登录")))
            return
        }
        probe()
    }

    /// 当前是不是已经回到站点页面（还在 accounts.doubao.com 就是没登录完）
    private var onSite: Bool {
        guard let host = webView?.url?.host else { return false }
        return host.hasSuffix("doubao.link")
    }

    private func probe() {
        guard let wv = webView, !finished else { return }
        // 登录还没完成：页面在 SSO 上，跨域 fetch 必然失败，等它跳回来再取
        guard onSite else { return }
        let js = """
        const m = document.cookie.match(/(?:^|; )suda-csrf-token=([^;]+)/);
        const headers = {};
        if (m) { headers['x-suda-csrf-token'] = decodeURIComponent(m[1]); }
        try {
            const res = await fetch(API, {credentials: 'include', headers: headers});
            if (!res.ok) { return {ok: false, status: res.status}; }
            const j = await res.json();
            return {ok: true, data: j};
        } catch (e) {
            return {ok: false, error: String(e)};
        }
        """
        wv.callAsyncJavaScript(js, arguments: ["API": apiURLString], in: nil, in: .page) { [weak self] result in
            guard let self, !self.finished else { return }
            switch result {
            case .success(let value):
                if self.debug { print("sync-debug: probe=\(value)") }
                guard let dict = value as? [String: Any], let ok = dict["ok"] as? Bool else { return }
                guard ok else { return }
                guard let data = dict["data"] as? [String: Any],
                      let arr = data["words"] as? [[String: Any]] else { return }
                let words: [Word] = arr.compactMap { d in
                    guard let w = d["w"] as? String else { return nil }
                    return Word(w: w,
                                us: (d["ph"] as? String) ?? "",
                                uk: "",
                                m: (d["m"] as? String) ?? "",
                                p: (d["phraseEn"] as? String),
                                pc: (d["phraseCn"] as? String),
                                e: (d["en"] as? String),
                                ec: (d["cn"] as? String))
                }
                if words.isEmpty {
                    // 页面返回了但词表为空：按失败收尾，保留本地旧词表，别一直轮询到超时
                    self.finish(.failure(SyncError("今日词表为空，保留上次词表")))
                    return
                }
                self.finish(.success(words))
            case .failure(let error):
                if self.debug { print("sync-debug: js failure \(error)") }
                return
            }
        }
    }

    /// 面板/菜单切到手动登录时，先把后台那次静默同步停掉
    func cancelRunning(reason: String = "已切换为手动登录") {
        guard isBusy else { return }
        finish(.failure(SyncError(reason)))
    }

    private func finish(_ result: Result<[Word], SyncError>) {
        if ProcessInfo.processInfo.environment["SIJI_DEBUG_SYNC"] != nil {
            print("sync-debug: finish \(result) hasWindow=\(window != nil)")
        }
        guard !finished else { return }
        finished = true
        pollTimer?.invalidate()
        pollTimer = nil
        let cb = completion
        completion = nil
        window?.orderOut(nil)
        window?.delegate = nil
        window = nil
        webView?.navigationDelegate = nil
        webView = nil
        cb?(result)
    }
}

extension SyncManager: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        if ProcessInfo.processInfo.environment["SIJI_DEBUG_SYNC"] != nil {
            print("sync-debug: windowWillClose finished=\(finished) hasCompletion=\(completion != nil)")
        }
        if !finished && completion != nil {
            finish(.failure(SyncError("已取消登录")))
        }
    }
}

// MARK: - 本地同步缓存

enum SyncStore {
    static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory())
        let dir = base.appendingPathComponent("Siji", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("sync.json")
    }

    static func load() -> SyncDay? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? JSONDecoder().decode(SyncDay.self, from: data)
    }

    static func save(_ day: SyncDay) {
        if let data = try? JSONEncoder().encode(day) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}

