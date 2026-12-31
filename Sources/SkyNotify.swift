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
    private var syncing = false
    private var queued = false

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
                if self.grantedOnce {
                    // 以前授权过、这次被系统退回去了：别在启动时又弹一次，交给菜单里的一行提示
                    DispatchQueue.main.async { self.needsPermission = true }
                } else {
                    self.center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                        if granted { self.grantedOnce = true }
                        DispatchQueue.main.async { self.resync() }
                    }
                }
            case .denied:
                DispatchQueue.main.async { self.needsPermission = true }
            default:
                self.grantedOnce = true
                DispatchQueue.main.async {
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

    /// 按当前位置重排未来几天：先摘掉自己排的那些，再按开关逐条加
    ///
    /// 清理直接走 `removeAllPendingNotificationRequests()`：
    /// - 旧版本用过不同前缀 / 不同标题（早先那版标题是纯「月落」），按前缀清会漏下它们，
    ///   跨天到点就跟新版那条一起弹，用户看到两条「月落」；
    /// - 按 identifier 列表清也靠不住：同一个 identifier 在队列里出现两份时，
    ///   按下标列表清只摘掉一份，剩下那份照样弹。全清最省心，这个 App 的通知本来就只由自己排。
    func resync() {
        // 多处会同时触发重排（启动、改开关、跨天），串起来做，避免两次 removeAll + schedule 交叉出一堆重复条目
        if syncing {
            queued = true
            return
        }
        syncing = true
        center.removeAllPendingNotificationRequests()
        // 通知中心「已投递」列表里若还留着旧格式（🌇 日落、☀️⬇️ 日落 这些带 emoji 的老写法），
        // 顺手删掉，只留现格式的四条标题，避免新旧混着排
        center.getDeliveredNotifications { delivered in
            let stale = delivered.map { $0.request.identifier }.filter { self.isLegacy($0) }
            if !stale.isEmpty {
                self.center.removeDeliveredNotifications(withIdentifiers: stale)
                NSLog("SkyNotify: 清掉 \(stale.count) 条旧格式已投递通知 \(stale)")
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            if self.anyEnabled { self.schedule() }
            self.syncing = false
            if self.queued {
                self.queued = false
                self.resync()
            }
        }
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
        guard identifier.hasPrefix(prefix) else { return false }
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
        let time = DateFormatter()
        time.locale = Locale(identifier: "zh_CN")
        time.dateFormat = "HH:mm"

        for (date, title) in plan(now: now, calendar: calendar) {
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = "\(time.string(from: date)) · \(Place.shared.spot.name)"
            // 横幅右侧的缩略图：菜单栏里那颗真实的地球 / 月相，带升落箭头
            if let kind = SkyBadge.Kind.of(title: title),
               let url = SkyBadge.pngURL(kind, at: date),
               let attachment = try? UNNotificationAttachment(
                   identifier: "\(prefix)\(kind.rawValue).\(Int(date.timeIntervalSince1970))",
                   url: url, options: nil) {
                content.attachments = [attachment]
            }
            // 不响铃：半夜的月落也不该把人叫醒，横幅提醒就够
            let key = "\(prefix)\(title).\(Int(date.timeIntervalSince1970))"
            let trigger = UNTimeIntervalNotificationTrigger(
                timeInterval: max(1, date.timeIntervalSinceNow), repeats: false)
            center.add(UNNotificationRequest(identifier: key, content: content, trigger: trigger))
        }

        if festivalEnabled {
            for (date, holiday) in festivalPlan(now: now, calendar: calendar) {
                let content = UNMutableNotificationContent()
                content.title = "\(holiday.emoji) 今天是\(holiday.name)"
                content.body = holiday.lunar.isEmpty
                    ? Place.shared.spot.name
                    : "农历 \(holiday.lunar) · \(Place.shared.spot.name)"
                let key = "\(festPrefix)\(holiday.name).\(Int(date.timeIntervalSince1970))"
                let trigger = UNTimeIntervalNotificationTrigger(
                    timeInterval: max(1, date.timeIntervalSinceNow), repeats: false)
                center.add(UNNotificationRequest(identifier: key, content: content, trigger: trigger))
            }
        }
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
