import SwiftUI

/// 「四季」的面板：上半是节气那一套，点上面的分段控件切到单词。
struct RootPanelView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var words: WordsModel

    enum Tab: String, CaseIterable, Identifiable {
        case rings = "年轮"
        case solar = "节气"
        case tide = "潮汐"
        case words = "单词"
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

    var body: some View {
        VStack(spacing: 0) {
            tabBar
                .padding(.horizontal, 14)
                .padding(.top, 10)
                .padding(.bottom, 6)

            switch tab.wrappedValue {
            case .rings:
                CalendarPanelView(model: model)
            case .solar:
                PanelView(model: model)
            case .tide:
                TidePanelView(model: model)
            case .words:
                WordsPanelView(words: words)
            }
        }
        .frame(width: 384)
    }

    // MARK: - Liquid Glass 分段条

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
        .background(alignment: .topLeading) { selectionPill }

        return Group {
            if #available(macOS 26.0, *) {
                GlassEffectContainer(spacing: 8) {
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
            withAnimation(.spring(response: 0.42, dampingFraction: 0.72)) {
                rawTab = t.rawValue
            }
        } label: {
            Text(t.rawValue)
                .font(.system(size: 13.5, weight: on ? .semibold : .medium, design: .rounded))
                .foregroundStyle(on ? Color.white : Color.primary.opacity(0.7))
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .contentShape(Capsule())
                .animation(.easeInOut(duration: 0.18), value: on)
        }
        .buttonStyle(.plain)
        .focusable(false)
        .focusEffectDisabled()
        .modifier(TabGlass(on: on, accent: accent, ns: tabNS))
        .background {
            GeometryReader { g in
                Color.clear.preference(key: TabFrameKey.self,
                                       value: [t.id: g.frame(in: .named("tabbar"))])
            }
        }
    }

    /// 全军只有这一颗丸子，靠位置插值在标签之间流动；玻璃形状随之在两格之间融合
    @ViewBuilder
    private var selectionPill: some View {
        if let f = tabFrames[rawTab] {
            selectedPill
                .frame(width: f.width, height: f.height)
                .offset(x: f.minX, y: f.minY)
                .animation(.spring(response: 0.42, dampingFraction: 0.72), value: rawTab)
                .animation(.spring(response: 0.42, dampingFraction: 0.72), value: tabFrames)
        }
    }

    /// 选中的那颗丸子：蓝紫高光胶囊，外圈带一圈淡淡的光晕
    @ViewBuilder
    private var selectedPill: some View {
        let shape = Capsule(style: .continuous)
        let fill = LinearGradient(colors: [accent.opacity(0.92), accent],
                                  startPoint: .top, endPoint: .bottom)
        Group {
            if #available(macOS 26.0, *) {
                shape
                    .fill(fill)
                    .overlay(
                        shape.strokeBorder(
                            LinearGradient(colors: [Color.white.opacity(0.55), Color.white.opacity(0.10)],
                                           startPoint: .top, endPoint: .bottom),
                            lineWidth: 0.9)
                    )
                    .glassEffect(.regular.tint(accent.opacity(0.55)).interactive(), in: shape)
                    .glassEffectID("tabPill", in: tabNS)
            } else {
                shape
                    .fill(fill)
                    .overlay(shape.strokeBorder(Color.white.opacity(0.35), lineWidth: 0.9))
            }
        }
        .shadow(color: accent.opacity(0.35), radius: 5, y: 1)
    }
}

/// 给选中的标签挂系统 Liquid Glass，并共用同一个 id，切换时玻璃会在两格之间流动、拉伸
private struct TabGlass: ViewModifier {
    let on: Bool
    let accent: Color
    let ns: Namespace.ID

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content
                .glassEffect(on ? .regular.tint(accent.opacity(0.5)).interactive() : .identity, in: .capsule)
                .glassEffectID("tabPill", in: ns)
        } else {
            content
        }
    }
}

/// 每个标签在分段条坐标系里的位置，用来让丸子平滑滑块过去
private struct TabFrameKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}
