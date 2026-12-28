import WidgetKit
import SwiftUI

// MARK: - 一天一格（小尺寸）

struct MinuteDotsEntry: TimelineEntry {
    let date: Date
}

struct MinuteDotsProvider: TimelineProvider {
    func placeholder(in context: Context) -> MinuteDotsEntry {
        MinuteDotsEntry(date: Date())
    }

    func getSnapshot(in context: Context, completion: @escaping (MinuteDotsEntry) -> Void) {
        completion(MinuteDotsEntry(date: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<MinuteDotsEntry>) -> Void) {
        // 每 5 分钟翻一格：一次给出接下来 6 小时、每 5 分钟一个 entry，
        // 这样到点直接换 precomputed 的画面，不用频繁唤醒扩展去重算
        let cal = Calendar.current
        let now = Date()
        let startOfBlock = cal.dateInterval(of: .minute, for: now)?.start ?? now
        var entries: [MinuteDotsEntry] = [MinuteDotsEntry(date: now)]
        for step in 1 ... 72 {
            guard let t = cal.date(byAdding: .minute, value: step * 5, to: startOfBlock) else { break }
            entries.append(MinuteDotsEntry(date: t))
        }
        let end = entries.last?.date.addingTimeInterval(60) ?? now.addingTimeInterval(3600)
        completion(Timeline(entries: entries, policy: .after(end)))
    }
}

struct MinuteDotsWidgetView: View {
    let entry: MinuteDotsEntry

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        // 只有点阵，不带任何文字
        MinuteDotsView(date: entry.date)
            .containerBackground(for: .widget) { MinuteDotsPalette(colorScheme).background }
    }
}

struct MinuteDotsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "SijiMinuteDots", provider: MinuteDotsProvider()) { entry in
            MinuteDotsWidgetView(entry: entry)
        }
        .configurationDisplayName("一天")
        .description("一天 288 个点，每个点代表 5 分钟：过去的灰色、还没到的绿色、当前这 5 分钟橙色，过完一天重新开始。")
        .supportedFamilies([.systemSmall])
        .contentMarginsDisabled()
    }
}
