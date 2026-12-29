// SPDX-License-Identifier: Apache-2.0

import OpenBeanLibrary
import SwiftUI

// 「今天」页里和对话段、每日日记有关的部分（Scheme 2 × Things 3）。

// MARK: - 待办

enum TodayTodos {
    struct Item {
        var recording: Recording
        var text: String
        var source: String
        var mine = false
    }

    @MainActor
    static func items(_ d: DayDigest, library: LibraryStore) -> [Item] {
        var out: [Item] = []
        var seen = Set<String>()
        var recordingDone = Set<UInt32>()
        for b in d.blocks {
            switch b {
            case let .recording(r):
                for t in library.notes.cachedSummary(r.id)?.actionItems ?? [] where seen.insert("\(r.id)|\(t)").inserted {
                    out.append(Item(recording: r, text: t, source: r.displayTitle))
                }
            case let .conversation(r, c):
                let segmented = library.conversations.conversations(r.id).contains { $0.summary != nil }
                if segmented {
                    let source = c.summary?.title.isEmpty == false ? c.summary!.title : c.clockRange
                    let s = c.summary
                    for (i, t) in (s?.todos ?? []).enumerated() where seen.insert("\(r.id)|\(t)").inserted {
                        out.append(Item(recording: r, text: t, source: source, mine: s?.isMine(i) == true))
                    }
                } else if recordingDone.insert(r.id).inserted {
                    for t in library.notes.cachedSummary(r.id)?.actionItems ?? [] where seen.insert("\(r.id)|\(t)").inserted {
                        out.append(Item(recording: r, text: t, source: r.displayTitle))
                    }
                }
            }
        }
        return out
    }
}

// MARK: - 一段对话一块

struct TodayConversationBlock: View {
    let recording: Recording
    let conversation: Conversation
    var isSelected: Bool = false
    var isHovered: Bool = false
    let open: () -> Void

    var body: some View {
        let s = conversation.summary
        Button(action: open) {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .trailing, spacing: 2) {
                    Text((conversation.wallApprox ? "~" : "") + conversation.wallStart.formatted(date: .omitted, time: .shortened))
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(isSelected ? MacBeanTheme.accent : MacBeanTheme.ink)
                    Text(LibraryStore.clock(conversation.duration))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(MacBeanTheme.inkTertiary)
                }
                .frame(width: 68, alignment: .trailing)

                VStack(alignment: .leading, spacing: 4) {
                    Text(s?.title.isEmpty == false ? s!.title : conversation.clockRange)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(MacBeanTheme.ink)
                        .multilineTextAlignment(.leading)
                    if let lead = s?.summary, !lead.isEmpty {
                        Text(lead)
                            .font(.callout)
                            .foregroundStyle(MacBeanTheme.inkSecondary)
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if conversation.kind == "fragment" {
                        Text("A few words")
                            .font(.callout)
                            .foregroundStyle(MacBeanTheme.inkTertiary)
                    }
                    HStack(spacing: 10) {
                        if recording.title?.isEmpty == false {
                            Label { Text(verbatim: recording.displayTitle) } icon: { Image(systemName: "waveform") }
                                .lineLimit(1)
                        }
                        if let n = s?.todos.count, n > 0 {
                            Label { Text("\(n) to-dos") } icon: { Image(systemName: "checklist") }
                                .foregroundStyle(MacBeanTheme.accent)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(MacBeanTheme.inkTertiary)
                    .padding(.top, 2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(isSelected ? MacBeanTheme.accent : MacBeanTheme.inkTertiary)
                    .padding(.top, 4)
                    .opacity(isHovered || isSelected ? 1 : 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected
                          ? MacBeanTheme.accent.opacity(0.09)
                          : (isHovered ? MacBeanTheme.well.opacity(0.65) : Color.clear))
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .animation(.easeOut(duration: 0.14), value: isHovered)
            .animation(.easeOut(duration: 0.16), value: isSelected)
        }
        .buttonStyle(.plain)
        .macPointerCursor()
    }
}

// MARK: - 当天的日记（纯无衬线 + Things 3 纸面卡片）

struct TodayDiarySection: View {
    let model: AppModel
    let day: Date
    let digest: DayDigest
    @State private var showingAISetup = false

    private var diary: DiaryService { model.library.notes.diary }

    var body: some View {
        let file = diary.day(day)
        Group {
            if let file, let d = file.diary {
                content(file, d)
            } else if model.settings.mode.writesDiary {
                if diary.working.contains(diary.key(day)) {
                    MacPaperCard(padding: 14) {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small).tint(MacBeanTheme.accent)
                            Text("Writing the diary for this day…")
                                .font(.callout)
                                .foregroundStyle(MacBeanTheme.inkSecondary)
                        }
                    }
                } else if file?.status == .brief {
                    Text("Too little was said on this day for a diary; the conversations are listed below.")
                        .font(.callout)
                        .foregroundStyle(MacBeanTheme.inkTertiary)
                        .padding(.horizontal, 4)
                } else if digest.recordings.contains(where: \.transcribed) {
                    if model.library.notes.backend == nil {
                        Button {
                            showingAISetup = true
                        } label: {
                            Label("Connect AI to recap today", systemImage: "sparkles")
                                .font(.callout.weight(.medium))
                                .foregroundStyle(MacBeanTheme.accent)
                        }
                        .buttonStyle(.plain)
                        .macPointerCursor()
                        .padding(.horizontal, 4)
                    } else {
                        Button("Write the diary for this day") { diary.requestDay(day) }
                            .buttonStyle(.link)
                            .padding(.horizontal, 4)
                    }
                }
            }
        }
        .sheet(isPresented: $showingAISetup) {
            QuickAISetupSheet(
                settings: model.settings,
                onConfigured: { diary.requestDay(day) },
                onCopyForAI: nil
            )
        }
    }

    private func content(_ file: DayFile, _ d: Diary) -> some View {
        let byRef = Dictionary(file.conversations.map { ($0.ref, $0) }, uniquingKeysWith: { a, _ in a })
        return VStack(alignment: .leading, spacing: 8) {
            MacSectionKicker(title: "Daily journal")
                .padding(.horizontal, 4)
            MacPaperCard(padding: 18) {
                VStack(alignment: .leading, spacing: 14) {
                    if let o = d.overview, !o.isEmpty {
                        Text(o)
                            .font(MacBeanTheme.bodyLead)
                            .foregroundStyle(MacBeanTheme.ink)
                            .lineSpacing(4)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }

                    if !d.highlights.isEmpty {
                        MacHairline()
                        VStack(alignment: .leading, spacing: 7) {
                            MacSectionKicker(title: "Highlights")
                            ForEach(Array(d.highlights.enumerated()), id: \.offset) { _, item in
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Image(systemName: "lightbulb.fill")
                                        .foregroundStyle(MacBeanTheme.ochre)
                                        .font(.caption)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(item.text)
                                            .font(.callout)
                                            .foregroundStyle(MacBeanTheme.ink)
                                            .fixedSize(horizontal: false, vertical: true)
                                        HStack(spacing: 6) {
                                            if model.library.speakers.showsMarks, let mine = item.mine {
                                                Text(mine ? "said by you" : "said by others")
                                                    .font(.caption2)
                                                    .foregroundStyle(MacBeanTheme.inkTertiary)
                                            }
                                            refs(item.refs, byRef)
                                        }
                                    }
                                }
                            }
                        }
                    }

                    if !d.decisions.isEmpty {
                        MacHairline()
                        VStack(alignment: .leading, spacing: 7) {
                            MacSectionKicker(title: "Decided")
                            ForEach(Array(d.decisions.enumerated()), id: \.offset) { _, item in
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Image(systemName: "checkmark.seal.fill")
                                        .foregroundStyle(MacBeanTheme.sage)
                                        .font(.caption)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(item.text)
                                            .font(.callout)
                                            .foregroundStyle(MacBeanTheme.ink)
                                            .fixedSize(horizontal: false, vertical: true)
                                        refs(item.refs, byRef)
                                    }
                                }
                            }
                        }
                    }

                    if !d.people.isEmpty {
                        MacHairline()
                        VStack(alignment: .leading, spacing: 5) {
                            MacSectionKicker(title: "People mentioned")
                            Text(d.people.map { p in
                                let times = p.refs.compactMap { byRef[$0].map(time) }.joined(separator: ", ")
                                return times.isEmpty ? p.name : "\(p.name) (\(times))"
                            }.joined(separator: " · "))
                            .font(.callout)
                            .foregroundStyle(MacBeanTheme.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                        }
                    }
                }
            }
        }
    }

    private func time(_ c: DayConversation) -> String {
        (c.wallApprox ? "~" : "") + c.wallStart.formatted(date: .omitted, time: .shortened)
    }

    private func refs(_ refs: [ConversationRef], _ byRef: [ConversationRef: DayConversation]) -> some View {
        HStack(spacing: 4) {
            ForEach(refs, id: \.self) { r in
                if let c = byRef[r] {
                    Button {
                        model.nav.show(recording: r.recording, in: model.library)
                    } label: {
                        Text(time(c))
                            .font(.caption2.monospacedDigit().weight(.medium))
                            .foregroundStyle(MacBeanTheme.accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(MacBeanTheme.accent.opacity(0.10)))
                    }
                    .buttonStyle(.plain)
                    .help("Open the conversation this comes from")
                }
            }
        }
    }
}
