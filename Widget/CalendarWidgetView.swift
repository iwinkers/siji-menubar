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
    /// 把快照铺成本周 7 天
    static func build(from snapshot: CalendarSnapshot?) -> (title: String, start: Date, days: [WidgetDay]) {
        // 快照可能是几天前写的：窗口始终从本周一开始，避免主 App 没开时停在过期的一周
        let snapshotStart = snapshot.flatMap { CalendarSnapshot.date(from: $0.start) }
        let thisMonday = CalendarSnapshot.monday()
        let start = max(snapshotStart ?? thisMonday, thisMonday)
        let cal = Calendar.current
        let firstYear = cal.component(.year, from: start)
        let lastYear = cal.component(.year, from: cal.date(byAdding: .day, value: 6, to: start) ?? start)

        var termByDay: [Date: String] = [:]
        for year in Set([firstYear, lastYear]) {
            for moment in SolarTerms.moments(of: year) {
                termByDay[cal.startOfDay(for: moment.date)] = moment.info.name
            }
        }
        let today = cal.startOfDay(for: Date())
        var days: [WidgetDay] = []
        for offset in 0..<7 {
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
        return (monthTitle(from: start, to: cal.date(byAdding: .day, value: 6, to: start) ?? start), start, days)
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

/// 小组件里画的那张一周日历：所有尺寸按可用空间等比推导，尽量吃满整块空间
struct CalendarWidgetView: View {
    @Environment(\.colorScheme) private var colorScheme
    /// 系统「透明 / 清晰」小组件外观会用强调渲染模式（全部内容转白、去掉底板）
    @Environment(\.widgetRenderingMode) private var renderingMode
    let snapshot: CalendarSnapshot?
    /// 上限；实际还会按可用高度再压
    var maxEvents: Int = 4

    /// 透明背景下的文字阴影：浅色模式用极轻的黑影，深色模式加重一点
    private var textShadow: Color {
        colorScheme == .dark ? Color.black.opacity(0.45) : Color.black.opacity(0.14)
    }

    private var textShadowRadius: CGFloat { colorScheme == .dark ? 1.6 : 0.9 }

    private let accent = Color(hex: "#5B5BD6")

    var body: some View {
        let built = WidgetDays.build(from: snapshot)
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            // 小号（约 170 宽）只排本周七天，中/大号排两周
            let isSmall = w < 240
            let dayCount = 7
            let rows = 1
            let pad: CGFloat = 6  // 四周留白（系统默认留白已关闭，这里自己给）
            let innerW = w - pad * 2
            let innerH = h - pad * 2

            // 纵向分配：标题 13%、星期 6%，剩下各行日期平分
            let headerH = innerH * (isSmall ? 0.17 : 0.170)
            // 月份标题与星期之间单独留一道更宽的空隙，星期整体下移
            let headerGap = innerH * (isSmall ? 0.0 : 0.030)
            let weekdayH = innerH * (isSmall ? 0.0 : 0.062)
            let gap = innerH * (isSmall ? 0.018 : 0.008)
            let rowsH = max(0, innerH - headerH - headerGap - weekdayH - gap * CGFloat(isSmall ? 1 : 2) - (isSmall || rows == 1 ? 0 : 1.5))
            let rowH = rowsH / CGFloat(rows)
            let colWidth = innerW / 7

            let titleSize = max(12, headerH * (isSmall ? 0.70 : 0.80))
            let weekdaySize = min(max(8, weekdayH * 0.80), 9.5)
            let daySize = max(9, min(min(rowH * 0.17, colWidth * 0.34), 26))
            let subSize = max(8, min(min(rowH * 0.15, colWidth * 0.40), 17))
            let colGap = max(1.5, w * 0.006)

            let perCell = min(maxEvents, isSmall ? 1 : (rowH > 100 ? 4 : (rowH > 72 ? 3 : 2)))
            // 按单元格可用高度反推：保证每条日程完整显示、字号尽量大，不再溢出裁切
            let badgeHForRows = daySize * 1.15
            let vSpace = max(1, rowH * 0.022)
            let vPad = max(1.2, rowH * 0.014)
            let chipH = max(9, (rowH - badgeHForRows - vPad * 2 - vSpace * CGFloat(perCell)) / CGFloat(perCell) - 2.0)
            let rawEventSize = max(8, min(min(chipH * 0.78, colWidth * 0.36), 18))
            let eventSize = uniformEventSize(raw: rawEventSize, colWidth: colWidth, days: built.days,
                                             perCell: perCell, showLunar: !isSmall)
            let titleText = isSmall
                ? (built.title.components(separatedBy: " · ").first ?? built.title)
                : built.title

            VStack(alignment: .leading, spacing: gap) {
                HStack(alignment: .firstTextBaseline, spacing: titleSize * 0.4) {
                    Text(titleText)
                        .font(.system(size: titleSize, weight: .bold, design: .rounded))
                    if isSmall {
                        Text("本周")
                            .font(.system(size: titleSize * 0.58, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, isSmall ? 0 : 4)
                .frame(height: headerH, alignment: .top)

                if !isSmall {
                    HStack(spacing: 0) {
                        ForEach(["一", "二", "三", "四", "五", "六", "日"], id: \.self) { name in
                            Text(name)
                                .font(.system(size: weekdaySize, weight: .semibold, design: .rounded))
                                .foregroundStyle(.secondary)
                                .frame(width: colWidth)
                        }
                    }
                    .frame(height: weekdayH, alignment: .top)
                    .padding(.top, headerGap)
                }

                if isSmall {
                    VStack(spacing: 0) {
                        ForEach(Array(built.days.prefix(7))) { day in
                            smallRow(day, height: rowsH / 7)
                        }
                    }
                    .frame(height: rowsH)
                    Spacer(minLength: 0)
                } else {
                VStack(spacing: gap) {
                    ForEach(0..<rows, id: \.self) { row in
                        HStack(spacing: 0) {
                            ForEach(0..<7, id: \.self) { column in
                                let index = row * 7 + column
                                if index < dayCount {
                                    cell(built.days[index],
                                         limit: perCell,
                                         rowHeight: rowH,
                                         daySize: daySize,
                                         subSize: subSize,
                                         eventSize: eventSize,
                                         chipH: chipH,
                                         badgeWidth: min(daySize * 1.55, colWidth - 4),
                                         colWidth: colWidth,
                                         showLunar: !isSmall)
                                    .frame(width: colWidth)
                                } else {
                                    Color.clear.frame(width: colWidth)
                                }
                            }
                        }
                        .frame(height: rowH)
                        if rows > 1, row == 0 {
                            Rectangle()
                                .fill(Color.primary.opacity(0.06))
                                .frame(height: 1)
                                .padding(.horizontal, colWidth * 0.1)
                        }
                    }
                }
                }
                Spacer(minLength: 0)
            }
            .frame(width: innerW, height: innerH, alignment: .topLeading)
            .padding(pad)
        }
    }



    /// 列内左右留白：7 列共用一个算法，保证「星期 / 日期 / 日程条」三者左右边界一致
    static func contentHPad(_ colWidth: CGFloat) -> CGFloat {
        max(2, colWidth * 0.04)
    }

    /// 交节当天是否要显示节气名：没开农历的不显示；日历里已经有同名日程（比如自己建了「冬至」）也不重复显示
    private func showsTerm(day: WidgetDay, enabled: Bool) -> Bool {
        guard enabled, let term = day.term else { return false }
        return !day.events.contains { $0.title.contains(term) }
    }

    /// 全周统一日程字号：先按最长的那条标题算出统一缩放，避免有的缩字有的不缩
    private func uniformEventSize(raw: CGFloat, colWidth: CGFloat, days: [WidgetDay],
                                  perCell: Int, showLunar: Bool) -> CGFloat {
        let hPad = Self.contentHPad(colWidth)
        let contentW = max(8, colWidth - hPad * 2)
        let sidePad = max(1, raw * 0.07)
        let barW = max(1.5, raw * 0.10)
        let gapW = max(1, raw * 0.09)
        let avail = max(10, contentW - sidePad * 2 - barW - gapW)
        var widest: CGFloat = 1
        for day in days {
            let limit = showsTerm(day: day, enabled: showLunar) ? max(1, perCell - 1) : perCell
            for event in day.events.prefix(limit) {
                widest = max(widest, textWidth(event.title, size: raw))
            }
        }
        guard widest > avail else { return raw }
        let factor = max(0.7, avail / widest)
        return max(8, raw * factor)
    }

    private func textWidth(_ text: String, size: CGFloat) -> CGFloat {
        let font = NSFont.systemFont(ofSize: size, weight: .semibold)
        return (text as NSString).size(withAttributes: [.font: font]).width * 1.04
    }

    private func smallRow(_ day: WidgetDay, height: CGFloat) -> some View {
        let numSize = max(11, min(height * 0.70, 17))
        let tagSize = max(8, min(height * 0.52, 12.5))
        let week = ["日", "一", "二", "三", "四", "五", "六"][Calendar.current.component(.weekday, from: day.date) - 1]
        let color: Color = day.isWeekend ? Color(hex: "#E5484D") : .primary
        return HStack(spacing: max(3, height * 0.18)) {
            Text("\(Calendar.current.component(.day, from: day.date))")
                .font(.system(size: numSize, weight: .semibold, design: .rounded))
                .foregroundStyle(day.isToday ? .white : color)
                .frame(width: numSize * 1.7, height: height * 0.78)
                .background(RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(day.isToday ? accent : Color.clear))
            Text("\(week)")
                .font(.system(size: tagSize, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
                .frame(width: tagSize * 1.6, alignment: .leading)
            if let first = day.events.first {
                HStack(spacing: 2) {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(Color(hex: first.color))
                        .frame(width: 2, height: tagSize)
                    Text(first.title)
                        .font(.system(size: tagSize, weight: .medium, design: .rounded))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
            } else if let term = day.term {
                Text(term)
                    .font(.system(size: tagSize, weight: .bold, design: .rounded))
                    .foregroundStyle(accent)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .frame(height: height, alignment: .center)
        .padding(.horizontal, 2)
        .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(day.isToday ? accent.opacity(0.08) : Color.clear))
    }

    private func cell(_ day: WidgetDay,
                      limit: Int,
                      rowHeight: CGFloat,
                      daySize: CGFloat,
                      subSize: CGFloat,
                      eventSize: CGFloat,
                      chipH: CGFloat,
                      badgeWidth: CGFloat,
                      colWidth: CGFloat,
                      showLunar: Bool) -> some View {
        let numberColor: Color = day.isToday ? .white : (day.isWeekend ? Color(hex: "#E5484D") : .primary)
        let badgeW = badgeWidth
        let badgeH = daySize * 1.15
        let hPad = Self.contentHPad(colWidth)
        let contentW = max(8, colWidth - hPad * 2)
        // 行距与上下内边距必须和 chipH 反推时用的 vSpace/vPad 完全一致，
        // 否则内容会比格子高一截，SwiftUI 会把超出的部分居中，表现为「今天那格整体偏高」
        let vSpace = max(1, rowHeight * 0.022)
        let vPad = max(1.2, rowHeight * 0.014)
        return VStack(alignment: .leading, spacing: vSpace) {
            Text("\(Calendar.current.component(.day, from: day.date))")
                .font(.system(size: daySize, weight: day.isToday ? .bold : .semibold, design: .rounded))
                .foregroundStyle(numberColor)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(width: badgeW, height: badgeH)
                .shadow(color: textShadow, radius: textShadowRadius, x: 0, y: 0.5)
                .background(RoundedRectangle(cornerRadius: badgeH * 0.44, style: .continuous)
                    .fill(day.isToday ? accent : Color.clear)
                    .overlay {
                        // 透明外观下所有内容都是白色，实心圆会把数字吃掉，改成圈线
                        if day.isToday && renderingMode == .accented {
                            RoundedRectangle(cornerRadius: badgeH * 0.44, style: .continuous)
                                .strokeBorder(Color.white, lineWidth: max(1, badgeH * 0.07))
                        }
                    })
                .frame(width: contentW, height: badgeH, alignment: .center)
            if let term = day.term, showsTerm(day: day, enabled: showLunar) {
                Text(term)
                    .font(.system(size: min(subSize, eventSize * 0.95), weight: .bold, design: .rounded))
                    .foregroundColor(colorScheme == .dark ? Color(hex: "#C9C9FF") : accent)
                    .shadow(color: textShadow, radius: textShadowRadius, x: 0, y: 0.5)
                    .lineLimit(1)
                    .minimumScaleFactor(0.70)
                    .padding(.horizontal, max(1, eventSize * 0.07))
                    .frame(width: contentW, height: chipH * 0.94, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: max(2.5, eventSize * 0.26), style: .continuous)
                        .fill(accent.opacity(colorScheme == .dark ? 0.20 : 0.12)))
            }
            // 深色壁纸上深色字看不清：底色提亮一档，文字统一用主色（深色模式即白字）
            // 透明背景：日程条底色提到能压住壁纸的程度，文字另加轻阴影
            let bandAlpha: Double = colorScheme == .dark ? 0.36 : 0.30
            let termSlot = showsTerm(day: day, enabled: showLunar)
            let eventSlots = termSlot ? max(1, limit - 1) : limit
            let overflow = day.events.count > eventSlots
            let shownCount = overflow ? max(0, eventSlots - 1) : min(day.events.count, eventSlots)
            ForEach(day.events.prefix(shownCount), id: \.self) { event in
                let tint = Color(hex: event.color)
                HStack(spacing: max(1, eventSize * 0.09)) {
                    RoundedRectangle(cornerRadius: 1, style: .continuous)
                        .fill(tint)
                        .frame(width: max(1.5, eventSize * 0.10))
                    Text(event.title)
                        .font(.system(size: eventSize, weight: .semibold, design: .rounded))
                        .foregroundStyle(.primary)
                        .shadow(color: textShadow, radius: textShadowRadius, x: 0, y: 0.5)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .allowsTightening(true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, max(1, eventSize * 0.07))
                .frame(width: contentW, height: chipH, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: max(2.5, eventSize * 0.26), style: .continuous)
                    .fill(tint.opacity(bandAlpha)))
            }
            if overflow {
                Text("+\(day.events.count - shownCount)")
                    .font(.system(size: eventSize, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.horizontal, max(1, eventSize * 0.07))
                    .frame(width: contentW, height: chipH, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: max(2.5, eventSize * 0.26), style: .continuous)
                        .fill(Color(hex: "#8E8E93").opacity(bandAlpha)))
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, hPad)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.vertical, vPad)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(Color.primary.opacity(day.isToday ? 0.10 : 0.0)))
    }
}
