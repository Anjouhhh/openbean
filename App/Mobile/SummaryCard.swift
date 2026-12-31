// SPDX-License-Identifier: Apache-2.0

import OpenBeanLibrary
import OpenBeanVoice
import SwiftUI

/// 录音详情的「摘要」一段：摘要正文、定了的事、要点、标记过的地方、待办（可勾选）、现场笔记。
/// 没有摘要时可以手动生成；排队中、生成中、失败、还没转写各有说法
struct SummarySegment: View {
    let library: LibraryStore
    let recording: Recording
    let segs: [TranscriptSegment]
    /// 每句显示的文字（干净版或原文），下标和 segs 一一对应
    let shown: [String]
    let marks: [Double]
    /// 生成摘要（模型没就绪时由详情页弹出设置）
    let onSummarize: () -> Void
    let onTranscribe: () -> Void
    let onPlay: (Double) -> Void

    private var notes: NoteService { library.notes }
    private var id: UInt32 { recording.id }

    var body: some View {
        let summary = notes.summary(id)
        VStack(alignment: .leading, spacing: 0) {
            state(summary)
            if let summary { prose(summary) }
            decisions
            if let summary, !summary.keyPoints.isEmpty { keyPoints(summary.keyPoints) }
            if !marks.isEmpty { marked }
            if let summary, !summary.actionItems.isEmpty { todos(summary.actionItems) }
            fieldNotes
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: 状态

    @ViewBuilder
    private func state(_ summary: RecordingSummary?) -> some View {
        if let p = notes.summarizing[id] {
            // summarize() 先记 0；排到了、连上大模型服务后才往上走（前面可能还有别的摘要、日记在跑）
            if p <= 0 {
                DetailNotice(systemImage: "clock", text: String(localized: "Queued"),
                             detail: String(localized: "Starts after any summaries or diary updates ahead of it."))
                    .padding(.bottom, 16)
            } else {
                DetailProgress(label: "Writing the summary…", value: p)
                    .padding(.bottom, 16)
            }
        } else if let e = notes.errors[id] {
            DetailNotice(systemImage: "exclamationmark.triangle", text: e) {
                Button("Try again", action: onSummarize)
                    .buttonStyle(.beanPrimary(compact: true))
            }
            .padding(.bottom, 16)
        } else if summary == nil {
            missing
        }
    }

    @ViewBuilder private var missing: some View {
        if let p = library.transcribing[id] {
            DetailProgress(label: "Transcribing on this iPhone…", value: p)
        } else if notes.canSummarize(recording) {
            VStack(alignment: .leading, spacing: 14) {
                Text(notes.backend == nil
                     ? String(localized: "Generate a summary, key points, and action items.")
                     : String(localized: "No summary yet. Summaries are written on this iPhone using Apple Intelligence."))
                    .font(BeanTheme.note)
                    .foregroundStyle(BeanTheme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Generate summary", action: onSummarize)
                    .buttonStyle(.beanPrimary(compact: true))
            }
        } else if recording.transcribed {
            plain("Nothing to summarise: no speech was found.")
        } else {
            VStack(alignment: .leading, spacing: 14) {
                plain("A summary can be written once the recording is transcribed.")
                if recording.downloaded, !recording.audioRemoved {
                    Button("Transcribe now", action: onTranscribe)
                        .buttonStyle(.beanPrimary(compact: true))
                }
            }
        }
    }

    private func plain(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(BeanTheme.note)
            .foregroundStyle(BeanTheme.inkSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: 内容

    private func prose(_ summary: RecordingSummary) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if !summary.title.isEmpty, summary.title != library.listTitle(recording) {
                Text(verbatim: summary.title).font(BeanTheme.rowTitle).foregroundStyle(BeanTheme.ink)
            }
            Text(verbatim: summary.summary)
                .beanJournalStyle(size: 18, lineSpacing: 8)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// 定了的事：这条录音里各段对话记下的决定，去掉重复的
    @ViewBuilder private var decisions: some View {
        let all = decided
        if !all.isEmpty {
            header("Decided", top: 22)
            ForEach(all, id: \.self) { DetailBulletRow(text: $0, strong: true) }
        }
    }

    private var decided: [String] {
        _ = library.conversations.revision
        var seen: Set<String> = []
        return library.conversations.conversations(id)
            .flatMap { $0.summary?.decisions ?? [] }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private func keyPoints(_ points: [String]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            header("Key points", top: 24)
            ForEach(Array(points.enumerated()), id: \.offset) { _, p in DetailBulletRow(text: p) }
        }
    }

    private var marked: some View {
        let spans = segs.map { (start: $0.start, end: $0.end) }
        return VStack(alignment: .leading, spacing: 0) {
            BeanSectionHeader(verbatim: marks.count == 1
                              ? String(localized: "You marked 1 moment")
                              : String(localized: "You marked \(marks.count) moments"))
                .padding(.top, 24)
                .padding(.bottom, 8)
            ForEach(marks, id: \.self) { m in
                let line = MarkPlacement.line(for: m, spans: spans)
                timeButton(time: m, text: line.map(text(at:))) {
                    onPlay(MarkPlacement.playbackStart(for: m, spans: spans))
                }
                .accessibilityHint("Plays from a few seconds before it")
            }
        }
    }

    /// 干净版里这句空了（整句是语气词）就显示原文
    private func text(at i: Int) -> String {
        i < shown.count && !shown[i].isEmpty ? shown[i] : segs[i].text
    }

    private func timeButton(time: Double, text: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            BeanTimeRow(time: BeanFormat.playbackClock(time)) {
                Text(verbatim: text ?? "")
                    .font(BeanTheme.body)
                    .foregroundStyle(BeanTheme.ink)
                    .lineSpacing(4)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
            }
            .padding(.vertical, 8)
            .frame(minHeight: 44, alignment: .top)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!Playback.hasAudio(recording))
    }

    // MARK: 待办

    private func todos(_ items: [String]) -> some View {
        let open = items.filter { !notes.isDone(id, $0) }.count
        return VStack(alignment: .leading, spacing: 0) {
            BeanSectionHeader("To-dos", trailing: open == 0 ? String(localized: "All done") : String(localized: "\(open) left"))
                .padding(.top, 24)
                .padding(.bottom, 8)
            ForEach(items, id: \.self) { todo($0) }
        }
    }

    private func todo(_ item: String) -> some View {
        let done = notes.isDone(id, item)
        return Button { notes.setDone(id, item, !done) } label: {
            HStack(alignment: .top, spacing: 12) {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(done ? BeanTheme.accent : .clear)
                    .overlay {
                        if done {
                            Image(systemName: "checkmark")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(BeanTheme.onAccent)
                        } else {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(BeanTheme.inkTertiary, lineWidth: 1.5)
                        }
                    }
                    .frame(width: 22, height: 22)
                    .accessibilityHidden(true)
                Text(verbatim: item)
                    .font(BeanTheme.body)
                    .strikethrough(done)
                    .foregroundStyle(done ? BeanTheme.inkTertiary : BeanTheme.ink)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 10)
            .frame(minHeight: 44, alignment: .top)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(done ? Text("Done") : Text("Not done"))
        .accessibilityHint("Double-tap to toggle")
    }

    // MARK: 现场笔记

    @ViewBuilder private var fieldNotes: some View {
        let all = library.fieldNotes(id)
        if !all.isEmpty {
            header("Field notes", top: 24)
            ForEach(all) { note in
                timeButton(time: note.offsetSeconds, text: note.text) {
                    onPlay(max(note.offsetSeconds - 2, 0))
                }
                .accessibilityHint("Plays from just before this note")
            }
        }
    }

    private func header(_ title: LocalizedStringKey, top: CGFloat) -> some View {
        BeanSectionHeader(title)
            .padding(.top, top)
            .padding(.bottom, 8)
    }
}
