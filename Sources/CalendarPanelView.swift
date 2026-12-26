import SwiftUI

/// 「年轮」：本月日历。样式照用户给的参考图复刻——细虚线圈住的月卡、
/// 左上「12月」朱红加一道细竖线、日→六 一排浅灰星期字、今日朱红实心圆白字。
/// 农历日期不做，所以也没有初一那道红色下划线。
struct CalendarPanelView: View {
    @ObservedObject var model: AppModel
    @Environment(\.colorScheme) private var scheme

    /// 参考图的朱红／砖红，不做成系统蓝，和节气页区分开
    private let seal = Color(red: 0.85, green: 0.30, blue: 0.24)

    private var calendar: Calendar { Calendar.current }
    private var today: Date { model.now }

    var body: some View {
        VStack(spacing: 0) {
            monthCard
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .frame(width: 384)
        .onAppear { model.startTicking() }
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
            Rectangle()
                .fill(Color.primary.opacity(0.14))
                .frame(width: 1, height: 14)
            Text(yearTitle)
                .font(.system(size: 13.5, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
                .monospacedDigit()
            Spacer(minLength: 0)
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
