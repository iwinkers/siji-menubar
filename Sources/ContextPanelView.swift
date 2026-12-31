import SwiftUI

/// 右键面板：跟左键面板一样用 NSPopover 弹出（同样的下落/缩放动画），
/// 内容还是原来右键菜单那几项，宽度固定 180pt，跟 1.0.36 的菜单面板同宽。
struct ContextPanelView: View {
    unowned let app: AppDelegate
    @ObservedObject var model: AppModel
    @ObservedObject var words: WordsModel
    var dismiss: () -> Void

    @State private var hovered: String?
    /// 三个通知开关的镜像：菜单行勾选状态要能马上反映
    @State private var sunOn = SkyNotify.shared.sunEnabled
    @State private var moonOn = SkyNotify.shared.moonEnabled
    @State private var festivalOn = SkyNotify.shared.festivalEnabled

    private let width: CGFloat = 224
    /// 菜单里勾选图标占的左侧栏，所有行都留出这块，文字才对得齐
    private let gutter: CGFloat = 13
    private let leading: CGFloat = 4
    private let trailing: CGFloat = 12

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 原来「今日单词」点开是二级菜单，现在直接同步，功能照旧
            menuRow("sync", title: "同步今日单词",
                    note: words.isSyncedToday ? "（已同步）" : "（需登录）") { dismiss(); app.syncWordsTapped() }

            separator

            menuRow("login", title: "开机自启", check: LaunchAtLogin.isEnabled) { dismiss(); app.toggleLaunchAtLogin() }

            // 日历这一项也常驻：没授权时可点去授权，已授权就标一下（点了也只是再要一次，不会弹窗）
            menuRow("calendar", title: "授权读取日历",
                    note: CalendarBridge.shared.hasAccess ? "（已授权）" : nil,
                    enabled: !CalendarBridge.shared.hasAccess) { dismiss(); app.requestCalendarAccess() }

            // 提醒事项这一项常驻：没授权时可点去授权，已授权就标一下（点了也只是再要一次，不会弹窗）
            menuRow("reminders", title: "授权读取提醒事项",
                    note: CalendarBridge.shared.hasRemindersAccess ? "（已授权）" : nil,
                    enabled: !CalendarBridge.shared.hasRemindersAccess) { dismiss(); app.requestRemindersAccess() }

            separator

            // 日出日落 / 月升月落的系统通知开关（第一次开会弹系统的通知授权）
            menuRow("notifySun", title: "日出日落提醒", check: sunOn) {
                dismiss(); app.toggleSunNotify(); refreshSky()
            }

            menuRow("notifyMoon", title: "月升月落提醒", check: moonOn) {
                dismiss(); app.toggleMoonNotify(); refreshSky()
            }

            menuRow("notifyFestival", title: "节日当天提醒", check: festivalOn) {
                dismiss(); app.toggleFestivalNotify(); refreshSky()
            }

            glassRow

            menuRow("check", title: "检查更新", enabled: model.downloadingVersion == nil) { dismiss(); app.checkUpdates() }

            if let downloading = model.downloadingVersion {
                menuRow("cancel", title: "取消下载 \(downloading)") { dismiss(); app.cancelDownload() }
            }

            menuRow("auto", title: "自动更新", check: model.autoUpdate) { dismiss(); app.toggleAutoUpdate() }

            HStack(spacing: 3) {
                Color.clear.frame(width: gutter, height: 1)
                Text("版本 \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
                    .font(.system(size: 13))
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 0)
            }
            .padding(.leading, leading)
            .padding(.trailing, trailing)
            .frame(height: 24)

            menuRow("quit", title: "退出", shortcut: "⌘Q") { dismiss(); app.quit() }
        }
        .padding(.vertical, 5)
        .frame(width: width)
    }

    // MARK: - 行

    private func menuRow(_ id: String, title: String, check: Bool? = nil, note: String? = nil,
                         shortcut: String? = nil, enabled: Bool = true,
                         action: @escaping () -> Void) -> some View {
        HStack(spacing: 3) {
            ZStack {
                if let check {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .semibold))
                        .opacity(check ? 1 : 0)
                }
            }
            .frame(width: gutter, height: 16)

            Text(title).font(.system(size: 13))
            if let note {
                Text(note).font(.system(size: 12.5)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            if let shortcut {
                Text(shortcut).font(.system(size: 12.5)).foregroundStyle(.secondary)
            }
        }
        .foregroundStyle(enabled ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
        .padding(.leading, leading)
        .padding(.trailing, trailing)
        .frame(height: 24)
        .background(
            RoundedRectangle(cornerRadius: 4)
                .fill(Color.primary.opacity(hovered == id && enabled ? 0.09 : 0))
                .padding(.horizontal, 2)
        )
        .contentShape(Rectangle())
        .onHover { inside in
            if inside { hovered = id } else if hovered == id { hovered = nil }
        }
        .onTapGesture { if enabled { action() } }
    }

    private func refreshSky() {
        sunOn = SkyNotify.shared.sunEnabled
        moonOn = SkyNotify.shared.moonEnabled
        festivalOn = SkyNotify.shared.festivalEnabled
    }

    private var separator: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.12))
            .frame(height: 1)
            .padding(.leading, leading + 10)
            .padding(.trailing, trailing)
            .padding(.vertical, 5)
    }

    private var glassRow: some View {
        VStack(spacing: 2) {
            HStack(spacing: 3) {
                Color.clear.frame(width: gutter, height: 1)
                Text("液态玻璃").font(.system(size: 13))
                Spacer(minLength: 4)
                Text(String(format: "%.0f%%", model.glassVeil / GlassLevel.maxVeil * 100))
                    .font(.system(size: 13).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .frame(height: 18)
            Slider(value: Binding(get: { model.glassVeil }, set: { model.glassVeil = $0 }),
                   in: 0...GlassLevel.maxVeil)
                .controlSize(.small)
                .padding(.leading, gutter - 2)
        }
        .padding(.leading, leading)
        .padding(.trailing, trailing)
        .padding(.top, 2)
        .padding(.bottom, 4)
    }
}
