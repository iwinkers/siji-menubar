import Foundation
import AppKit

/// 主 App 与小组件之间传数据的快照：两周的每一天 + 当天的日程
/// App 有日历权限时写完整数据；没有权限时也写一份只有日期的，小组件照样能显示农历与节气
struct CalendarSnapshot: Codable {
    struct Event: Codable, Hashable {
        var title: String
        var color: String      // #RRGGBB
        var allDay: Bool
    }

    struct Day: Codable {
        var date: String       // yyyy-MM-dd
        var events: [Event]
    }

    var generatedAt: Double
    var start: String          // 两周第一天（周一）
    var days: [Day]

    static let dateFormat = "yyyy-MM-dd"

    static func key(for date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = dateFormat
        return f.string(from: date)
    }

    static func date(from key: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = dateFormat
        return f.date(from: key)
    }

    /// 本周一 00:00
    static func monday(of date: Date = Date()) -> Date {
        var cal = Calendar.current
        cal.firstWeekday = 2
        let comps = cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        return cal.startOfDay(for: cal.date(from: comps) ?? date)
    }

    /// 只有日期的两周骨架（无权限时用）
    static func bare(startingAt start: Date) -> CalendarSnapshot {
        let cal = Calendar.current
        var days: [Day] = []
        for offset in 0..<14 {
            guard let d = cal.date(byAdding: .day, value: offset, to: start) else { continue }
            days.append(Day(date: key(for: d), events: []))
        }
        return CalendarSnapshot(generatedAt: Date().timeIntervalSince1970,
                                start: key(for: start),
                                days: days)
    }

    /// 预览用的示例数据（照着排班的常见条目拼）
    static func demo() -> CalendarSnapshot {
        let start = monday()
        let plan: [(Int, String, String, Bool)] = [
            (0, "白班", "#5B5BD6", true), (0, "例会", "#8E8E93", false),
            (1, "夜班", "#5B5BD6", true), (1, "+2", "#8E8E93", false),
            (3, "平安夜", "#E5484D", true),
            (4, "圣诞节", "#E5484D", true), (4, "白班", "#5B5BD6", false),
            (5, "夜班", "#5B5BD6", true),
            (7, "白班", "#5B5BD6", true),
            (9, "夜班", "#5B5BD6", true),
            (10, "元旦（休）", "#F5A623", true),
            (11, "二九·冬", "#8B6A46", true), (11, "元旦", "#F5A623", true), (11, "白班", "#5B5BD6", false),
            (12, "夜班", "#5B5BD6", true)
        ]
        var byDay: [String: [Event]] = [:]
        let cal = Calendar.current
        for (offset, title, color, allDay) in plan {
            guard let date = cal.date(byAdding: .day, value: offset, to: start) else { continue }
            byDay[key(for: date), default: []].append(Event(title: title, color: color, allDay: allDay))
        }
        var days: [Day] = []
        for offset in 0..<14 {
            guard let date = cal.date(byAdding: .day, value: offset, to: start) else { continue }
            let k = key(for: date)
            days.append(Day(date: k, events: byDay[k] ?? []))
        }
        return CalendarSnapshot(generatedAt: Date().timeIntervalSince1970, start: key(for: start), days: days)
    }

    /// 某一天的日程
    func events(on day: String) -> [Event] {
        days.first { $0.date == day }?.events ?? []
    }

    // MARK: 落盘

    /// 真实用户目录（小组件在沙盒里时 FileManager 的 home 会指向容器，这里走 getpwuid 取真目录）
    static var realHome: URL {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: dir), isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    /// 主程序与小组件共用的路径
    static var supportDirectory: URL {
        realHome.appendingPathComponent("Library/Application Support/SijiCalendar", isDirectory: true)
    }

    /// 旧版 App Group 目录（保留兼容）
    static var groupDirectory: URL {
        realHome.appendingPathComponent("Library/Group Containers/group.com.iwinkers.jieqi", isDirectory: true)
    }

    /// 小组件沙盒容器（主程序没沙盒，直接写进它的容器给小组件读）
    static var widgetContainerDirectory: URL {
        realHome.appendingPathComponent("Library/Containers/com.iwinkers.siji.widget/Data/Library/Application Support/SijiCalendar",
                                        isDirectory: true)
    }

    static var candidateFiles: [URL] {
        [supportDirectory.appendingPathComponent("calendar.json"),
         widgetContainerDirectory.appendingPathComponent("calendar.json"),
         groupDirectory.appendingPathComponent("calendar.json")]
    }

    func write() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        for file in Self.candidateFiles {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                     withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
    }

    static func read() -> CalendarSnapshot? {
        for file in candidateFiles {
            guard let data = try? Data(contentsOf: file),
                  let snapshot = try? JSONDecoder().decode(CalendarSnapshot.self, from: data) else { continue }
            return snapshot
        }
        return nil
    }
}

extension NSColor {
    /// #RRGGBB
    var hexString: String {
        guard let rgb = usingColorSpace(.sRGB) else { return "#8E8E93" }
        return String(format: "#%02X%02X%02X",
                      Int((rgb.redComponent * 255).rounded()),
                      Int((rgb.greenComponent * 255).rounded()),
                      Int((rgb.blueComponent * 255).rounded()))
    }
}
