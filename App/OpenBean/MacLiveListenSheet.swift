// SPDX-License-Identifier: Apache-2.0

import OpenBeanLibrary
import SwiftUI

/// Dedicated **Record** workspace in the left sidebar (under Memories):
/// - Idle: quiet single-CTA control card to start recording directly on your bean.
/// - Recording: live monospaced timer, stop control, on-demand offline SenseVoice live captions,
///   and timestamped field notes — all inline on the canvas without modal popups.
struct RecordStudioView: View {
    let model: AppModel
    @State private var noteDraft = ""

    private var device: DeviceController { model.device }
    private var library: LibraryStore { model.library }
    private var live: LiveListenController { model.liveListen }
    private var isRecording: Bool { model.isUserRecording }
    private var finish: MacBeanFinish { MacBeanFinish(color: device.info?.deviceColor) }
    private var activeFileId: UInt32? {
        if let fid = device.activeRecordingFileId, fid > 0 { return fid }
        if let fid = live.activeFileId, fid > 0 { return fid }
        return nil
    }

    var body: some View {
        MacQuietScrollView {
            VStack(alignment: .leading, spacing: 20) {
                pageHeader
                recordingControlCard

                if isRecording {
                    liveCaptionsCard
                    fieldNotesCard
                }
            }
            .frame(maxWidth: 740, alignment: .leading)
            .padding(.horizontal, 36)
            .padding(.vertical, 26)
            .padding(.bottom, GlobalMiniPlayerBar.isVisible(for: model) ? 76 : 20)
            .frame(maxWidth: .infinity)
        }
        .background(MacBeanTheme.canvas)
        .navigationTitle("Record")
        .onChange(of: isRecording) { _, recording in
            if !recording && (live.status == .listening || live.status == .loading) {
                Task { await live.stop(device: device, relink: false) }
            }
        }
    }

    // MARK: - Header

    private var pageHeader: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Capture directly on your bean")
                .font(.callout)
                .foregroundStyle(MacBeanTheme.inkSecondary)
            Text("Record")
                .font(MacBeanTheme.pageTitle)
                .foregroundStyle(MacBeanTheme.ink)
                .accessibilityAddTraits(.isHeader)
        }
    }

    // MARK: - Card 1: Recording Control

    private var recordingControlCard: some View {
        MacPaperCard(padding: 20) {
            HStack(alignment: .center, spacing: 18) {
                MacBeanHardwareGlyph(
                    mode: isRecording ? .recording : MacBeanHardwareGlyph.mode(
                        device: device,
                        library: library,
                        dictation: model.dictation,
                        virtualMic: model.virtualMic
                    ),
                    size: 64,
                    finish: finish
                )

                VStack(alignment: .leading, spacing: 5) {
                    if isRecording {
                        MacStatusPill(text: String(localized: "Recording"), tint: MacBeanTheme.signal, pulsing: true)
                        if let since = device.recordingStartedAt {
                            TimelineView(.periodic(from: since, by: 1)) { ctx in
                                Text(LibraryStore.clock(max(0, ctx.date.timeIntervalSince(since))))
                                    .font(.system(size: 28, weight: .bold).monospacedDigit())
                                    .foregroundStyle(MacBeanTheme.ink)
                            }
                        } else {
                            Text(verbatim: "0:00")
                                .font(.system(size: 28, weight: .bold).monospacedDigit())
                                .foregroundStyle(MacBeanTheme.ink)
                        }
                        Text("Recording safely on your bean.")
                            .font(.caption)
                            .foregroundStyle(MacBeanTheme.inkSecondary)
                    } else {
                        MacStatusPill(text: idleStatusLabel, tint: idleStatusTint)
                        Text(device.isReady ? "Ready to record" : "Connect your bean to record")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(MacBeanTheme.ink)
                        Text("Press the button on your bean, or start here.")
                            .font(.caption)
                            .foregroundStyle(MacBeanTheme.inkSecondary)
                    }
                }

                Spacer(minLength: 8)

                if isRecording {
                    Button {
                        Task {
                            if live.status == .listening || live.status == .loading {
                                await live.stop(device: device, relink: false)
                            }
                            await device.stopRecording()
                            await device.refreshInfo()
                        }
                    } label: {
                        Label("Stop recording", systemImage: "stop.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(MacBeanTheme.signal)
                    .controlSize(.large)
                    .disabled(!device.isReady)
                    .macPointerCursor()
                } else {
                    Button {
                        Task {
                            if model.isVirtualMicStreamingOnly {
                                await model.virtualMic.stop()
                            }
                            model.virtualMic.ignoreNextButtonStart = true
                            model.dictation.ignoreNextStart = true
                            await device.startRecording()
                            await device.refreshInfo()
                        }
                    } label: {
                        Label("Start recording", systemImage: "record.circle")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(MacBeanTheme.signal)
                    .controlSize(.large)
                    .disabled(!device.isReady)
                    .macPointerCursor()
                }
            }
        }
    }

    private var idleStatusLabel: String {
        if device.bindingRequired { return String(localized: "Binding needed") }
        switch device.state {
        case .ready:
            return device.isInCase == true ? String(localized: "In case") : String(localized: "Ready")
        case .connecting: return String(localized: "Connecting…")
        case .idle, .searching: return String(localized: "Searching…")
        case .failed: return String(localized: "Disconnected")
        }
    }

    private var idleStatusTint: Color {
        if device.bindingRequired { return MacBeanTheme.ochre }
        switch device.state {
        case .ready: return device.isInCase == true ? MacBeanTheme.slate : MacBeanTheme.sage
        case .connecting, .idle, .searching: return MacBeanTheme.ochre
        case .failed: return MacBeanTheme.inkTertiary
        }
    }

    // MARK: - Card 2: On-Demand Offline Live Captions

    private var liveCaptionsCard: some View {
        MacPaperCard(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Live captions")
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(MacBeanTheme.ink)
                        Text("On-device streaming captions · Does not interrupt recording.")
                            .font(.caption)
                            .foregroundStyle(MacBeanTheme.inkSecondary)
                    }
                    Spacer(minLength: 8)
                    liveCaptionsToggle
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)

                if live.status != .idle {
                    MacHairline()
                    liveCaptionsBody
                        .padding(18)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    @ViewBuilder
    private var liveCaptionsToggle: some View {
        switch live.status {
        case .idle, .unavailable:
            Button("Turn on") {
                Task { await live.start(device: device, library: library) }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!device.isReady)
            .macPointerCursor()
        case .listening:
            Button("Turn off") {
                Task { await live.stop(device: device, relink: true) }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .macPointerCursor()
        case .loading, .stopping:
            ProgressView()
                .controlSize(.small)
                .padding(.horizontal, 12)
        }
    }

    @ViewBuilder
    private var liveCaptionsBody: some View {
        switch live.status {
        case .idle:
            EmptyView()
        case .loading:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Loading on-device speech model…")
                    .font(.callout)
                    .foregroundStyle(MacBeanTheme.inkSecondary)
            }
        case .stopping:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Stopping live preview…")
                    .font(.callout)
                    .foregroundStyle(MacBeanTheme.inkSecondary)
            }
        case let .unavailable(msg):
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(MacBeanTheme.ochre)
                Text(msg)
                    .font(.callout)
                    .foregroundStyle(MacBeanTheme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button("Open Settings…") {
                    model.openSettings(.heart)
                }
                .buttonStyle(.link)
                .font(.caption)
                .macPointerCursor()
            }
        case .listening:
            VStack(alignment: .leading, spacing: 10) {
                if live.transcriptLines.isEmpty && live.livePartial.isEmpty {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(live.hasAudioActivity ? MacBeanTheme.sage : MacBeanTheme.inkTertiary)
                            .frame(width: 7, height: 7)
                        Text("Listening on this Mac… Sentences appear as you speak.")
                            .font(.callout)
                            .foregroundStyle(MacBeanTheme.inkSecondary)
                    }
                } else {
                    ForEach(Array(live.transcriptLines.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(MacBeanTheme.bodyLead)
                            .foregroundStyle(MacBeanTheme.ink)
                            .lineSpacing(4)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if !live.livePartial.isEmpty {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(live.livePartial)
                                .font(MacBeanTheme.bodyLead)
                                .foregroundStyle(MacBeanTheme.inkSecondary)
                                .lineSpacing(4)
                            Circle()
                                .fill(MacBeanTheme.accent)
                                .frame(width: 6, height: 6)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(live.hasAudioActivity ? MacBeanTheme.sage : MacBeanTheme.inkTertiary)
                                .frame(width: 6, height: 6)
                            Text("Listening…")
                                .font(.caption)
                                .foregroundStyle(MacBeanTheme.inkTertiary)
                        }
                        .padding(.top, 2)
                    }
                }
            }
        }
    }

    // MARK: - Card 3: Timestamped Field Notes

    private var fieldNotesCard: some View {
        let notes: [FieldNote] = {
            if let fid = activeFileId { return library.fieldNotes(fid) }
            return live.savedNotes
        }()
        let canSubmit = !noteDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        return VStack(alignment: .leading, spacing: 6) {
            MacSectionKicker(title: "Notes", trailing: notes.isEmpty ? nil : "\(notes.count)")
                .padding(.horizontal, 4)
            MacPaperCard(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(notes.enumerated()), id: \.element.id) { idx, note in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(LibraryStore.clock(note.offsetSeconds))
                                .font(.caption2.monospacedDigit().weight(.medium))
                                .foregroundStyle(MacBeanTheme.accent)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(MacBeanTheme.accent.opacity(0.10)))
                            Text(note.text)
                                .font(.callout)
                                .foregroundStyle(MacBeanTheme.ink)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        if idx < notes.count - 1 {
                            MacHairline(leading: 14, trailing: 14)
                        }
                    }

                    if !notes.isEmpty {
                        MacHairline(leading: 14, trailing: 14)
                    }

                    HStack(spacing: 8) {
                        TextField("Add a timestamped note…", text: $noteDraft)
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
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(MacBeanTheme.well)
                    )
                    .padding(12)
                }
            }
        }
    }

    private func submitNote() {
        let trimmed = noteDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        noteDraft = ""
        let offset = max(0, Date().timeIntervalSince(device.recordingStartedAt ?? Date()))
        if let fid = activeFileId {
            library.addFieldNote(fid, offset: offset, text: trimmed)
        } else {
            live.addNote(text: trimmed, library: library)
        }
    }
}

/// Live Captions & Field Notes modal sheet (kept for any legacy/direct sheet callers).
struct MacLiveListenSheet: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var noteDraft = ""

    private var live: LiveListenController { model.liveListen }

    var body: some View {
        VStack(spacing: 0) {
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

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        switch live.status {
                        case .idle, .stopping:
                            Text("Preparing live captions…")
                                .font(.callout)
                                .foregroundStyle(MacBeanTheme.inkTertiary)
                        case .loading:
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text("Loading on-device speech model…")
                                    .font(.callout)
                                    .foregroundStyle(MacBeanTheme.inkSecondary)
                            }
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
