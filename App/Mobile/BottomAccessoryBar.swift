// SPDX-License-Identifier: Apache-2.0

import OpenBeanKit
import OpenBeanLibrary
import SwiftUI

/// Native iOS 26 `tabViewBottomAccessory` recorder bar.
/// Shown on root tabs, and suppressed on detail views with a local player unless an
/// urgent live state (priorities 1–3) needs to stay reachable.
///
/// Priority (first match wins):
/// 1. Binding key needed
/// 2. Recording
/// 3. Syncing
/// 4. Playing
/// 5. Not connected (idle / searching / connecting / failed)
/// 6. Ready (wearing → Record; in case → Sync if pending, otherwise status only)
///
/// Adapts between `.expanded` (full pill above the tab bar) and `.inline`
/// (icon, single line, and primary action inside the minimized tab bar).
struct BottomAccessoryBar: View {
    let model: MobileModel

    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hapticToggle = 0

    private var device: DeviceController { model.device }
    private var library: LibraryStore { model.library }
    private var playback: Playback { Playback.shared }
    private var router: MobileRouter { MobileRouter.shared }
    private var isInline: Bool { placement == .inline }
    private var finish: BeanFinish { BeanFinish(color: device.info?.deviceColor) }
    private var started: Bool { Flavor.defaults.bool(forKey: MobileModel.connectKey) || Flavor.isDemo }
    private var pendingOnDevice: Int { library.pendingDownloads().count }

    static func isSyncing(_ library: LibraryStore) -> Bool {
        if library.syncRunning { return true }
        switch library.sync {
        case .downloading, .listing: return true
        default: return false
        }
    }

    /// Important recorder states (binding key needed, recording, syncing) that stay reachable
    /// even when a detail view provides its own local playback controls.
    static func hasUrgentState(device: DeviceController, library: LibraryStore) -> Bool {
        device.bindingRequired
            || (device.isReady && device.isRecording)
            || isSyncing(library)
    }

    var body: some View {
        Group {
            if device.bindingRequired {
                bindingKeyBar
            } else if device.isReady && device.isRecording {
                recordingBar
            } else if Self.isSyncing(library) {
                syncingBar
            } else if let id = playback.id {
                playbackBar(id: id)
            } else if !started || !device.isReady {
                disconnectedBar
            } else {
                readyBar
            }
        }
        .padding(.leading, isInline ? 10 : 12)
        .padding(.trailing, isInline ? 6 : 6)
        .padding(.vertical, isInline ? 2 : 6)
        .sensoryFeedback(.impact(weight: .medium), trigger: hapticToggle)
    }

    // MARK: - 1. Binding Key Needed

    private var bindingKeyBar: some View {
        HStack(spacing: isInline ? 8 : 12) {
            Button {
                router.showBeanSheet = true
            } label: {
                HStack(spacing: isInline ? 8 : 12) {
                    Image(systemName: "key")
                        .font(.system(size: isInline ? 16 : 20, weight: .medium))
                        .foregroundStyle(BeanTheme.ink)
                        .frame(width: isInline ? 22 : 28)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 1) {
                        Text("Binding key needed")
                            .font(BeanTheme.note.weight(.semibold))
                            .foregroundStyle(BeanTheme.ink)
                            .lineLimit(1)
                        if !isInline {
                            Text("Required before recordings can sync")
                                .font(BeanTheme.footnote)
                                .foregroundStyle(BeanTheme.inkTertiary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            barActionButton(title: "Set up", variant: .primary) {
                router.showBindingSheet = true
            }
        }
    }

    // MARK: - 2. Recording

    private var recordingBar: some View {
        HStack(spacing: isInline ? 8 : 10) {
            Button {
                router.showBeanSheet = true
            } label: {
                HStack(spacing: isInline ? 8 : 12) {
                    DayGlyph(
                        morning: 0.45,
                        afternoon: 1.0,
                        evening: 0.65,
                        color: BeanTheme.signal,
                        scale: isInline ? 0.65 : 0.85,
                        animated: true
                    )

                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        let elapsed = max(0, ctx.date.timeIntervalSince(device.recordingStartedAt ?? ctx.date))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: BeanFormat.playbackClock(elapsed))
                                .font((isInline ? BeanTheme.note : BeanTheme.body).monospacedDigit().weight(.semibold))
                                .foregroundStyle(BeanTheme.ink)
                                .lineLimit(1)
                            if !isInline {
                                Text("Now recording")
                                    .font(BeanTheme.footnote)
                                    .foregroundStyle(BeanTheme.inkTertiary)
                                    .lineLimit(1)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Recording, open recorder details")

            if !isInline {
                Button {
                    router.showLiveListen = true
                } label: {
                    Image(systemName: "captions.bubble")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(BeanTheme.ink)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Live captions")
            }

            Button {
                hapticToggle += 1
                Task { await device.stopRecording() }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "stop.fill")
                        .font(.system(size: isInline ? 10 : 11, weight: .bold))
                    Text("Stop")
                }
            }
            .buttonStyle(BarPillButtonStyle(variant: .record, inline: isInline))
            .accessibilityLabel("Stop recording")
        }
    }

    // MARK: - 3. Syncing

    private var syncingBar: some View {
        Button {
            router.showBeanSheet = true
        } label: {
            HStack(spacing: isInline ? 8 : 10) {
                BeanDeviceThumb(finish: finish, docked: true, size: isInline ? 24 : 36)

                if isInline {
                    Text(verbatim: inlineSyncTitle)
                        .font(BeanTheme.note.monospacedDigit().weight(.semibold))
                        .foregroundStyle(BeanTheme.ink)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    ProgressView()
                        .controlSize(.mini)
                        .tint(BeanTheme.accent)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(verbatim: expandedSyncTitle)
                                .font(BeanTheme.note.monospacedDigit().weight(.semibold))
                                .foregroundStyle(BeanTheme.ink)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            if let eta = syncEtaText {
                                Text(verbatim: eta)
                                    .font(BeanTheme.footnote.monospacedDigit())
                                    .foregroundStyle(BeanTheme.inkTertiary)
                                    .lineLimit(1)
                            }
                        }

                        syncProgressTrack
                    }
                    .padding(.trailing, 10)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var syncProgressTrack: some View {
        if case let .downloading(_, _, _, fraction, _) = library.sync {
            let clamped = min(max(fraction, 0), 1)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(BeanTheme.well)
                    Capsule()
                        .fill(BeanTheme.accent)
                        .frame(width: max(4, geo.size.width * clamped))
                }
            }
            .frame(height: 4)
        } else {
            Capsule()
                .fill(BeanTheme.well)
                .frame(height: 4)
        }
    }

    private var inlineSyncTitle: String {
        if case let .downloading(_, done, total, fraction, _) = library.sync {
            return String(localized: "Syncing \(done + 1)/\(total) \(Int(fraction * 100))%")
        }
        return String(localized: "Syncing…")
    }

    private var expandedSyncTitle: String {
        if case let .downloading(_, done, total, _, _) = library.sync {
            return String(localized: "Syncing \(done + 1) of \(total)")
        }
        return String(localized: "Syncing recordings…")
    }

    private var syncEtaText: String? {
        guard let left = library.syncSecondsLeft, left > 0 else { return nil }
        return String(localized: "about \(BeanFormat.duration(left))")
    }

    // MARK: - 4. Playing

    private func playbackBar(id: UInt32) -> some View {
        HStack(spacing: isInline ? 8 : 4) {
            Button {
                router.openRecordingId = id
                router.tab = .recordings
            } label: {
                HStack(spacing: 8) {
                    if isInline {
                        Image(systemName: "waveform")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(BeanTheme.accent)
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(playback.title.isEmpty ? String(localized: "Recording") : playback.title)
                            .font(BeanTheme.note.weight(.semibold))
                            .foregroundStyle(BeanTheme.ink)
                            .lineLimit(1)
                        if !isInline {
                            Text(String(localized: "\(BeanFormat.playbackClock(playback.time)) of \(BeanFormat.playbackClock(playback.duration))"))
                                .font(BeanTheme.footnote.monospacedDigit())
                                .foregroundStyle(BeanTheme.inkTertiary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, isInline ? 0 : 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                hapticToggle += 1
                playback.toggle()
            } label: {
                Image(systemName: playback.playing ? "pause.fill" : "play.fill")
                    .font(.system(size: isInline ? 16 : 19, weight: .semibold))
                    .foregroundStyle(BeanTheme.ink)
                    .frame(width: isInline ? 34 : 44, height: isInline ? 32 : 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(playback.playing ? "Pause" : "Play")

            if !isInline {
                Button {
                    playback.forget([id])
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(BeanTheme.inkTertiary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss player")
            }
        }
    }

    // MARK: - 5. Not Connected

    private var disconnectedBar: some View {
        let isBusy = started && (device.state == .searching || device.state == .connecting)
        return HStack(spacing: isInline ? 8 : 10) {
            Button {
                router.showBeanSheet = true
            } label: {
                HStack(spacing: isInline ? 8 : 10) {
                    BeanDeviceThumb(finish: finish, docked: false, size: isInline ? 24 : 36, dimmed: true)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: disconnectedTitle)
                            .font(BeanTheme.note.weight(.semibold))
                            .foregroundStyle(BeanTheme.ink)
                            .lineLimit(1)
                        if !isInline {
                            Text(verbatim: disconnectedSubtitle)
                                .font(BeanTheme.footnote)
                                .foregroundStyle(BeanTheme.inkTertiary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isBusy {
                ProgressView()
                    .controlSize(.small)
                    .tint(BeanTheme.accent)
                    .frame(width: isInline ? 28 : 44, height: isInline ? 28 : 44)
                    .accessibilityLabel("Connecting to recorder")
            } else {
                barActionButton(title: "Connect", variant: .primary) {
                    hapticToggle += 1
                    model.connect()
                }
            }
        }
    }

    private var disconnectedTitle: String {
        if !started || device.state == .idle {
            return String(localized: "Recorder not connected")
        }
        if device.state == .connecting {
            return String(localized: "Connecting…")
        }
        if device.state == .searching {
            return String(localized: "Looking for recorder…")
        }
        return device.problem?.title ?? String(localized: "Recorder not connected")
    }

    private var disconnectedSubtitle: String {
        if case .failed = device.state, let advice = device.problem?.advice {
            return advice
        }
        return String(localized: "Take it out of the case and keep it nearby")
    }

    // MARK: - 6. Ready

    private var readyBar: some View {
        let inCase = device.isInCase == true
        let canStartRecording = !inCase
        let batteryLevel = device.battery ?? device.info?.micBattery

        return HStack(spacing: isInline ? 8 : 10) {
            Button {
                router.showBeanSheet = true
            } label: {
                HStack(spacing: isInline ? 8 : 10) {
                    BeanDeviceThumb(finish: finish, docked: inCase, size: isInline ? 24 : 36)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: readyTitle(inCase: inCase))
                            .font(BeanTheme.note.weight(.semibold))
                            .foregroundStyle(BeanTheme.ink)
                            .lineLimit(1)
                        if !isInline {
                            Text(verbatim: readySubtitle(inCase: inCase, battery: batteryLevel))
                                .font(BeanTheme.footnote.monospacedDigit())
                                .foregroundStyle(BeanTheme.inkTertiary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if canStartRecording {
                barActionButton(title: "Record", variant: .record) {
                    hapticToggle += 1
                    Task { await device.startRecording() }
                }
            } else if pendingOnDevice > 0 {
                barActionButton(title: "Sync", variant: .quiet) {
                    hapticToggle += 1
                    Task { await library.syncAll() }
                }
            }
        }
    }

    private func readyTitle(inCase: Bool) -> String {
        if !inCase {
            return String(localized: "Ready to record")
        }
        if pendingOnDevice > 0 {
            return String(localized: "\(pendingOnDevice) waiting to sync")
        }
        return String(localized: "In charging case")
    }

    private func readySubtitle(inCase: Bool, battery: Int?) -> String {
        if let b = battery {
            return String(localized: "Recorder battery \(b)%")
        }
        if inCase {
            return pendingOnDevice > 0
                ? String(localized: "Syncs automatically over Bluetooth")
                : String(localized: "All caught up")
        }
        return String(localized: "Connected")
    }

    // MARK: - Bar Pill Button Helper

    private func barActionButton(
        title: LocalizedStringKey,
        variant: BeanCapsuleButtonStyle.Variant,
        action: @escaping () -> Void
    ) -> some View {
        Button(title, action: action)
            .buttonStyle(BarPillButtonStyle(variant: variant, inline: isInline))
    }
}

private struct BarPillButtonStyle: ButtonStyle {
    let variant: BeanCapsuleButtonStyle.Variant
    let inline: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font((inline ? BeanTheme.footnote : BeanTheme.note).weight(.semibold))
            .foregroundStyle(foreground)
            .padding(.horizontal, inline ? 12 : 16)
            .frame(minHeight: inline ? 30 : 44)
            .background(background, in: Capsule())
            .opacity(configuration.isPressed ? 0.84 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
            .contentShape(Capsule())
    }

    private var background: Color {
        switch variant {
        case .primary: return BeanTheme.accent
        case .quiet: return BeanTheme.well
        case .record: return BeanTheme.signal
        case .outbound: return BeanTheme.outbound
        case .onOutbound: return BeanTheme.outboundInk
        }
    }

    private var foreground: Color {
        switch variant {
        case .primary: return BeanTheme.onAccent
        case .quiet: return BeanTheme.ink
        case .record: return .white
        case .outbound: return BeanTheme.outboundInk
        case .onOutbound: return BeanTheme.outbound
        }
    }
}
