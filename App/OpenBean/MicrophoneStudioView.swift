// SPDX-License-Identifier: Apache-2.0

import OpenBeanLibrary
import SwiftUI

/// Unified Apple-style Microphone Studio combining the system virtual microphone
/// (`OpenBean Microphone`) and physical bean button mapping.
struct MicrophoneStudioView: View {
    let model: AppModel
    @State private var confirmUninstall = false
    // Legacy built-in voice typing state disabled.
    // @State private var confirmClear = false
    // @State private var leftover: [Recording] = []
    // @State private var confirmLeftover = false
    // @State private var leftoverResult: String?

    private var vm: VirtualMicController { model.virtualMic }
    // private var dictation: Dictation { model.dictation }
    // private var log: DictationLog { model.log }
    // private var library: LibraryStore { model.library }

    var body: some View {
        @Bindable var settings = model.settings

        MacQuietScrollView {
            VStack(alignment: .leading, spacing: 20) {
                pageHeader
                virtualMicHeroCard(settings: settings)
                howToUseCard
                // Legacy built-in voice typing section disabled.
                // voiceTypingSection(settings: settings)
            }
            .frame(maxWidth: 740, alignment: .leading)
            .padding(.horizontal, 36)
            .padding(.vertical, 26)
            .padding(.bottom, GlobalMiniPlayerBar.isVisible(for: model) ? 76 : 20)
            .frame(maxWidth: .infinity)
        }
        .background(MacBeanTheme.canvas)
        .navigationTitle("Microphone")
        .onAppear { vm.refreshDriverStatus() }
        .confirmationDialog("Uninstall OpenBean Microphone driver?", isPresented: $confirmUninstall) {
            Button("Uninstall", role: .destructive) {
                Task { await vm.uninstallDriver() }
            }
        } message: {
            Text("Removes the virtual microphone from System Settings → Sound → Input. You can reinstall it anytime.")
        }
        // .confirmationDialog(leftoverTitle, isPresented: $confirmLeftover) {
        //     Button("Delete from bean", role: .destructive) {
        //         let ids = leftover.map(\.id)
        //         Task {
        //             let r = await library.deleteLeftoverDictation(ids)
        //             leftoverResult = String(localized: "Deleted \(r.deleted), failed \(r.failed).")
        //         }
        //     }
        // } message: {
        //     Text("These temporary files were never downloaded to this Mac. This cannot be undone.")
        // }
        // .alert("Voice typing files", isPresented: Binding(
        //     get: { leftoverResult != nil }, set: { if !$0 { leftoverResult = nil } }
        // )) {
        //     Button("OK") { leftoverResult = nil }
        // } message: {
        //     Text(leftoverResult ?? "")
        // }
        // .confirmationDialog("Clear all voice typing history?", isPresented: $confirmClear) {
        //     Button("Clear history", role: .destructive) { log.clear() }
        // } message: {
        //     Text("This removes the text saved on this Mac. Anything you already typed stays where it is.")
        // }
    }

    // MARK: - Header

    private var pageHeader: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Use your bean as a Mac microphone")
                    .font(.callout)
                    .foregroundStyle(MacBeanTheme.inkSecondary)
                Text("Microphone")
                    .font(MacBeanTheme.pageTitle)
                    .foregroundStyle(MacBeanTheme.ink)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer()
            Menu {
                Button("Open Sound Settings…") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
                Button("Microphone Settings…") { model.openSettings(.voiceTyping(cleanUp: false)) }
                Divider()
                Button("Uninstall Driver…", role: .destructive) { confirmUninstall = true }
                    .disabled(vm.driverStatus == .notInstalled || vm.installing)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.caption.weight(.semibold))
                    .frame(width: 14, height: 14)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .menuIndicator(.hidden)
            .fixedSize()
            .macPointerCursor()
            .help("More")
        }
    }

    // MARK: - OpenBean Microphone Hero

    private func virtualMicHeroCard(settings: Settings) -> some View {
        let ready = vm.driverStatus.isReady

        return MacPaperCard(padding: 20) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .center, spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(MacBeanTheme.accent.opacity(0.10))
                            .frame(width: 48, height: 48)
                        Image(systemName: "mic.fill")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(MacBeanTheme.accent)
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

                    primaryMicButton(ready: ready)
                }

                if let err = vm.lastError, !err.isEmpty {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(MacBeanTheme.signal)
                        .fixedSize(horizontal: false, vertical: true)
                }

                MacHairline()

                HStack(spacing: 12) {
                    Text("Microphone gain")
                        .font(.callout)
                        .foregroundStyle(MacBeanTheme.ink)
                    Spacer()
                    Slider(value: Bindable(settings).virtualMicGain, in: 1.0...3.0, step: 0.1)
                        .frame(width: 150)
                        .tint(MacBeanTheme.accent)
                    Text(String(format: "%.1f×", settings.virtualMicGain))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(MacBeanTheme.inkSecondary)
                        .frame(width: 34, alignment: .trailing)
                }
            }
        }
    }

    @ViewBuilder
    private var statusPill: some View {
        switch vm.driverStatus {
        case .ready:
            MacStatusPill(text: String(localized: "Ready"), tint: MacBeanTheme.sage)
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

    @ViewBuilder
    private func primaryMicButton(ready: Bool) -> some View {
        if vm.installing {
            ProgressView().controlSize(.small)
        } else if !ready {
            switch vm.driverStatus {
            case .notInstalled:
                Button("Install…") { Task { await vm.installDriver() } }
                    .buttonStyle(.borderedProminent)
                    .tint(MacBeanTheme.accent)
                    .macPointerCursor()
            case .needsUpdate:
                Button("Update…") { Task { await vm.installDriver() } }
                    .buttonStyle(.borderedProminent)
                    .tint(MacBeanTheme.ochre)
                    .macPointerCursor()
            case .installedPendingReload:
                Button("Reload…") { Task { await vm.installDriver() } }
                    .buttonStyle(.bordered)
                    .macPointerCursor()
            case .bundleMissing, .ready:
                EmptyView()
            }
        } else {
            EmptyView()
        }
    }

    // MARK: - How To Use

    private var howToUseCard: some View {
        MacPaperCard(padding: 18) {
            VStack(alignment: .leading, spacing: 10) {
                MacSectionKicker(title: "How to use")

                Text("Keep your bean connected to your Mac, then select **OpenBean Microphone** in System Settings → Sound → Input or inside Doubao, WeType, Zoom, or any voice app. Your bean streams automatically whenever an app listens.")
                    .font(.callout)
                    .foregroundStyle(MacBeanTheme.inkSecondary)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Built-In Voice Typing & History (Disabled)
    /*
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
    */
}
