// SPDX-License-Identifier: Apache-2.0

import OpenBeanLibrary
import SwiftUI

/// Slide-out inspector beside Today so clicking a recording, conversation, or marked moment
/// lets you listen, read, add notes, and copy context without losing your place in Today.
struct TodayInspectorView: View {
    let model: AppModel
    let recording: Recording
    var initialSeek: Double? = nil
    let close: () -> Void

    @State private var newNoteText = ""
    @State private var copied = false

    private var library: LibraryStore { model.library }
    private var globalPlayer: GlobalPlayerController { model.player }
    private var isActivePlayer: Bool { globalPlayer.isLoaded(recording.id) }

    private var meta: String {
        let when = recording.title?.isEmpty == false
            ? recording.start.formatted(date: .abbreviated, time: .shortened)
            : recording.start.formatted(.dateTime.weekday(.wide))
        return "\(when) · \(LibraryStore.clock(recording.duration))"
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            MacQuietScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if recording.downloaded && !recording.audioRemoved {
                        playbackCard
                    }
                    summarySection
                    marksSection
                    fieldNotesSection
                    transcriptSection
                }
                .padding(.horizontal, 18)
                .padding(.top, 6)
                .padding(.bottom, GlobalMiniPlayerBar.isVisible(for: model) ? 76 : 20)
            }
        }
        .background(MacBeanTheme.canvas)
        .task(id: recording.id) {
            if recording.downloaded {
                await library.loadPeaks(recording.id)
                if let seek = initialSeek {
                    globalPlayer.play(recording: recording, from: seek, library: library)
                }
            }
        }
        .onChange(of: initialSeek) { _, seek in
            if let seek, recording.downloaded {
                globalPlayer.play(recording: recording, from: seek, library: library)
            }
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                Text(meta)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(MacBeanTheme.inkSecondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(MacBeanTheme.inkSecondary)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(MacBeanTheme.well))
                }
                .buttonStyle(.plain)
                .macPointerCursor()
                .help("Close inspector")
            }

            Text(recording.displayTitle)
                .font(.system(size: 19, weight: .bold))
                .foregroundStyle(MacBeanTheme.ink)
                .lineLimit(2)

            HStack(spacing: 8) {
                Button {
                    let md = ContextExporter.exportRecording(recording, library: library)
                    ContextExporter.copy(md)
                    withAnimation { copied = true }
                    Task {
                        try? await Task.sleep(for: .seconds(1.8))
                        withAnimation { copied = false }
                    }
                } label: {
                    Label(copied ? "Copied" : "Copy for AI", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(copied ? MacBeanTheme.sage : MacBeanTheme.accent)
                .macPointerCursor()

                Button {
                    model.nav.show(recording: recording.id, in: library)
                } label: {
                    Label("Open in Memories", systemImage: "arrow.up.right.square")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .macPointerCursor()
            }
            .padding(.top, 2)
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 10)
    }

    // MARK: - Playback

    private var playbackCard: some View {
        let player = globalPlayer.player
        let progress = isActivePlayer && player.duration > 0 ? player.time / player.duration : 0
        let playing = globalPlayer.isPlaying(recording.id)

        return MacPaperCard(padding: 12) {
            HStack(spacing: 10) {
                Button {
                    globalPlayer.play(recording: recording, from: nil, library: library)
                } label: {
                    Image(systemName: playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(MacBeanTheme.accent))
                }
                .buttonStyle(.plain)
                .macPointerCursor()
                .help(playing ? "Pause" : "Play")

                WaveScrubber(peaks: library.peaks(recording.id) ?? [], progress: progress) { f in
                    globalPlayer.load(recording, library: library, autoplay: false)
                    player.seek(f * player.duration)
                }
                .frame(height: 30)
                .macPointerCursor()

                Text(isActivePlayer
                     ? "\(LibraryStore.clock(player.time)) / \(LibraryStore.clock(player.duration))"
                     : LibraryStore.clock(recording.duration))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(MacBeanTheme.inkSecondary)
                    .fixedSize()

                Button {
                    globalPlayer.cycleRate()
                } label: {
                    Text(verbatim: globalPlayer.rateLabel)
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(MacBeanTheme.ink)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(MacBeanTheme.well))
                }
                .buttonStyle(.plain)
                .macPointerCursor()
                .help("Playback speed")
            }
        }
    }

    // MARK: - Summary

    @ViewBuilder
    private var summarySection: some View {
        if let summary = library.notes.cachedSummary(recording.id) ?? library.notes.summary(recording.id),
           !summary.summary.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                MacSectionKicker(title: "Summary")
                MacPaperCard(padding: 14) {
                    Text(summary.summary)
                        .font(.callout)
                        .foregroundStyle(MacBeanTheme.ink)
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    // MARK: - Marked Moments

    @ViewBuilder
    private var marksSection: some View {
        let marks = library.marks(recording.id)
        if !marks.isEmpty {
            let segs = library.transcript(recording.id)
            let shown = library.readingLines(recording.id)
            let spans = segs.map { ($0.start, $0.end) }
            VStack(alignment: .leading, spacing: 6) {
                MacSectionKicker(title: "Marked moments", trailing: "\(marks.count)")
                MacPaperCard(padding: 4) {
                    VStack(spacing: 0) {
                        ForEach(Array(marks.enumerated()), id: \.offset) { idx, offset in
                            let snippet: String? = {
                                guard let lineIdx = MarkPlacement.line(for: offset, spans: spans) else { return nil }
                                let raw = lineIdx < shown.count ? shown[lineIdx] : segs[lineIdx].text
                                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                                return trimmed.isEmpty ? nil : trimmed
                            }()
                            InspectorMarkRow(offset: offset, snippet: snippet) {
                                let start = MarkPlacement.playbackStart(for: offset, spans: spans)
                                globalPlayer.play(recording: recording, from: start, library: library)
                            }
                            if idx < marks.count - 1 {
                                MacHairline(leading: 10, trailing: 10)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Field Notes

    private var fieldNotesSection: some View {
        let notes = library.fieldNotes(recording.id)
        let canSubmit = !newNoteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(alignment: .leading, spacing: 6) {
            MacSectionKicker(title: "Notes", trailing: notes.isEmpty ? nil : "\(notes.count)")
            MacPaperCard(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(notes.enumerated()), id: \.element.id) { idx, note in
                        HStack(alignment: .top, spacing: 10) {
                            Button {
                                globalPlayer.play(recording: recording, from: note.offsetSeconds, library: library)
                            } label: {
                                Text(LibraryStore.clock(note.offsetSeconds))
                                    .font(.caption2.monospacedDigit().weight(.medium))
                                    .foregroundStyle(MacBeanTheme.accent)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(Capsule().fill(MacBeanTheme.accent.opacity(0.1)))
                            }
                            .buttonStyle(.plain)
                            .macPointerCursor()

                            Text(note.text)
                                .font(.callout)
                                .foregroundStyle(MacBeanTheme.ink)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        if idx < notes.count - 1 {
                            MacHairline(leading: 12, trailing: 12)
                        }
                    }

                    if !notes.isEmpty {
                        MacHairline(leading: 12, trailing: 12)
                    }

                    HStack(spacing: 8) {
                        TextField("Add a note…", text: $newNoteText)
                            .textFieldStyle(.plain)
                            .font(.callout)
                            .onSubmit { submitNote() }
                        Button {
                            submitNote()
                        } label: {
                            Image(systemName: "arrow.up.circle.fill")
                                .font(.system(size: 18))
                                .foregroundStyle(canSubmit ? MacBeanTheme.accent : MacBeanTheme.inkTertiary.opacity(0.45))
                        }
                        .buttonStyle(.plain)
                        .disabled(!canSubmit)
                        .macPointerCursor(canSubmit)
                        .help("Add note")
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(MacBeanTheme.well)
                    )
                    .padding(10)
                }
            }
        }
    }

    private func submitNote() {
        let text = newNoteText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let offset = isActivePlayer ? globalPlayer.player.time : 0
        library.addFieldNote(recording.id, offset: offset, text: text)
        newNoteText = ""
    }

    // MARK: - Transcript

    @ViewBuilder
    private var transcriptSection: some View {
        let segs = library.transcript(recording.id)
        let shown = library.readingLines(recording.id)
        VStack(alignment: .leading, spacing: 6) {
            MacSectionKicker(title: "Transcript")
            if segs.isEmpty {
                MacPaperCard(padding: 14) {
                    Group {
                        if !recording.downloaded {
                            Text("Still on your bean. Sync to read the transcript.")
                                .font(.callout)
                                .foregroundStyle(MacBeanTheme.inkSecondary)
                        } else if library.transcribing[recording.id] != nil {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text("Transcribing on this Mac…")
                                    .font(.callout)
                                    .foregroundStyle(MacBeanTheme.inkSecondary)
                            }
                        } else {
                            Text("No transcript yet.")
                                .font(.callout)
                                .foregroundStyle(MacBeanTheme.inkSecondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                let spans = segs.map { ($0.start, $0.end) }
                let marksByLine = MarkPlacement.byLine(library.marks(recording.id), spans: spans)
                MacPaperCard(padding: 8) {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(segs.enumerated()), id: \.offset) { idx, seg in
                            let text = idx < shown.count ? shown[idx] : seg.text
                            if !text.isEmpty {
                                let isCurrent = globalPlayer.isPlaying(recording.id)
                                    && globalPlayer.player.time >= seg.start
                                    && globalPlayer.player.time < seg.end + 0.3
                                let hasMark = !(marksByLine[idx]?.isEmpty ?? true)
                                InspectorTranscriptRow(
                                    start: seg.start,
                                    text: text,
                                    isCurrent: isCurrent,
                                    hasMark: hasMark
                                ) {
                                    globalPlayer.play(recording: recording, from: seg.start, library: library)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

private struct InspectorMarkRow: View {
    let offset: Double
    let snippet: String?
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 10) {
                HStack(spacing: 4) {
                    Image(systemName: "flag.fill")
                        .font(.system(size: 9))
                    Text(LibraryStore.clock(offset))
                        .font(.caption2.monospacedDigit().weight(.semibold))
                }
                .foregroundStyle(MacBeanTheme.ochre)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Capsule().fill(MacBeanTheme.ochre.opacity(0.12)))

                Group {
                    if let snippet {
                        Text(snippet)
                            .foregroundStyle(MacBeanTheme.ink)
                    } else {
                        Text("Marked moment")
                            .foregroundStyle(MacBeanTheme.inkSecondary)
                    }
                }
                .font(.callout)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: "play.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(isHovered ? MacBeanTheme.accent : MacBeanTheme.inkTertiary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isHovered ? MacBeanTheme.well.opacity(0.65) : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .animation(.easeOut(duration: 0.14), value: isHovered)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .macPointerCursor()
    }
}

private struct InspectorTranscriptRow: View {
    let start: Double
    let text: String
    let isCurrent: Bool
    let hasMark: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(LibraryStore.clock(start))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(isCurrent ? MacBeanTheme.accent : MacBeanTheme.inkTertiary)
                    .frame(width: 36, alignment: .trailing)

                if hasMark {
                    Image(systemName: "flag.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(MacBeanTheme.ochre)
                }

                Text(text)
                    .font(.callout)
                    .foregroundStyle(isCurrent ? MacBeanTheme.accent : MacBeanTheme.ink)
                    .lineSpacing(3)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 5)
            .padding(.horizontal, 6)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isCurrent
                          ? MacBeanTheme.accent.opacity(0.10)
                          : (isHovered ? MacBeanTheme.well.opacity(0.6) : Color.clear))
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .macPointerCursor()
    }
}
