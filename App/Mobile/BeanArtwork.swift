// SPDX-License-Identifier: Apache-2.0

import OpenBeanKit
import SwiftUI

/// Physical hardware finish read from `01/01` device color byte.
enum BeanFinish: Equatable {
    case obsidian
    case pearl

    init(color: DeviceColor?) {
        self = (color == .white) ? .pearl : .obsidian
    }

    var soloImageName: String {
        self == .pearl ? "BeanWhiteSolo" : "BeanBlackSolo"
    }

    var caseImageName: String {
        self == .pearl ? "BeanWhiteCase" : "BeanBlackCase"
    }
}

/// Real studio photograph of the OpenBean wearable recorder ("the Bean") and its charging case —
/// adapts live to finish (Obsidian Black / Pearl White), wearing, recording, in-case, syncing, and disconnected states.
struct BeanHardwareGlyph: View {
    enum Mode: Equatable {
        case disconnected
        case searching
        case wearing
        case recording
        case inCase
        case syncing
        case attention
    }

    let mode: Mode
    var size: CGFloat = 46
    var finish: BeanFinish = .obsidian
    @State private var pulse = false

    private var statusColor: Color {
        switch mode {
        case .disconnected: return BeanTheme.inkTertiary
        case .searching: return BeanTheme.inkSecondary
        case .wearing: return BeanTheme.accent
        case .recording: return BeanTheme.signal
        case .inCase: return BeanTheme.inkSecondary
        case .syncing: return BeanTheme.inkSecondary
        case .attention: return BeanTheme.ink
        }
    }

    var body: some View {
        ZStack {
            // Subtle breathing ambient halo behind hardware when active
            if mode == .recording || mode == .searching || mode == .syncing {
                Circle()
                    .fill(statusColor.opacity(pulse ? 0.22 : 0.06))
                    .frame(width: size * 1.18, height: size * 1.18)
                    .scaleEffect(pulse ? 1.07 : 0.94)
            }

            if mode == .inCase || mode == .syncing {
                dockedHardware
            } else {
                soloHardware
            }
        }
        .frame(width: size * 1.18, height: size * 1.18)
        .overlay(alignment: .bottomTrailing) {
            // Compact live status dot for small icon contexts (e.g. status card)
            if size <= 52 {
                Circle()
                    .fill(statusColor)
                    .frame(width: max(8, size * 0.20), height: max(8, size * 0.20))
                    .overlay {
                        Circle().strokeBorder(BeanTheme.surface, lineWidth: 1.8)
                    }
                    .shadow(color: statusColor.opacity(mode == .disconnected ? 0 : 0.45), radius: 3)
                    .offset(x: -size * 0.06, y: -size * 0.06)
            }
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 1.25).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
    }

    @ViewBuilder
    private var dockedHardware: some View {
        if finish == .obsidian {
            Image("BeanBlackDocked")
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: size * 1.08, height: size * 1.08)
                .shadow(color: .black.opacity(0.18), radius: size * 0.09, x: 0, y: size * 0.05)
        } else {
            ZStack {
                Image("BeanWhiteCase")
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: size * 0.96, height: size * 0.96)
                    .shadow(color: .black.opacity(0.14), radius: size * 0.08, x: 0, y: size * 0.04)

                Image("BeanWhiteSolo")
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: size * 0.59, height: size * 0.59)
                    .offset(x: size * 0.22, y: -size * 0.29)
                    .shadow(color: .black.opacity(0.12), radius: size * 0.04, x: 0, y: size * 0.02)
            }
            .offset(y: size * 0.05)
        }
    }

    private var soloHardware: some View {
        ZStack {
            Image(finish.soloImageName)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: size * 1.06, height: size * 1.06)
                .saturation(mode == .disconnected ? 0.35 : 1.0)
                .opacity(mode == .disconnected ? 0.72 : 1.0)
                .shadow(color: .black.opacity(finish == .pearl ? 0.16 : 0.24), radius: size * 0.11, x: 0, y: size * 0.06)

            // Live vermilion breathing LED bloom directly over the physical indicator pinhole
            // Exact pinhole coordinates measured from the 600×600 studio PNGs.
            if mode == .recording {
                let img = size * 1.06
                let ledX: CGFloat = finish == .pearl ? -img * 0.0252 : -img * 0.0124
                let ledY: CGFloat = finish == .pearl ? -img * 0.0483 : -img * 0.0501
                Circle()
                    .fill(BeanTheme.signal)
                    .frame(width: max(2.6, img * 0.028), height: max(2.6, img * 0.028))
                    .shadow(color: BeanTheme.signal.opacity(pulse ? 1.0 : 0.55), radius: pulse ? 4.5 : 2)
                    .opacity(pulse ? 1.0 : 0.72)
                    .offset(x: ledX, y: ledY)
            }
        }
    }
}

/// Large interactive physical scene used in Onboarding and the Hardware Sheet:
/// layers the real OpenBean wearable recorder & Charging Case studio photos so the Bean physically lifts out,
/// pulses while recording, and snaps back into the case's magnetic recess to sync.
struct BeanPhysicalStage: View {
    enum Stage: Int, CaseIterable {
        case hero, wear, record, dock
    }

    let stage: Stage
    var finish: BeanFinish = .obsidian
    @State private var wavePhase = false

    private let caseSize: CGFloat = 152

    var body: some View {
        ZStack {
            // Soft warm atmospheric glow behind hardware
            Circle()
                .fill(
                    RadialGradient(
                        colors: [stageTint.opacity(0.20), stageTint.opacity(0.0)],
                        center: .center,
                        startRadius: 12,
                        endRadius: 125
                    )
                )
                .frame(width: 250, height: 250)

            // Subtle concentric sound ripples when recording
            if stage == .record {
                ForEach(0..<3, id: \.self) { i in
                    Circle()
                        .strokeBorder(BeanTheme.signal.opacity(wavePhase ? 0.04 : 0.28), lineWidth: 1.5)
                        .frame(width: 108 + CGFloat(i) * 34, height: 108 + CGFloat(i) * 34)
                        .scaleEffect(wavePhase ? 1.12 : 0.92)
                        .animation(
                            .easeInOut(duration: 1.4).repeatForever(autoreverses: true).delay(Double(i) * 0.22),
                            value: wavePhase
                        )
                }
            }

            if stage == .hero && finish == .obsidian {
                // Iconic 3/4 official studio hero photograph
                Image("BeanBlackDocked")
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: 186, height: 186)
                    .shadow(color: .black.opacity(0.24), radius: 20, x: 0, y: 12)
                    .offset(y: -4)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            } else {
                // Layered real Charging Case + real Bean disc for smooth physical transitions
                Image(finish.caseImageName)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: caseSize, height: caseSize)
                    .shadow(color: .black.opacity(finish == .pearl ? 0.14 : 0.24), radius: 18, x: 0, y: 10)
                    .offset(x: caseOffsetX, y: caseOffsetY)
                    .opacity(stage == .record ? 0.26 : 1.0)
                    .scaleEffect(stage == .record ? 0.84 : 1.0)

                ZStack {
                    Image(finish.soloImageName)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(width: beanSize, height: beanSize)
                        .shadow(color: .black.opacity(finish == .pearl ? 0.16 : 0.28), radius: stage == .dock ? 8 : 16, x: 0, y: stage == .dock ? 4 : 10)

                    if stage == .record {
                        let ledX: CGFloat = finish == .pearl ? -beanSize * 0.0252 : -beanSize * 0.0124
                        let ledY: CGFloat = finish == .pearl ? -beanSize * 0.0483 : -beanSize * 0.0501
                        Circle()
                            .fill(BeanTheme.signal)
                            .frame(width: max(4, beanSize * 0.028), height: max(4, beanSize * 0.028))
                            .shadow(color: BeanTheme.signal.opacity(wavePhase ? 1.0 : 0.55), radius: wavePhase ? 8 : 3)
                            .offset(x: ledX, y: ledY)
                    }
                }
                .offset(x: beanOffsetX, y: beanOffsetY)
            }
        }
        .frame(height: 215)
        .animation(.spring(response: 0.55, dampingFraction: 0.78), value: stage)
        .onAppear { wavePhase = true }
    }

    private var beanSize: CGFloat {
        switch stage {
        case .hero: return 112
        case .wear: return 108
        case .record: return 132
        case .dock: return 92
        }
    }

    private var caseOffsetX: CGFloat {
        switch stage {
        case .hero: return -28
        case .wear: return -38
        case .record: return -50
        case .dock: return 0
        }
    }

    private var caseOffsetY: CGFloat {
        switch stage {
        case .hero: return 18
        case .wear: return 22
        case .record: return 24
        case .dock: return 12
        }
    }

    private var beanOffsetX: CGFloat {
        switch stage {
        case .hero: return 34
        case .wear: return 50
        case .record: return 0
        case .dock: return caseSize * 0.22
        }
    }

    private var beanOffsetY: CGFloat {
        switch stage {
        case .hero: return -26
        case .wear: return -36
        case .record: return -4
        case .dock: return 12 - caseSize * 0.29
        }
    }

    private var stageTint: Color {
        switch stage {
        case .hero: return BeanTheme.accent
        case .wear: return BeanTheme.accent
        case .record: return BeanTheme.signal
        case .dock: return BeanTheme.inkSecondary
        }
    }
}

/// Compact animated 4-bar acoustic visualizer for live recording & playback.
struct LiveWaveformBars: View {
    var color: Color = BeanTheme.signal
    var active: Bool = true
    var height: CGFloat = 14

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.12, paused: !active)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(spacing: 2.5) {
                ForEach(0..<4, id: \.self) { i in
                    let wave = active ? (0.35 + 0.65 * abs(sin(t * 4.2 + Double(i) * 1.15))) : 0.25
                    Capsule()
                        .fill(color)
                        .frame(width: 2.5, height: max(3, height * wave))
                }
            }
            .frame(height: height)
        }
    }
}
