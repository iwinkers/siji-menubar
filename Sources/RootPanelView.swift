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
            withAnimation(.spring(response: 0.34, dampingFraction: 0.78)) {
                rawTab = t.rawValue
            }
        } label: {
            Text(t.rawValue)
                .font(.system(size: 13.5, weight: on ? .semibold : .medium, design: .rounded))
                .foregroundStyle(on ? Color.white : Color.primary.opacity(0.7))
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .focusEffectDisabled()
        .background {
            if on {
                selectedPill
                    .matchedGeometryEffect(id: "tabSelection", in: tabNS)
            }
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
                    .glassEffect(.regular.tint(accent.opacity(0.55)), in: shape)
            } else {
                shape
                    .fill(fill)
                    .overlay(shape.strokeBorder(Color.white.opacity(0.35), lineWidth: 0.9))
            }
        }
        .shadow(color: accent.opacity(0.35), radius: 5, y: 1)
    }
}
