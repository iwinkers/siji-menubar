import SwiftUI

extension Color {
    init(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else {
            self = .gray
            return
        }
        self = Color(.sRGB,
                     red: Double((value >> 16) & 0xFF) / 255,
                     green: Double((value >> 8) & 0xFF) / 255,
                     blue: Double(value & 0xFF) / 255)
    }
}

/// 一天在小组件格子里的样子（由快照 + 节气/农历推出来）
struct WidgetDay: Identifiable {
    let id: String
    let date: Date
    let isToday: Bool
    let isWeekend: Bool
    let lunar: String
    let term: String?
    let events: [CalendarSnapshot.Event]
}

enum WidgetDays {
    /// 把快照铺成 14 天
    static func build(from snapshot: CalendarSnapshot?) -> (title: String, start: Date, days: [WidgetDay]) {
        let start = snapshot.flatMap { CalendarSnapshot.date(from: $0.start) } ?? CalendarSnapshot.monday()
        let cal = Calendar.current
        let firstYear = cal.component(.year, from: start)
        let lastYear = cal.component(.year, from: cal.date(byAdding: .day, value: 13, to: start) ?? start)

        var termByDay: [Date: String] = [:]
        for year in Set([firstYear, lastYear]) {
            for moment in SolarTerms.moments(of: year) {
                termByDay[cal.startOfDay(for: moment.date)] = moment.info.name
            }
        }
        let today = cal.startOfDay(for: Date())
        var days: [WidgetDay] = []
        for offset in 0..<14 {
            guard let date = cal.date(byAdding: .day, value: offset, to: start) else { continue }
            let key = CalendarSnapshot.key(for: date)
            let weekday = cal.component(.weekday, from: date)
            days.append(WidgetDay(id: key,
                                  date: date,
                                  isToday: date == today,
                                  isWeekend: weekday == 1 || weekday == 7,
                                  lunar: Fmt.lunarShort(date),
                                  term: termByDay[date],
                                  events: snapshot?.events(on: key) ?? []))
        }
        return (monthTitle(from: start, to: cal.date(byAdding: .day, value: 13, to: start) ?? start), start, days)
    }

    static func monthTitle(from start: Date, to end: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "MMMM"
        let first = f.string(from: start)
        let last = f.string(from: end)
        return first == last ? first : "\(first) · \(last)"
    }
}

/// 小组件里画的那张两周日历：大号能放三条日程，中号按格子高度自动少放
struct CalendarWidgetView: View {
    let snapshot: CalendarSnapshot?
    /// 上限；实际还会按可用高度再压
    var maxEvents: Int = 3

    private let accent = Color(hex: "#5B5BD6")

    var body: some View {
        let built = WidgetDays.build(from: snapshot)
        GeometryReader { geo in
            let header: CGFloat = 30
            let rowHeight = max(40, (geo.size.height - header - 26) / 2)
            let perCell = min(maxEvents, rowHeight > 96 ? 3 : (rowHeight > 72 ? 2 : 1))
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(built.title)
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                    Text("两周")
                        .font(.system(size: 9, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .frame(height: 18)

                HStack(spacing: 3) {
                    ForEach(["一", "二", "三", "四", "五", "六", "日"], id: \.self) { name in
                        Text(name)
                            .font(.system(size: 8, weight: .semibold, design: .rounded))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                    }
                }
                .frame(height: 10)

                VStack(spacing: 4) {
                    ForEach(0..<2, id: \.self) { row in
                        HStack(spacing: 3) {
                            ForEach(0..<7, id: \.self) { column in
                                cell(built.days[row * 7 + column], limit: perCell)
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        .padding(10)
    }

    private func cell(_ day: WidgetDay, limit: Int) -> some View {
        let numberColor: Color = day.isToday ? .white : (day.isWeekend ? Color(hex: "#E5484D") : .primary)
        return VStack(alignment: .leading, spacing: 1) {
            Text("\(Calendar.current.component(.day, from: day.date))")
                .font(.system(size: 11, weight: day.isToday ? .bold : .semibold, design: .rounded))
                .foregroundStyle(numberColor)
                .frame(width: 17, height: 15)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(day.isToday ? accent : Color.clear))
            Text(day.term ?? day.lunar)
                .font(.system(size: 7, weight: day.term == nil ? .regular : .bold, design: .rounded))
                .foregroundColor(day.term == nil ? Color.secondary : accent)
                .lineLimit(1)
            ForEach(day.events.prefix(limit), id: \.self) { event in
                HStack(spacing: 2) {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(Color(hex: event.color))
                        .frame(width: 2, height: 7)
                    Text(event.title)
                        .font(.system(size: 7, weight: .medium, design: .rounded))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 3)
        .padding(.vertical, 2)
        .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(day.isToday ? accent.opacity(0.08) : Color.primary.opacity(0.04)))
    }
}
