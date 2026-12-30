// SPDX-License-Identifier: Apache-2.0

import SwiftUI

/// 录音详情的「我的 AI」一段。这里只显示和存本机结果；发送在 ManualCloudView 里逐次确认。
/// 黑底（深色模式下白底）只用来印离开这台手机的东西：发给谁、发了多少
struct MyAISegment: View {
    let service: AIService
    /// 要发送的转写有多少字；0 表示没有可发的文字
    let characterCount: Int
    let transcribed: Bool
    /// 正在转写时的进度
    let transcribing: Double?
    let canTranscribe: Bool
    let saved: ManualCloudSavedResult?
    /// 刚拿到、还没保存的结果
    let latest: ManualCloudSavedResult?

    let onReview: () -> Void
    let onChooseService: () -> Void
    let onTranscribe: () -> Void
    let onSave: () -> Void
    let onDiscardLatest: () -> Void
    let onDeleteSaved: () -> Void
    let onCopy: (String) -> Void

    private var configured: Bool { service.host != nil && !service.model.isEmpty && service.hasKey }
    private var canSend: Bool { characterCount > 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let latest {
                result(latest, unsaved: true)
                if let saved {
                    BeanSectionHeader("Saved on this recording")
                        .padding(.top, 28)
                        .padding(.bottom, 4)
                    result(saved, unsaved: false)
                }
            } else if let saved {
                result(saved, unsaved: false)
            } else {
                intro
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: 还没用过

    private var intro: some View {
        VStack(alignment: .leading, spacing: 0) {
            BeanSectionHeader("Use your own AI to organize this recording")
            Text("Text goes to the service you choose. Audio never does. Before every send, you see everything that will leave.")
                .font(BeanTheme.note)
                .lineSpacing(4)
                .foregroundStyle(BeanTheme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
            if canSend {
                if configured {
                    slip.padding(.top, 22)
                    chooseAnother
                } else {
                    Button("Choose an AI service", action: onChooseService)
                        .buttonStyle(.beanPrimary)
                        .padding(.top, 22)
                }
            } else {
                unavailable.padding(.top, 22)
            }
            localNote.padding(.top, 22)
        }
    }

    private var slip: some View {
        VStack(spacing: 0) {
            OutboundRow(label: "Send to", value: service.host ?? "")
            OutboundRow(label: "Model", value: service.model)
            OutboundRow(label: "Text", value: String(localized: "\(characterCount) characters"))
            Button("See what will be sent", action: onReview)
                .buttonStyle(.beanOnOutbound)
                .padding(.top, 14)
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 20)
        .background(BeanTheme.outbound, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var chooseAnother: some View {
        Button(action: onChooseService) {
            Text("Choose another service")
                .font(BeanTheme.note.weight(.medium))
                .foregroundStyle(BeanTheme.inkSecondary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, 4)
    }

    @ViewBuilder private var unavailable: some View {
        if let transcribing {
            DetailProgress(label: "Transcribing on this iPhone…", value: transcribing)
        } else if transcribed {
            DetailNotice(systemImage: "text.bubble", text: String(localized: "No speech found."))
        } else if canTranscribe {
            DetailNotice(systemImage: "text.bubble", text: String(localized: "Not transcribed yet.")) {
                Button("Transcribe now", action: onTranscribe)
                    .buttonStyle(.beanPrimary(compact: true))
            }
        } else {
            DetailNotice(systemImage: "text.bubble", text: String(localized: "Sync the recording to transcribe it."))
        }
    }

    private var localNote: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "iphone")
                .font(.system(size: 18))
                .accessibilityHidden(true)
            Text("Summary and Transcript are both done on this iPhone and never go through this service.")
                .font(BeanTheme.footnote)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(BeanTheme.inkTertiary)
        .accessibilityElement(children: .combine)
    }

    // MARK: 结果

    private func result(_ result: ManualCloudSavedResult, unsaved: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            MyAIResultText(text: result.text)
            source(result).padding(.top, 20)
            if unsaved {
                Button(saved == nil ? "Save to recording" : "Replace saved result", action: onSave)
                    .buttonStyle(.beanPrimary)
                    .padding(.top, 12)
                Text("Nothing is saved to disk until you tap Save to recording.")
                    .font(BeanTheme.footnote)
                    .foregroundStyle(BeanTheme.inkTertiary)
                    .padding(.top, 8)
            }
            resultActions(result, unsaved: unsaved).padding(.top, 12)
        }
    }

    private func source(_ result: ManualCloudSavedResult) -> some View {
        let when = result.savedAt.formatted(.dateTime.month().day().hour().minute())
        let detail = result.sentCharacterCount.map { count in
            String(localized: "\(result.model) organized this. \(count) characters were sent then.")
        } ?? String(localized: "\(result.model) organized this.")
        return VStack(alignment: .leading, spacing: 2) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    host(result.endpointHost)
                    Spacer(minLength: 12)
                    time(when)
                }
                VStack(alignment: .leading, spacing: 2) {
                    host(result.endpointHost)
                    time(when)
                }
            }
            Text(verbatim: detail)
                .font(BeanTheme.footnote)
                .foregroundStyle(BeanTheme.outboundInkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BeanTheme.outbound, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func host(_ name: String) -> some View {
        Text(verbatim: name)
            .font(BeanTheme.note.weight(.medium))
            .foregroundStyle(BeanTheme.outboundInk)
            .lineLimit(1)
    }

    private func time(_ text: String) -> some View {
        Text(verbatim: text)
            .font(BeanTheme.footnote.monospacedDigit())
            .foregroundStyle(BeanTheme.outboundInkSecondary)
    }

    private func resultActions(_ result: ManualCloudSavedResult, unsaved: Bool) -> some View {
        HStack(spacing: 8) {
            Button("Copy result") { onCopy(result.text) }
                .buttonStyle(.beanQuiet(compact: true))
            // 上面已经有一份没保存的结果时，旧结果下面不再给「再整理一次」
            if canSend, unsaved || latest == nil {
                Button("Organize again", action: configured ? onReview : onChooseService)
                    .buttonStyle(.beanQuiet(compact: true))
            }
            Spacer(minLength: 0)
            Button(action: unsaved ? onDiscardLatest : onDeleteSaved) {
                Image(systemName: "trash")
                    .font(.system(size: 19))
                    .foregroundStyle(BeanTheme.inkTertiary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(unsaved ? Text("Discard this result") : Text("Delete saved AI result"))
        }
    }
}

/// 黑底上的一行「项目、内容」
struct OutboundRow: View {
    let label: LocalizedStringKey
    let value: String
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 16))
        layout {
            Text(label)
                .font(BeanTheme.note)
                .foregroundStyle(BeanTheme.outboundInkSecondary)
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            Text(verbatim: value)
                .font(BeanTheme.note.weight(.medium).monospacedDigit())
                .foregroundStyle(BeanTheme.outboundInk)
                .multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 7)
        .accessibilityElement(children: .combine)
    }
}

/// 返回的文字原样显示：只把「#」开头的行排成小标题、「- 」开头的行排成列表，不解析链接和其他标记
struct MyAIResultText: View {
    private enum Block {
        case heading(String)
        case bullet(String)
        case paragraph(String)
    }

    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(Self.blocks(text).enumerated()), id: \.offset) { i, block in
                switch block {
                case let .heading(line):
                    Text(verbatim: line)
                        .font(BeanTheme.rowTitle)
                        .foregroundStyle(BeanTheme.ink)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, i == 0 ? 0 : 18)
                        .padding(.bottom, 2)
                        .accessibilityAddTraits(.isHeader)
                case let .bullet(line):
                    DetailBulletRow(text: line)
                case let .paragraph(line):
                    Text(verbatim: line)
                        .beanJournalStyle(size: 18, lineSpacing: 8)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, i == 0 ? 0 : 10)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static func blocks(_ text: String) -> [Block] {
        var out: [Block] = []
        var paragraph: [String] = []
        func flush() {
            if !paragraph.isEmpty { out.append(.paragraph(paragraph.joined(separator: "\n"))) }
            paragraph = []
        }
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let hashes = line.prefix(while: { $0 == "#" }).count
            if line.isEmpty {
                flush()
            } else if (1...6).contains(hashes), line.dropFirst(hashes).first == " " {
                flush()
                out.append(.heading(String(line.dropFirst(hashes + 1))))
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("• ") {
                flush()
                out.append(.bullet(String(line.dropFirst(2))))
            } else {
                paragraph.append(raw)
            }
        }
        flush()
        return out
    }
}
