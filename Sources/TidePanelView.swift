import SwiftUI

/// 潮汐图：舟山（沈家门站）当天 0–24 点的潮高曲线，
/// 高低潮点、日出日落竖线、当前时刻的红点都在这张图上，可左右翻日。
struct TidePanelView: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var place = Place.shared
    /// 验收用：固定「现在」，不受面板节拍影响
    var fixedNow: Date? = nil
    @State private var offset = 0
    /// 潮汐页可见时的分钟级节拍，让红线「现在」和当前潮位每分钟往前走
    @State private var minuteNow = Date()
    @State private var minuteTimer: Timer?
    @Environment(\.colorScheme) private var scheme

    private var calendar: Calendar { .current }

    private var now: Date { fixedNow ?? max(model.now, minuteNow) }

    private var shownDay: Date {
        calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now))
            ?? calendar.startOfDay(for: now)
    }

    /// 潮汐图整块是舟山沈家门站：曲线、高低潮、日出日落虚线与夜间底色都按站点算。
    /// 下面「日出月落」卡才是当地时刻，两者各标各的地点，不算重复。
    private var tide: Tide.Day { Tide.day(shownDay, calendar: calendar) }

    private var isToday: Bool { calendar.isDate(shownDay, inSameDayAs: now) }

    private var accent: Color { Color(red: 0.16, green: 0.55, blue: 0.85) }

    private var night: Color {
        scheme == .dark
            ? Color(red: 0.45, green: 0.44, blue: 0.72).opacity(0.22)
            : Color(red: 0.69, green: 0.66, blue: 0.94).opacity(0.30)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // 自上而下：十二时辰 → 日出月落（当地）→ 潮汐图标题 → 当前潮位/最近高低潮 → 日期切换 + 曲线
            ShichenStrip(now: isToday ? now : nil, accent: accent)
            sunMoonCard
            tideTitle
            tideNowCard
            dayNav
            chartCard
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .frame(width: 384)
        .onAppear {
            place.refresh()
            if fixedNow == nil {
                model.startTicking()
                startMinuteTicking()
            }
        }
        .onDisappear {
            if fixedNow == nil {
                model.stopTicking()
                stopMinuteTicking()
            }
        }
    }

    // MARK: - 分钟级节拍

    /// 只在潮汐页可见时走：对齐到整分钟触发，切走面板就停，不耗电
    private func startMinuteTicking() {
        guard minuteTimer == nil else { return }
        minuteNow = Date()
        let nextMinute = calendar.nextDate(after: Date(),
                                           matching: DateComponents(second: 0),
                                           matchingPolicy: .nextTime)
            ?? Date().addingTimeInterval(60)
        let timer = Timer(fire: nextMinute, interval: 60, repeats: true) { _ in
            DispatchQueue.main.async { minuteNow = Date() }
        }
        RunLoop.main.add(timer, forMode: .common)
        minuteTimer = timer
    }

    private func stopMinuteTicking() {
        minuteTimer?.invalidate()
        minuteTimer = nil
    }

    // MARK: - 抬头

    /// 「潮汐图 · 舟山 · 沈家门」——管的是下面整块（当前潮位卡片一直到曲线）
    private var tideTitle: some View {
        HStack(spacing: 4) {
            Image(systemName: "water.waves")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(accent.opacity(0.9))
            Text("潮汐图")
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
            Text(Tide.stationName)
                .font(.system(size: 10, weight: .regular, design: .rounded))
                .foregroundStyle(.tertiary)
            Spacer(minLength: 0)
        }
    }

    private var dayNav: some View {
        VStack(spacing: 8) {
            HStack(spacing: 0) {
                arrow("chevron.left") { offset -= 1 }
                Spacer(minLength: 0)
                Text(dayText(shownDay))
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(accent)
                    .monospacedDigit()
                Spacer(minLength: 0)
                arrow("chevron.right") { offset += 1 }

                Button {
                    offset = 0
                } label: {
                    Text("现在")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(offset == 0 ? accent.opacity(0.45) : accent)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 4)
                        .background(
                            Capsule().fill(Color.primary.opacity(offset == 0 ? 0.04 : 0.09))
                        )
                }
                .buttonStyle(.plain)
                .focusable(false)
                .disabled(offset == 0)
                .padding(.leading, 8)
            }
        }
    }

    private func arrow(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 24, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
    }

    private func dayText(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy年M月d日 EEE"
        return f.string(from: date)
    }

    // MARK: - 当前潮位 + 最近一次高潮/低潮（沈家门站）

    private var tideNowCard: some View {
        let base = isToday ? now : shownDay.addingTimeInterval(12 * 3600)
        let level = Tide.level(at: base)
        let rising = Tide.level(at: base.addingTimeInterval(600)) >= level
        let near = Tide.nearestExtremes(around: base, calendar: calendar)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Image(systemName: "water.waves")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(accent.opacity(0.85))
                Text(isToday ? "当前潮位" : "当日潮位")
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                if !isToday {
                    Text("12:00")
                        .font(.system(size: 10, weight: .regular, design: .rounded))
                        .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 0)
            }

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "water.waves")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(accent.opacity(0.9))
                Text(String(format: "%.2f", level))
                    .font(.system(size: 26, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text("米")
                    .font(.system(size: 12.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                if isToday {
                    Image(systemName: rising ? "arrow.up.right" : "arrow.down.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(accent)
                }
                Spacer(minLength: 0)
                Text(rising ? "涨潮" : "落潮")
                    .font(.system(size: 10.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.tertiary)
            }

            Divider()
                .opacity(0.45)
                .padding(.horizontal, 2)

            extremeRow("低潮", near.low, arrow: "arrow.down",
                       tint: Color(red: 0.95, green: 0.63, blue: 0.18))
            extremeRow("高潮", near.high, arrow: "arrow.up",
                       tint: accent)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
    }

    private func extremeRow(_ title: String, _ extreme: Tide.Extreme?,
                            arrow: String, tint: Color) -> some View {
        HStack(spacing: 6) {
            ZStack {
                Circle().fill(tint.opacity(0.18)).frame(width: 15, height: 15)
                Image(systemName: arrow)
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(tint)
            }
            Text(title)
                .font(.system(size: 10.5, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
            Spacer(minLength: 6)
            Text(dayTag(extreme?.date))
                .font(.system(size: 10.5, weight: .regular, design: .rounded))
                .foregroundStyle(.tertiary)
            Text(clock(extreme?.date))
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.primary)
            Text(String(format: "%.2f 米", extreme?.level ?? 0))
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 58, alignment: .trailing)
        }
    }

    /// 今天 / 明天 / 昨天 / 周几
    private func dayTag(_ date: Date?) -> String {
        guard let date else { return "" }
        let d = calendar.startOfDay(for: date)
        let today = calendar.startOfDay(for: now)
        let diff = calendar.dateComponents([.day], from: today, to: d).day ?? 0
        switch diff {
        case 0: return "今天"
        case 1: return "明天"
        case -1: return "昨天"
        default:
            let f = DateFormatter()
            f.locale = Locale(identifier: "zh_CN")
            f.dateFormat = "EEE"
            return f.string(from: date)
        }
    }

    // MARK: - 图表

    private var chartCard: some View {
        let day = tide
        let label = axisRange(day)
        return VStack(spacing: 0) {
            TideChart(day: day,
                      now: isToday ? now : nil,
                      yMin: label.min,
                      yMax: label.max,
                      accent: accent,
                      night: night)
                .frame(height: 214)
                .padding(.leading, 12)
                .padding(.trailing, 10)
                .padding(.top, 22)
                .overlay(alignment: .topTrailing) {
                    Text("潮高 (m)")
                        .font(.system(size: 10, weight: .regular, design: .rounded))
                        .foregroundStyle(.secondary)
                        .padding(.trailing, 12)
                        .padding(.top, 2)
                }

            Divider()
                .opacity(0.4)
                .padding(.horizontal, 12)
                .padding(.top, 2)

            HStack(spacing: 0) {
                sunItem("sunrise.fill", "日出", day.sunrise,
                        Color(red: 0.95, green: 0.63, blue: 0.18))
                Spacer(minLength: 8)
                sunItem("sunset.fill", "日落", day.sunset,
                        Color(red: 0.51, green: 0.44, blue: 0.82))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
        }
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
    }

    /// 日月按「当前位置」算，标题里把地名写出来
    private var skyLocal: SkyToday {
        Sky.today(shownDay.addingTimeInterval(12 * 3600),
                  calendar: calendar,
                  latitude: place.spot.lat,
                  longitude: place.spot.lon)
    }

    // MARK: - 日出日落 / 月出月落（按当前位置）

    private var sunMoonCard: some View {
        let sky = skyLocal
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 4) {
                Image(systemName: place.spot.fromDevice ? "location.fill" : "location.slash")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(accent.opacity(0.85))
                Text("日出月落")
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                Text(place.spot.name)
                    .font(.system(size: 10, weight: .regular, design: .rounded))
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 0)
            }

            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    timeItem("sunrise.fill", "日出", sky.sunrise,
                             Color(red: 0.95, green: 0.63, blue: 0.18))
                    Spacer(minLength: 8)
                    timeItem("sunset.fill", "日落", sky.sunset,
                             Color(red: 0.95, green: 0.63, blue: 0.18))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 8)

                Divider()
                    .opacity(0.45)
                    .padding(.horizontal, 10)

                HStack(spacing: 0) {
                    timeItem("moonrise.fill", "月出", sky.moonrise,
                             Color(red: 0.51, green: 0.44, blue: 0.82))
                    Spacer(minLength: 8)
                    timeItem("moonset.fill", "月落", sky.moonset,
                             Color(red: 0.51, green: 0.44, blue: 0.82))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
            }
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
            )
        }
    }

    private func timeItem(_ icon: String, _ title: String, _ date: Date?, _ tint: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(tint.opacity(0.9))
                .frame(width: 14)
            Text(title)
                .font(.system(size: 10.5, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
            Text(clock(date))
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.primary)
        }
    }

    private func axisRange(_ day: Tide.Day) -> (min: Double, max: Double) {
        let lo = day.samples.min() ?? 0
        let hi = day.samples.max() ?? 4
        return (min(0, floor(lo)), max(4, ceil(hi)))
    }

    private func sunItem(_ icon: String, _ title: String, _ date: Date?, _ tint: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(tint.opacity(0.9))
            Text(clock(date))
                .font(.system(size: 12.5, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .help(title)
    }

    private func clock(_ date: Date?) -> String {
        guard let date else { return "--:--" }
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }
}

/// 只画曲线的那一块，用 Canvas 手绘：夜底色块、虚线、曲线、渐变填充、高低潮点、当前时刻
private struct TideChart: View {
    let day: Tide.Day
    let now: Date?
    let yMin: Double
    let yMax: Double
    let accent: Color
    let night: Color

    var body: some View {
        Canvas { ctx, size in
            let start = day.day
            // 右边留 26 给刻度文字，画图区就窄一点，免得标签被裁掉
            let gutter: CGFloat = 26
            let plotW = max(10, size.width - gutter)
            // 上下各留 8，刻度文字不会被裁一半
            let topInset: CGFloat = 9
            let bottomInset: CGFloat = 7
            let plotH = max(10, size.height - topInset - bottomInset)
            let total: Double = 86_400
            func x(_ date: Date) -> CGFloat {
                CGFloat(date.timeIntervalSince(start) / total) * plotW
            }
            func y(_ level: Double) -> CGFloat {
                let span = max(0.1, yMax - yMin)
                return topInset + plotH - CGFloat((level - yMin) / span) * plotH
            }

            // 夜：日出前、日落后铺一层淡紫
            let nightRects: [(CGFloat, CGFloat)] = {
                guard let rise = day.sunrise, let set = day.sunset else { return [] }
                return [(0, x(rise)), (x(set), plotW)]
            }()
            for (a, b) in nightRects where b > a {
                ctx.fill(Path(CGRect(x: a, y: 0, width: b - a, height: size.height)),
                         with: .color(night))
            }

            // 横向刻度线 + 右侧标尺
            var v = ceil(yMin)
            while v <= yMax + 0.001 {
                let yy = y(v)
                var line = Path()
                line.move(to: CGPoint(x: 0, y: yy))
                line.addLine(to: CGPoint(x: plotW, y: yy))
                ctx.stroke(line, with: .color(Color.primary.opacity(0.13)), lineWidth: 0.6)

                let text = Text(String(format: "%.0f", v))
                    .font(.system(size: 10.5, weight: .regular, design: .rounded))
                    .foregroundStyle(Color.secondary.opacity(0.9))
                ctx.draw(text, at: CGPoint(x: plotW + gutter / 2, y: yy))
                v += 1
            }

            // 日出日落虚线
            for date in [day.sunrise, day.sunset].compactMap({ $0 }) {
                var line = Path()
                line.move(to: CGPoint(x: x(date), y: 0))
                line.addLine(to: CGPoint(x: x(date), y: size.height))
                ctx.stroke(line, with: .color(Color.primary.opacity(0.28)),
                           style: StrokeStyle(lineWidth: 0.8, dash: [2, 3]))
            }

            // 曲线
            let step = total / Double(max(1, day.samples.count - 1))
            var curve = Path()
            var fill = Path()
            for (i, level) in day.samples.enumerated() {
                let px = CGFloat(Double(i) * step / total) * plotW
                let py = y(level)
                if i == 0 {
                    curve.move(to: CGPoint(x: px, y: py))
                    fill.move(to: CGPoint(x: px, y: topInset + plotH))
                    fill.addLine(to: CGPoint(x: px, y: py))
                } else {
                    curve.addLine(to: CGPoint(x: px, y: py))
                    fill.addLine(to: CGPoint(x: px, y: py))
                }
            }
            fill.addLine(to: CGPoint(x: plotW, y: topInset + plotH))
            fill.closeSubpath()

            ctx.fill(fill, with: .linearGradient(
                Gradient(colors: [accent.opacity(0.34), accent.opacity(0.02)]),
                startPoint: CGPoint(x: 0, y: 0),
                endPoint: CGPoint(x: 0, y: size.height)))
            ctx.stroke(curve, with: .color(accent), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))

            // 高低潮点
            for e in day.extremes {
                let dot = CGRect(x: x(e.date) - 3.2, y: y(e.level) - 3.2, width: 6.4, height: 6.4)
                ctx.fill(Path(ellipseIn: dot),
                         with: .color(e.high ? accent : Color(red: 0.97, green: 0.60, blue: 0.15)))
            }

            // 当前时刻：红色虚线 + 红点 + 「现在」
            if let now, now >= start, now <= start.addingTimeInterval(total) {
                let nx = x(now)
                var line = Path()
                line.move(to: CGPoint(x: nx, y: 0))
                line.addLine(to: CGPoint(x: nx, y: size.height))
                ctx.stroke(line, with: .color(Color(red: 0.94, green: 0.29, blue: 0.29).opacity(0.85)),
                           style: StrokeStyle(lineWidth: 1, dash: [3, 3]))

                let tag = Text("现在")
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color(red: 0.94, green: 0.29, blue: 0.29))
                ctx.draw(tag, at: CGPoint(x: nx + 1, y: 0), anchor: .topLeading)

                let level = Tide.level(at: now)
                let dot = CGRect(x: nx - 4.4, y: y(level) - 4.4, width: 8.8, height: 8.8)
                ctx.fill(Path(ellipseIn: dot.insetBy(dx: 1, dy: 1)),
                         with: .color(Color(red: 0.94, green: 0.29, blue: 0.29)))
            }
        }
    }
}
