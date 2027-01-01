import Foundation
import EventKit
import WidgetKit
import AppKit

extension Notification.Name {
    /// 菜单里刚拿到提醒事项权限，页面据此刷新一次
    static let sijiRemindersGranted = Notification.Name("sijiRemindersGranted")
    /// 系统日历／提醒事项里的内容变了（或本 App 写完回），页面据此重读
    static let sijiCalendarChanged = Notification.Name("sijiCalendarChanged")
}

/// 提醒事项写回结果：成功 / 找不到实体 / 失败（带原因）
enum ReminderWriteResult: Equatable {
    case done
    case notFound
    case failed(String)
}

/// 主 App 这边的日历桥：读系统日历 → 写快照 → 叫小组件重画
@MainActor
final class CalendarBridge {
    static let shared = CalendarBridge()

    private let store = EKEventStore()
    private var timer: Timer?
    /// 系统日历 / 提醒事项一改动就重读，连续编辑时靠这个节流
    private var changeObserver: NSObjectProtocol?
    private var changeTimer: Timer?
    /// 最近一次读到的提醒实体（按 identifier），勾选/撤销时直接取，避免再用 identifier 反查失效
    private var reminderCache: [String: EKReminder] = [:]

    /// 诊断：把提醒事项读到的信息写盘（覆盖，只留最近一次），便于排查勾选写回失败
    private func debugReminderDump(_ lines: [String]) {
        let dir = CalendarSnapshot.supportDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("reminders-debug.txt")
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
        let body = "[\(f.string(from: Date()))] " + lines.joined(separator: " | ") + "\n"
        try? body.write(to: file, atomically: true, encoding: .utf8)
    }

    var hasAccess: Bool {
        // 3 = 完整读取（authorized / fullAccess），4 = 只能写入
        EKEventStore.authorizationStatus(for: .event).rawValue == 3
    }

    func start() {
        // 启动时写一次并立刻让小组件重画；之后每 30 分钟静默写快照，
        // 但不再催小组件重画——小组件的数据固定每天过 0 点刷新一次
        refreshAndWrite(reload: true)
        timer?.invalidate()
        let t = Timer(timeInterval: 1800, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshAndWrite(reload: false) }
        }
        t.tolerance = 120
        RunLoop.main.add(t, forMode: .common)
        timer = t

        // 光靠 30 分钟一次的轮询，在「日历」里改完东西回来还是旧的；
        // 系统改了就立刻重读（节流 1 秒），面板和小组件都跟着走
        if changeObserver == nil {
            changeObserver = NotificationCenter.default.addObserver(
                forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
                    Task { @MainActor in self?.storeChanged() }
                }
        }
        // 启动即读一次提醒事项，便于从日志核对授权状态与条数（面板展开前也能看到）
        Task { @MainActor in _ = await self.todayReminders() }
    }

    /// 系统日历／提醒事项变更：节流 1 秒后重读快照并通知页面
    private func storeChanged() {
        changeTimer?.invalidate()
        let t = Timer(timeInterval: 1.0, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.refreshAndWrite(reload: true)
                NotificationCenter.default.post(name: .sijiCalendarChanged, object: nil)
            }
        }
        RunLoop.main.add(t, forMode: .common)
        changeTimer = t
    }

    func requestAccess(_ completion: ((Bool) -> Void)? = nil) {
        Task {
            let granted: Bool
            if #available(macOS 14.0, *) {
                granted = (try? await store.requestFullAccessToEvents()) ?? false
            } else {
                granted = (try? await store.requestAccess(to: .event)) ?? false
            }
            await MainActor.run {
                self.refreshAndWrite()
                completion?(granted)
            }
        }
    }

    /// 今日日程（年轮页用）：直接读系统日历，字段比小组件快照多带时间与地点
    struct TodayEvent: Identifiable {
        var id: String
        var title: String
        var calendarTitle: String
        var location: String
        var start: Date
        var end: Date
        var allDay: Bool
        var colorHex: String
        /// 日历 App 里给这条日程设的「行程时间」（秒）；没设就是 nil
        var travelSeconds: Double? = nil
    }

    /// 一条今日提醒事项（系统「提醒事项」App 读出来）
    struct TodayReminder: Identifiable {
        var id: String
        var title: String
        var listTitle: String
        var due: Date?
        /// 到期时间带不带钟点（「事项」里有只设日期的）
        var dueHasTime: Bool = true
        var overdue: Bool
        var repeats: Bool
        /// 「每周」「每 4 天」这类间隔文案，取自重复规则
        var repeatText: String? = nil
        /// 设了闹钟（有提醒时间）
        var hasAlarm: Bool = false
        /// 备注正文（系统「提醒事项」里的备注栏）
        var notes: String = ""
        var colorHex: String
    }

    /// 离屏渲染验收用的假日程
    static var demoOverride: [TodayEvent]?

    /// 离屏渲染验收用的假提醒
    static var demoReminders: [TodayReminder]?

    /// 验收用的「按天」假日程：键是几号
    static var demoEventsByDay: [Int: [TodayEvent]]?

    func todayEvents() -> [TodayEvent] { events(on: Date()) }

    /// 任意一天的日程（年轮页点某一天时用），字段与 todayEvents 相同
    func events(on day: Date) -> [TodayEvent] {
        if let byDay = Self.demoEventsByDay {
            return byDay[Calendar.current.component(.day, from: day)] ?? []
        }
        if let demo = Self.demoOverride, Calendar.current.isDate(day, inSameDayAs: Date()) { return demo }
        guard hasAccess else { return [] }
        let cal = Calendar.current
        let start = cal.startOfDay(for: day)
        guard let end = cal.date(byAdding: .day, value: 1, to: start) else { return [] }
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        let items = store.events(matching: predicate).map { event -> TodayEvent in
            TodayEvent(id: event.eventIdentifier ?? UUID().uuidString,
                       title: event.title?.isEmpty == false ? event.title! : "（无标题）",
                       calendarTitle: event.calendar?.title ?? "",
                       location: Self.oneLine(event.location),
                       start: event.startDate ?? start,
                       end: event.endDate ?? event.startDate ?? start,
                       allDay: event.isAllDay,
                       colorHex: (event.calendar?.color ?? .systemBlue).hexString,
                       travelSeconds: Self.travelSeconds(of: event))
        }
        return items.sorted { a, b in
            if a.allDay != b.allDay { return a.allDay }
            return a.start < b.start
        }
    }

    /// 重复规则转成「每周」「每 4 天」这种说法
    static func repeatText(_ rules: [EKRecurrenceRule]?) -> String? {
        guard let rule = rules?.first else { return nil }
        let n = max(1, rule.interval)
        let unit: String
        switch rule.frequency {
        case .daily: unit = "天"
        case .weekly: unit = "周"
        case .monthly: unit = "月"
        case .yearly: unit = "年"
        @unknown default: return "重复"
        }
        return n == 1 ? "每\(unit)" : "每 \(n) \(unit)"
    }

    /// 提醒的备注常是多行，卡片上按一行显示
    private static func flatText(_ text: String?) -> String {
        guard let text else { return "" }
        return text
            .split(whereSeparator: { $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// 离屏渲染验收用的假日历图标点（日 → 颜色）
    static var demoMonthDots: [Int: [String]]?

    /// 本月每一天的日历小点：按当天所在日历取色，同色只留一个，最多 4 个
    func monthEventDots(for month: Date) -> [Int: [String]] {
        if let demo = Self.demoMonthDots { return demo }
        guard hasAccess else { return [:] }
        let cal = Calendar.current
        guard let interval = cal.dateInterval(of: .month, for: month) else { return [:] }
        let predicate = store.predicateForEvents(withStart: interval.start, end: interval.end, calendars: nil)
        var byDay: [Int: [String]] = [:]
        for event in store.events(matching: predicate) {
            guard let start = event.startDate else { continue }
            let hex = (event.calendar?.color ?? .systemBlue).hexString
            // 全天日程的 endDate 是次日零点（不含），回退一秒再取日期
            let rawEnd = event.endDate ?? start
            let lastMoment = rawEnd > start ? rawEnd.addingTimeInterval(-1) : rawEnd
            var day = cal.startOfDay(for: start)
            let last = cal.startOfDay(for: lastMoment)
            while day <= last && day < interval.end {
                let d = cal.component(.day, from: day)
                var list = byDay[d] ?? []
                if !list.contains(hex) && list.count < 4 {
                    list.append(hex)
                    byDay[d] = list
                }
                guard let next = cal.date(byAdding: .day, value: 1, to: day) else { break }
                day = next
            }
        }
        return byDay
    }

    /// 日历里的地点常带换行（例如「檀渎(在建) / (在建)2号线」两行），卡片上一行显示
    private static func oneLine(_ text: String?) -> String {
        guard let text else { return "" }
        return text
            .split(whereSeparator: { $0.isWhitespace || $0.isNewline })
            .joined(separator: " ")
    }

    /// 日历 App 里给这条日程设的「行程时间」。EventKit 公开头文件没有这个字段，
    /// 日历自己把它挂在 event 的 travelTime 上（单位秒），只能按对象字段读；
    /// 没有设置过就返回 nil，卡片上那行就不出现。
    static func travelSeconds(of event: EKEvent) -> Double? {
        let key = "travelTime"
        guard event.responds(to: NSSelectorFromString(key)),
              let raw = event.value(forKey: key) else { return nil }
        var seconds: Double?
        if let n = raw as? NSNumber {
            seconds = n.doubleValue
        } else if let d = raw as? Double {
            seconds = d
        } else if let s = raw as? String {
            seconds = Double(s)
        }
        guard let value = seconds, value > 0 else { return nil }
        return value
    }

    // MARK: - 提醒事项

    var hasRemindersAccess: Bool {
        EKEventStore.authorizationStatus(for: .reminder).rawValue == 3
    }

    func requestRemindersAccess(_ completion: ((Bool) -> Void)? = nil) {
        Task {
            let granted: Bool
            if #available(macOS 14.0, *) {
                granted = (try? await store.requestFullAccessToReminders()) ?? false
            } else {
                granted = (try? await store.requestAccess(to: .reminder)) ?? false
            }
            await MainActor.run { completion?(granted) }
        }
    }

    /// 今天该做的提醒：今天到期的 + 已过期还没打勾的（和「提醒事项」里的「今天」一致），
    /// 已完成的不要；按时间先后排，没时间的排最前。
    func todayReminders() async -> [TodayReminder] {
        if let demo = Self.demoReminders { return demo }
        let status = EKEventStore.authorizationStatus(for: .reminder).rawValue
        var debug: [String] = ["auth status=\(status)"]
        guard hasRemindersAccess else { debugReminderDump(debug); return [] }
        let cal = Calendar.current
        let startOfToday = cal.startOfDay(for: Date())
        let fetched = await withCheckedContinuation { (cont: CheckedContinuation<[EKReminder], Never>) in
            store.fetchReminders(matching: store.predicateForReminders(in: nil)) { reminders in
                cont.resume(returning: reminders ?? [])
            }
        }
        debug.append("fetch total=\(fetched.count)")
        var items: [TodayReminder] = []
        reminderCache.removeAll()
        for reminder in fetched where !reminder.isCompleted {
            guard let comps = reminder.dueDateComponents, let due = cal.date(from: comps) else { continue }
            let ident = reminder.calendarItemIdentifier
            let day = cal.startOfDay(for: due)
            let overdue = day < startOfToday
            guard day == startOfToday || overdue else { continue }
            let hasTime = comps.hour != nil || comps.minute != nil
            reminderCache[ident] = reminder
            let attKey = NSSelectorFromString("attachments")
            let att: Any? = reminder.responds(to: attKey) ? reminder.value(forKey: "attachments") : nil
            let attDesc: String
            if let arr = att as? NSArray {
                attDesc = arr.map { ($0 as? NSObject)?.description ?? String(describing: $0) }.joined(separator: ";")
            } else {
                attDesc = String(describing: att)
            }
            debug.append("title=\(reminder.title ?? "nil") | list=\(reminder.calendar?.title ?? "nil") | canEdit=\(reminder.calendar?.allowsContentModifications ?? false) | source=\(reminder.calendar?.source.title ?? "nil") | attachments=\(attDesc) | url=\(String(describing: reminder.url)) | notesLen=\(reminder.notes?.count ?? 0) | rec=\((reminder.recurrenceRules ?? []).count) | alarms=\((reminder.alarms ?? []).count)")
            items.append(TodayReminder(id: ident,
                                       title: (reminder.title?.isEmpty == false ? reminder.title! : "（无标题）"),
                                       listTitle: reminder.calendar?.title ?? "",
                                       due: hasTime ? due : cal.startOfDay(for: due),
                                       dueHasTime: hasTime,
                                       overdue: overdue,
                                       repeats: !(reminder.recurrenceRules ?? []).isEmpty,
                                       repeatText: Self.repeatText(reminder.recurrenceRules),
                                       hasAlarm: !(reminder.alarms ?? []).isEmpty,
                                       notes: Self.flatText(reminder.notes),
                                       colorHex: (reminder.calendar?.color ?? .systemBlue).hexString))
        }
        debug.append("today items=\(items.count)")
        debugReminderDump(debug)
        return items.sorted { a, b in
            let da = a.due ?? startOfToday
            let db = b.due ?? startOfToday
            if da != db { return da < db }
            return a.title < b.title
        }
    }

    /// 点圆圈把提醒标记为已完成，写回系统「提醒事项」
    @discardableResult
    func completeReminder(id: String) -> ReminderWriteResult {
        guard let item = reminderCache[id] ?? (store.calendarItem(withIdentifier: id) as? EKReminder) else {
            debugReminderDump(["勾选失败：找不到实体 \(id)"])
            return .notFound
        }
        guard !item.isCompleted else { return .done }
        item.isCompleted = true
        item.completionDate = Date()
        do {
            try store.save(item, commit: true)
            reminderCache.removeValue(forKey: id)
            return .done
        } catch {
            let ns = error as NSError
            debugReminderDump(["勾选保存失败 id=\(id)", "error=\(error.localizedDescription)", "domain=\(ns.domain) code=\(ns.code)", "url=\(String(describing: item.url))", "notesLen=\(item.notes?.count ?? 0)", "rec=\((item.recurrenceRules ?? []).count)"])
            return .failed(Self.friendlyReminderError(ns))
        }
    }

    /// 把 EventKit / ReminderKit 的保存错误翻成面板上能直接看懂的话。
    /// 含附件（图片/文件）的提醒：第三方 App 不在系统提醒事项的私有访问组内，
    /// 无权读取提醒里挂的附件，保存会被 remindd 拒绝（reminderkit -1000）。
    private static func friendlyReminderError(_ ns: NSError) -> String {
        if ns.domain == "com.apple.reminderkit", ns.code == -1000,
           ns.localizedDescription.contains("attachment") || ns.localizedDescription.contains("file-read-data") {
            return "这条提醒带有附件，四季无法直接完成，请到系统「提醒事项」里勾选"
        }
        return ns.localizedDescription.isEmpty ? "没能保存到系统提醒事项" : ns.localizedDescription
    }

    /// 撤销：把刚标记完成的提醒恢复成没做（面板上那 5 秒的「撤销」用）
    @discardableResult
    func uncompleteReminder(id: String) -> Bool {
        guard let item = reminderCache[id] ?? (store.calendarItem(withIdentifier: id) as? EKReminder) else {
            debugReminderDump(["撤销失败：找不到实体 \(id)"])
            return false
        }
        guard item.isCompleted else { return true }
        item.isCompleted = false
        item.completionDate = nil
        do {
            try store.save(item, commit: true)
            return true
        } catch {
            let ns = error as NSError
            debugReminderDump(["撤销保存失败 id=\(id)", "error=\(error.localizedDescription)", "domain=\(ns.domain) code=\(ns.code)"])
            return false
        }
    }

    /// 生成两周快照并落盘，然后让小组件刷新
    func refreshAndWrite(reload: Bool = true) {
        let start = CalendarSnapshot.monday()
        guard hasAccess else {
            CalendarSnapshot.bare(startingAt: start).write()
            if reload { WidgetCenter.shared.reloadAllTimelines() }
            return
        }
        let cal = Calendar.current
        let end = cal.date(byAdding: .day, value: 14, to: start) ?? start
        var byDay: [String: [CalendarSnapshot.Event]] = [:]

        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        for event in store.events(matching: predicate) {
            let item = CalendarSnapshot.Event(title: event.title ?? "（无标题）",
                                             color: (event.calendar?.color ?? .systemBlue).hexString,
                                             allDay: event.isAllDay)
            for day in Self.days(covered: event, from: start, to: end) {
                byDay[day, default: []].append(item)
            }
        }

        var days: [CalendarSnapshot.Day] = []
        for offset in 0..<14 {
            guard let date = cal.date(byAdding: .day, value: offset, to: start) else { continue }
            let key = CalendarSnapshot.key(for: date)
            let events = (byDay[key] ?? []).sorted { a, b in
                a.allDay == b.allDay ? a.title < b.title : a.allDay
            }
            days.append(CalendarSnapshot.Day(date: key, events: events))
        }
        CalendarSnapshot(generatedAt: Date().timeIntervalSince1970,
                         start: CalendarSnapshot.key(for: start),
                         days: days).write()
        if reload { WidgetCenter.shared.reloadAllTimelines() }
    }

    /// 一条日程覆盖到的每一天（全天日程可能跨好几天）
    private static func days(covered event: EKEvent, from start: Date, to end: Date) -> [String] {
        let cal = Calendar.current
        let first = max(cal.startOfDay(for: event.startDate ?? start), start)
        var last = cal.startOfDay(for: event.endDate ?? event.startDate ?? first)
        if last > first { last = cal.date(byAdding: .day, value: -1, to: last) ?? last }
        var keys: [String] = []
        var cursor = first
        while cursor <= last && cursor < end {
            keys.append(CalendarSnapshot.key(for: cursor))
            guard let next = cal.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
        }
        if keys.isEmpty && first < end { keys = [CalendarSnapshot.key(for: first)] }
        return keys
    }
}
