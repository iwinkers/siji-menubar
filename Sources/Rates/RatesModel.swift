import Foundation
import Combine

/// 「汇率」那一页的数据：100 元人民币能换到多少黄金 / 新台币 / 土耳其里拉 / 美元。
///
/// - 货币：exchangerate-api 的免费接口（人民币为基准，一天一更新，不用 key）
/// - 黄金：新浪的黄金 T+D，直接是「元/克」
/// 两个源都拉，各自成功就各自更新；全失败时用内置的最近一次牌价兜底，
/// 页脚会标明「离线牌价」，不空着也不编数。
final class RatesModel: ObservableObject {

    /// 一份牌价：都以「1 元人民币」为基准
    struct Snapshot {
        var goldCNYPerGram: Double   // 黄金 T+D 元/克
        var twd: Double              // 1 CNY = x TWD
        var lira: Double             // 1 CNY = x TRY
        var usd: Double              // 1 CNY = x USD
        var at: Date

        func amount(_ kind: Kind) -> Double {
            switch kind {
            case .gold: return 100 / goldCNYPerGram
            case .twd: return 100 * twd
            case .lira: return 100 * lira
            case .usd: return 100 * usd
            }
        }
    }

    enum Kind: String, CaseIterable, Identifiable {
        case gold, twd, lira, usd

        var id: String { rawValue }

        var title: String {
            switch self {
            case .gold: return "黄金"
            case .twd: return "新台币"
            case .lira: return "土耳其里拉"
            case .usd: return "美元"
            }
        }

        var unit: String {
            switch self {
            case .gold: return "克"
            case .twd, .lira, .usd: return ""
            }
        }

        /// 小数位：黄金按克算，要三位才看得出差别
        var digits: Int {
            switch self {
            case .gold: return 3
            default: return 2
            }
        }

        /// 图标用 emoji：黄金用金币，货币用对应国旗
        var emoji: String {
            switch self {
            case .gold: return "🪙"
            case .twd: return "🇨🇳"
            case .lira: return "🇹🇷"
            case .usd: return "🇺🇸"
            }
        }

        var symbol: String {
            switch self {
            case .gold: return "seal.fill"
            case .twd: return "dollarsign.circle"
            case .lira: return "turkishlirasign.circle"
            case .usd: return "dollarsign.circle.fill"
            }
        }

        var accent: (Double, Double, Double) {
            switch self {
            case .gold: return (0.84, 0.65, 0.22)
            case .twd: return (0.33, 0.52, 0.80)
            case .lira: return (0.55, 0.45, 0.76)
            case .usd: return (0.26, 0.62, 0.47)
            }
        }
    }

    static let shared = RatesModel()

    /// 2026-12-28 凌晨牌价：黄金 T+D 785.35 元/克、1 CNY = 4.936 TWD / 7.7269 TRY / 0.14912 USD。
    /// 只在网络全挂的时候用。
    static let fallback = Snapshot(goldCNYPerGram: 785.35, twd: 4.936, lira: 7.7269,
                                   usd: 0.14912, at: Date(timeIntervalSince1970: 1_798_400_000))

    @Published private(set) var snap: Snapshot
    @Published private(set) var refreshing = false
    @Published private(set) var offline = false
    @Published private(set) var note: String?

    private var lastTry: Date?
    /// 失败后只自动重试一次，避免死循环打接口
    private var retriedOnce = false
    private var running = false
    private var timer: Timer?

    /// 牌价存盘，重开 App 时 24 小时内直接沿用，不重复请求
    private static let cacheKey = "rates.snapshot.v1"

    private init() {
        if let saved = Self.loadCache() {
            snap = saved
            offline = false
        } else {
            snap = Self.fallback
            offline = true
        }
    }

    private static func loadCache() -> Snapshot? {
        guard let d = UserDefaults.standard.dictionary(forKey: cacheKey),
              let g = d["gold"] as? Double, g > 0,
              let t = d["twd"] as? Double, t > 0,
              let l = d["lira"] as? Double, l > 0,
              let u = d["usd"] as? Double, u > 0,
              let at = d["at"] as? Double else { return nil }
        return Snapshot(goldCNYPerGram: g, twd: t, lira: l, usd: u,
                        at: Date(timeIntervalSince1970: at))
    }

    private func saveCache(_ s: Snapshot) {
        UserDefaults.standard.set([
            "gold": s.goldCNYPerGram, "twd": s.twd, "lira": s.lira, "usd": s.usd,
            "at": s.at.timeIntervalSince1970
        ], forKey: Self.cacheKey)
    }

    /// 页面上显示用文本：外币按 100 单位折人民币，黄金按 1 克折人民币
    func valueText(_ kind: Kind) -> String {
        switch kind {
        case .gold: return String(format: "%.2f 元", snap.goldCNYPerGram)
        case .twd: return String(format: "%.2f 元", 100 / snap.twd)
        case .lira: return String(format: "%.2f 元", 100 / snap.lira)
        case .usd: return String(format: "%.2f 元", 100 / snap.usd)
        }
    }

    /// 「1 克 785.35 元」这类反向单价，副标题用
    func detailText(_ kind: Kind) -> String {
        switch kind {
        case .gold:
            return String(format: "1 克价 · 100 元 ≈ %.3f 克", 100 / snap.goldCNYPerGram)
        case .twd:
            return String(format: "1 元 = %.3f 新台币", snap.twd)
        case .lira:
            return String(format: "1 元 = %.3f 里拉", snap.lira)
        case .usd:
            return String(format: "1 元 = %.4f 美元", snap.usd)
        }
    }

    var updatedText: String {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return "更新 \(f.string(from: snap.at))"
    }

    // MARK: - 每日 08:00（北京时间）刷新

    private static var shanghai: TimeZone { TimeZone(identifier: "Asia/Shanghai") ?? .current }

    private static var shanghaiCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = shanghai
        return cal
    }

    /// 最近一个已经过去的北京时间 08:00
    static func lastCutoff(now: Date = Date()) -> Date {
        let cal = shanghaiCalendar
        let c = cal.dateComponents([.year, .month, .day], from: now)
        guard let today8 = cal.date(from: DateComponents(year: c.year, month: c.month, day: c.day, hour: 8)) else {
            return now
        }
        return now >= today8 ? today8 : (cal.date(byAdding: .day, value: -1, to: today8) ?? today8)
    }

    /// 下一个北京时间 08:00
    static func nextCutoff(now: Date = Date()) -> Date {
        let cal = shanghaiCalendar
        let today8 = lastCutoff(now: now)
        let next = cal.date(byAdding: .day, value: 1, to: today8) ?? today8.addingTimeInterval(86_400)
        return next > now ? next : next.addingTimeInterval(86_400)
    }

    /// 页面出现时调：跨过 08:00 之后还没拉过，才去拉
    func refreshIfDue() {
        if snap.at >= Self.lastCutoff() { return }
        refresh()
    }

    /// 挂一个定时器，到下一个北京时间 08:00 自动拉一次，然后继续排第二天
    func scheduleDailyRefresh() {
        timer?.invalidate()
        let next = Self.nextCutoff()
        let t = Timer(fire: next, interval: 0, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.refresh()
            self.scheduleDailyRefresh()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// 手动点刷新时把「已重试」标记清掉，自动重试仍然只加一次
    func refresh(userInitiated: Bool = false) {
        guard !running else { return }
        if userInitiated { retriedOnce = false }
        running = true
        refreshing = true
        lastTry = Date()

        var gold: Double?
        var twd: Double?
        var lira: Double?
        var usd: Double?
        let group = DispatchGroup()
        let lock = NSLock()

        // 黄金 T+D（元/克）；新浪要带 Referer，否则 403
        group.enter()
        var goldReq = URLRequest(url: URL(string: "https://hq.sinajs.cn/list=gds_AUTD")!)
        goldReq.setValue("https://finance.sina.com.cn", forHTTPHeaderField: "Referer")
        goldReq.timeoutInterval = 15
        goldReq.cachePolicy = .reloadIgnoringLocalCacheData
        URLSession.shared.dataTask(with: goldReq) { data, _, _ in
            defer { group.leave() }
            guard let data, let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii),
                  let q1 = text.firstIndex(of: "\""),
                  let q2 = text[text.index(after: q1)...].firstIndex(of: "\"") else { return }
            let body = text[text.index(after: q1)..<q2]
            let first = body.split(separator: ",").first.map(String.init) ?? ""
            if let v = Double(first), v > 0 { lock.lock(); gold = v; lock.unlock() }
        }.resume()

        // 货币：人民币为基准
        group.enter()
        var fxReq = URLRequest(url: URL(string: "https://open.er-api.com/v6/latest/CNY")!)
        fxReq.timeoutInterval = 15
        fxReq.cachePolicy = .reloadIgnoringLocalCacheData
        URLSession.shared.dataTask(with: fxReq) { data, _, _ in
            defer { group.leave() }
            guard let data,
                  let obj = try? JSONSerialization.jsonObject(with: data),
                  let json = obj as? [String: Any],
                  let rates = json["rates"] as? [String: Any] else { return }
            func take(_ code: String) -> Double? {
                if let v = rates[code] as? Double { return v }
                if let n = rates[code] as? NSNumber { return n.doubleValue }
                return nil
            }
            lock.lock()
            twd = take("TWD"); lira = take("TRY"); usd = take("USD")
            lock.unlock()
        }.resume()

        group.notify(queue: .main) { [weak self] in
            guard let self else { return }
            lock.lock()
            let g = gold, t = twd, l = lira, u = usd
            lock.unlock()

            var next = self.snap
            var changed = false
            if let g { next.goldCNYPerGram = g; changed = true }
            if let t, t > 0 { next.twd = t; changed = true }
            if let l, l > 0 { next.lira = l; changed = true }
            if let u, u > 0 { next.usd = u; changed = true }
            if changed {
                next.at = Date()
                self.saveCache(next)
            }
            self.snap = next
            if changed {
                self.retriedOnce = false
            } else if !self.retriedOnce {
                // 单源接口偶尔抽风（限流/慢）：隔 1.5 秒自动再拉一次，别立刻判定离线
                self.retriedOnce = true
                self.running = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                    guard let self else { return }
                    self.refresh()
                }
                return
            }
            self.offline = !changed
            self.note = changed ? nil : "暂时拿不到线上牌价"
            self.refreshing = false
            self.running = false
        }
    }
}
