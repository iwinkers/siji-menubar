import WidgetKit
import SwiftUI

// MARK: - 一年一格（小尺寸）

struct YearDotsEntry: TimelineEntry {
    let date: Date
}

struct YearDotsProvider: TimelineProvider {
    func placeholder(in context: Context) -> YearDotsEntry {
        YearDotsEntry(date: Date())
    }

    func getSnapshot(in context: Context, completion: @escaping (YearDotsEntry) -> Void) {
        completion(YearDotsEntry(date: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<YearDotsEntry>) -> Void) {
        // 一天只需要翻一格：现在给一个 entry，0 点整再给一个，之后请系统过 0 点再来问
        let cal = Calendar.current
        let now = Date()
        let today = cal.startOfDay(for: now)
        let nextMidnight = cal.date(byAdding: .day, value: 1, to: today) ?? now.addingTimeInterval(24 * 3600)
        let entries = [YearDotsEntry(date: now),
                       YearDotsEntry(date: nextMidnight.addingTimeInterval(1))]
        completion(Timeline(entries: entries, policy: .after(nextMidnight.addingTimeInterval(180))))
    }
}

struct YearDotsWidgetView: View {
    let entry: YearDotsEntry

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        // 浅色白底黑点、深色深底浅点，配色跟 YearDotsView 共用一套
        YearDotsView(date: entry.date)
            .containerBackground(for: .widget) { YearDotsPalette(colorScheme).background }
    }
}

struct YearDotsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "SijiYearDots", provider: YearDotsProvider()) { entry in
            YearDotsWidgetView(entry: entry)
        }
        .configurationDisplayName("一年")
        .description("一年 365 天，一天一个点：过去的黑色、还没到的灰色、今天橙色，过完一年重新开始，跟随浅色与深色外观。")
        .supportedFamilies([.systemSmall])
        .contentMarginsDisabled()
    }
}
