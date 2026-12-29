import SwiftUI

/// 「四季」的面板：上半是节气那一套，点上面的分段控件切到单词。
struct RootPanelView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var words: WordsModel

    enum Tab: String, CaseIterable, Identifiable {
        case rings = "年轮"
        case holidays = "节日"
        case solar = "节气"
        case tide = "潮汐"
        case words = "单词"
        case rates = "汇率"
        var id: String { rawValue }
    }

    @AppStorage("panelTab") private var rawTab: String = Tab.solar.rawValue
    private var tab: Binding<Tab> {
        Binding(get: { Tab(rawValue: rawTab) ?? .solar },
                set: { rawTab = $0.rawValue })
    }

    /// Liquid Glass 质感的主色（和参考图里那颗蓝紫丸子一致）
    private let accent = Color(red: 0.36, green: 0.36, blue: 0.86)

    @Namespace private var tabNS
    @State private var tabFrames: [String: CGRect] = [:]

    /// 平时 0.42s；自检时可以设 JIEQI_SLOW_ANIM=1 放慢，方便逐帧核对玻璃流动
    private var tabAnimResponse: Double {
        ProcessInfo.processInfo.environment["JIEQI_SLOW_ANIM"] != nil ? 1.6 : 0.42
    }

    var body: some View {
        VStack(spacing: 0) {
            tabBar
                .padding(.horizontal, 14)
                .padding(.top, 10)
                .padding(.bottom, 6)

            switch tab.wrappedValue {
            case .rings:
                CalendarPanelView(model: model)
            case .holidays:
                HolidayPanelView(model: model)
            case .solar:
                PanelView(model: model)
            case .tide:
                TidePanelView(model: model)
            case .words:
                WordsPanelView(words: words)
            case .rates:
                RatesPanelView()
            }
        }
        .frame(width: 384)
    }

    // MARK: - Liquid Glass 分段条（一块系统玻璃在两格之间流动）

    /// 六格在 384 宽的面板里等分：14×2 外边距 + 3×2 内边距后剩 350，
    /// 减去每处 2pt 间隔再按格数均分。原来用 maxWidth:.infinity 时，
    /// macOS 26 的 GlassEffectContainer 会把整条提案到更宽，最右一格会被裁到面板外。
    private static let tabWidth: CGFloat = {
        let n = CGFloat(Tab.allCases.count)
        return (350 - (n - 1) * 2) / n
    }()

    private var tabBar: some View {
        let items = HStack(spacing: 2) {
            ForEach(Tab.allCases) { t in
                tabItem(t)
            }
        }
        .padding(3)
        .coordinateSpace(name: "tabbar")
        .onPreferenceChange(TabFrameKey.self) { frames in
            if frames != tabFrames { tabFrames = frames }
        }
        .background(alignment: .topLeading) { selectionGlass }
        .animation(.spring(response: tabAnimResponse, dampingFraction: 0.72), value: rawTab)

        return Group {
            if #available(macOS 26.0, *) {
                GlassEffectContainer(spacing: 10) {
                    items.glassEffect(.regular, in: .capsule)
                }
            } else {
                items
                    .background(Capsule().fill(.ultraThinMaterial))
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8))
            }
        }
    }

    @ViewBuilder
    private func tabItem(_ t: Tab) -> some View {
        let on = tab.wrappedValue == t
        Button {
            withAnimation(.spring(response: tabAnimResponse, dampingFraction: 0.72)) {
                rawTab = t.rawValue
            }
        } label: {
            Text(t.rawValue)
                .font(.system(size: 13.5, weight: on ? .semibold : .medium, design: .rounded))
                .foregroundStyle(on ? Color.white : Color.primary.opacity(0.7))
                .frame(width: RootPanelView.tabWidth)
                .frame(height: 30)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .focusEffectDisabled()
        .background {
            GeometryReader { g in
                Color.clear.preference(key: TabFrameKey.self,
                                       value: [t.id: g.frame(in: .named("tabbar"))])
            }
        }
    }

    /// 只有一块玻璃，靠位置插值在四个格子之间流动
    @ViewBuilder
    private var selectionGlass: some View {
        if let f = tabFrames[rawTab] {
            Group {
                if #available(macOS 26.0, *) {
                    Color.clear
                        .glassEffect(.regular.tint(accent).interactive(), in: .capsule)
                        .glassEffectID("tabPill", in: tabNS)
                        // .materialize：换格时玻璃在新位置凝结成形，而不是整块平移过去
                        .glassEffectTransition(.materialize)
                } else {
                    Capsule().fill(accent)
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.35), lineWidth: 0.9))
                }
            }
            .frame(width: f.width, height: f.height)
            .offset(x: f.minX, y: f.minY)
        }
    }
}

/// 每个标签在分段条坐标系里的位置
private struct TabFrameKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}


