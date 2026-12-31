// SPDX-License-Identifier: Apache-2.0

import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct OpenBeanLiveActivityBundle: WidgetBundle {
    var body: some Widget {
        OpenBeanLiveActivityWidget()
    }
}

/// 扩展编不进 BeanTheme，这里放一份深色值（锁屏卡片和灵动岛都是深底）。改 BeanTheme 时一起改
private enum WidgetColor {
    static let canvas = rgb(0x0E1117)
    static let ink = rgb(0xF0F4FA)
    static let inkSecondary = rgb(0xAEB9CA)
    static let quiet = rgb(0x465167)
    static let track = rgb(0x2A3240)
    static let accent = rgb(0x6B9EFF)
    static let signal = rgb(0xCE3F28)
    static let mark = rgb(0xF2BA3A)

    private static func rgb(_ hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

private typealias BeanState = BeanActivityAttributes.ContentState

struct OpenBeanLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: BeanActivityAttributes.self) { context in
            LockScreenView(state: context.state, isStale: context.isStale)
                .activityBackgroundTint(WidgetColor.canvas.opacity(0.86))
                .activitySystemActionForegroundColor(WidgetColor.ink)
        } dynamicIsland: { context in
            let state = context.state
            let isStale = context.isStale
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    ExpandedLeading(state: state)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    ExpandedTrailing(state: state)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    ExpandedBottom(state: state, isStale: isStale)
                        .padding(.horizontal, 4)
                }
            } compactLeading: {
                Image(systemName: phaseIcon(state.phase))
                    .foregroundStyle(phaseColor(state.phase))
                    .accessibilityLabel(phaseLabel(state.phase))
            } compactTrailing: {
                if state.phase == .recording {
                    Text(state.startedAt, style: .timer)
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(WidgetColor.ink)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 48)
                } else {
                    Text(verbatim: percentText(state))
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(phaseColor(state.phase))
                }
            } minimal: {
                Image(systemName: phaseIcon(state.phase))
                    .foregroundStyle(phaseColor(state.phase))
                    .accessibilityLabel(phaseLabel(state.phase))
            }
        }
    }
}

// MARK: - Lock screen

private struct LockScreenView: View {
    let state: BeanState
    let isStale: Bool

    var body: some View {
        if state.phase == .recording {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(state.startedAt, style: .timer)
                            .font(.system(.title, weight: .bold).monospacedDigit())
                            .foregroundStyle(WidgetColor.ink)
                        Text(verbatim: state.detail.isEmpty ? phaseLabel(state.phase) : state.detail)
                            .font(.footnote)
                            .foregroundStyle(WidgetColor.inkSecondary)
                    }
                    Spacer(minLength: 8)
                    StopButton()
                }
                if let wave = state.wave, !wave.isEmpty {
                    WidgetWave(bars: wave)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: state.detail.isEmpty ? phaseLabel(state.phase) : state.detail)
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(WidgetColor.ink)
                    Spacer(minLength: 8)
                    Text(verbatim: state.remaining ?? percentText(state))
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(WidgetColor.inkSecondary)
                }
                ProgressTrack(progress: state.progress)
                if isStale { StaleNote() }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
        }
    }
}

// MARK: - Dynamic Island, expanded

private struct ExpandedLeading: View {
    let state: BeanState

    var body: some View {
        if state.phase == .recording {
            VStack(alignment: .leading, spacing: 2) {
                Text(state.startedAt, style: .timer)
                    .font(.system(.title2, weight: .bold).monospacedDigit())
                    .foregroundStyle(WidgetColor.ink)
                Text(verbatim: state.detail.isEmpty ? phaseLabel(state.phase) : state.detail)
                    .font(.footnote)
                    .foregroundStyle(WidgetColor.inkSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        } else {
            HStack(spacing: 6) {
                Image(systemName: phaseIcon(state.phase))
                    .foregroundStyle(phaseColor(state.phase))
                    .accessibilityHidden(true)
                Text(verbatim: state.detail.isEmpty ? phaseLabel(state.phase) : state.detail)
                    .font(.footnote.weight(.semibold).monospacedDigit())
                    .foregroundStyle(WidgetColor.ink)
                    .lineLimit(2)
            }
        }
    }
}

private struct ExpandedTrailing: View {
    let state: BeanState

    var body: some View {
        if state.phase == .recording {
            StopButton()
        } else {
            Text(verbatim: state.remaining ?? percentText(state))
                .font(.footnote.monospacedDigit())
                .foregroundStyle(WidgetColor.inkSecondary)
        }
    }
}

private struct ExpandedBottom: View {
    let state: BeanState
    let isStale: Bool

    var body: some View {
        if state.phase == .recording {
            if let wave = state.wave, !wave.isEmpty {
                WidgetWave(bars: wave)
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                ProgressTrack(progress: state.progress)
                if isStale { StaleNote() }
            }
        }
    }
}

// MARK: - Parts

private struct StopButton: View {
    var body: some View {
        Button(intent: StopRecordingActivityIntent()) {
            Text("Stop")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 20)
                .frame(minHeight: 44)
                .background(WidgetColor.signal, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

private struct ProgressTrack: View {
    let progress: Double

    var body: some View {
        let value = max(0.02, min(1, progress))
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(WidgetColor.track)
                Capsule().fill(WidgetColor.accent).frame(width: geo.size.width * value)
            }
        }
        .frame(height: 5)
        .accessibilityElement()
        .accessibilityLabel("Sync progress")
        .accessibilityValue("\(Int(value * 100))%")
    }
}

private struct StaleNote: View {
    var body: some View {
        Text("Not updated for a while. Open OpenBean to check.")
            .font(.footnote)
            .foregroundStyle(WidgetColor.inkSecondary)
    }
}

/// 今天的说话波形：墨色是说过的话，红色是正在录的这一段，还没到的时间是点，黄点是标记
private struct WidgetWave: View {
    let bars: [BeanActivityAttributes.WaveBar]
    private let barHeight: CGFloat = 30
    private let markTrack: CGFloat = 8

    var body: some View {
        Canvas { context, size in
            let count = bars.count
            guard count > 0, size.width > 0 else { return }
            let width = min(3.5, max(1.5, size.width / CGFloat(count) * 0.65))
            let step = count > 1 ? (size.width - width) / CGFloat(count - 1) : 0
            let middle = markTrack + barHeight / 2
            for (i, bar) in bars.enumerated() {
                let level = CGFloat(min(max(bar.level, 0), 100)) / 100
                let height = level > 0 ? max(width + 2, barHeight * level) : width
                let x = CGFloat(i) * step
                let rect = CGRect(x: x, y: middle - height / 2, width: width, height: height)
                context.fill(Path(roundedRect: rect, cornerRadius: width / 2), with: .color(color(bar.tone)))
                if bar.marked {
                    let dot = CGRect(x: x + (width - 5) / 2, y: 0, width: 5, height: 5)
                    context.fill(Path(ellipseIn: dot), with: .color(WidgetColor.mark))
                }
            }
        }
        .frame(height: barHeight + markTrack)
        .accessibilityElement()
        .accessibilityLabel("Today's speech so far")
    }

    private func color(_ tone: BeanActivityAttributes.WaveBar.Tone) -> Color {
        switch tone {
        case .speech: return WidgetColor.ink
        case .recording: return WidgetColor.signal
        case .quiet, .ahead: return WidgetColor.quiet
        }
    }
}

// MARK: - Phase helpers

private func phaseColor(_ phase: BeanState.Phase) -> Color {
    phase == .recording ? WidgetColor.signal : WidgetColor.accent
}

private func phaseIcon(_ phase: BeanState.Phase) -> String {
    switch phase {
    case .recording: return "record.circle.fill"
    case .syncing: return "arrow.triangle.2.circlepath"
    case .uploading: return "arrow.up.circle.fill"
    }
}

private func phaseLabel(_ phase: BeanState.Phase) -> String {
    switch phase {
    case .recording: return String(localized: "Recording in progress")
    case .syncing: return String(localized: "Syncing")
    case .uploading: return String(localized: "Uploading")
    }
}

private func percentText(_ state: BeanState) -> String {
    "\(Int(min(max(state.progress, 0), 1) * 100))%"
}
