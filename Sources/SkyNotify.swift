import Foundation
import UserNotifications

/// 日出日落 / 月升月落的本地通知。
/// 打开开关后按当前定位把未来几天的事件逐条排进系统的通知队列，
/// 换位置、改开关、隔天再打开面板都会重排一遍（旧的先清掉，不会重复弹）。
final class SkyNotify {
    static let shared = SkyNotify()

    /// 往后排几天：7 天够用，也不至于一次塞太多条
    private static let days = 7
    /// 已经过去的事件不再排（留 30 秒余量，避免排一条马上就要弹的）
    private static let minLead: TimeInterval = 30
    private let prefix = "siji.sky."
    /// 节日提醒用另一条前缀，清理和自检能分开看
    private let festPrefix = "siji.fest."
    /// 节日当天几点弹：早上 9 点，当天开工前能看到
    private static let festivalHour = 9
    /// 天象通知优先：天象 7 天滚动、每小时重排，名额给足；系统对单 App 待发队列
    /// 有静默上限（实测超出的部分不报错直接丢弃），天象排最近的 16 条足够覆盖一周。
    private static let maxSky = 16
    /// 节日是一年一批、不会自动补位，但本版按用户要求「优先保天象」：
    /// 节日只在队列里天象之外的空余名额内排最近的几个，远期节日不硬塞，免得把天象顶掉。
    private static let maxFestival = 4
    private var syncing = false
    private var queued = false

    /// 上一批已提交进系统队列的 identifier。系统隔离视图有时读不到旧 pending，
    /// 光靠 API 列表会把同名条目当成缺额重复 add；这份本地基线用于补这个缺口。
    /// 每轮排程完成后用本批 wanted 全量覆盖，不无限累积。
    private var baseline: Set<String> {
        get { Set(defaults.stringArray(forKey: "notify.baseline") ?? []) }
        set { defaults.set(Array(newValue), forKey: "notify.baseline") }
    }

    private var center: UNUserNotificationCenter { .current() }
    private var defaults: UserDefaults { .standard }

    private init() {}

    // MARK: - 开关

    var sunEnabled: Bool {
        get { flag("notify.sun") }
        set { defaults.set(newValue, forKey: "notify.sun"); resync() }
    }

    var moonEnabled: Bool {
        get { flag("notify.moon") }
        set { defaults.set(newValue, forKey: "notify.moon"); resync() }
    }

    /// 节日当天提醒（元旦、春节、中秋…那一套，跟 App 里「节日」页同一份清单）
    var festivalEnabled: Bool {
        get { flag("notify.festival") }
        set { defaults.set(newValue, forKey: "notify.festival"); resync() }
    }

    /// 默认开着：没存过就按开算，用户点掉才关
    private func flag(_ key: String) -> Bool {
        defaults.object(forKey: key) == nil ? true : defaults.bool(forKey: key)
    }

    var anyEnabled: Bool { sunEnabled || moonEnabled || festivalEnabled }

    /// 授权在系统里丢了（每次发版重新签名后 macOS 会把通知授权退回「未询问」）。
    /// 记一下「已经拿到过」，之后启动就不再自动弹框打扰，改在菜单里提示一次。
    var grantedOnce: Bool {
        get { defaults.bool(forKey: "notify.grantedOnce") }
        set { defaults.set(newValue, forKey: "notify.grantedOnce") }
    }

    /// 需要用户去系统设置里重新打开通知（菜单据此显示一行提示）
    private(set) var needsPermission = false

    /// 现在拿到的只是 provisional（静默）授权：通知照常进队列、进通知中心，但不会弹横幅。
    /// 菜单据此给一行「开启横幅提醒」，升级成全套授权。
    var provisionalOnly: Bool {
        get { defaults.bool(forKey: "notify.provisional") }
        set { defaults.set(newValue, forKey: "notify.provisional") }
    }

    /// 用户主动点了「开启横幅提醒」：这时才向系统要 alert + sound（会弹一次系统框）
    func upgradeToAlerts(done: ((Bool) -> Void)? = nil) {
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            DispatchQueue.main.async {
                if granted {
                    self.grantedOnce = true
                    self.provisionalOnly = false
                    self.needsPermission = false
                }
                self.resync()
                done?(granted)
            }
        }
    }

    /// 只读自检：打印系统里此刻的授权状态，不发起任何请求
    func describeStatus(done: (() -> Void)? = nil) {
        center.getNotificationSettings { settings in
            let name: String
            switch settings.authorizationStatus {
            case .notDetermined: name = "notDetermined"
            case .denied: name = "denied"
            case .authorized: name = "authorized"
            case .provisional: name = "provisional"
            case .ephemeral: name = "ephemeral"
            @unknown default: name = "unknown"
            }
            print("notify-status authorization=\(name) grantedOnce=\(self.grantedOnce) needsPermission=\(self.needsPermission) sun=\(self.sunEnabled) moon=\(self.moonEnabled) festival=\(self.festivalEnabled)")
            DispatchQueue.main.async { done?() }
        }
    }

    /// 启动时：开关开着还没授权就趁这次问一次，之后不再反复弹
    func requestIfEnabled() {
        guard anyEnabled else {
            resync()
            return
        }
        center.getNotificationSettings { settings in
            switch settings.authorizationStatus {
            case .notDetermined:
                // 系统在每次换过签名的版本装好后都会把授权退回「未询问」。
                // 弹框会打断人、还可能没人守着点，于是直接要 provisional：
                // 静默授权，不弹任何框，通知照样排进队列、进通知中心；
                // 想要横幅和声音的，点菜单里那行「开启横幅提醒」再升级。
                self.center.requestAuthorization(options: [.provisional]) { granted, _ in
                    if granted { self.grantedOnce = true }
                    DispatchQueue.main.async {
                        self.provisionalOnly = granted
                        self.needsPermission = false
                        self.resync()
                    }
                }
            case .denied:
                DispatchQueue.main.async { self.needsPermission = true }
            case .provisional:
                DispatchQueue.main.async {
                    self.provisionalOnly = true
                    self.resync()
                }
            default:
                self.grantedOnce = true
                DispatchQueue.main.async {
                    self.provisionalOnly = false
                    self.needsPermission = false
                    self.resync()
                }
            }
        }
    }

    /// 打开开关时顺手要权限；要是用户之前在系统设置里拒过，就提示去设置里改
    func enable(_ kind: Kind, done: ((Bool) -> Void)? = nil) {
        switch kind {
        case .sun: sunEnabled.toggle()
        case .moon: moonEnabled.toggle()
        case .festival: festivalEnabled.toggle()
        }
        guard anyEnabled else {
            done?(true)
            return
        }
        center.getNotificationSettings { settings in
            switch settings.authorizationStatus {
            case .notDetermined:
                self.center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                    DispatchQueue.main.async {
                        self.resync()
                        done?(granted)
                    }
                }
            case .denied:
                DispatchQueue.main.async { done?(false) }
            default:
                DispatchQueue.main.async {
                    self.resync()
                    done?(true)
                }
            }
        }
    }

    enum Kind { case sun, moon, festival }

    // MARK: - 排程

    /// 按当前位置重排：算出这一批该排的通知，摘掉队列里「自己排的、但这一批已经没有」的老条目，
    /// 再把这一批全加进去（同一 identifier 再加是覆盖，不会重复弹）
    func resync() {
        // 多处会同时触发重排（启动、改开关、跨天、换地方），串起来做
        if syncing {
            queued = true
            return
        }
        syncing = true
        schedule()
        // 「已投递」列表里顺手清掉：① 旧格式（emoji、test、更早写法）；
        // ② 现格式但事件时刻已过的天象；③ 已经过期的节日。只留当前该看到的。
        center.getDeliveredNotifications { delivered in
            let now = Date()
            var stale: [String] = []
            var lines: [String] = []
            for note in delivered {
                let id = note.request.identifier
                let (drop, reason) = self.deliverableStale(id, now: now)
                lines.append("\(drop ? "删" : "留") \(id)（\(reason)）")
                if drop { stale.append(id) }
            }
            if !stale.isEmpty {
                self.center.removeDeliveredNotifications(withIdentifiers: stale)
                NSLog("SkyNotify: 清掉 \(stale.count) 条过期/旧格式已投递通知 \(stale)")
            }
            self.dumpDeliveredDebug(lines, removed: stale)
        }
    }

    /// 判断一条已投递通知是否该从通知中心清掉。返回 (是否删除, 原因)。
    private func deliverableStale(_ identifier: String, now: Date) -> (Bool, String) {
        if isLegacy(identifier) { return (true, "旧格式") }
        guard let stamp = stamp(identifier) else { return (true, "无时间戳") }
        let eventDate = Date(timeIntervalSince1970: TimeInterval(stamp))
        if identifier.hasPrefix(prefix) {
            // 天象：事件时刻过了 30 分钟以上就清，刚触发不久的横幅先留一会儿
            if now.timeIntervalSince(eventDate) > 1800 { return (true, "天象已过期") }
            return (false, "天象刚触发")
        }
        if identifier.hasPrefix(festPrefix) {
            // 节日：过了当天 0 点就清
            let cal = Calendar.current
            if cal.startOfDay(for: eventDate) < cal.startOfDay(for: now) { return (true, "节日已过期") }
            return (false, "节日当天")
        }
        return (true, "未知前缀")
    }

    /// 从现格式 identifier 末尾取秒级时间戳。
    private func stamp(_ identifier: String) -> Int? {
        guard let dot = identifier.lastIndex(of: ".") else { return nil }
        let s = String(identifier[identifier.index(after: dot)...])
        guard s.count >= 9, s.allSatisfy(\.isNumber) else { return nil }
        return Int(s)
    }

    /// 诊断：把当前 API 可见的已投递条目逐条记下来，便于核对系统通知中心与 App 视图的差异。
    private func dumpDeliveredDebug(_ lines: [String], removed: [String]) {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SijiNotify", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("notify-debug.txt")
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
        var body = "[\(f.string(from: Date()))] API可见 \(lines.count) 条，删 \(removed.count) 条\n"
        body += lines.joined(separator: "\n") + "\n"
        try? body.write(to: file, atomically: true, encoding: .utf8)
    }

    /// 只认现格式 `siji.sky.<日出|日落|月出|月落>.<秒级时间戳>`；
    /// 带 emoji 或别的写法（🌇 日落、☀️⬇️ 日落、siji.sky.test.*）一律算旧版遗留
    private func isLegacy(_ identifier: String) -> Bool {
        if identifier.hasPrefix(festPrefix) {
            // 现格式：siji.fest.<节日名>.<秒级时间戳>
            let rest = String(identifier.dropFirst(festPrefix.count))
            guard let dot = rest.lastIndex(of: ".") else { return true }
            let name = String(rest[rest.startIndex ..< dot])
            let stamp = String(rest[rest.index(after: dot)...])
            guard Holidays.isKnownName(name) else { return true }
            return !(stamp.count >= 9 && stamp.allSatisfy(\.isNumber))
        }
        // UNUserNotificationCenter 的队列/已投递都只含本 App 条目；不带两个现前缀的，
        // 是更早版本的遗留写法，一律当旧格式清掉
        guard identifier.hasPrefix(prefix) else { return true }
        let rest = String(identifier.dropFirst(prefix.count))
        guard let dot = rest.lastIndex(of: ".") else { return true }
        let title = String(rest[rest.startIndex ..< dot])
        let stamp = String(rest[rest.index(after: dot)...])
        guard SkyBadge.Kind.allCases.contains(where: { $0.title == title }) else { return true }
        return !(stamp.count >= 9 && stamp.allSatisfy(\.isNumber))
    }

    private func schedule() {
        let now = Date()
        let calendar = Calendar.current
        let (requests, keepNames) = buildRequests(now: now, calendar: calendar)
        let wanted = Set(requests.map(\.identifier))
        center.getPendingNotificationRequests { pending in
            // 摘两类老条目：① 旧格式遗留（含更早版本不带现前缀的写法）；
            // ② 现前缀但这一批已经不再需要的。队列里只有本 App 条目，不会误删别的 App。
            // 早先是 removeAllPendingNotificationRequests() 全清再排，清和加都是异步的：
            // 两次重排撞在一起时，后一次的清会把前一次刚加上的抹掉，40 条常常只活下来 9 条。
            let stale = pending.map(\.identifier).filter { id in
                self.isLegacy(id) || ((id.hasPrefix(self.prefix) || id.hasPrefix(self.festPrefix)) && !wanted.contains(id))
            }
            if !stale.isEmpty {
                self.center.removePendingNotificationRequests(withIdentifiers: stale)
            }
            let present = Set(pending.map(\.identifier))
            // API 隔离视图可能漏读旧 pending，叠加本地基线：已排过的同名条目不重复 add
            let already = present.union(self.baseline)
            let missing = requests.filter { !already.contains($0.identifier) }
            let group = DispatchGroup()
            // 删是异步的、没有回调：先让出来再补，否则新的一批会顶到上限又被丢掉
            DispatchQueue.global().asyncAfter(deadline: .now() + (stale.isEmpty ? 0 : 0.8)) {
                for request in missing {
                    group.enter()
                    self.center.add(request) { error in
                        if let error { NSLog("SkyNotify: 排程失败 \(request.identifier) \(error)") }
                        group.leave()
                    }
                }
            }
            group.notify(queue: .main) {
                NSLog("SkyNotify: 排程完成 本批 \(requests.count) 条，新加 \(missing.count) 条")
                // 本批即为最新基线：覆盖写回，供下一轮重排时识别已排条目
                self.baseline = wanted
                // 清掉当前批用不到的旧缩略图，避免过期 png 一直堆在缓存目录
                SkyBadge.prune(keepNames: Set(keepNames))
                self.syncing = false
                if self.queued {
                    self.queued = false
                    self.resync()
                }
            }
        }
    }

    /// 节日月份写法统一成「农历五月初五」，节日表里本来就带「农历」两字的不再重复
    private static func lunarText(_ lunar: String) -> String {
        lunar.hasPrefix("农历") ? lunar : "农历 \(lunar)"
    }

    /// 这一批要排的通知：未来 7 天的天空事件 + 未来一年的节日（开关关着的那类不排）。
    /// 返回通知请求，以及这批用到的缩略图文件名（用于清掉过期旧图）。
    private func buildRequests(now: Date, calendar: Calendar) -> ([UNNotificationRequest], [String]) {
        var skyPairs: [(request: UNNotificationRequest, png: String)] = []
        var festivalRequests: [UNNotificationRequest] = []
        let time = DateFormatter()
        time.locale = Locale(identifier: "zh_CN")
        time.dateFormat = "HH:mm"

        for (date, title) in plan(now: now, calendar: calendar) {
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = "\(time.string(from: date)) · \(Place.shared.spot.name)"
            let stamp = Int(date.timeIntervalSince1970)
            // 横幅右侧的缩略图：菜单栏里那条太阳高度曲线 / 真实月相
            var pngName: String?
            if let kind = SkyBadge.Kind.of(title: title),
               let url = SkyBadge.pngURL(kind, at: date),
               let attachment = try? UNNotificationAttachment(
                   identifier: "\(prefix)\(kind.rawValue).\(stamp)",
                   url: url, options: nil) {
                content.attachments = [attachment]
                pngName = "\(kind.rawValue)-\(stamp).png"
            }
            // 不响铃：半夜的月落也不该把人叫醒，横幅提醒就够
            let key = "\(prefix)\(title).\(stamp)"
            let trigger = UNTimeIntervalNotificationTrigger(
                timeInterval: max(1, date.timeIntervalSinceNow), repeats: false)
            let request = UNNotificationRequest(identifier: key, content: content, trigger: trigger)
            if let pngName { skyPairs.append((request, pngName)) }
        }

        if festivalEnabled {
            for (date, holiday) in festivalPlan(now: now, calendar: calendar) {
                let content = UNMutableNotificationContent()
                content.title = "\(holiday.emoji) 今天是\(holiday.name)"
                content.body = holiday.lunar.isEmpty
                    ? Place.shared.spot.name
                    : "\(Self.lunarText(holiday.lunar)) · \(Place.shared.spot.name)"
                // 节日都在几个月以后，用日历触发器：指定「那天的 9:00」，跨年也稳
                var comps = calendar.dateComponents([.year, .month, .day], from: holiday.date)
                comps.hour = Self.festivalHour
                comps.minute = 0
                comps.second = 0
                let key = "\(festPrefix)\(holiday.name).\(Int(date.timeIntervalSince1970))"
                let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
                festivalRequests.append(UNNotificationRequest(identifier: key, content: content, trigger: trigger))
            }
        }

        // 天象按触发时间从近到远取最近的 maxSky 条；节日名额独立、保底全量，
        // 两类名额分开裁剪，天象不会再把远期节日挤出队列。
        func timeKey(_ r: UNNotificationRequest) -> TimeInterval {
            (r.trigger as? UNTimeIntervalNotificationTrigger)?.timeInterval
                ?? (r.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate()?.timeIntervalSinceNow
                ?? 0
        }
        // 一批内先按 identifier 保序去重，避免同一条事件生成两条请求
        var seenSky = Set<String>()
        let uniqueSky = skyPairs.filter { seenSky.insert($0.request.identifier).inserted }
        var seenFest = Set<String>()
        let uniqueFest = festivalRequests.filter { seenFest.insert($0.identifier).inserted }
        let sky = uniqueSky.sorted { timeKey($0.request) < timeKey($1.request) }.prefix(Self.maxSky)
        let fest = uniqueFest.sorted { timeKey($0) < timeKey($1) }.prefix(Self.maxFestival)
        if uniqueSky.count > Self.maxSky {
            NSLog("SkyNotify: 天象 \(uniqueSky.count) 条，只排最近的 \(Self.maxSky) 条")
        }
        if uniqueFest.count > Self.maxFestival {
            NSLog("SkyNotify: 节日 \(uniqueFest.count) 条，只排最近的 \(Self.maxFestival) 条")
        }
        let requests = Array(sky.map(\.request)) + Array(fest)
        let keepNames = sky.map(\.png)
        return (requests, keepNames)
    }

    /// 未来一年里的节日，统一挪到当天上午 9 点
    func festivalPlan(now: Date = Date(), calendar: Calendar = .current) -> [(Date, Holiday)] {
        Holidays.snapshot(from: now).compactMap { h in
            guard let at = calendar.date(bySettingHour: Self.festivalHour, minute: 0, second: 0,
                                         of: h.date) else { return nil }
            return at.timeIntervalSince(now) > Self.minLead ? (at, h) : nil
        }
    }

    /// 以后几天要提醒的事件（按开关、按当前定位算），自检也走这一份
    func plan(now: Date = Date(), calendar: Calendar = .current) -> [(Date, String)] {
        let spot = Place.shared.spot
        var plans: [(Date, String)] = []
        for offset in 0 ..< Self.days {
            guard let day = calendar.date(byAdding: .day, value: offset, to: now) else { continue }
            let sky = Sky.today(day, calendar: calendar, latitude: spot.lat, longitude: spot.lon)
            if sunEnabled {
                if let t = sky.sunrise, t.timeIntervalSince(now) > Self.minLead { plans.append((t, SkyBadge.Kind.sunrise.title)) }
                if let t = sky.sunset, t.timeIntervalSince(now) > Self.minLead { plans.append((t, SkyBadge.Kind.sunset.title)) }
            }
            if moonEnabled {
                if let t = sky.moonrise, t.timeIntervalSince(now) > Self.minLead { plans.append((t, SkyBadge.Kind.moonrise.title)) }
                if let t = sky.moonset, t.timeIntervalSince(now) > Self.minLead { plans.append((t, SkyBadge.Kind.moonset.title)) }
            }
        }
        // 相邻两天可能会算出同一个事件（月出在跨天时落两次），按「事件 + 分钟」去重
        var seen = Set<String>()
        var unique: [(Date, String)] = []
        for (date, title) in plans.sorted(by: { $0.0 < $1.0 }) {
            let key = "\(title)@\(Int(date.timeIntervalSince1970 / 60))"
            if seen.insert(key).inserted { unique.append((date, title)) }
        }
        return unique
    }

    // MARK: - 自检

    /// `--notify-plan` 用：不碰系统权限，只把以后几天会提醒的事件打印出来
    func dumpPlan() {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "zh_CN")
        fmt.dateFormat = "MM-dd HH:mm EEE"
        let p = plan()
        for (date, title) in p {
            print("PLAN\t\(fmt.string(from: date))\t\(title)")
        }
        if festivalEnabled {
            for (date, h) in festivalPlan() {
                print("PLAN\t\(fmt.string(from: date))\t\(h.emoji) 节日 · \(h.name)")
            }
        }
        print("TOTAL\t\(p.count + (festivalEnabled ? festivalPlan().count : 0))\tsun=\(sunEnabled)\tmoon=\(moonEnabled)\tfestival=\(festivalEnabled)\tplace=\(Place.shared.spot.name)")
    }

    /// `--notify-sync --print` 用：把当前排进队列的条目打出来
    func dumpPending() {
        center.getPendingNotificationRequests { pending in
            let mine = pending.filter { $0.identifier.hasPrefix(self.prefix) || $0.identifier.hasPrefix(self.festPrefix) }
                .sorted { $0.identifier < $1.identifier }
            for r in mine {
                let when = (r.trigger as? UNTimeIntervalNotificationTrigger)?.nextTriggerDate()
                    ?? (r.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate()
                let stamp = when.map { DateFormatter.localizedString(from: $0, dateStyle: .none, timeStyle: .short) } ?? "-"
                print("PENDING\t\(r.content.title)\t\(r.content.body)\t\(stamp)")
            }
            print("TOTAL\t\(mine.count)")
            exit(0)
        }
    }

    /// `--notify-pending-all` 用：不按前缀筛，把队列里所有条目（含旧版本残留）打出来
    func dumpPendingAll() {
        center.getPendingNotificationRequests { pending in
            for r in pending.sorted(by: { $0.identifier < $1.identifier }) {
                let when = (r.trigger as? UNTimeIntervalNotificationTrigger)?.nextTriggerDate()
                    ?? (r.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate()
                let stamp = when.map { DateFormatter.localizedString(from: $0, dateStyle: .none, timeStyle: .short) } ?? "-"
                print("ALL\t\(r.identifier)\t\(r.content.title)\t\(stamp)")
            }
            print("TOTAL\t\(pending.count)")
            exit(0)
        }
    }

    /// 只读自检：列出通知中心里已投递的条目，并标出哪些是旧格式
    func dumpDeliveredAll() {
        center.getDeliveredNotifications { delivered in
            for n in delivered.sorted(by: { $0.date > $1.date }) {
                let stamp = DateFormatter.localizedString(from: n.date, dateStyle: .none, timeStyle: .short)
                let tag = self.isLegacy(n.request.identifier) ? "LEGACY" : "OK"
                print("DELIVERED\t\(tag)\t\(n.request.identifier)\t\(n.request.content.title)\t\(stamp)")
            }
            print("TOTAL\t\(delivered.count)")
            exit(0)
        }
    }

    /// `--notify-test` 用：4 秒后弹一条带缩略图的通知，只为肉眼核对横幅里的图标
    func postTest() {
        let content = UNMutableNotificationContent()
        let kind = SkyBadge.Kind.moonset
        content.title = kind.title
        content.body = "示例 · 缩略图自检"
        if let url = SkyBadge.pngURL(kind, at: Date()),
           let attachment = try? UNNotificationAttachment(identifier: "\(prefix)test", url: url, options: nil) {
            content.attachments = [attachment]
        }
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 4, repeats: false)
        center.add(UNNotificationRequest(identifier: "\(prefix)test.\(Int(Date().timeIntervalSince1970))",
                                         content: content, trigger: trigger)) { error in
            print(error.map { "notify-test error: \($0)" } ?? "notify-test scheduled")
        }
    }
}
