import SwiftUI

/// 「年轮」：本月日历。样式照用户给的参考图复刻——细虚线圈住的月卡、
/// 左上「12月」朱红加一道细竖线、日→六 一排浅灰星期字、今日朱红实心圆白字。
/// 农历日期不做，所以也没有初一那道红色下划线。
struct CalendarPanelView: View {
    @ObservedObject var model: AppModel
    @Environment(\.colorScheme) private var scheme
    @State private var events: [CalendarBridge.TodayEvent] = []
    @State private var hasAccess = CalendarBridge.shared.hasAccess

    /// 参考图的朱红／砖红，不做成系统蓝，和节气页区分开
    private let seal = Color(red: 0.85, green: 0.30, blue: 0.24)

    private var calendar: Calendar { Calendar.current }
    private var today: Date { model.now }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            monthCard
            scheduleSection
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .frame(width: 384)
        .onAppear {
            model.startTicking()
            reloadEvents()
        }
        .onDisappear { model.stopTicking() }
    }

    // MARK: - 月卡

    private var monthCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            weekdayRow
            dayGrid
        }
        .padding(.horizontal, 16)
        .padding(.top, 15)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.primary.opacity(scheme == .dark ? 0.055 : 0.03))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(
                    Color.primary.opacity(scheme == .dark ? 0.16 : 0.13),
                    style: StrokeStyle(lineWidth: 1, dash: [3.5, 3.5])
                )
        )
    }

    private var header: some View {
        HStack(spacing: 9) {
            Text(monthTitle)
                .font(.system(size: 17, weight: .semibold, design: .rounded))
                .foregroundStyle(seal)
            Spacer(minLength: 0)
            // 年份和月份同号字，贴右缘
            Text(yearTitle)
                .font(.system(size: 17, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    private var monthTitle: String {
        let comps = calendar.dateComponents([.month], from: today)
        return "\(comps.month ?? 1)月"
    }

    private var yearTitle: String {
        let comps = calendar.dateComponents([.year], from: today)
        return "\(comps.year ?? 2026)年"
    }

    private var weekdayRow: some View {
        HStack(spacing: 0) {
            ForEach(["日", "一", "二", "三", "四", "五", "六"], id: \.self) { s in
                Text(s)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private var dayGrid: some View {
        let cells = Self.cells(for: today, calendar: calendar)
        let rows = stride(from: 0, to: cells.count, by: 7).map { Array(cells[$0 ..< min($0 + 7, cells.count)]) }
        return VStack(spacing: 9) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 0) {
                    ForEach(Array(row.enumerated()), id: \.offset) { _, day in
                        cell(day)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func cell(_ day: Int?) -> some View {
        let isToday = day.map { calendar.isDate(DateComponents(calendar: calendar,
                                                               year: calendar.component(.year, from: today),
                                                               month: calendar.component(.month, from: today),
                                                               day: $0).date ?? today, inSameDayAs: today) } ?? false
        ZStack {
            if let day {
                if isToday {
                    Circle()
                        .fill(seal)
                        .frame(width: 29, height: 29)
                    Text("\(day)")
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                } else {
                    Text("\(day)")
                        .font(.system(size: 14, weight: .medium, design: .rounded))
                        .foregroundStyle(Color.primary.opacity(0.88))
                        .monospacedDigit()
                }
            }
        }
        .frame(height: 29)
    }


    // MARK: - 今日日程

    private func reloadEvents() {
        events = CalendarBridge.shared.todayEvents()
        hasAccess = CalendarBridge.shared.hasAccess || CalendarBridge.demoOverride != nil
    }

    private var scheduleSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("今日日程")
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text(hasAccess ? "\(events.count) 项" : "未授权")
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(.tertiary)
            }

            if events.isEmpty {
                Text(hasAccess ? "今天没有日程" : "在菜单里点「授权读取日历」后显示今天的日程")
                    .font(.system(size: 11.5, design: .rounded))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 12)
                    .padding(.horizontal, 12)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(Color.primary.opacity(scheme == .dark ? 0.045 : 0.025))
                    )
            } else {
                ForEach(events) { event in
                    eventCard(event)
                }
            }
        }
    }

    /// 一条日程：左边一根日历色竖条，右侧标题 / 日历名 / 地点 / 时间
    private func eventCard(_ event: CalendarBridge.TodayEvent) -> some View {
        let tint = Color(nsColor: NSColor(hex: event.colorHex) ?? .systemBlue)
        let ink = inkColor(tint)
        let lines = detailLines(event)
        return HStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(ink)
                .frame(width: 3.5)
                .padding(.vertical, 9)
            VStack(alignment: .leading, spacing: 2) {
                if let travel = travelText(event) {
                    Text(travel)
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(ink)
                        .padding(.bottom, 1)
                }
                Text(event.title)
                    .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(ink)
                ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                    Text(line)
                        .font(.system(size: 12, weight: index == lines.count - 1 ? .semibold : .regular, design: .rounded))
                        .foregroundStyle(ink.opacity(index == lines.count - 1 ? 1 : 0.82))
                }
            }
            .padding(.leading, 9)
            .padding(.vertical, 8)
            Spacer(minLength: 0)
        }
        .padding(.trailing, 12)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(tint.opacity(scheme == .dark ? 0.16 : 0.13))
        )
    }

    /// 竖条与文字的颜色：浅色模式压深成墨蓝那种，深色模式提亮，保证两种模式都读得清
    private func inkColor(_ tint: Color) -> Color {
        guard let base = NSColor(tint).usingColorSpace(.sRGB) else { return tint }
        if scheme == .dark {
            return Color(nsColor: base.blended(withFraction: 0.62, of: .white) ?? base)
        }
        return Color(nsColor: base.blended(withFraction: 0.55, of: .black) ?? base)
    }

    /// 日历名、地点、时间——空的就不占行
    private func detailLines(_ event: CalendarBridge.TodayEvent) -> [String] {
        var lines: [String] = []
        if !event.calendarTitle.isEmpty && event.calendarTitle != event.title {
            lines.append(event.calendarTitle)
        }
        if !event.location.isEmpty { lines.append(event.location) }
        lines.append(timeText(event))
        return lines
    }

    /// 「行程时间 25 分钟」——只有日历里给这条日程设了行程时间才有
    private func travelText(_ event: CalendarBridge.TodayEvent) -> String? {
        guard let seconds = event.travelSeconds, seconds > 0 else { return nil }
        let minutes = max(1, Int((seconds / 60).rounded()))
        if minutes < 60 { return "行程时间\(minutes)分钟" }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "行程时间\(hours)小时" : "行程时间\(hours)小时\(rest)分钟"
    }

    private func timeText(_ event: CalendarBridge.TodayEvent) -> String {
        guard !event.allDay else { return "全天" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm"
        let start = f.string(from: event.start)
        let end = f.string(from: event.end)
        return start == end ? start : "\(start)–\(end)"
    }

    /// 本月 1 号前的空格 + 当月天数，凑成整周
    static func cells(for date: Date, calendar: Calendar) -> [Int?] {
        guard let interval = calendar.dateInterval(of: .month, for: date) else { return [] }
        let first = interval.start
        let weekday = calendar.component(.weekday, from: first) // 1 = 周日
        let count = calendar.range(of: .day, in: .month, for: date)?.count ?? 30
        var cells = [Int?](repeating: nil, count: weekday - 1)
        cells += (1 ... count).map { Optional($0) }
        while cells.count % 7 != 0 { cells.append(nil) }
        return cells
    }
}

extension NSColor {
    /// #RRGGBB → 颜色
    convenience init?(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
        self.init(srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
                  green: CGFloat((value >> 8) & 0xFF) / 255,
                  blue: CGFloat(value & 0xFF) / 255,
                  alpha: 1)
    }
}
