import SwiftUI
import AppKit

/// 把原「四级单词」的 AppKit 卡片原样嵌进 SwiftUI 面板
struct WordsCardView: NSViewControllerRepresentable {
    let word: Word
    let footer: String
    let nextTitle: String
    let idiom: ChineseIdiom?
    let onSpeak: () -> Void
    let onNext: () -> Void
    let onOpen: () -> Void

    func makeNSViewController(context: Context) -> CardController {
        let card = CardController()
        card.onSpeak = onSpeak
        card.onNext = onNext
        card.onOpen = onOpen
        card.render(word, footer: footer, nextTitle: nextTitle, idiom: idiom)
        return card
    }

    func updateNSViewController(_ card: CardController, context: Context) {
        card.onSpeak = onSpeak
        card.onNext = onNext
        card.onOpen = onOpen
        card.render(word, footer: footer, nextTitle: nextTitle, idiom: idiom)
    }

    func sizeThatFits(_ proposal: ProposedViewSize,
                      nsViewController: CardController,
                      context: Context) -> CGSize? {
        // 固定高度：卡片自身就是定宽定高的玻璃卡片，量来量去会让 SwiftUI 布局抖动（AttributeGraph 断言崩溃）
        CGSize(width: 360, height: CardController.preferredHeight)
    }
}

/// 单词那一页：卡片 + 同步状态 + 同步/登录按钮
struct WordsPanelView: View {
    @ObservedObject var words: WordsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            WordsCardView(word: words.currentWord,
                          footer: words.footerText,
                          nextTitle: words.nextTitle,
                          idiom: words.idiom,
                          onSpeak: { words.speak() },
                          onNext: { words.next() },
                          onOpen: { words.openSite() })

            HStack(spacing: 8) {
                Text(words.status)
                    .font(.system(size: 11, weight: .regular, design: .rounded))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                if words.busy {
                    ProgressView().controlSize(.small)
                }
                Button(words.isSyncedToday ? "重新同步" : "同步今日") {
                    words.sync(interactive: true)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(words.busy)
            }
            .padding(.horizontal, 2)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .onAppear { DispatchQueue.main.async { words.syncIfNeededAtLaunch() } }
    }
}
