// SPDX-License-Identifier: Apache-2.0

import SwiftUI

// MARK: - 录音详情和对话详情共用的部件

/// 标题和一行时间说明
struct DetailHeader: View {
    let title: String
    let facts: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: title)
                .beanPageTitleStyle()
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(verbatim: facts)
                .font(BeanTheme.note.monospacedDigit())
                .foregroundStyle(BeanTheme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 「12月24日 星期四，10:00 到 10:58」。不是今年的带上年份；时间是估的前面加 ~
    static func facts(from start: Date, to end: Date, approximate: Bool = false) -> String {
        let thisYear = Calendar.current.isDate(start, equalTo: Date(), toGranularity: .year)
        let style: Date.FormatStyle = thisYear
            ? .dateTime.month().day().weekday(.wide)
            : .dateTime.year().month().day().weekday(.wide)
        let date = start.formatted(style)
        let from = (approximate ? "~" : "") + BeanFormat.clockTime(start)
        let to = BeanFormat.clockTime(end)
        return String(localized: "\(date), \(from) to \(to)")
    }
}

/// 墨色字放在浅灰底上的一块说明（状态、提醒、出错），可以带按钮
struct DetailNotice<Actions: View>: View {
    let systemImage: String
    let text: String
    var detail: String? = nil
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: systemImage)
                    .foregroundStyle(BeanTheme.inkSecondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: text)
                        .font(BeanTheme.note)
                        .foregroundStyle(BeanTheme.ink)
                    if let detail {
                        Text(verbatim: detail)
                            .font(BeanTheme.footnote)
                            .foregroundStyle(BeanTheme.inkSecondary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            actions()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BeanTheme.well, in: RoundedRectangle(cornerRadius: BeanTheme.innerRadius, style: .continuous))
    }
}

extension DetailNotice where Actions == EmptyView {
    init(systemImage: String, text: String, detail: String? = nil) {
        self.init(systemImage: systemImage, text: text, detail: detail, actions: { EmptyView() })
    }
}

/// 正在做的事：一句话和进度条
struct DetailProgress: View {
    let label: LocalizedStringKey
    /// nil 表示不知道做到哪了
    var value: Double? = nil

    var body: some View {
        Group {
            if let value {
                ProgressView(value: min(max(value, 0), 1)) { text }
                    .tint(BeanTheme.accent)
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    text
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var text: some View {
        Text(label)
            .font(BeanTheme.note)
            .foregroundStyle(BeanTheme.inkSecondary)
    }
}

/// 要点、决定前面带一个小圆点的一行
struct DetailBulletRow: View {
    let text: String
    var note: LocalizedStringKey? = nil
    var strong = false
    @ScaledMetric(relativeTo: .body) private var dotOffset: CGFloat = 9

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Circle()
                .fill(strong ? BeanTheme.ink : BeanTheme.inkTertiary)
                .frame(width: 5, height: 5)
                .padding(.top, dotOffset)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: text)
                    .font(strong ? BeanTheme.body.weight(.medium) : BeanTheme.body)
                    .foregroundStyle(BeanTheme.ink)
                    .lineSpacing(4)
                if let note {
                    Text(note)
                        .font(BeanTheme.footnote)
                        .foregroundStyle(BeanTheme.inkTertiary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 5)
        .textSelection(.enabled)
        .accessibilityElement(children: .combine)
    }
}

/// 复制之后在底部冒一下的提示
struct DetailToast: View {
    let text: String

    var body: some View {
        Label {
            Text(verbatim: text)
        } icon: {
            Image(systemName: "checkmark")
        }
        .font(BeanTheme.note.weight(.medium))
        .foregroundStyle(BeanTheme.ink)
        .padding(.horizontal, 16)
        .frame(minHeight: 40)
        .glassEffect(.regular, in: .capsule)
    }
}
