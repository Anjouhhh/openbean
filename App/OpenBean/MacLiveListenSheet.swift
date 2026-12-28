// SPDX-License-Identifier: Apache-2.0

import OpenBeanLibrary
import SwiftUI

/// Live Captions & Field Notes modal sheet driven by `LiveListenController` (`1A/07 realtime = 1`).
/// Closing only stops the live preview stream — the bean continues recording safely.
struct MacLiveListenSheet: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var noteDraft = ""

    private var live: LiveListenController { model.liveListen }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 12) {
                MacBeanHardwareGlyph(
                    mode: live.status == .listening ? .recording : .wearing,
                    size: 36,
                    finish: MacBeanFinish(color: model.device.info?.deviceColor)
                )
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text("Live captions")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(MacBeanTheme.ink)
                        if live.status == .listening {
                            MacStatusPill(text: String(localized: "Live"), tint: MacBeanTheme.signal, pulsing: true)
                        }
                    }
                    Text("Closing this sheet stops live preview only — your bean keeps recording.")
                        .font(.caption)
                        .foregroundStyle(MacBeanTheme.inkSecondary)
                }
                Spacer()
                if let since = live.startedAt, live.status == .listening {
                    TimelineView(.periodic(from: since, by: 1)) { ctx in
                        Text(LibraryStore.clock(max(0, ctx.date.timeIntervalSince(since))))
                            .font(.callout.monospacedDigit().weight(.semibold))
                            .foregroundStyle(MacBeanTheme.signal)
                    }
                }
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(18)

            MacHairline()

            // Transcript stream
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        switch live.status {
                        case .idle, .stopping:
                            Text("Preparing live captions…")
                                .font(.callout)
                                .foregroundStyle(MacBeanTheme.inkTertiary)
                        case let .unavailable(msg):
                            MacPaperCard(tint: MacBeanTheme.ochre, padding: 14) {
                                Label(msg, systemImage: "exclamationmark.triangle.fill")
                                    .font(.callout)
                                    .foregroundStyle(MacBeanTheme.ink)
                            }
                        case .listening:
                            if live.transcriptLines.isEmpty && live.livePartial.isEmpty {
                                HStack(spacing: 8) {
                                    ProgressView().controlSize(.small).tint(MacBeanTheme.signal)
                                    Text("Listening for speech…")
                                        .font(.callout)
                                        .foregroundStyle(MacBeanTheme.inkTertiary)
                                }
                            } else {
                                ForEach(Array(live.transcriptLines.enumerated()), id: \.offset) { idx, line in
                                    Text(line)
                                        .font(MacBeanTheme.bodyLead)
                                        .foregroundStyle(MacBeanTheme.ink)
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .id(idx)
                                }
                                if !live.livePartial.isEmpty {
                                    Text(live.livePartial)
                                        .font(MacBeanTheme.bodyLead)
                                        .foregroundStyle(MacBeanTheme.inkSecondary)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .id("partial")
                                }
                            }
                        }

                        if !live.savedNotes.isEmpty {
                            MacHairline().padding(.vertical, 6)
                            MacSectionKicker(title: "Field notes", trailing: "\(live.savedNotes.count)")
                            ForEach(live.savedNotes) { n in
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text(LibraryStore.clock(n.offsetSeconds))
                                        .font(.caption.monospacedDigit().weight(.medium))
                                        .foregroundStyle(MacBeanTheme.accent)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Capsule().fill(MacBeanTheme.accent.opacity(0.10)))
                                    Text(n.text)
                                        .font(.callout)
                                        .foregroundStyle(MacBeanTheme.ink)
                                }
                            }
                        }
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: live.transcriptLines.count) { _, _ in
                    withAnimation { proxy.scrollTo("partial", anchor: .bottom) }
                }
                .onChange(of: live.livePartial) { _, _ in
                    proxy.scrollTo("partial", anchor: .bottom)
                }
            }

            MacHairline()

            // Field note composer
            HStack(spacing: 10) {
                TextField("Drop a timestamped field note…", text: $noteDraft)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { submitNote() }
                Button("Add note") { submitNote() }
                    .buttonStyle(.borderedProminent)
                    .disabled(noteDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(14)
            .background(MacBeanTheme.surface)
        }
        .frame(width: 540, height: 540)
        .background(MacBeanTheme.canvas)
        .tint(MacBeanTheme.accent)
        .task {
            await live.start(device: model.device, library: model.library)
        }
        .onDisappear {
            Task { await live.stop(device: model.device) }
        }
    }

    private func submitNote() {
        let text = noteDraft
        noteDraft = ""
        live.addNote(text: text, library: model.library)
    }
}
