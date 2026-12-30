// SPDX-License-Identifier: Apache-2.0

import OpenBeanLibrary
import OpenBeanVoice
import SwiftUI

/// 记忆里的一行录音：左边时刻，右边标题、时长和标记、一行内容。还在录音豆上的整行用淡色并写明状态
struct MemoryRow: View {
    let library: LibraryStore
    let recording: Recording
    @Environment(\.dynamicTypeSize) private var typeSize

    private var playing: Bool { Playback.shared.id == recording.id && Playback.shared.playing }
    private var waiting: Bool { !recording.downloaded }

    var body: some View {
        BeanTimeRow(time: BeanFormat.clockTime(recording.start)) {
            VStack(alignment: .leading, spacing: 4) {
                title
                meta
                stateLine
                if !waiting { snippet }
            }
        }
        .padding(.top, 14)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var title: some View {
        let named = recording.title?.isEmpty == false
            || library.notes.cachedSummary(recording.id)?.title.isEmpty == false
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            if playing {
                LiveWaveformBars(color: BeanTheme.accent, active: true, height: 12)
                    .accessibilityLabel("Playing")
            }
            Text(verbatim: named ? library.listTitle(recording) : String(localized: "Untitled recording"))
                .font(BeanTheme.rowTitle)
                .foregroundStyle(waiting ? BeanTheme.inkTertiary : BeanTheme.ink)
                .lineLimit(typeSize.isAccessibilitySize ? 4 : 2)
                .multilineTextAlignment(.leading)
        }
    }

    private var meta: some View {
        let marks = recording.downloaded ? library.marks(recording.id).count : 0
        let todos = library.notes.openTodos(recording.id).count
        return FlowLayout(spacing: 12) {
            Text(verbatim: BeanFormat.duration(recording.duration))
            if marks > 0 {
                HStack(spacing: 4) {
                    Image(systemName: "flag.fill").foregroundStyle(BeanTheme.mark)
                    Text(verbatim: "\(marks)").foregroundStyle(BeanTheme.markText)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(marks) marks")
            }
            if todos > 0 {
                HStack(spacing: 4) {
                    Image(systemName: "square").accessibilityHidden(true)
                    Text(verbatim: todos == 1 ? String(localized: "1 to-do") : String(localized: "\(todos) to-dos"))
                }
            }
            if recording.audioRemoved {
                HStack(spacing: 4) {
                    Image(systemName: "waveform.slash").accessibilityHidden(true)
                    Text("Transcript only")
                }
            }
        }
        .font(BeanTheme.footnote.monospacedDigit())
        .foregroundStyle(BeanTheme.inkTertiary)
    }

    @ViewBuilder private var stateLine: some View {
        switch library.status(recording) {
        case .onRecorder:
            stateText(syncingThis ? String(localized: "Syncing…") : String(localized: "On recorder"))
        case let .transcribing(p):
            stateText(String(localized: "Transcribing \(Int(p * 100))%"))
        case .waiting:
            stateText(String(localized: "Waiting for transcript"))
        case .transcribed, .summarized:
            EmptyView()
        }
    }

    private var syncingThis: Bool {
        if case let .downloading(id, _, _, _, _) = library.sync { return id == recording.id }
        return false
    }

    private func stateText(_ text: String) -> some View {
        Text(verbatim: text)
            .font(BeanTheme.footnote.weight(.medium).monospacedDigit())
            .foregroundStyle(BeanTheme.inkSecondary)
    }

    @ViewBuilder private var snippet: some View {
        if let text = library.notes.cachedSummary(recording.id)?.summary ?? library.snippet(recording.id), !text.isEmpty {
            Text(verbatim: text)
                .font(BeanTheme.note)
                .foregroundStyle(BeanTheme.inkSecondary)
                .lineSpacing(3)
                .lineLimit(typeSize.isAccessibilitySize ? 4 : 2)
                .multilineTextAlignment(.leading)
        }
    }
}

/// 多选时行首的方框
struct MemoryCheckbox: View {
    let checked: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(checked ? BeanTheme.accent : Color.clear)
            .frame(width: 22, height: 22)
            .overlay {
                if checked {
                    Image(systemName: "checkmark")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(BeanTheme.onAccent)
                } else {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(BeanTheme.inkTertiary, lineWidth: 1.6)
                }
            }
            .accessibilityHidden(true)
    }
}

struct Chip: View {
    let text: Text
    let icon: String
    var color: Color = BeanTheme.inkSecondary
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon).imageScale(.small)
            text
        }
        .font(BeanTheme.footnote.weight(.medium))
        .foregroundStyle(color)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(BeanTheme.well, in: .capsule)
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        return CGSize(width: rows.map(\.width).max() ?? 0, height: rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for i in row.items {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: .unspecified)
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row { var items: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = [], row = Row()
        for (i, v) in subviews.enumerated() {
            let size = v.sizeThatFits(.unspecified)
            guard size.width > 0 else { continue }
            if !row.items.isEmpty, row.width + spacing + size.width > width { rows.append(row); row = Row() }
            row.width += (row.items.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.items.append(i)
        }
        if !row.items.isEmpty { rows.append(row) }
        return rows
    }
}

struct SourceBadge: View {
    let source: RecordingSource
    var body: some View {
        EmptyView()
    }
}

struct StatusBadge: View {
    let library: LibraryStore
    let recording: Recording
    let heart: Bool

    var body: some View {
        switch library.status(recording) {
        case .onRecorder:
            Chip(text: Text("On recorder"), icon: "arrow.down.circle")
        case let .transcribing(p):
            Chip(text: Text("Transcribing \(Int(p * 100))%"), icon: "waveform.badge.ellipsis")
        case .waiting:
            Chip(text: Text("Waiting for transcript"), icon: "text.bubble")
        case .transcribed:
            EmptyView()
        case .summarized:
            Chip(text: Text("Summarised"), icon: "doc.text")
        }
    }
}
