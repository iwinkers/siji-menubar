import SwiftUI

/// 汇率那一页：100 元人民币能换到的黄金 / 新台币 / 土耳其里拉 / 美元。
/// 排版照潮汐页的口径：一行小标题、一块读数卡片、页脚写明数据来源与更新时间。
struct RatesPanelView: View {
    @ObservedObject private var rates = RatesModel.shared
    @Environment(\.colorScheme) private var scheme

    private let accent = Color(red: 0.16, green: 0.55, blue: 0.85)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            title
            amountCard
            footer
            Spacer(minLength: 0)
        }
        .frame(minHeight: 300, alignment: .topLeading)
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .frame(width: 384)
        .onAppear { rates.refreshIfDue(); rates.scheduleDailyRefresh() }
    }

    // MARK: - 抬头

    private var title: some View {
        HStack(spacing: 5) {
            Image(systemName: "banknote")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(accent.opacity(0.9))
            Text("汇率")
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
            Text("100 外币兑人民币")
                .font(.system(size: 11.5, weight: .regular, design: .rounded))
                .foregroundStyle(.tertiary)

            Spacer(minLength: 0)

            Button {
                rates.refresh(userInitiated: true)
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(rates.refreshing ? 360 : 0))
                    .animation(rates.refreshing
                               ? .linear(duration: 0.9).repeatForever(autoreverses: false)
                               : .default,
                               value: rates.refreshing)
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .focusable(false)
            .help("刷新牌价")
            .disabled(rates.refreshing)
        }
    }

    // MARK: - 读数卡片

    private var amountCard: some View {
        VStack(spacing: 0) {
            ForEach(Array(RatesModel.Kind.allCases.enumerated()), id: \.element.id) { idx, kind in
                row(kind)
                if idx < RatesModel.Kind.allCases.count - 1 {
                    Divider().opacity(0.55).padding(.leading, 42)
                }
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(scheme == .dark ? 0.06 : 0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.8)
        )
    }

    private func row(_ kind: RatesModel.Kind) -> some View {
        HStack(spacing: 10) {
            Text(kind.emoji)
                .font(.system(size: 16))
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 1) {
                Text(kind.title)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                Text(rates.detailText(kind))
                    .font(.system(size: 11.5, weight: .regular, design: .rounded))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Spacer(minLength: 6)

            Text(rates.valueText(kind))
                .font(.system(size: 19.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 10)
    }

    // MARK: - 页脚

    private var footer: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(rates.offline ? "离线牌价 · \(rates.updatedText)" : rates.updatedText)
                .font(.system(size: 11, weight: .regular, design: .rounded))
            Text("每日 08:00 更新 · 黄金 T+D／exchangerate-api")
                .font(.system(size: 10.5, weight: .regular, design: .rounded))
        }
        .foregroundStyle(.tertiary)
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
