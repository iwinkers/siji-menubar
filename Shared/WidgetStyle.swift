import SwiftUI
import AppIntents

enum WidgetBackgroundStyle: String, AppEnum, CaseIterable {
    case auto, light, dark, clear

    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "背景模式")

    static var caseDisplayRepresentations: [WidgetBackgroundStyle: DisplayRepresentation] = [
        .auto: DisplayRepresentation(title: "自动"),
        .light: DisplayRepresentation(title: "浅色"),
        .dark: DisplayRepresentation(title: "深色"),
        .clear: DisplayRepresentation(title: "透明")
    ]

    var label: String {
        switch self {
        case .auto: return "自动"
        case .light: return "浅色"
        case .dark: return "深色"
        case .clear: return "透明"
        }
    }
}

extension WidgetBackgroundStyle {
    /// 浅色 / 深色强制对应外观；自动与透明跟随系统
    /// （透明档不能再强设深色：系统在浅色外观下给的是浅色毛玻璃/半透明白膜，
    ///  强设深色只会把文字刷白，压在白底上等于看不见）
    func resolvedScheme(system: ColorScheme) -> ColorScheme {
        switch self {
        case .light: return .light
        case .dark: return .dark
        default: return system
        }
    }

    /// 交给 containerBackground 的东西：四档都不自绘底板。
    /// 实测：containerBackground 里任何带 alpha 的填充都会被 WidgetKit 压成不透明白底
    /// （Color.clear / 0.34 白 / ultraThinMaterial 实测像素都是 255），
    /// 所以这里只负责「别让 WidgetKit 报 Please adopt containerBackground API」，视觉底板交给内容层。
    var containerFill: AnyShapeStyle {
        switch self {
        case .clear: return AnyShapeStyle(Color.clear)
        case .auto: return AnyShapeStyle(.clear)
        case .light: return AnyShapeStyle(.clear)
        case .dark: return AnyShapeStyle(.clear)
        }
    }

    /// 卡片底色。返回 nil 表示「不画底板」——整层交还给系统，壁纸和系统 Liquid Glass 直接透上来。
    /// 底色画在视图内容层（不是 containerBackground），这样不会被系统在有色外观下整层移除。
    func cardFill(system: ColorScheme) -> Color? {
        switch self {
        case .auto:
            return system == .dark ? Color(white: 0.14) : Color.white
        case .light:
            return Color.white.opacity(0.93)
        case .dark:
            return Color(white: 0.11).opacity(0.93)
        case .clear:
            // 半透明白膜：壁纸颜色透上来，像一层薄玻璃（浅色档是 0.93 的近实心白）
            // 深色外观下压到 0.12，保持深底，白字才不会被灰底糊掉
            return Color.white.opacity(system == .dark ? 0.12 : 0.55)
        }
    }
}

// MARK: - 菜单栏切换的背景模式

/// 「编辑小组件」面板里的选择在部分系统版本上存不住（读回来恒为 .auto），
/// 所以菜单栏另给一个入口：写一个纯文本文件，小组件进程读它。
/// 主 App 没有沙盒，可直接写扩展容器里的 Data 目录；扩展只有只读豁免，正好读同一个文件。
enum WidgetStyleFile {
    static let fileName = "siji_style.txt"

    private static var isWidgetProcess: Bool {
        (Bundle.main.bundleIdentifier ?? "").hasSuffix(".widget")
    }

    static var path: String {
        if isWidgetProcess {
            return NSHomeDirectory() + "/" + fileName
        }
        return NSHomeDirectory() + "/Library/Containers/com.iwinkers.siji.widget/Data/" + fileName
    }

    static func write(_ style: WidgetBackgroundStyle) {
        let target = path
        let dir = (target as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? style.rawValue.write(toFile: target, atomically: true, encoding: .utf8)
    }

    static func read() -> WidgetBackgroundStyle? {
        guard let raw = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        return WidgetBackgroundStyle(rawValue: raw.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

struct JieqiWidgetConfiguration: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "一周日历"
    static var description = IntentDescription("设置小组件的背景样式")

    @Parameter(title: "背景模式", default: .auto)
    var background: WidgetBackgroundStyle

    static var parameterSummary: some ParameterSummary {
        Summary("背景模式 \(\.$background)")
    }
}
