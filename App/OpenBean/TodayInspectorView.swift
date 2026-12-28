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

    var body: some View {
        VStack(spacing: 0) {
            header
            MacHairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if recording.downloaded && !recording.audioRemoved {
                        playbackCard
                    }
                    summarySection
                    marksSection
                    fieldNotesSection
                    transcriptSection
                }
                .padding(18)
                .padding(.bottom, model.player.isActive ? 72 : 16)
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
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(recording.displayTitle)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(MacBeanTheme.ink)
                        .lineLimit(2)
                    Text("\(recording.start.formatted(date: .abbreviated, time: .shortened)) · \(LibraryStore.clock(recording.duration))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(MacBeanTheme.inkSecondary)
                }
                Spacer(minLength: 4)
                Button(action: close) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(MacBeanTheme.inkTertiary)
                }
                .buttonStyle(.plain)
                .help("Close inspector")
            }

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

                Button {
                    model.nav.show(recording: recording.id, in: library)
                } label: {
                    Label("Open in Memories", systemImage: "arrow.up.right.square")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(MacBeanTheme.surface)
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

                WaveScrubber(peaks: library.peaks(recording.id) ?? [], progress: progress) { f in
                    globalPlayer.load(recording, library: library, autoplay: false)
                    player.seek(f * player.duration)
                }
                .frame(height: 32)

                Text(isActivePlayer ? LibraryStore.clock(player.time) : LibraryStore.clock(recording.duration))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(MacBeanTheme.inkSecondary)
                    .frame(minWidth: 36, alignment: .trailing)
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
                Text(summary.summary)
                    .font(.callout)
                    .foregroundStyle(MacBeanTheme.ink)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Marked Moments

    @ViewBuilder
    private var marksSection: some View {
        let marks = library.marks(recording.id)
        if !marks.isEmpty {
            let spans = library.transcript(recording.id).map { ($0.start, $0.end) }
            VStack(alignment: .leading, spacing: 6) {
                MacSectionKicker(title: "Marked moments", trailing: "\(marks.count)")
                FlowTagsLayout(spacing: 6) {
                    ForEach(Array(marks.enumerated()), id: \.offset) { _, offset in
                        Button {
                            let start = MarkPlacement.playbackStart(for: offset, spans: spans)
                            globalPlayer.play(recording: recording, from: start, library: library)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "flag.fill")
                                    .font(.system(size: 9))
                                    .foregroundStyle(MacBeanTheme.ochre)
                                Text(LibraryStore.clock(offset))
                                    .font(.caption2.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(MacBeanTheme.ink)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(MacBeanTheme.surface))
                            .overlay(Capsule().strokeBorder(MacBeanTheme.ochre.opacity(0.35), lineWidth: 0.6))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: - Field Notes

    private var fieldNotesSection: some View {
        let notes = library.fieldNotes(recording.id)
        return VStack(alignment: .leading, spacing: 8) {
            MacSectionKicker(title: "Notes", trailing: notes.isEmpty ? nil : "\(notes.count)")
            ForEach(notes) { note in
                HStack(alignment: .top, spacing: 8) {
                    Button {
                        globalPlayer.play(recording: recording, from: note.offsetSeconds, library: library)
                    } label: {
                        Text(LibraryStore.clock(note.offsetSeconds))
                            .font(.caption2.monospacedDigit().weight(.medium))
                            .foregroundStyle(MacBeanTheme.accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(MacBeanTheme.accent.opacity(0.1)))
                    }
                    .buttonStyle(.plain)

                    Text(note.text)
                        .font(.callout)
                        .foregroundStyle(MacBeanTheme.ink)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            HStack(spacing: 8) {
                TextField("Add a note…", text: $newNoteText)
                    .textFieldStyle(.roundedBorder)
                    .font(.callout)
                    .onSubmit { submitNote() }
                Button("Add") { submitNote() }
                    .controlSize(.small)
                    .disabled(newNoteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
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
        if segs.isEmpty {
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
        } else {
            VStack(alignment: .leading, spacing: 8) {
                MacSectionKicker(title: "Transcript")
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(segs.enumerated()), id: \.offset) { idx, seg in
                        let text = idx < shown.count ? shown[idx] : seg.text
                        if !text.isEmpty {
                            let isCurrent = globalPlayer.isPlaying(recording.id)
                                && globalPlayer.player.time >= seg.start
                                && globalPlayer.player.time < seg.end + 0.3
                            Button {
                                globalPlayer.play(recording: recording, from: seg.start, library: library)
                            } label: {
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text(LibraryStore.clock(seg.start))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(isCurrent ? MacBeanTheme.accent : MacBeanTheme.inkTertiary)
                                        .frame(width: 38, alignment: .trailing)
                                    Text(text)
                                        .font(.callout)
                                        .foregroundStyle(isCurrent ? MacBeanTheme.accent : MacBeanTheme.ink)
                                        .lineSpacing(3)
                                        .multilineTextAlignment(.leading)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .padding(.vertical, 3)
                                .padding(.horizontal, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(isCurrent ? MacBeanTheme.accent.opacity(0.10) : Color.clear)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }
}

/// Simple wrapping capsule layout for marked timestamps inside the narrow inspector.
private struct FlowTagsLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x + sz.width > maxW && x > 0 {
                x = 0; y += rowH + spacing; rowH = 0
            }
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
        }
        return CGSize(width: maxW, height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x + sz.width > bounds.maxX && x > bounds.minX {
                x = bounds.minX; y += rowH + spacing; rowH = 0
            }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
        }
    }
}
