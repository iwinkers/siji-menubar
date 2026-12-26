import Foundation
import EventKit
import WidgetKit
import AppKit

/// 主 App 这边的日历桥：读系统日历 → 写快照 → 叫小组件重画
@MainActor
final class CalendarBridge {
    static let shared = CalendarBridge()

    private let store = EKEventStore()
    private var timer: Timer?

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

    /// 离屏渲染验收用的假日程
    static var demoOverride: [TodayEvent]?

    func todayEvents() -> [TodayEvent] {
        if let demo = Self.demoOverride { return demo }
        guard hasAccess else { return [] }
        let cal = Calendar.current
        let start = cal.startOfDay(for: Date())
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
