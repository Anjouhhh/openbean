// SPDX-License-Identifier: Apache-2.0

import OpenBeanLibrary
import SwiftUI

/// Lightweight Scheme 2 × Things 3 quick-control popover shown on left-click of the menu bar icon.
struct MenuBarPopoverView: View {
    let model: AppModel
    let close: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    private var device: DeviceController { model.device }
    private var library: LibraryStore { model.library }
    private var dictation: Dictation { model.dictation }
    private var settings: Settings { model.settings }
    private var finish: MacBeanFinish { MacBeanFinish(color: device.info?.deviceColor) }
    private var glyphMode: MacBeanHardwareGlyph.Mode {
        MacBeanHardwareGlyph.mode(device: device, library: library, dictation: dictation)
    }
    private var isRecording: Bool { device.isRecording || device.info?.recording == true }
    private var isDictating: Bool { dictation.phase == .listening || dictation.phase == .starting }
    private var pendingCount: Int {
        library.recordings.filter { $0.onDevice && !$0.downloaded && !$0.isDictation }.count
    }

    private var cardFill: Color {
        MacBeanTheme.surface.opacity(colorScheme == .dark ? 0.45 : 0.68)
    }

    private var cardStroke: Color {
        MacBeanTheme.hairline.opacity(colorScheme == .dark ? 0.65 : 0.75)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerSection
            if device.bindingRequired {
                bindingNotice
            }
            quickActionsGrid
            if shouldShowSyncStrip {
                syncStrip
            }
            todaySnapshotRow
            MacHairline()
            footerBar
        }
        .padding(14)
        .frame(width: 312)
        .tint(MacBeanTheme.accent)
    }

    // MARK: - Header

    private var headerSection: some View {
        Button {
            close()
            model.nav.section = .recorder
            model.openMain?()
        } label: {
            HStack(spacing: 12) {
                MacBeanHardwareGlyph(mode: glyphMode, size: 46, finish: finish)

                VStack(alignment: .leading, spacing: 4) {
                    Text(device.deviceName)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(MacBeanTheme.ink)
                        .lineLimit(1)

                    MacStatusPill(text: statusLabel, tint: statusTint, pulsing: isRecording || isDictating)

                    HStack(spacing: 10) {
                        if let b = device.battery {
                            Label("\(b)%", systemImage: device.info?.micCharging == true ? "battery.100percent.bolt" : batterySymbol(b))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(b <= 20 ? MacBeanTheme.signal : MacBeanTheme.inkSecondary)
                        }
                        if let cb = device.caseBattery ?? device.info?.caseBattery {
                            Label("\(cb)%", systemImage: device.info?.caseCharging == true ? "bolt.fill" : "shippingbox")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(MacBeanTheme.inkTertiary)
                        }
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(MacBeanTheme.inkTertiary)
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(cardFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(cardStroke, lineWidth: 0.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var bindingNotice: some View {
        Button {
            close()
            model.nav.section = .recorder
            model.openMain?()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "key.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(MacBeanTheme.ochre)
                Text("Binding key required to sync")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(MacBeanTheme.ink)
                Spacer()
                Text("Set up")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(MacBeanTheme.ochre)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(MacBeanTheme.ochre.opacity(0.12))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(MacBeanTheme.ochre.opacity(0.32), lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Quick Actions

    private var quickActionsGrid: some View {
        HStack(spacing: 8) {
            // Record / Stop button (Vermilion when recording)
            Button {
                Task {
                    if isRecording {
                        await device.stopRecording()
                        await device.refreshInfo()
                    } else {
                        dictation.ignoreNextStart = true
                        await device.startRecording()
                        await device.refreshInfo()
                    }
                }
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Image(systemName: isRecording ? "stop.fill" : "record.circle")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(isRecording ? .white : MacBeanTheme.signal)
                        Spacer()
                        if isRecording, let since = device.recordingStartedAt {
                            TimelineView(.periodic(from: since, by: 1)) { ctx in
                                Text(LibraryStore.clock(max(0, ctx.date.timeIntervalSince(since))))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.white.opacity(0.85))
                            }
                        }
                    }
                    Text(isRecording ? "Stop recording" : "Record")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(isRecording ? .white : MacBeanTheme.ink)
                        .lineLimit(1)
                }
                .padding(11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(isRecording ? MacBeanTheme.signal : cardFill)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(isRecording ? MacBeanTheme.signal : cardStroke, lineWidth: 0.5)
                )
            }
            .buttonStyle(.plain)
            .disabled(!device.isReady)
            .opacity(device.isReady ? 1 : 0.5)

            // Voice Typing button (Cobalt Blue when active)
            Button {
                close()
                Task { await dictation.toggle() }
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Image(systemName: isDictating ? "stop.circle.fill" : "mic.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(isDictating ? .white : MacBeanTheme.accent)
                        Spacer()
                        if !settings.hotkeyLabel.isEmpty {
                            Text(verbatim: settings.hotkeyLabel)
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(isDictating ? .white.opacity(0.85) : MacBeanTheme.inkTertiary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .fill(isDictating ? Color.white.opacity(0.18) : MacBeanTheme.well)
                                )
                        }
                    }
                    Text(isDictating ? "Stop typing" : "Voice typing")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(isDictating ? .white : MacBeanTheme.ink)
                        .lineLimit(1)
                }
                .padding(11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(isDictating ? MacBeanTheme.accent : cardFill)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(isDictating ? MacBeanTheme.accent : cardStroke, lineWidth: 0.5)
                )
            }
            .buttonStyle(.plain)
            .disabled(!device.isReady && !isDictating)
            .opacity(device.isReady || isDictating ? 1 : 0.5)
        }
    }

    // MARK: - Sync Strip

    private var shouldShowSyncStrip: Bool {
        if library.sync != .idle { return true }
        return pendingCount > 0
    }

    @ViewBuilder
    private var syncStrip: some View {
        HStack(spacing: 10) {
            switch library.sync {
            case let .downloading(_, done, total, f, _):
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Syncing \(done + 1) of \(total)")
                            .font(.caption.weight(.medium).monospacedDigit())
                            .foregroundStyle(MacBeanTheme.ink)
                        Spacer()
                        if let left = library.syncSecondsLeft {
                            Text(SyncStatus.phrase(left))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(MacBeanTheme.inkSecondary)
                        }
                    }
                    ProgressView(value: f)
                        .tint(MacBeanTheme.accent)
                        .controlSize(.small)
                }
            case .listing:
                ProgressView().controlSize(.small)
                Text("Checking the recorder…")
                    .font(.caption)
                    .foregroundStyle(MacBeanTheme.inkSecondary)
                Spacer()
            case let .wifi(msg):
                Image(systemName: "wifi").foregroundStyle(MacBeanTheme.accent)
                Text(msg).font(.caption).foregroundStyle(MacBeanTheme.inkSecondary).lineLimit(1)
                Spacer()
            case .paused:
                Image(systemName: "pause.circle").foregroundStyle(MacBeanTheme.ochre)
                Text("Sync paused for dictation").font(.caption).foregroundStyle(MacBeanTheme.inkSecondary)
                Spacer()
            case let .failed(e):
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(MacBeanTheme.signal)
                Text(e).font(.caption).foregroundStyle(MacBeanTheme.signal).lineLimit(1)
                Spacer()
                Button("Retry") { Task { await library.syncAll() } }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.plain)
                    .foregroundStyle(MacBeanTheme.accent)
            case .idle:
                Image(systemName: "arrow.down.circle.fill").foregroundStyle(MacBeanTheme.accent)
                Text("\(pendingCount) new recordings ready")
                    .font(.caption.weight(.medium).monospacedDigit())
                    .foregroundStyle(MacBeanTheme.ink)
                Spacer()
                Button("Sync") { Task { await library.syncAll() } }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(!device.isReady || device.activity != .idle)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(cardFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(cardStroke, lineWidth: 0.5)
        )
    }

    // MARK: - Today Snapshot

    private var todaySnapshotRow: some View {
        let boundary = DayBoundary(startHour: settings.dayStartHour)
        let today = boundary.day(of: Date())
        let digest = DayDigest(day: today, boundary: boundary, library: library, log: model.log)
        let todos = TodayTodos.items(digest, library: library)
        let openTodos = todos.filter { !library.notes.isDone($0.recording.id, $0.text) }.count

        return Button {
            close()
            model.nav.goHome(settings.mode)
            model.openMain?()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "sun.max.fill")
                    .font(.callout)
                    .foregroundStyle(MacBeanTheme.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Today")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(MacBeanTheme.ink)
                    Text("\(digest.recordings.count) recordings · \(openTodos) open to-dos")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(MacBeanTheme.inkSecondary)
                }
                Spacer()
                if model.uploads.pendingCount > 0 {
                    Label("\(model.uploads.pendingCount)", systemImage: "icloud.and.arrow.up")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(MacBeanTheme.teal)
                }
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(MacBeanTheme.inkTertiary)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(cardFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(cardStroke, lineWidth: 0.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Footer

    private var footerBar: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    close()
                    model.nav.goHome(settings.mode)
                    model.openMain?()
                } label: {
                    Text("Open OpenBean")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.regular)

                Button {
                    close()
                    model.nav.open(.general(.top))
                    model.openMain?()
                } label: {
                    Image(systemName: "gearshape")
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.glass)
                .help("Settings (⌘,)")

                Button {
                    NSApp.terminate(nil)
                } label: {
                    Image(systemName: "power")
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.glass)
                .help("Quit OpenBean (⌘Q)")
            }
        }
    }

    // MARK: - Helpers

    private var statusLabel: String {
        if device.bindingRequired { return String(localized: "Binding needed") }
        if isRecording { return String(localized: "Recording") }
        if isDictating { return String(localized: "Voice typing") }
        switch device.state {
        case .ready:
            if device.activity == .syncing { return String(localized: "Syncing") }
            if device.isInCase == true { return String(localized: "In case") }
            return String(localized: "Ready")
        case .connecting: return String(localized: "Connecting…")
        case .idle, .searching: return String(localized: "Searching…")
        case .failed: return String(localized: "Disconnected")
        }
    }

    private var statusTint: Color {
        if device.bindingRequired { return MacBeanTheme.ochre }
        if isRecording { return MacBeanTheme.signal }
        if isDictating { return MacBeanTheme.accent }
        switch device.state {
        case .ready:
            if device.activity == .syncing { return MacBeanTheme.accent }
            if device.isInCase == true { return MacBeanTheme.slate }
            return MacBeanTheme.sage
        case .connecting, .idle, .searching: return MacBeanTheme.ochre
        case .failed: return MacBeanTheme.inkTertiary
        }
    }

    private func batterySymbol(_ pct: Int) -> String {
        if pct >= 75 { return "battery.100percent" }
        if pct >= 50 { return "battery.75percent" }
        if pct >= 25 { return "battery.50percent" }
        return "battery.25percent"
    }
}
