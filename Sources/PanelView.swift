import SwiftUI

private extension Season {
    /// 可爱风点缀：一个一眼能认出来的季节表情
    var emoji: String {
        switch self {
        case .spring: return "🌱"
        case .summer: return "☀️"
        case .autumn: return "🍂"
        case .winter: return "❄️"
        }
    }
}

struct PanelView: View {
    @ObservedObject var model: AppModel
    @State private var hover: Int?
    @State private var hoverShichen: Int?
    @State private var hoverDay: Int?
    @Environment(\.colorScheme) private var scheme

    /// 深色下把季节色调亮一点，保证粉嫩底色上的字还看得清
    private func ink(_ color: Color) -> Color {
        guard scheme == .dark else { return color }
        let base = NSColor(color).usingColorSpace(.sRGB) ?? NSColor.systemBlue
        let lifted = base.blended(withFraction: 0.45, of: .white) ?? base
        return Color(nsColor: lifted)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            if let downloading = model.downloadingVersion {
                updateCard(version: downloading)
            }
            if let snap = model.snapshot, let focus = model.focused {
                header(snap: snap, focus: focus)
                // 本周农历挪到节气释义上面：一眼先看到这一周，再读节气
                weekStrip(snap: snap)
                detail(focus: focus)
                SkyCard(sky: model.sky,
                        now: model.now,
                        accent: ink(focus.moment.info.season.accent),
                        ink: ink)
                nextCard(next: snap.next)
                grid(snap: snap)
                shichenStrip(snap: snap)
            } else {
                Text("节气数据暂不可用（支持 1950–2100 年）")
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .frame(width: 384)
        .background(background)
        .onAppear { model.startTicking() }
        .onDisappear { model.stopTicking() }
    }

    // MARK: - 背景（保留液态玻璃，叠一层极淡的季节色晕）

    private var background: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor).opacity(model.glassVeil)
            if let snap = model.snapshot {
                let accent = ink(snap.current.info.season.accent)
                RadialGradient(colors: [accent.opacity(0.13), accent.opacity(0)],
                               center: .topLeading, startRadius: 2, endRadius: 240)
                RadialGradient(colors: [accent.opacity(0.07), accent.opacity(0)],
                               center: .bottomTrailing, startRadius: 2, endRadius: 200)
            }
        }
    }

    // MARK: - 下载更新

    private func updateCard(version: String) -> some View {
        let accent = ink((model.snapshot?.current.info.season.accent) ?? .accentColor)
        let percent = Int((model.downloadProgress * 100).rounded())
        var sizeText: String?
        if model.downloadTotal > 0 {
            let got = model.downloadReceived / 1_048_576
            let total = model.downloadTotal / 1_048_576
            sizeText = String(format: "%.1f / %.1f MB", got, total)
        }

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("⬇️").font(.system(size: 10.5))
                Text("正在下载 \(version)")
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
                if let sizeText {
                    Text(sizeText)
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Text("\(percent)%")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(accent)
                Button {
                    model.cancelUpdate()
                } label: {
                    Text("取消")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(Color.red.opacity(0.82)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .focusable(false)
                .help("取消这次更新下载")
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule()
                        .fill(LinearGradient(colors: [accent.opacity(0.55), accent],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(7, geo.size.width * model.downloadProgress))
                }
            }
            .frame(height: 7)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(accent.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(accent.opacity(0.25), lineWidth: 1)
        )
    }

    // MARK: - 头部

    private func header(snap: (current: TermMoment, next: TermMoment),
                        focus: (moment: TermMoment, isCurrent: Bool)) -> some View {
        let info = focus.moment.info
        let accent = ink(info.season.accent)
        let length = SolarTerms.termLength(before: snap.next)
        let elapsed = model.now.timeIntervalSince(snap.current.date)
        let progress = min(1, max(0, elapsed / length))
        let dayNo = Int(elapsed / 86400) + 1
        let totalDays = max(1, Int((length / 86400).rounded()))

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 11) {
                // 圆形贴纸：季节表情
                ZStack {
                    Circle().fill(accent.opacity(0.16))
                    Circle().strokeBorder(accent.opacity(0.26), lineWidth: 1.5)
                    Text(info.season.emoji)
                        .font(.system(size: 21))
                }
                .frame(width: 46, height: 46)

                VStack(alignment: .leading, spacing: 1) {
                    Text("\(info.season.rawValue) · 第 \(Catalog.seasonalOrdinal(of: info)) 个节气 · 黄经 \(info.longitude)°")
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 7) {
                        Text(info.name)
                            .font(.system(size: 30, weight: .bold, design: .rounded))
                            .foregroundStyle(.primary)
                        if !focus.isCurrent {
                            Text(focus.moment.date > model.now ? "未到" : "已过")
                                .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                .foregroundStyle(accent)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2.5)
                                .background(Capsule().fill(accent.opacity(0.14)))
                        }
                    }
                }
                Spacer(minLength: 0)

                // 当前节气时右上角不再重复放季节图标（左侧贴纸已经够了），
                // 只有翻到别的节气时才出现「回到当前节气」的小箭头
                if !focus.isCurrent {
                    Button {
                        model.selectedIndex = nil
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(accent)
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(accent.opacity(0.12)))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .focusable(false)
                    .help("回到当前节气")
                }
            }

            HStack(spacing: 6) {
                Text(Fmt.lunar(focus.isCurrent ? model.now : focus.moment.date))
                    .font(.system(size: 11.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                Text("·").foregroundStyle(.tertiary)
                if focus.isCurrent {
                    Text("第 \(dayNo) 天 / 共 \(totalDays) 天")
                        .font(.system(size: 11.5, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                } else if focus.moment.date > model.now {
                    Text("还有 \(Fmt.days(to: focus.moment.date, from: model.now))")
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(accent)
                } else {
                    Text("已过 \(Fmt.days(to: model.now, from: focus.moment.date))")
                        .font(.system(size: 11.5, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            }

            if focus.isCurrent {
                GeometryReader { geo in
                    let width = max(9, geo.size.width * progress)
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.07))
                        Capsule()
                            .fill(LinearGradient(colors: [accent.opacity(0.55), accent],
                                                 startPoint: .leading, endPoint: .trailing))
                            .frame(width: width)
                        Circle()
                            .fill(.white)
                            .overlay(Circle().strokeBorder(accent.opacity(0.55), lineWidth: 1.5))
                            .shadow(color: .black.opacity(0.13), radius: 1.5, y: 0.5)
                            .frame(width: 9, height: 9)
                            .offset(x: width - 9)
                    }
                }
                .frame(height: 10)
            }
        }
    }

    // MARK: - 释义

    private func detail(focus: (moment: TermMoment, isCurrent: Bool)) -> some View {
        let info = focus.moment.info
        let accent = ink(info.season.accent)

        return VStack(alignment: .leading, spacing: 9) {
            Text(info.meaning)
                .font(.system(size: 12, design: .rounded))
                .foregroundStyle(Color.primary.opacity(0.84))
                .lineSpacing(3.5)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 6) {
                Text("三候")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(accent.opacity(0.9))
                ForEach(info.hou, id: \.self) { hou in
                    Text(hou)
                        .font(.system(size: 10.5, weight: .medium, design: .rounded))
                        .foregroundStyle(accent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(accent.opacity(0.13)))
                }
            }

            HStack(alignment: .top, spacing: 6) {
                Text("🌿").font(.system(size: 10.5))
                    .padding(.top, 1)
                Text(info.custom)
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
            )
        }
    }

    // MARK: - 下一个节气

    private func nextCard(next: TermMoment) -> some View {
        let accent = ink(next.info.season.accent)
        let isToday = Calendar.current.isDate(next.date, inSameDayAs: model.now)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("⏳").font(.system(size: 10.5))
                Text("下一个")
                    .font(.system(size: 10.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                Text(next.info.name)
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
                if isToday {
                    Text("今天")
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(accent))
                }
                Spacer(minLength: 0)
                Text(Fmt.dayOnly(next.date, reference: model.now))
                    .font(.system(size: 10.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("还有")
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(.secondary)
                Text(Fmt.days(to: next.date, from: model.now))
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(accent)
                Spacer(minLength: 0)
                Text(Fmt.lunar(next.date))
                    .font(.system(size: 10.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(LinearGradient(colors: [accent.opacity(0.17), accent.opacity(0.05)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(accent.opacity(0.30),
                              style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
        )
    }



    // MARK: - 最近一周的农历（接在节气、时辰之后）

    private func weekStrip(snap: (current: TermMoment, next: TermMoment)) -> some View {
        let accent = ink(snap.current.info.season.accent)
        let cal = Calendar.current
        let start = CalendarSnapshot.monday(of: model.now)
        let today = cal.startOfDay(for: model.now)
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)

        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("本周农历")
                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(newYearEveText)
                    .font(.system(size: 9.5, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
            }
            HStack(spacing: 5) {
                ForEach(0..<7, id: \.self) { offset in
                    let date = cal.date(byAdding: .day, value: offset, to: start) ?? start
                    let isToday = cal.isDate(date, inSameDayAs: today)
                    VStack(spacing: 1) {
                        Text("周" + Fmt.weekdayShort(date))
                            .font(.system(size: 9.5, weight: isToday ? .bold : .medium, design: .rounded))
                            .foregroundStyle(isToday ? Color.white.opacity(0.95) : .secondary)
                        Text("\(cal.component(.day, from: date))")
                            .font(.system(size: 14, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(isToday ? Color.white : Color.primary.opacity(0.88))
                        Text(Fmt.lunarShort(date))
                            .font(.system(size: 9.5, weight: .medium, design: .rounded))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .foregroundStyle(isToday ? Color.white.opacity(0.9) : .secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(
                        shape.fill(accent.opacity(isToday ? 0.92
                                                  : (hoverDay == offset ? 0.16 : 0.06)))
                    )
                    .contentShape(shape)
                    .onHover { inside in
                        if inside { hoverDay = offset }
                        else if hoverDay == offset { hoverDay = nil }
                    }
                    .help(Fmt.dayOnly(date, reference: model.now) + " · " + Fmt.lunar(date))
                }
            }
        }
    }

    /// 大年三十倒计时：离过年还有多久一眼能看到
    private var newYearEveText: String {
        guard let days = Fmt.daysToNewYearEve(from: model.now) else { return "农历年倒计时不可用" }
        if days <= 0 { return "今天就是大年三十" }
        return "离大年三十还有 \(days) 天"
    }

    // MARK: - 十二时辰（接在二十四节气之后）

    private func shichenStrip(snap: (current: TermMoment, next: TermMoment)) -> some View {
        let accent = ink(snap.current.info.season.accent)
        let current = Shichen.index(at: model.now)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 5), count: 6)
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)

        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("十二时辰")
                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(Shichen.range(at: current))
                    .font(.system(size: 9.5, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
            }
            LazyVGrid(columns: columns, spacing: 5) {
                ForEach(0..<12, id: \.self) { idx in
                    let isCurrent = idx == current
                    Text(Shichen.names[idx])
                        .font(.system(size: 11.5,
                                      weight: isCurrent ? .bold : .medium,
                                      design: .rounded))
                        .foregroundStyle(isCurrent ? accent : Color.primary.opacity(0.86))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .frame(maxWidth: .infinity, minHeight: 26)
                        .background(
                            shape.fill(accent.opacity(hoverShichen == idx ? 0.22
                                                      : (isCurrent ? 0.18 : 0.09)))
                        )
                        .overlay(
                            shape.strokeBorder(accent.opacity(isCurrent ? 0.5 : 0), lineWidth: 1.2)
                        )
                        .contentShape(shape)
                        .onHover { inside in
                            if inside { hoverShichen = idx }
                            else if hoverShichen == idx { hoverShichen = nil }
                        }
                        .help("\(Shichen.names[idx]) · \(Shichen.range(at: idx))")
                }
            }
        }
    }

    // MARK: - 二十四节气（按四季分组）

    private func grid(snap: (current: TermMoment, next: TermMoment)) -> some View {
        let year = Calendar.current.component(.year, from: snap.current.date)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 5), count: 6)

        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("二十四节气")
                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("点一点看释义")
                    .font(.system(size: 9.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.tertiary)
            }
            LazyVGrid(columns: columns, spacing: 5) {
                ForEach(Catalog.seasonalOrder, id: \.self) { idx in
                    cell(idx: idx, snap: snap, year: year)
                }
            }
        }
    }

    private func cell(idx: Int, snap: (current: TermMoment, next: TermMoment), year: Int) -> some View {
        let info = Catalog.all[idx]
        let isCurrent = idx == snap.current.index
        let isSelected = (model.selectedIndex ?? snap.current.index) == idx
        let date = SolarTerms.nearest(index: idx, to: model.now)
        let isPast = !isCurrent && (date ?? .distantPast) < snap.current.date
        let accent = ink(info.season.accent)
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)

        return Button {
            model.selectedIndex = isCurrent ? nil : idx
        } label: {
            cellLabel(idx: idx, info: info, isCurrent: isCurrent, isSelected: isSelected,
                      isPast: isPast, accent: accent, shape: shape)
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { inside in
            if inside { hover = idx } else if hover == idx { hover = nil }
        }
        .help(date.map { "\(info.name) · \(Fmt.point($0, reference: model.now))" } ?? info.name)
    }

    /// 只有选中的格子才叠投影：24 格每格都挂一层阴影，
    /// 每次重绘都要多做 24 次合成，纯属白烧电
    @ViewBuilder
    private func cellLabel(idx: Int, info: TermInfo, isCurrent: Bool, isSelected: Bool,
                           isPast: Bool, accent: Color, shape: RoundedRectangle) -> some View {
        let label = Text(info.name)
            .font(.system(size: 11.5,
                          weight: isCurrent || isSelected ? .bold : .medium,
                          design: .rounded))
            .foregroundStyle(isSelected ? Color.white
                             : (isCurrent ? accent : Color.primary.opacity(isPast ? 0.42 : 0.86)))
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .frame(maxWidth: .infinity, minHeight: 30)
            .background(
                shape.fill(isSelected ? accent.opacity(0.92)
                          : (hover == idx ? accent.opacity(0.22)
                             : accent.opacity(isCurrent ? 0.18 : 0.09)))
            )
            .overlay(
                shape.strokeBorder(accent.opacity(isCurrent && !isSelected ? 0.5 : 0), lineWidth: 1.2)
            )
            .contentShape(shape)

        if isSelected {
            label.shadow(color: accent.opacity(0.22), radius: 3, y: 1)
        } else {
            label
        }
    }
}
