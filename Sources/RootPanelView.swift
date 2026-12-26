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

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: tab) {
                ForEach(Tab.allCases) { t in Text(t.rawValue).tag(t) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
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
}
