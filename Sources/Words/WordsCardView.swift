import SwiftUI
import AppKit

/// 单词那一页：原生 SwiftUI 排版，直接铺在面板毛玻璃上（不再套一层自绘卡片）
struct WordsPanelView: View {
    @ObservedObject var words: WordsModel

    private var word: Word { words.currentWord }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            wordBlock
            Divider().padding(.top, 13)
            if let en = word.e, !en.isEmpty {
                exampleBlock(en: en)
                    .padding(.top, 11)
            }
            Divider().padding(.top, 13)

            Text(words.footerText)
                .font(.system(size: 11.5))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .padding(.top, 9)

            HStack(spacing: 8) {
                Button { words.next() } label: {
                    Text(words.nextTitle).frame(maxWidth: .infinity)
                }
                Button { words.openSite() } label: {
                    Text("在网站中打开").frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .padding(.top, 9)

            if let idiom = words.idiom {
                Divider().padding(.top, 13)
                idiomBlock(idiom)
                    .padding(.top, 11)
            }

            Spacer(minLength: 10)

            HStack(spacing: 8) {
                Text(words.status)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                if words.busy { ProgressView().controlSize(.small) }
                Button(words.isSyncedToday ? "重新同步" : "同步今日") {
                    words.sync(interactive: true)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(words.busy)
            }
            .padding(.top, 10)
        }
        .frame(minHeight: 410, alignment: .top)
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 12)
        .onAppear { DispatchQueue.main.async { words.syncIfNeededAtLaunch() } }
    }

    private var wordBlock: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                Text(word.w)
                    .font(.system(size: 30, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Button {
                    words.speak()
                } label: {
                    Image(systemName: "speaker.wave.2.fill")
                        .font(.system(size: 12.5))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
                .help("播放发音")
            }

            HStack(spacing: 10) {
                if !word.us.isEmpty {
                    Text("美 \(word.us)").foregroundStyle(.secondary)
                }
                if !word.uk.isEmpty {
                    Text("英 \(word.uk)").foregroundStyle(.tertiary)
                }
            }
            .font(.system(size: 13))
            .padding(.top, 4)

            Text(word.m)
                .font(.system(size: 15))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 9)

            if let phrase = word.p, !phrase.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("短语")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                    Text(phrase)
                        .font(.system(size: 13.5, weight: .medium))
                    if let pc = word.pc, !pc.isEmpty {
                        Text(pc)
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.top, 10)
            }
        }
    }

    private func exampleBlock(en: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(fenced(en))
                .font(.system(size: 14))
                .fixedSize(horizontal: false, vertical: true)
            if let cn = word.ec, !cn.isEmpty {
                Text(cn)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 12)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func idiomBlock(_ idiom: ChineseIdiom) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("每日成语")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                Text(idiom.w)
                    .font(.system(size: 22, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(idiom.m)
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
            Text("出处 " + idiom.s)
                .font(.system(size: 12))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 5)
        }
    }

    private func fenced(_ text: String) -> String {
        if text.hasSuffix(".") || text.hasSuffix("!") || text.hasSuffix("?") {
            return "\u{201C}" + text + "\u{201D}"
        }
        return text
    }
}
