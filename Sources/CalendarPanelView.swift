import SwiftUI

/// 「年轮」：本月日历。样式照用户给的参考图复刻——细虚线圈住的月卡、
/// 左上「12月」朱红加一道细竖线、日→六 一排浅灰星期字、今日朱红实心圆白字。
/// 农历日期不做，所以也没有初一那道红色下划线。
struct CalendarPanelView: View {
    @ObservedObject var model: AppModel
    @Environment(\.colorScheme) private var scheme
    @State private var events: [CalendarBridge.TodayEvent] = []
    /// 没点具体哪天时，下面按天列出「今天起 4 天」的日程
    @State private var upcoming: [UpcomingDay] = []
    /// 本月每一天的小圆点颜色（当天有哪些日历里有日程）
    @State private var monthDots: [Int: [String]] = [:]
    @State private var hasAccess = CalendarBridge.shared.hasAccess
    @State private var reminders: [CalendarBridge.TodayReminder] = []
    @State private var hasReminderAccess = CalendarBridge.shared.hasRemindersAccess
    /// 鼠标悬停及刚被点掉的那条，用来给圆圈做反馈
    @State private var hoveredReminder: String?
    @State private var completing: Set<String> = []
    /// 刚点掉的那条：给 5 秒撤销的机会
    @State private var undoID: String?
    @State private var undoTitle = ""
    @State private var undoTimer: Timer?
    /// 勾选被系统拒掉时的原因提示，几秒后自动收起
    @State private var completeFailure: String?
    @State private var failureTimer: Timer?
    /// 点选的那一天；nil 表示就是今天
    @State private var selectedDay: Date?
    /// 日历下面那条「日程／提醒事项」胶囊选了哪一格（记住上次选的，和上面那条主标签一样）
    @AppStorage("ringsLowerTab") private var rawLowerTab: String = LowerTab.schedule.rawValue
    private var lowerTab: LowerTab { LowerTab(rawValue: rawLowerTab) ?? .schedule }
    @State private var lowerTabFrames: [String: CGRect] = [:]
    /// 翻到第几个月（0 = 本月）；「今天」始终是真实今天，翻月不动它
    @State private var monthOffset = 0
    /// 面板是否还在显示：延迟回顶的块可能在面板关掉之后才跑，
    /// 那时 ScrollView 已经拆掉，再调 proxy.scrollTo 会直接 precondition 崩溃
    @State private var isLive = false

    /// 参考图的朱红／砖红，不做成系统蓝，和节气页区分开
    private let seal = Color(red: 0.85, green: 0.30, blue: 0.24)

    /// 面板高度上限：内容有多少就多高，但不许超过屏幕可用高度，
    /// 否则 NSPopover 会重新挑边，把面板挪到菜单项右边、箭头指侧面。
    /// 自检时可用 `defaults write com.iwinkers.siji debugPanelHeight -int 860` 改这个上限。
    static var maxPanelHeight: CGFloat {
        if let v = UserDefaults.standard.object(forKey: "debugPanelHeight") as? Int, v > 300 { return CGFloat(v) }
        let available = NSScreen.main?.visibleFrame.height ?? 900
        return min(900, available - 180)
    }

    /// 量出来的内容高度：月卡 + 下半区（日程、提醒）
    @State private var cardHeight: CGFloat = 0
    @State private var lowerHeight: CGFloat = 0

    // MARK: - 按内容定高

    /// 日历下面那条日程／提醒事项切换胶囊的高度与上下间距
    private let lowerTabHeight: CGFloat = 34
    private let lowerTabGap: CGFloat = 11

    /// 下半区最多能给多少：上限减去月卡、切换胶囊和上下边距（10 + 12 间距 + 12）
    private var maxLower: CGFloat {
        max(140, Self.maxPanelHeight - cardHeight - 34 - lowerTabHeight - lowerTabGap)
    }

    /// 下半区视口高度：内容矮就贴着内容，内容高才滚动
    private var lowerViewport: CGFloat {
        lowerHeight < 1 ? 200 : min(lowerHeight, maxLower)
    }

    /// 面板整体高度：月卡 + 间距 + 切换胶囊 + 下半区 + 上下内边距
    private var panelHeight: CGFloat {
        let card = cardHeight < 1 ? 372 : cardHeight
        return min(Self.maxPanelHeight, card + 12 + lowerTabHeight + lowerTabGap + lowerViewport + 22)
    }

    private var calendar: Calendar { Calendar.current }
    private var today: Date { model.now }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            monthCard
                .background(HeightReader<CardTag>())
            lowerTabs
            // 下半区按内容高度给：内容少时不留空白，内容多到超过上限才滚动
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 12) {
                        if lowerTab == .schedule {
                            scheduleSection
                        } else {
                            remindersSection
                        }
                    }
                    .id("top")
                    .padding(.bottom, 2)
                    .background(HeightReader<LowerTag>())
                }
                .frame(height: lowerViewport)
                // 切「某一天 ↔ 近 4 天」内容一长一短，滚动位置会留在半路（今天那段被顶出去），回顶
                .onChange(of: selectedDay) { _ in
                    scrollToTop(proxy)
                }
                .onChange(of: lowerTab) { _ in
                    scrollToTop(proxy)
                }
                // 刚弹出时系统可能为了露出下方可聚焦的圆圈把这里滚下去，同样回顶
                .onAppear {
                    scrollToTop(proxy, delay: 0.05)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .frame(width: 384, height: panelHeight)
        // 高度变化不要跟着外面 withAnimation 一帧一帧长：NSPopover 每帧改一次
        // preferredContentSize 会被系统判成“内容塌了”，直接把弹窗关掉（点某天就消失）。
        // 这里把布局动画关掉，尺寸一步到位。
        .transaction { transaction in
            transaction.animation = nil
            transaction.disablesAnimations = true
        }
        .onPreferenceChange(HeightPreference<CardTag>.self) { cardHeight = $0 }
        .onPreferenceChange(HeightPreference<LowerTag>.self) { lowerHeight = $0 }
        .onAppear {
            isLive = true
            model.startTicking()
            // 自检用：--render-root 配 --month-offset 时直接翻到那个月再渲染
            if let offset = UserDefaults.standard.object(forKey: "debugMonthOffset") as? Int, offset != 0 {
                monthOffset = offset
            }
            reloadEvents()
            reloadReminders()
        }
        .onChange(of: dayKey) { _ in
            selectedDay = nil
            reloadEvents()
            reloadReminders()
        }
        .onReceive(NotificationCenter.default.publisher(for: .sijiRemindersGranted)) { _ in
            reloadReminders()
        }
        // 系统日历／提醒事项里一改动（或别处写完回）就重读，不用等 30 分钟的轮询
        .onReceive(NotificationCenter.default.publisher(for: .sijiCalendarChanged)) { _ in
            reloadEvents()
            reloadReminders()
        }
        .onDisappear {
            isLive = false
            model.stopTicking()
            undoTimer?.invalidate()
            undoTimer = nil
        }
    }

    /// 回顶：一律先确认面板还活着再滚。
    /// 1.7.49 起「移动计算」上偶发 Trace/BPT trap 崩溃，栈顶就是
    /// ScrollViewProxy.scrollTo 的 precondition——弹窗已经关掉、ScrollView 拆了，
    /// 而 onAppear 里那 0.05 秒后、onChange 里 DispatchQueue.main.async 的块才执行到。
    private func scrollToTop(_ proxy: ScrollViewProxy, delay: Double = 0) {
        let run = {
            guard isLive else { return }
            var t = Transaction()
            t.animation = nil
            withTransaction(t) { proxy.scrollTo("top", anchor: .top) }
        }
        if delay > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: run)
        } else {
            DispatchQueue.main.async(execute: run)
        }
    }

    // MARK: - 日程／提醒事项切换胶囊（照上面年轮·节气·潮汐那条做）

    enum LowerTab: String, CaseIterable, Identifiable {
        case schedule = "日程"
        case reminders = "提醒事项"
        var id: String { rawValue }
    }

    /// 和上面那条主标签同一个蓝紫丸子色
    private let tabAccent = Color(red: 0.36, green: 0.36, blue: 0.86)

    private var lowerAnimResponse: Double {
        ProcessInfo.processInfo.environment["JIEQI_SLOW_ANIM"] != nil ? 1.6 : 0.34
    }

    /// 和主标签条一样 0.42s：丸子换格时在新位置凝结成形（materialize），不是整块平移
    private var lowerTabAnimResponse: Double {
        ProcessInfo.processInfo.environment["JIEQI_SLOW_ANIM"] != nil ? 1.6 : 0.42
    }

    private var lowerTabs: some View {
        let items = HStack(spacing: 2) {
            ForEach(LowerTab.allCases) { t in
                lowerTabItem(t)
            }
        }
        .padding(3)
        .coordinateSpace(name: "lowerTabs")
        .onPreferenceChange(LowerTabFrameKey.self) { frames in
            if frames != lowerTabFrames { lowerTabFrames = frames }
        }
        .background(alignment: .topLeading) { lowerSelectionGlass }
        .animation(.spring(response: lowerTabAnimResponse, dampingFraction: 0.72), value: lowerTab)

        // 面板外层为防弹窗塌掉把动画全关了（连丸子换格都变成硬切），这里给这一条行单独放行；
        // 不在面板里套 GlassEffectContainer——套了会把上半张月卡挤出画面
        return items
            .background {
                Capsule().fill(.ultraThinMaterial)
                Capsule().fill(Color.primary.opacity(0.04))
            }
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8))
            .frame(height: lowerTabHeight)
    }

    private func lowerTabItem(_ t: LowerTab) -> some View {
        let on = lowerTab == t
        return Button {
            withAnimation(.spring(response: lowerTabAnimResponse, dampingFraction: 0.72)) {
                rawLowerTab = t.rawValue
            }
        } label: {
            Text(t.rawValue)
                .font(.system(size: 12.5, weight: on ? .semibold : .medium, design: .rounded))
                .foregroundStyle(on ? Color.white : Color.primary.opacity(0.7))
                .frame(maxWidth: .infinity)
                .frame(height: 28)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .focusEffectDisabled()
        .background {
            GeometryReader { g in
                Color.clear.preference(key: LowerTabFrameKey.self,
                                       value: [t.id: g.frame(in: .named("lowerTabs"))])
            }
        }
    }

    /// 选中的那格：和主标签同一块玻璃丸子，换格时 materialize 凝结
    @ViewBuilder
    private var lowerSelectionGlass: some View {
        if let f = lowerTabFrames[lowerTab.id] {
            Capsule()
                .fill(tabAccent)
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.35), lineWidth: 0.9))
            .frame(width: f.width, height: f.height)
            .offset(x: f.minX, y: f.minY)
            // 面板外层为了防弹窗塌掉把动画全关了，这颗丸子单独放行，换格时像主标签那样滑过去
            .transaction { transaction in
                transaction.disablesAnimations = false
                transaction.animation = .spring(response: lowerTabAnimResponse, dampingFraction: 0.72)
            }
        }
    }

    // MARK: - 月卡

    private var monthCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            weekdayRow
            dayGrid
        }        // 格子铺到虚线边框：只留 4pt 免得贴着虚线看着发闷（原来两边各留 16pt，两侧各缩进一大截）
        .padding(.horizontal, 4)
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
        HStack(spacing: 7) {
            // 年份贴左缘，月份（连翻月箭头）贴右缘
            Text(yearTitle)
                .font(.system(size: 17, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
                .monospacedDigit()
            Spacer(minLength: 0)
            monthStep(back: true)
            Text(monthTitle)
                .font(.system(size: 17, weight: .semibold, design: .rounded))
                .foregroundStyle(seal)
                .contentShape(Rectangle())
                .onTapGesture { goToCurrentMonth() }
                .help(isCurrentMonth ? "本月" : "点一下回到本月")
            monthStep(back: false)
        }
        // 表头和格子对齐：一行 7 格（格宽 ≈49pt），数字本身只有十几点宽居中摆着，
        // 所以年份／月份要往里收半个格宽减去一半数字宽（≈16pt），
        // 让「2026年」压着周一那列数字的左缘、「12月⟨⟩」压着周日那列数字的右缘，不再左右出头。
        .padding(.horizontal, 16)
    }

    /// 月份两侧的翻月箭头：只挪「看哪个月」，不改「今天」，也不改已选的日期之外的任何东西
    private func monthStep(back: Bool) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.18)) {
                monthOffset += back ? -1 : 1
                selectedDay = nil
            }
            reloadEvents()
        } label: {
            Image(systemName: back ? "chevron.left" : "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.primary.opacity(0.42))
                .frame(width: 15, height: 15)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .focusEffectDisabled()
        .help(back ? "上个月" : "下个月")
    }

    /// 月份标题点一下回本月
    private func goToCurrentMonth() {
        guard !isCurrentMonth else { return }
        withAnimation(.easeOut(duration: 0.18)) {
            monthOffset = 0
            selectedDay = nil
        }
        reloadEvents()
    }

    /// 正在看的月份：今天按偏移挪，日历格子、年份、圆点都跟着它
    private var baseMonth: Date {
        calendar.date(byAdding: .month, value: monthOffset, to: today) ?? today
    }

    private var isCurrentMonth: Bool { monthOffset == 0 }

    private var monthTitle: String {
        let comps = calendar.dateComponents([.month], from: baseMonth)
        return "\(comps.month ?? 1)月"
    }

    private var yearTitle: String {
        let comps = calendar.dateComponents([.year], from: baseMonth)
        return "\(comps.year ?? 2026)年"
    }

    private var weekdayRow: some View {
        HStack(spacing: 0) {
            ForEach(["一", "二", "三", "四", "五", "六", "日"], id: \.self) { s in
                Text(s)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private var dayGrid: some View {
        let cells = Self.cells(for: baseMonth, calendar: calendar)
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

    /// 一格：数字（今天套朱红实心圆，点选的那天套一道朱红细圈）+ 下面一排小圆点，
    /// 点的颜色取当天日程所在日历的色；点一下就把下方的日程切成那一天
    private func cell(_ day: Int?) -> some View {
        let date = day.flatMap { dateForDay($0) }
        let isToday = date.map { calendar.isDate($0, inSameDayAs: today) } ?? false
        let isSelected = date.map { calendar.isDate($0, inSameDayAs: activeDay) } ?? false
        let dots = day.flatMap { monthDots[$0] } ?? []
        return Button {
            guard let date else { return }
            withAnimation(.easeOut(duration: 0.16)) {
                selectedDay = calendar.isDate(date, inSameDayAs: today) ? nil : date
                // 点了日期就是想看那天的日程，从「提醒事项」自动切回来
                rawLowerTab = LowerTab.schedule.rawValue
            }
            reloadEvents()
        } label: {
            VStack(spacing: 2) {
                ZStack {
                    if isToday {
                        Circle()
                            .fill(seal)
                            .frame(width: 29, height: 29)
                        Text("\(day ?? 0)")
                            .font(.system(size: 14, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                    } else if let day {
                        if isSelected {
                            Circle()
                                .fill(seal.opacity(scheme == .dark ? 0.22 : 0.12))
                                .frame(width: 29, height: 29)
                            Circle()
                                .strokeBorder(seal.opacity(0.75), lineWidth: 1.3)
                                .frame(width: 29, height: 29)
                        }
                        Text("\(day)")
                            .font(.system(size: 14, weight: isSelected ? .bold : .medium, design: .rounded))
                            .foregroundStyle(isSelected ? seal : Color.primary.opacity(0.88))
                            .monospacedDigit()
                    }
                }
                .frame(height: 29)
                // 农历日名：初一显示月名（如「冬月」），其余显示「初九」「廿一」
                Text(date.map { Fmt.lunarShort($0) } ?? "")
                    .font(.system(size: 9.5, weight: .medium, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .foregroundStyle(isToday ? seal.opacity(0.9)
                                     : (isSelected ? seal.opacity(0.85) : Color.secondary.opacity(0.85)))
                    .frame(height: 11)
                HStack(spacing: 3) {
                    ForEach(Array(dots.prefix(4).enumerated()), id: \.offset) { _, hex in
                        Circle()
                            .fill(Color(nsColor: NSColor(hex: hex) ?? .systemBlue))
                            .frame(width: 4.5, height: 4.5)
                    }
                }
                .frame(height: 5)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 49)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .focusEffectDisabled()
        .disabled(day == nil)
    }

    private func dateForDay(_ day: Int) -> Date? {
        DateComponents(calendar: calendar,
                       year: calendar.component(.year, from: baseMonth),
                       month: calendar.component(.month, from: baseMonth),
                       day: day).date
    }

    // MARK: - 今日日程

    /// 当前查看的是哪一天：默认今天
    private var activeDay: Date { selectedDay ?? today }

    private func reloadEvents() {
        events = CalendarBridge.shared.events(on: activeDay)
        monthDots = CalendarBridge.shared.monthEventDots(for: baseMonth)
        hasAccess = CalendarBridge.shared.hasAccess || CalendarBridge.demoOverride != nil || CalendarBridge.demoEventsByDay != nil
        reloadUpcoming()
    }

    /// 下方日程一次列几天（今天 + 后 3 天）
    static let scheduleSpanDays = 4

    /// 没点具体某天时，取「今天起 4 天」每天的日程；点了某天就只给那一天（走 events）
    private func reloadUpcoming() {
        guard selectedDay == nil else {
            upcoming = []
            return
        }
        let start = calendar.startOfDay(for: today)
        let days = (0 ..< Self.scheduleSpanDays).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: start)
        }
        upcoming = days.map { day in
            UpcomingDay(id: Self.dayID.string(from: day),
                        day: day,
                        items: CalendarBridge.shared.events(on: day))
        }
    }

    /// 4 天里一共有多少条日程
    private var upcomingCount: Int { upcoming.reduce(0) { $0 + $1.items.count } }

    private static let dayID: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// 4 天视图里每天的小标题：今天／明天／后天／周三 12月30日
    private func dayLabel(_ day: Date) -> String {
        let diff = calendar.dateComponents([.day], from: calendar.startOfDay(for: today),
                                           to: calendar.startOfDay(for: day)).day ?? 0
        switch diff {
        case 0: return "今天"
        case 1: return "明天"
        case 2: return "后天"
        default:
            let f = DateFormatter()
            f.locale = Locale(identifier: "zh_CN")
            f.dateFormat = "M月d日"
            let weekday = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"][calendar.component(.weekday, from: day) - 1]
            return f.string(from: day) + " " + weekday
        }
    }

    /// 跨过 0 点就换一批「今天」
    private var dayKey: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: today)
    }

    // MARK: - 今日提醒事项

    private func reloadReminders() {
        Task {
            let items = await CalendarBridge.shared.todayReminders()
            await MainActor.run {
                reminders = items
                hasReminderAccess = CalendarBridge.shared.hasRemindersAccess || CalendarBridge.demoReminders != nil
            }
        }
    }

    /// 照「提醒事项」App 的「今天」那张卡：蓝字「今天」+ 右上角个数，
    /// 下面一排排空心圈 + 标题，右侧重复图标
    private var remindersSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("今天")
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.accentColor)
                Spacer(minLength: 8)
                Text(hasReminderAccess ? "\(reminders.count)" : "—")
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Color.primary.opacity(0.85))
            }

            if !hasReminderAccess {
                Text("在菜单里点「授权读取提醒事项」后显示今天的提醒")
                    .font(.system(size: 11.5, design: .rounded))
                    .foregroundStyle(.tertiary)
                    .padding(.vertical, 6)
            } else if reminders.isEmpty {
                // 刚点掉最后一条时下面已经有撤销条了，不再叠一句「今天没有提醒事项」
                if undoID == nil {
                    Text("今天没有提醒事项")
                        .font(.system(size: 11.5, design: .rounded))
                        .foregroundStyle(.tertiary)
                        .padding(.vertical, 6)
                }
            } else {
                VStack(spacing: 0) {
                    ForEach(reminders) { reminder in
                        reminderRow(reminder)
                    }
                }
                .animation(.easeOut(duration: 0.2), value: reminders.map(\.id))
            }

            if let failure = completeFailure {
                Text(failure)
                    .font(.system(size: 11.5, design: .rounded))
                    .foregroundStyle(Color.red.opacity(0.82))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 7)
                    .transition(.opacity)
            }

            // 刚点掉的条目的撤销入口，5 秒后自己消失
            if undoID != nil {
                HStack(spacing: 8) {
                    Text("「\(undoTitle)」已完成")
                        .font(.system(size: 11.5, design: .rounded))
                        .foregroundStyle(Color.primary.opacity(0.5))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Button("撤销") { undoCompletion() }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.accentColor)
                        .focusable(false)
                        .focusEffectDisabled()
                        .help("把它恢复成未完成")
                }
                .padding(.top, 7)
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 13)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(scheme == .dark ? Color.white.opacity(0.06) : Color.white.opacity(0.72))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(scheme == .dark ? 0.08 : 0.05))
        )
    }

    private func reminderRow(_ reminder: CalendarBridge.TodayReminder) -> some View {
        HStack(alignment: .top, spacing: 12) {
            circleButton(reminder)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(reminder.title)
                        .font(.system(size: 14, weight: .medium, design: .rounded))
                        .foregroundStyle(Color.primary.opacity(0.92))
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    if reminder.overdue {
                        Text("逾期")
                            .font(.system(size: 10.5, weight: .medium, design: .rounded))
                            .foregroundStyle(Color.red.opacity(0.7))
                    }
                }
                if !reminder.notes.isEmpty {
                    Text(reminder.notes)
                        .font(.system(size: 11.5, design: .rounded))
                        .foregroundStyle(Color.primary.opacity(0.56))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                reminderMeta(reminder)
            }
            Spacer(minLength: 6)
        }
        .padding(.vertical, 7)
    }

    /// 左侧空心圈：点一下就把这条提醒标记完成（写回系统「提醒事项」）
    private func circleButton(_ reminder: CalendarBridge.TodayReminder) -> some View {
        let hovered = hoveredReminder == reminder.id
        return Button {
            complete(reminder)
        } label: {
            ZStack {
                Circle()
                    .strokeBorder(Color.primary.opacity(hovered ? 0.42 : 0.22), lineWidth: 1.6)
                if hovered {
                    Circle()
                        .fill(Color.accentColor.opacity(0.14))
                    Image(systemName: "checkmark")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(Color.accentColor.opacity(0.9))
                }
            }
            .frame(width: 19, height: 19)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            hoveredReminder = inside ? reminder.id : (hoveredReminder == reminder.id ? nil : hoveredReminder)
        }
        .help("标记为已完成")
    }

    /// 先本地淡出移除，再写回系统；写失败就重新拉一遍，让它回到列表里。
    /// 写成功就把条目淡出、底部留 5 秒「撤销」；被系统拒掉则保留原位并说明原因，不再闪一下弹回
    private func complete(_ reminder: CalendarBridge.TodayReminder) {
        guard !completing.contains(reminder.id) else { return }
        completing.insert(reminder.id)
        let result = CalendarBridge.shared.completeReminder(id: reminder.id)
        completing.remove(reminder.id)
        switch result {
        case .done:
            withAnimation(.easeOut(duration: 0.2)) {
                reminders.removeAll { $0.id == reminder.id }
            }
            withAnimation(.easeOut(duration: 0.15)) {
                undoID = reminder.id
                undoTitle = reminder.title
            }
            scheduleUndoDismiss()
        case .notFound:
            reloadReminders()
        case .failed(let reason):
            showCompleteFailure(reason)
            reloadReminders()
        }
    }

    /// 显示勾选失败原因，几秒后自动收起
    private func showCompleteFailure(_ reason: String) {
        failureTimer?.invalidate()
        withAnimation(.easeOut(duration: 0.15)) { completeFailure = reason }
        let t = Timer(timeInterval: 5, repeats: false) { _ in
            Task { @MainActor in
                withAnimation(.easeOut(duration: 0.15)) { completeFailure = nil }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        failureTimer = t
    }

    /// 5 秒后自动收起「撤销」提示
    private func scheduleUndoDismiss() {
        undoTimer?.invalidate()
        let t = Timer(timeInterval: 5, repeats: false) { _ in
            Task { @MainActor in
                withAnimation(.easeOut(duration: 0.15)) { undoID = nil }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        undoTimer = t
    }

    /// 撤销：把刚才标记完成的那条恢复成没做
    private func undoCompletion() {
        guard let id = undoID else { return }
        undoTimer?.invalidate()
        undoTimer = nil
        let ok = CalendarBridge.shared.uncompleteReminder(id: id)
        withAnimation(.easeOut(duration: 0.15)) { undoID = nil }
        if ok { reloadReminders() }
    }

    /// 标题下面那行小字：列表名 · 到期时间 · 重复 · 闹钟（照「提醒事项」里的排法）
    private func reminderMeta(_ reminder: CalendarBridge.TodayReminder) -> some View {
        HStack(spacing: 5) {
            if !reminder.listTitle.isEmpty {
                Text(reminder.listTitle)
                    .foregroundStyle(Color.primary.opacity(0.45))
            }
            if let due = reminder.due {
                Text(dueLabel(due, hasTime: reminder.dueHasTime, overdue: reminder.overdue))
                    .foregroundStyle(reminder.overdue ? Color.red.opacity(0.78) : Color.primary.opacity(0.55))
                    .monospacedDigit()
            }
            if let text = reminder.repeatText {
                Image(systemName: "arrow.2.squarepath")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Color.primary.opacity(0.32))
                Text(text)
                    .foregroundStyle(reminder.overdue ? Color.red.opacity(0.78) : Color.primary.opacity(0.5))
            } else if reminder.repeats {
                Image(systemName: "arrow.2.squarepath")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Color.primary.opacity(0.32))
            }
            if reminder.hasAlarm {
                Image(systemName: "alarm")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Color.primary.opacity(0.32))
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 10.5, design: .rounded))
    }

    /// 截止时间：今天只写钟点，跨天写「月/日 时:分」（和「提醒事项」一致）
    private func dueLabel(_ due: Date, hasTime: Bool, overdue: Bool) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        let sameDay = calendar.isDate(due, inSameDayAs: today)
        if !hasTime {
            f.dateFormat = sameDay ? "今天" : "M月d日"
        } else if sameDay && !overdue {
            f.dateFormat = "HH:mm"
        } else {
            f.dateFormat = "M月d日 HH:mm"
        }
        return f.string(from: due)
    }

    /// 翻到了别的月份、又还没点具体哪天：下方先不列日程
    private var browsingOtherMonth: Bool { !isCurrentMonth && selectedDay == nil }

    private var scheduleTitle: String {
        if browsingOtherMonth { return "日程" }
        if selectedDay == nil { return "近 4 天日程" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日"
        let weekday = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"][calendar.component(.weekday, from: activeDay) - 1]
        return f.string(from: activeDay) + " " + weekday
    }

    private var scheduleSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(scheduleTitle)
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(selectedDay == nil ? .secondary : seal.opacity(0.9))
                Spacer(minLength: 0)
                Text(browsingOtherMonth ? "—" : (hasAccess ? "\(selectedDay == nil ? upcomingCount : events.count) 项" : "未授权"))
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(.tertiary)
            }

            if browsingOtherMonth {
                // 翻到别的月份又没选日子时，不去列今天的日程（会和上面的月份对不上）
                Text("点上面的日期看那天的日程")
                    .font(.system(size: 11.5, design: .rounded))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 12)
                    .padding(.horizontal, 12)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(Color.primary.opacity(scheme == .dark ? 0.045 : 0.025))
                    )
            } else if selectedDay == nil {
                // 默认视图：今天起 4 天，一天一小段，空的那天留一句「无日程」保持四天都在
                VStack(alignment: .leading, spacing: 11) {
                    ForEach(upcoming) { section in
                        upcomingDaySection(section)
                    }
                }
            } else if events.isEmpty {
                Text(hasAccess ? "这天没有日程" : "在菜单里点「授权读取日历」后显示日程")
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

    /// 4 天视图里的一天：小标题（今天／明天／后天／周一 12月28日）+ 那天的日程卡
    private func upcomingDaySection(_ section: UpcomingDay) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(dayLabel(section.day))
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(calendar.isDate(section.day, inSameDayAs: today)
                                     ? seal.opacity(0.9) : Color.primary.opacity(0.55))
                Spacer(minLength: 0)
                if !section.items.isEmpty {
                    Text("\(section.items.count)")
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.tertiary)
                }
            }
            if section.items.isEmpty {
                Text(hasAccess ? "没有日程" : "在菜单里点「授权读取日历」后显示日程")
                    .font(.system(size: 10.5, design: .rounded))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ForEach(section.items) { event in
                    eventCard(event)
                }
            }
        }
    }

    /// 一条日程：左边贴一根日历色竖条；右边时间、行程时间靠右，标题和地点靠左
    private func eventCard(_ event: CalendarBridge.TodayEvent) -> some View {
        let tint = Color(nsColor: NSColor(hex: event.colorHex) ?? .systemBlue)
        let ink = inkColor(tint)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(event.title)
                    .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(ink)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(timeText(event))
                    .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(ink)
                    .lineLimit(1)
                    .layoutPriority(1)
            }
            if !event.location.isEmpty || travelText(event) != nil {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(event.location)
                        .font(.system(size: 11.5, design: .rounded))
                        .foregroundStyle(ink.opacity(0.8))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 8)
                    if let travel = travelText(event) {
                        Text(travel)
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundStyle(ink.opacity(0.72))
                            .lineLimit(1)
                            .layoutPriority(1)
                    }
                }
            }
            if let meta = metaText(event) {
                Text(meta)
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(ink.opacity(0.6))
                    .lineLimit(1)
            }
        }
        .padding(.leading, 13)
        .padding(.trailing, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(tint.opacity(scheme == .dark ? 0.16 : 0.13))
        )
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(ink)
                .frame(width: 3.5)
                .padding(.vertical, 8)
        }
    }

    /// 竖条与文字的颜色：浅色模式压深成墨蓝那种，深色模式提亮，保证两种模式都读得清
    private func inkColor(_ tint: Color) -> Color {
        guard let base = NSColor(tint).usingColorSpace(.sRGB) else { return tint }
        if scheme == .dark {
            return Color(nsColor: base.blended(withFraction: 0.62, of: .white) ?? base)
        }
        return Color(nsColor: base.blended(withFraction: 0.55, of: .black) ?? base)
    }

    /// 日历名——跟标题不一样时单独一行放最下面
    private func metaText(_ event: CalendarBridge.TodayEvent) -> String? {
        guard !event.calendarTitle.isEmpty, event.calendarTitle != event.title else { return nil }
        return event.calendarTitle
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

    /// 本月 1 号前的空格 + 当月天数，末行补空凑满整周（5 行或 6 行）。
    /// 列序按中国习惯从周一开始：周一在第一列，周日在最后一列。
    /// 面板整体高度已经由 panelHeight 固定，这里不用再补到 42 格——补了 5 行的月份会多出一条空行。
    static func cells(for date: Date, calendar: Calendar) -> [Int?] {
        guard let interval = calendar.dateInterval(of: .month, for: date) else { return [] }
        let first = interval.start
        let weekday = calendar.component(.weekday, from: first) // 1 = 周日，2 = 周一
        // 周一起排：周一 → 第 0 列，周二 → 1 …… 周日 → 6
        let leading = (weekday + 5) % 7
        let count = calendar.range(of: .day, in: .month, for: date)?.count ?? 30
        var cells = [Int?](repeating: nil, count: leading)
        cells += (1 ... count).map { Optional($0) }
        while cells.count % 7 != 0 { cells.append(nil) }
        return cells
    }
}

/// 年轮下方「日程／提醒事项」两格在胶囊坐标系里的位置
struct LowerTabFrameKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

/// 年轮下方「近 4 天」里的一天
struct UpcomingDay: Identifiable {
    var id: String
    var day: Date
    var items: [CalendarBridge.TodayEvent]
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

/// 量高度的探针：挂在 background 上，把自身高度写进 preference
enum CardTag {}
enum LowerTag {}

struct HeightPreference<Tag>: PreferenceKey {
    static var defaultValue: CGFloat { 0 }
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

struct HeightReader<Tag>: View {
    var body: some View {
        GeometryReader { proxy in
            Color.clear.preference(key: HeightPreference<Tag>.self, value: proxy.size.height)
        }
    }
}
