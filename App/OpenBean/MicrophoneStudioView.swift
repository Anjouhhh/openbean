// SPDX-License-Identifier: Apache-2.0

import OpenBeanLibrary
import SwiftUI

/// Unified Apple-style Microphone Studio combining the system virtual microphone
/// (`OpenBean Microphone`), physical bean button mapping, and built-in voice typing history.
struct MicrophoneStudioView: View {
    let model: AppModel
    @State private var trusted = Typist.trusted
    @State private var confirmClear = false
    @State private var leftover: [Recording] = []
    @State private var confirmLeftover = false
    @State private var leftoverResult: String?
    private let trustTick = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()

    private var vm: VirtualMicController { model.virtualMic }
    private var device: DeviceController { model.device }
    private var dictation: Dictation { model.dictation }
    private var log: DictationLog { model.log }
    private var library: LibraryStore { model.library }

    var body: some View {
        @Bindable var settings = model.settings

        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                pageHeader
                virtualMicHeroCard(settings: settings)
                buttonBehaviorCard(settings: settings)
                voiceTypingSection(settings: settings)
            }
            .frame(maxWidth: 740, alignment: .leading)
            .padding(.horizontal, 36)
            .padding(.vertical, 26)
            .padding(.bottom, model.player.isActive ? 76 : 16)
            .frame(maxWidth: .infinity)
        }
        .background(MacBeanTheme.canvas)
        .scrollEdgeEffectStyle(.soft, for: .top)
        .navigationTitle("Microphone")
        .onAppear { vm.refreshDriverStatus() }
        .onReceive(trustTick) { _ in trusted = Typist.trusted }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Microphone Settings…") { model.openSettings(.voiceTyping(cleanUp: false)) }
                    Divider()
                    Button("Remove old dictation files from bean…") {
                        Task {
                            await library.refreshDeviceList()
                            leftover = library.leftoverDictationFiles
                            confirmLeftover = !leftover.isEmpty
                        }
                    }
                    .disabled(library.leftoverDictationFiles.isEmpty || !library.recorderIdle)
                    Button("Clear voice typing history…", role: .destructive) { confirmClear = true }
                        .disabled(log.entries.isEmpty)
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
                .help("More")
            }
        }
        .confirmationDialog(leftoverTitle, isPresented: $confirmLeftover) {
            Button("Delete from bean", role: .destructive) {
                let ids = leftover.map(\.id)
                Task {
                    let r = await library.deleteLeftoverDictation(ids)
                    leftoverResult = String(localized: "Deleted \(r.deleted), failed \(r.failed).")
                }
            }
        } message: {
            Text("These temporary files were never downloaded to this Mac. This cannot be undone.")
        }
        .alert("Voice typing files", isPresented: Binding(
            get: { leftoverResult != nil }, set: { if !$0 { leftoverResult = nil } }
        )) {
            Button("OK") { leftoverResult = nil }
        } message: {
            Text(leftoverResult ?? "")
        }
        .confirmationDialog("Clear all voice typing history?", isPresented: $confirmClear) {
            Button("Clear history", role: .destructive) { log.clear() }
        } message: {
            Text("This removes the text saved on this Mac. Anything you already typed stays where it is.")
        }
    }

    // MARK: - Header

    private var pageHeader: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Use your bean as a Mac microphone")
                .font(.callout)
                .foregroundStyle(MacBeanTheme.inkSecondary)
            Text("Microphone")
                .font(MacBeanTheme.pageTitle)
                .foregroundStyle(MacBeanTheme.ink)
                .accessibilityAddTraits(.isHeader)
        }
    }

    // MARK: - OpenBean Microphone Hero

    private func virtualMicHeroCard(settings: Settings) -> some View {
        let active = vm.phase == .live
        let ready = vm.driverStatus.isReady

        return MacPaperCard(tint: active ? MacBeanTheme.sage : nil, padding: 20) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .center, spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill((active ? MacBeanTheme.sage : MacBeanTheme.accent).opacity(active ? 0.16 : 0.10))
                            .frame(width: 48, height: 48)
                        Image(systemName: active ? "waveform.and.mic" : "mic.fill")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(active ? MacBeanTheme.sage : MacBeanTheme.accent)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text("OpenBean Microphone")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(MacBeanTheme.ink)
                            statusPill
                        }
                        Text("Works with Doubao, WeType, Zoom, and every voice app on your Mac.")
                            .font(.caption)
                            .foregroundStyle(MacBeanTheme.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 8)

                    primaryMicButton(ready: ready, active: active)
                }

                // Live spectrum meter
                if active {
                    StudioSpectrumBar(level: vm.level, tint: MacBeanTheme.sage)
                        .frame(height: 28)
                        .padding(.vertical, 4)
                }

                if let err = vm.lastError, !err.isEmpty {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(MacBeanTheme.signal)
                        .fixedSize(horizontal: false, vertical: true)
                }

                MacHairline()

                HStack(spacing: 24) {
                    Toggle("Auto-start when an app uses the mic", isOn: Bindable(settings).virtualMicAutoStart)
                        .font(.callout)
                        .tint(MacBeanTheme.accent)

                    Spacer(minLength: 16)

                    HStack(spacing: 8) {
                        Text("Gain")
                            .font(.caption)
                            .foregroundStyle(MacBeanTheme.inkSecondary)
                        Slider(value: Bindable(settings).virtualMicGain, in: 1.0...3.0, step: 0.1)
                            .frame(width: 110)
                            .tint(MacBeanTheme.accent)
                        Text(String(format: "%.1f×", settings.virtualMicGain))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(MacBeanTheme.inkSecondary)
                            .frame(width: 30, alignment: .trailing)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var statusPill: some View {
        if vm.phase == .live {
            MacStatusPill(
                text: vm.clientListening ? String(localized: "In use") : String(localized: "Live"),
                tint: MacBeanTheme.sage,
                pulsing: true
            )
        } else {
            switch vm.driverStatus {
            case .ready:
                MacStatusPill(
                    text: vm.clientListening ? String(localized: "App waiting") : String(localized: "Ready"),
                    tint: MacBeanTheme.sage
                )
            case .notInstalled:
                MacStatusPill(text: String(localized: "Not installed"), tint: MacBeanTheme.inkTertiary)
            case .needsUpdate:
                MacStatusPill(text: String(localized: "Update ready"), tint: MacBeanTheme.ochre)
            case .installedPendingReload:
                MacStatusPill(text: String(localized: "Reloading…"), tint: MacBeanTheme.ochre)
            case .bundleMissing:
                MacStatusPill(text: String(localized: "Unavailable"), tint: MacBeanTheme.signal)
            }
        }
    }

    @ViewBuilder
    private func primaryMicButton(ready: Bool, active: Bool) -> some View {
        if vm.installing {
            ProgressView().controlSize(.small)
        } else if !ready {
            switch vm.driverStatus {
            case .notInstalled:
                Button("Install…") { Task { await vm.installDriver() } }
                    .buttonStyle(.borderedProminent)
                    .tint(MacBeanTheme.accent)
            case .needsUpdate:
                Button("Update…") { Task { await vm.installDriver() } }
                    .buttonStyle(.borderedProminent)
                    .tint(MacBeanTheme.ochre)
            case .installedPendingReload:
                Button("Reload…") { Task { await vm.installDriver() } }
                    .buttonStyle(.bordered)
            case .bundleMissing, .ready:
                EmptyView()
            }
        } else {
            Button {
                Task { await vm.toggle() }
            } label: {
                Label(
                    active ? "Stop" : (vm.phase == .starting ? "Starting…" : "Start"),
                    systemImage: active ? "stop.fill" : "mic.fill"
                )
            }
            .buttonStyle(.borderedProminent)
            .tint(active ? MacBeanTheme.signal : MacBeanTheme.accent)
            .disabled((!device.isReady && !active) || vm.phase == .starting || vm.phase == .stopping)
        }
    }

    // MARK: - Physical Bean Button Mode

    private func buttonBehaviorCard(settings: Settings) -> some View {
        MacPaperCard(padding: 18) {
            VStack(alignment: .leading, spacing: 14) {
                MacSectionKicker(title: "When you press the bean button")

                Picker("Button action", selection: Bindable(settings).beanButtonAction) {
                    ForEach(BeanButtonAction.allCases) { action in
                        Text(action.label).tag(action)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                Text(settings.beanButtonAction.detail)
                    .font(.caption)
                    .foregroundStyle(MacBeanTheme.inkSecondary)

                if settings.beanButtonAction == .macShortcut {
                    MacHairline()
                    HStack(spacing: 12) {
                        Text("Shortcut to press")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(MacBeanTheme.ink)
                        Spacer()
                        Picker("Shortcut", selection: Bindable(settings).externalVoiceShortcut) {
                            ForEach(ExternalVoiceShortcut.allCases) { sc in
                                Text(verbatim: sc.label).tag(sc)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 170)
                    }
                    if !trusted {
                        HStack(spacing: 8) {
                            Circle().fill(MacBeanTheme.ochre).frame(width: 7, height: 7)
                            Text("Accessibility permission is required to press shortcuts.")
                                .font(.caption)
                                .foregroundStyle(MacBeanTheme.inkSecondary)
                            Spacer()
                            Button("Grant Access") {
                                Typist.requestTrust()
                                Typist.openAccessibilitySettings()
                            }
                            .buttonStyle(.link)
                            .font(.caption)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Built-In Voice Typing & History

    private func voiceTypingSection(settings: Settings) -> some View {
        var mondayCal = Calendar.current
        mondayCal.firstWeekday = 2
        let week = log.entries(in: mondayCal.dateInterval(of: .weekOfYear, for: Date()))
        let weekChars = week.reduce(0) { $0 + $1.characters }
        let dictating = dictation.phase == .listening || dictation.phase == .starting

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                MacSectionKicker(
                    title: "Voice typing",
                    trailing: log.entries.isEmpty ? nil : String(localized: "This week · \(week.count) · \(weekChars) chars")
                )
            }
            .padding(.horizontal, 4)

            MacPaperCard(padding: 0) {
                VStack(spacing: 0) {
                    // Quick control header inside card
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Built-in offline dictation")
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(MacBeanTheme.ink)
                            Text("Press \(settings.hotkeyLabel) anywhere to dictate directly into your active app.")
                                .font(.caption)
                                .foregroundStyle(MacBeanTheme.inkSecondary)
                        }
                        Spacer()
                        Button {
                            Task { await dictation.toggle() }
                        } label: {
                            Label(dictating ? "Stop" : "Dictate", systemImage: dictating ? "stop.fill" : "waveform")
                        }
                        .buttonStyle(.bordered)
                        .tint(dictating ? MacBeanTheme.signal : MacBeanTheme.accent)
                        .controlSize(.small)
                        .disabled(!device.isReady && !dictating)
                    }
                    .padding(16)

                    if !settings.keepHistory {
                        MacHairline()
                        HStack {
                            Label("History is paused. New dictations aren’t saved here.", systemImage: "info.circle")
                                .font(.caption)
                                .foregroundStyle(MacBeanTheme.inkSecondary)
                            Spacer()
                            Button("Turn on in Settings…") { model.openSettings(.voiceTyping(cleanUp: false)) }
                                .buttonStyle(.link)
                                .font(.caption)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                    }

                    if log.entries.isEmpty {
                        MacHairline()
                        VStack(spacing: 6) {
                            Text("No dictations yet")
                                .font(.callout.weight(.medium))
                                .foregroundStyle(MacBeanTheme.inkSecondary)
                            Text("Press your bean button or \(settings.hotkeyLabel) and start speaking.")
                                .font(.caption)
                                .foregroundStyle(MacBeanTheme.inkTertiary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 28)
                    } else {
                        ForEach(Array(log.entries.prefix(40).enumerated()), id: \.element.id) { idx, entry in
                            MacHairline(leading: 16)
                            dictationHistoryRow(entry)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 11)
                                .contextMenu {
                                    Button("Copy") { copy(entry.text) }
                                    Divider()
                                    Button("Delete", role: .destructive) { log.delete(entry.id) }
                                }
                        }
                    }
                }
            }
        }
    }

    private func dictationHistoryRow(_ entry: DictationEntry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(RelativeDate.name(entry.date))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(MacBeanTheme.inkTertiary)
                if let app = entry.app {
                    Text("→ \(app)")
                        .font(.caption)
                        .foregroundStyle(MacBeanTheme.accent)
                }
                if entry.viaClipboard {
                    Image(systemName: "doc.on.clipboard")
                        .font(.caption2)
                        .foregroundStyle(MacBeanTheme.inkTertiary)
                        .help("Copied to clipboard")
                }
                Spacer()
                Text("\(entry.characters) chars · \(LibraryStore.clock(entry.duration))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(MacBeanTheme.inkTertiary)
            }
            Text(entry.text)
                .font(.callout)
                .foregroundStyle(MacBeanTheme.ink)
                .lineLimit(3)
                .textSelection(.enabled)
        }
    }

    private var leftoverTitle: String {
        let total = leftover.reduce(0) { $0 + $1.duration }
        return String(localized: "Delete \(leftover.count) voice typing files (\(LibraryStore.clock(total))) from your bean?")
    }

    private func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }
}

/// Calm 24-bar real-time level visualizer for OpenBean Microphone.
private struct StudioSpectrumBar: View {
    let level: Float
    let tint: Color

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 24)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 4) {
                ForEach(0..<24, id: \.self) { i in
                    let norm = Double(i) / 23.0 * 2.0 - 1.0
                    let envelope = 0.25 + 0.75 * (1.0 - norm * norm * 0.75)
                    let motion = 0.65 + 0.35 * sin(t * 7.5 + Double(i) * 0.72)
                    let amp = max(0.08, Double(min(1, level * 1.4)) * envelope * motion)
                    Capsule()
                        .fill(tint.opacity(0.35 + 0.65 * amp))
                        .frame(maxWidth: .infinity)
                        .frame(height: 4 + 22 * amp)
                }
            }
        }
    }
}
