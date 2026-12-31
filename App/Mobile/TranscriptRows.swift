// SPDX-License-Identifier: Apache-2.0

import OpenBeanLibrary
import OpenBeanVoice
import SwiftUI

struct ParagraphID: Hashable { let index: Int }

/// 段落和对话段小标题：对话段对得上转写就按段分节（和 Mac 版的 TranscriptSections 同样的规则），
/// 换人说话时另起一段
struct TranscriptLayout {
    let paragraphs: [Range<Int>]
    private let starts: [Int: Conversation]

    init(_ segs: [TranscriptSegment], conversations: [Conversation]) {
        let valid = conversations.count > 1
            && conversations.first?.from == 0 && conversations.last?.to == segs.count
            && zip(conversations, conversations.dropFirst()).allSatisfy { $0.to == $1.from && $0.from < $0.to }
        guard valid else {
            paragraphs = TranscriptParagraphs.group(segs).flatMap { Self.splitBySpeaker($0, segs) }
            starts = [:]
            return
        }
        var paras: [Range<Int>] = [], starts: [Int: Conversation] = [:]
        for c in conversations {
            starts[paras.count] = c
            let groups: [Range<Int>] = TranscriptParagraphs.group(Array(segs[c.from..<c.to]))
                .map { ($0.lowerBound + c.from)..<($0.upperBound + c.from) }
            paras += groups.flatMap { Self.splitBySpeaker($0, segs) }
        }
        paragraphs = paras
        self.starts = starts
    }

    /// 没认出是谁的句子跟着前面那个人
    private static func splitBySpeaker(_ range: Range<Int>, _ segs: [TranscriptSegment]) -> [Range<Int>] {
        var out: [Range<Int>] = []
        var lower = range.lowerBound
        var speaker: Int?
        for i in range {
            guard let s = segs[i].speaker else { continue }
            if let current = speaker, current != s {
                out.append(lower..<i)
                lower = i
            }
            speaker = s
        }
        out.append(lower..<range.upperBound)
        return out
    }

    func heading(before paragraph: Int) -> Conversation? { starts[paragraph] }

    func paragraph(containing segment: Int) -> Int? {
        var lo = 0, hi = paragraphs.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if paragraphs[mid].upperBound <= segment { lo = mid + 1 } else { hi = mid }
        }
        return lo < paragraphs.count && paragraphs[lo].contains(segment) ? lo : nil
    }
}

struct ConversationTitle: View {
    let conversation: Conversation

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let t = conversation.summary?.title, !t.isEmpty {
                Text(verbatim: t).font(BeanTheme.rowTitle).foregroundStyle(BeanTheme.ink)
            }
            HStack(spacing: 12) {
                Text(verbatim: conversation.clockRange)
                Text(verbatim: BeanFormat.duration(conversation.duration))
            }
            .font(BeanTheme.footnote.monospacedDigit())
            .foregroundStyle(BeanTheme.inkTertiary)
        }
        .padding(.top, 14)
        .padding(.bottom, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// 说话人的名字（自己用强调色），点了改名
struct SpeakerNameButton: View {
    let recordingID: UInt32
    let speaker: Int
    let library: LibraryStore
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            Text(verbatim: library.speakerLabel(recordingID, speaker: speaker))
                .font(BeanTheme.note.weight(.semibold))
                .foregroundStyle(speaker == 0 ? BeanTheme.accent : BeanTheme.inkSecondary)
                .padding(.vertical, 12)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.vertical, -12)
        .accessibilityHint("Double-tap to rename this speaker")
    }
}

/// 一段转写：连在一起的句子。每句是一个链接（openbean-seek://<句子下标>），点了从那句播；正在播的那句垫一层浅色
struct SentenceText: View, Equatable {
    let segments: [TranscriptSegment]
    /// 每句显示的文字（干净版或原文）；空的句子不显示
    let texts: [String]
    let first: Int
    let current: Int?
    let query: String
    /// 「认出我的声音」开着：佩戴者说的句子前面放一个小圆点（WearerMark）
    var wearer = false

    var body: some View {
        Text(attributed)
            .font(BeanTheme.body)
            .lineSpacing(6)
            .tint(BeanTheme.ink)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var attributed: AttributedString {
        var out = AttributedString()
        var previous: String?
        for (k, seg) in segments.enumerated() {
            let text = k < texts.count ? texts[k] : seg.text
            guard !text.isEmpty else { continue }
            if let p = previous { out += AttributedString(TranscriptParagraphs.joiner(after: p, before: text)) }
            previous = text
            if wearer, seg.isWearer == true { out += WearerMark.prefix }
            var piece = Highlight.text(text, query)
            piece.link = URL(string: "openbean-seek://\(first + k)")
            if first + k == current { piece.backgroundColor = BeanTheme.accentSoft }
            out += piece
        }
        return out
    }
}
