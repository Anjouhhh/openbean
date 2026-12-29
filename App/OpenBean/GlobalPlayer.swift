// SPDX-License-Identifier: Apache-2.0

import Observation
import OpenBeanLibrary
import SwiftUI

/// Persistent global audio player shared across Today, Today Inspector, and Memories.
/// Switching tabs keeps playback alive in the bottom Liquid Glass mini-player capsule.
@MainActor @Observable
final class GlobalPlayerController {
    static let rates: [Float] = [1.0, 1.25, 1.5, 2.0]

    let player = PlayerModel()
    private(set) var activeRecording: Recording?

    var isActive: Bool { activeRecording != nil }

    func isLoaded(_ id: UInt32) -> Bool { activeRecording?.id == id }

    func isPlaying(_ id: UInt32) -> Bool { activeRecording?.id == id && player.playing }

    var rateLabel: String {
        let r = player.rate
        if abs(r - 1.0) < 0.01 { return "1×" }
        if abs(r - 1.25) < 0.01 { return "1.25×" }
        if abs(r - 1.5) < 0.01 { return "1.5×" }
        if abs(r - 2.0) < 0.01 { return "2×" }
        return String(format: "%.2g×", r)
    }

    func load(_ recording: Recording, library: LibraryStore, autoplay: Bool = false, from start: Double? = nil) {
        guard recording.downloaded, !recording.audioRemoved else { return }
        if activeRecording?.id != recording.id {
            activeRecording = recording
            player.load(library.audioURL(recording.id))
            #if DEMO || DEBUG
            if Flavor.isFake {
                player.demoDuration(recording.duration)
                if let t = DemoState.shared.playAt { player.demoPlaying(at: t) }
            }
            #endif
        } else {
            // Keep metadata fresh (e.g. after rename)
            activeRecording = recording
        }
        if autoplay {
            player.play(from: start)
        } else if let start {
            player.seek(start)
        }
    }

    func play(recording: Recording, from time: Double? = nil, library: LibraryStore) {
        if activeRecording?.id == recording.id {
            if let time {
                player.play(from: time)
            } else {
                player.toggle()
            }
        } else {
            load(recording, library: library, autoplay: true, from: time)
        }
    }

    func toggle() {
        guard activeRecording != nil else { return }
        player.toggle()
    }

    func skip(by seconds: Double) {
        guard activeRecording != nil else { return }
        player.skip(by: seconds)
    }

    func cycleRate() {
        let current = player.rate
        let nextIndex = (Self.rates.firstIndex(where: { abs($0 - current) < 0.01 }).map { ($0 + 1) % Self.rates.count }) ?? 0
        player.rate = Self.rates[nextIndex]
    }

    func updateMetadata(from recording: Recording) {
        if activeRecording?.id == recording.id {
            activeRecording = recording
        }
    }

    func dismiss() {
        player.stop()
        activeRecording = nil
    }
}

/// Floating Liquid Glass mini-player docked along the bottom edge of the main window.
struct GlobalMiniPlayerBar: View {
    let model: AppModel
    @Environment(\.colorScheme) private var colorScheme

    private var controller: GlobalPlayerController { model.player }
    private var player: PlayerModel { controller.player }

    @MainActor
    static func isVisible(for model: AppModel) -> Bool {
        guard let rec = model.player.activeRecording else { return false }
        if model.nav.section == .library && model.library.selection == rec.id { return false }
        if model.nav.section == .heart && model.nav.inspectedRecordingId == rec.id { return false }
        return true
    }

    var body: some View {
        if Self.isVisible(for: model), let rec = controller.activeRecording {
            HStack(spacing: 12) {
                Button { controller.toggle() } label: {
                    Image(systemName: player.playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(MacBeanTheme.accent))
                }
                .buttonStyle(.plain)
                .macPointerCursor()
                .help(player.playing ? "Pause (⌥ Space)" : "Play (⌥ Space)")

                HStack(spacing: 2) {
                    Button { controller.skip(by: -5) } label: {
                        Image(systemName: "gobackward.5")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(MacBeanTheme.inkSecondary)
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.plain)
                    .macPointerCursor()
                    .help("Back 5 seconds")

                    Button { controller.skip(by: 15) } label: {
                        Image(systemName: "goforward.15")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(MacBeanTheme.inkSecondary)
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.plain)
                    .macPointerCursor()
                    .help("Forward 15 seconds")
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Button {
                            if model.nav.section == .heart {
                                model.nav.inspect(rec.id)
                            } else {
                                model.nav.show(recording: rec.id, in: model.library)
                            }
                        } label: {
                            Text(rec.displayTitle)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(MacBeanTheme.ink)
                                .lineLimit(1)
                        }
                        .buttonStyle(.plain)
                        .macPointerCursor()

                        Spacer(minLength: 8)

                        Text("\(LibraryStore.clock(player.time)) / \(LibraryStore.clock(player.duration))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(MacBeanTheme.inkTertiary)
                    }

                    Slider(
                        value: Binding(
                            get: { player.duration > 0 ? min(max(player.time, 0), player.duration) : 0 },
                            set: { player.seek($0) }
                        ),
                        in: 0...max(player.duration, 0.1)
                    )
                    .controlSize(.mini)
                    .tint(MacBeanTheme.accent)
                }
                .frame(minWidth: 200, maxWidth: 420)

                Button { controller.cycleRate() } label: {
                    Text(verbatim: controller.rateLabel)
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(MacBeanTheme.ink)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(MacBeanTheme.well))
                }
                .buttonStyle(.plain)
                .macPointerCursor()
                .help("Playback speed")

                Button { controller.dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(MacBeanTheme.inkTertiary)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .macPointerCursor()
                .help("Close player")
            }
            .padding(.leading, 10)
            .padding(.trailing, 10)
            .padding(.vertical, 8)
            .glassEffect(
                .regular.tint(MacBeanTheme.surface.opacity(colorScheme == .dark ? 0.85 : 0.92)),
                in: .capsule
            )
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.35 : 0.10), radius: 14, y: 5)
            .padding(.horizontal, 24)
            .padding(.bottom, 14)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}
