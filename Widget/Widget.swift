import WidgetKit
import SwiftUI
import AppIntents

// MARK: - 背景模式（在「编辑小组件」里可选，和原生小组件一样）

// MARK: - Timeline

struct JieqiEntry: TimelineEntry {
    let date: Date
    let snapshot: CalendarSnapshot?
    let background: WidgetBackgroundStyle
}

struct JieqiProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> JieqiEntry {
        JieqiEntry(date: Date(),
                   snapshot: CalendarSnapshot.bare(startingAt: CalendarSnapshot.monday()),
                   background: .auto)
    }

    func snapshot(for configuration: JieqiWidgetConfiguration, in context: Context) async -> JieqiEntry {
        JieqiEntry(date: Date(), snapshot: CalendarSnapshot.read(), background: Self.resolve(configuration.background))
    }

    /// 面板里选了非「自动」就听面板；否则听菜单栏写下来的文件（面板在这版系统上存不住选择）
    static func resolve(_ configured: WidgetBackgroundStyle) -> WidgetBackgroundStyle {
        if configured != .auto { return configured }
        return WidgetStyleFile.read() ?? configured
    }

    func timeline(for configuration: JieqiWidgetConfiguration, in context: Context) async -> Timeline<JieqiEntry> {
        // 数据一天只在 0 点后更新一次：现在给一个 entry，0 点整再给一个（让「今天」高亮准点翻页），
        // 然后请系统在 0 点过 3 分钟再问一次，那时主 App 已经写好新的一天
        let snapshot = CalendarSnapshot.read()
        let cal = Calendar.current
        let now = Date()
        let today = cal.startOfDay(for: now)
        let nextMidnight = cal.date(byAdding: .day, value: 1, to: today) ?? now.addingTimeInterval(24 * 3600)
        let style = Self.resolve(configuration.background)
        // 诊断探针：记录本次渲染实际拿到的档位
        try? "\(style.rawValue) @ \(Date())".write(toFile: NSHomeDirectory() + "/siji_style_probe.txt",
                                                   atomically: true, encoding: .utf8)
        let entries = [JieqiEntry(date: now, snapshot: snapshot, background: style),
                       JieqiEntry(date: nextMidnight.addingTimeInterval(1), snapshot: snapshot, background: style)]
        return Timeline(entries: entries, policy: .after(nextMidnight.addingTimeInterval(180)))
    }
}

// MARK: - Widget

struct JieqiWidgetView: View {
    let entry: JieqiEntry
    @Environment(\.colorScheme) private var systemScheme

    var body: some View {
        let style = entry.background
        let scheme = style.resolvedScheme(system: systemScheme)
        return ZStack {
            // 实心三档的底色画在内容层：系统在有色外观下会移除 containerBackground，
            // 画在这里才不会被一起抹掉
            if let fill = style.cardFill(system: systemScheme) {
                Rectangle().fill(fill)
            }
            CalendarWidgetView(snapshot: entry.snapshot, maxEvents: 4)
        }
        .environment(\.colorScheme, scheme)
        // containerBackground 必须提供，否则 WidgetKit 直接显示
        // “Please adopt containerBackground API” 占位错误页
        .containerBackground(for: .widget) { Rectangle().fill(style.containerFill) }
    }
}

struct JieqiWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "SijiCalendar",
                               intent: JieqiWidgetConfiguration.self,
                               provider: JieqiProvider()) { entry in
            JieqiWidgetView(entry: entry)
        }
        .configurationDisplayName("一周日历")
        .description("一周日历，同步系统日历里的日程与班次，带农历和节气。可自选背景模式。")
        .supportedFamilies([.systemMedium, .systemSmall])
        // 关掉系统给小组件加的默认内容留白，四周留白完全由视图自己控制（最小 2pt）
        .contentMarginsDisabled()
        // 允许系统在桌面/有色外观下整层移除背景，换成主题玻璃
        .containerBackgroundRemovable(true)
    }
}

@main
struct JieqiWidgetBundle: WidgetBundle {
    var body: some Widget {
        JieqiWidget()
        YearDotsWidget()
        MinuteDotsWidget()
    }
}
