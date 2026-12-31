// SPDX-License-Identifier: Apache-2.0

import OpenBeanLibrary
import OpenBeanVoice
import SwiftUI

/// 录音详情的「全文」一段：干净版 / 原文、说话人、AI 成稿，下面一段一行（时间、标记、说话人、句子）。
/// 它直接放在外层的 LazyVStack 里，行按需生成
struct RecordingTranscript: View {
    let library: LibraryStore
    let recording: Recording
    let segs: [TranscriptSegment]
    /// 每句显示的文字（干净版或原文），下标和 segs 一一对应
    let shown: [String]
    let sections: TranscriptLayout
    let marks: [Double]
    let query: String
    @Binding var showPolished: Bool

    let onEditSpeaker: (Int) -> Void
    let onPlay: (Double) -> Void
    let onPolish: () -> Void
    let onTranscribe: () -> Void
    let onCopy: (String, String) -> Void

    @ScaledMetric(relativeTo: .subheadline) private var minuteColumn: CGFloat = 54
    @ScaledMetric(relativeTo: .subheadline) private var hourColumn: CGFloat = 70

    private var playback: Playback { Playback.shared }

    var body: some View {
        if let p = library.transcribing[recording.id] {
            DetailProgress(label: "Transcribing on this iPhone…", value: p)
                .padding(.top, 20)
        } else if !recording.transcribed {
            untranscribed
        } else if segs.isEmpty {
            note("No speech found.")
        } else {
            transcript
        }
    }

    // MARK: 还没有转写

    @ViewBuilder private var untranscribed: some View {
        if recording.downloaded, !recording.audioRemoved {
            note("Not transcribed yet.")
            Button("Transcribe now", action: onTranscribe)
                .buttonStyle(.beanPrimary(compact: true))
                .padding(.top, 14)
        } else if recording.audioRemoved {
            note("No transcript, and the audio was removed.")
        } else {
            note("Sync the recording to transcribe it.")
        }
    }

    private func note(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(BeanTheme.note)
            .foregroundStyle(BeanTheme.inkSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 20)
    }

    // MARK: 有转写

    @ViewBuilder private var transcript: some View {
        let polished = library.notes.polished(recording.id)
        controls(hasPolished: polished != nil)
            .padding(.top, 12)
        if let p = library.notes.polishing[recording.id] {
            DetailProgress(label: "Polishing draft…", value: max(p, 0.05))
                .padding(.vertical, 8)
        }
        if let error = library.notes.polishErrors[recording.id] {
            DetailNotice(systemImage: "exclamationmark.triangle", text: error)
                .padding(.vertical, 8)
        }
        if showPolished, let polished {
            draft(polished)
        } else {
            lines
        }
    }

    private func controls(hasPolished: Bool) -> some View {
        HStack(spacing: 10) {
            if !(showPolished && hasPolished) {
                TranscriptStylePicker(settings: library.settings)
            }
            if hasPolished {
                BeanFilterChip("Polished", isSelected: showPolished) { showPolished.toggle() }
            }
            Spacer(minLength: 0)
            speakers
        }
        .frame(minHeight: 44)
    }

    @ViewBuilder private var speakers: some View {
        let count = Set(segs.compactMap(\.speaker)).count
        if library.speakers.diarizing.contains(recording.id) {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Identifying speakers…")
            }
            .font(BeanTheme.note)
            .foregroundStyle(BeanTheme.inkSecondary)
        } else if count > 0 {
            Text(count == 1 ? String(localized: "1 speaker") : String(localized: "\(count) speakers"))
                .font(BeanTheme.note)
                .foregroundStyle(BeanTheme.inkSecondary)
        }
    }

    private func draft(_ polished: StoredPolishedTranscript) -> some View {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        let text = (try? AttributedString(markdown: polished.text, options: options)) ?? AttributedString(polished.text)
        return VStack(alignment: .leading, spacing: 14) {
            Text(text)
                .beanJournalStyle(size: 18, lineSpacing: 8)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("Polished with \(polished.model). The original transcript and timestamps are unchanged.")
                .font(BeanTheme.footnote)
                .foregroundStyle(BeanTheme.inkTertiary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button("Copy polished draft") { onCopy(polished.text, String(localized: "Copied polished draft")) }
                    .buttonStyle(.beanQuiet(compact: true))
                Button("Re-polish", action: onPolish)
                    .buttonStyle(.beanQuiet(compact: true))
                    .disabled(library.notes.polishing[recording.id] != nil)
            }
        }
        .padding(.top, 8)
    }

    @ViewBuilder private var lines: some View {
        let active = playback.id == recording.id && (playback.playing || playback.time > 0)
        let current = active ? RecordingDetail.sentence(at: playback.time, in: segs) : nil
        let byLine = MarkPlacement.byLine(marks, spans: segs.map { (start: $0.start, end: $0.end) })
        let hasSpeakers = segs.contains { $0.speaker != nil }
        let column = (segs.last?.start ?? 0) >= 3600 ? hourColumn : minuteColumn
        ForEach(sections.paragraphs.indices.map { ParagraphID(index: $0) }, id: \.self) { item in
            row(item.index, current: current, byLine: byLine, hasSpeakers: hasSpeakers, column: column)
        }
    }

    @ViewBuilder
    private func row(_ k: Int, current: Int?, byLine: [Int: [Double]], hasSpeakers: Bool, column: CGFloat) -> some View {
        let range = sections.paragraphs[k]
        let texts = Array(shown[range])
        let flags = range.flatMap { byLine[$0] ?? [] }.sorted()
        let heading = sections.heading(before: k)
        let hasContent = !flags.isEmpty || texts.contains { !$0.isEmpty }
        // 干净版里整段都是语气词（又没有标记、没有小标题）时不显示这段
        if heading != nil || hasContent {
            VStack(alignment: .leading, spacing: 0) {
                if let heading { ConversationTitle(conversation: heading) }
                if hasContent {
                    paragraph(k, range: range, texts: texts, flags: flags, current: current,
                              hasSpeakers: hasSpeakers, column: column)
                }
            }
        }
    }

    private func paragraph(_ k: Int, range: Range<Int>, texts: [String], flags: [Double], current: Int?,
                           hasSpeakers: Bool, column: CGFloat) -> some View {
        let playing = current.map { range.contains($0) } ?? false
        let speaker = segs[range].compactMap(\.speaker).first
        let previous = k > 0 ? segs[sections.paragraphs[k - 1]].compactMap(\.speaker).last : nil
        let showName = speaker != nil && (speaker != previous || sections.heading(before: k) != nil)
        let start = segs[range.lowerBound].start
        var onMark: (() -> Void)?
        if let mark = flags.first, Playback.hasAudio(recording) {
            let spans = segs.map { (start: $0.start, end: $0.end) }
            onMark = { onPlay(MarkPlacement.playbackStart(for: mark, spans: spans)) }
        }
        return BeanTimeRow(
            time: BeanFormat.playbackClock(start),
            timeColor: playing ? BeanTheme.accent : BeanTheme.inkTertiary,
            timeWeight: playing ? .semibold : .medium,
            marked: !flags.isEmpty,
            columnWidth: column,
            onMark: onMark
        ) {
            VStack(alignment: .leading, spacing: 2) {
                if showName, let speaker {
                    SpeakerNameButton(recordingID: recording.id, speaker: speaker, library: library) {
                        onEditSpeaker(speaker)
                    }
                }
                SentenceText(segments: Array(segs[range]), texts: texts, first: range.lowerBound,
                             current: playing ? current : nil, query: query,
                             wearer: library.speakers.showsMarks && !hasSpeakers)
                    .equatable()
                    .accessibilityHint(Playback.hasAudio(recording) ? Text("Plays from here") : Text(verbatim: ""))
            }
        }
        .padding(.vertical, 10)
    }
}
