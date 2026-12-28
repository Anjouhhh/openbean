// SPDX-License-Identifier: Apache-2.0

import OpenBeanKit
import SwiftUI

/// Physical hardware finish read from `01/01` device color byte.
enum MacBeanFinish: Equatable {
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

    var label: String {
        self == .pearl ? String(localized: "Pearl White") : String(localized: "Obsidian Black")
    }
}

/// Real studio photograph of the soundcore Work recorder ("the Bean") and its charging case —
/// adapts live to finish (Obsidian Black / Pearl White), wearing, recording, in-case, syncing, and disconnected states.
struct MacBeanHardwareGlyph: View {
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
    var finish: MacBeanFinish = .obsidian
    @State private var pulse = false

    private var statusColor: Color {
        switch mode {
        case .disconnected: return MacBeanTheme.inkTertiary
        case .searching: return MacBeanTheme.ochre
        case .wearing: return MacBeanTheme.sage
        case .recording: return MacBeanTheme.signal
        case .inCase: return MacBeanTheme.slate
        case .syncing: return MacBeanTheme.accent
        case .attention: return MacBeanTheme.ochre
        }
    }

    var body: some View {
        ZStack {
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
            if size <= 48 {
                Circle()
                    .fill(statusColor)
                    .frame(width: max(7, size * 0.22), height: max(7, size * 0.22))
                    .overlay {
                        Circle().strokeBorder(MacBeanTheme.surface, lineWidth: 1.5)
                    }
                    .shadow(color: statusColor.opacity(mode == .disconnected ? 0 : 0.45), radius: 2.5)
                    .offset(x: -size * 0.04, y: -size * 0.04)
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
        Image(finish.soloImageName)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: size, height: size)
            .opacity(mode == .disconnected ? 0.55 : 1.0)
            .shadow(color: .black.opacity(mode == .disconnected ? 0.08 : 0.22), radius: size * 0.08, x: 0, y: size * 0.04)
            .overlay {
                if mode == .recording {
                    // Subtle LED pinhole bloom on top rim of the physical bean
                    Circle()
                        .fill(MacBeanTheme.signal)
                        .frame(width: max(5, size * 0.095), height: max(5, size * 0.095))
                        .shadow(color: MacBeanTheme.signal.opacity(pulse ? 0.95 : 0.5), radius: size * 0.08)
                        .offset(y: -size * 0.28)
                }
            }
    }

    /// Compute live display mode from shared controllers.
    @MainActor
    static func mode(device: DeviceController, library: LibraryStore, dictation: Dictation? = nil) -> Mode {
        if device.bindingRequired { return .attention }
        if dictation?.phase == .listening || dictation?.phase == .starting || device.isRecording || device.info?.recording == true {
            return .recording
        }
        switch device.state {
        case .idle, .searching, .connecting:
            return .searching
        case .failed:
            return .disconnected
        case .ready:
            if case .downloading = library.sync { return .syncing }
            if device.activity == .syncing { return .syncing }
            if device.isInCase == true { return .inCase }
            if let b = device.battery, b <= 15 { return .attention }
            return .wearing
        }
    }
}

/// Crisp circular telemetry ring for Bean & Charging Case battery levels.
struct MacBatteryRing: View {
    let title: String
    let percent: Int?
    let charging: Bool
    var subtitle: String? = nil
    var icon: String = "circle.fill"
    var size: CGFloat = 54

    private var tint: Color {
        guard let p = percent else { return MacBeanTheme.inkTertiary }
        if charging { return MacBeanTheme.accent }
        if p <= 20 { return MacBeanTheme.signal }
        if p <= 35 { return MacBeanTheme.ochre }
        return MacBeanTheme.sage
    }

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .stroke(MacBeanTheme.well, lineWidth: 5)
                if let p = percent {
                    Circle()
                        .trim(from: 0, to: CGFloat(max(0, min(p, 100))) / 100)
                        .stroke(tint, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.easeOut(duration: 0.4), value: p)
                }
                if charging {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: size * 0.28, weight: .bold))
                        .foregroundStyle(tint)
                } else {
                    Text(percent.map { "\($0)%" } ?? "—")
                        .font(.system(size: size * 0.23, weight: .semibold).monospacedDigit())
                        .foregroundStyle(MacBeanTheme.ink)
                }
            }
            .frame(width: size, height: size)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(MacBeanTheme.ink)
                Text(percent.map { charging ? String(localized: "\($0)% · Charging") : "\($0)%" } ?? "—")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(charging ? MacBeanTheme.accent : MacBeanTheme.inkSecondary)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(MacBeanTheme.inkTertiary)
                }
            }
        }
    }
}
