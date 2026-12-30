// SPDX-License-Identifier: Apache-2.0

import SwiftUI

/// 播放器要的状态和操作。录音详情接共用的 Playback，对话详情接自己的 PlayerModel
struct PlayerControls {
    /// 当前位置和总长（秒），都是相对这张卡片代表的那一段
    var time: Double
    var duration: Double
    var playing: Bool
    var rate: Float
    var toggle: () -> Void
    var seek: (Double) -> Void
    var skip: (Double) -> Void
    var setRate: (Float) -> Void
}

/// 详情页底部的播放器（玻璃底板）。收起：播放键、语音波形、时间；展开：可拖的波形（标记在上面）、
/// 位置和还剩多少、倍速、前后 15 秒、播放 / 暂停、跟随
struct PlayerCard: View {
    let controls: PlayerControls
    let peaks: [Float]
    /// 标记的位置（秒，相对这一段开头）
    let marks: [Double]
    let expanded: Bool
    /// nil：这一页没有「跟随」开关
    var follow: Binding<Bool>? = nil

    /// 拖动中的位置（0…1），松手才真的跳过去
    @State private var scrub: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var duration: Double { max(controls.duration, 0.1) }
    private var time: Double { min(max(scrub.map { $0 * duration } ?? controls.time, 0), duration) }

    var body: some View {
        Group {
            if expanded { expandedCard } else { compactCard }
        }
        .padding(.horizontal, BeanTheme.pageMargin)
        .padding(.bottom, 6)
    }

    private var expandedCard: some View {
        VStack(spacing: 2) {
            wave(count: 53, height: 40, width: 3, unplayed: .quiet)
            HStack {
                Text(verbatim: BeanFormat.playbackClock(time))
                Spacer()
                Text("\(BeanFormat.playbackClock(max(duration - time, 0))) left")
            }
            .font(BeanTheme.footnote.monospacedDigit())
            .foregroundStyle(BeanTheme.inkTertiary)
            .accessibilityHidden(true)
            buttonRow
        }
        .padding(.horizontal, 18)
        .padding(.top, 14)
        .padding(.bottom, 8)
        .glassEffect(.regular, in: .rect(cornerRadius: 30))
    }

    private var compactCard: some View {
        HStack(spacing: 14) {
            playButton(size: 48)
            wave(count: 44, height: 26, width: 2.5, unplayed: .ink)
            Text(verbatim: BeanFormat.playbackClock(time > 0 ? time : duration))
                .font(BeanTheme.footnote.monospacedDigit())
                .foregroundStyle(BeanTheme.inkTertiary)
                .accessibilityHidden(true)
        }
        .padding(.leading, 8)
        .padding(.trailing, 18)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .capsule)
    }

    private func wave(count: Int, height: CGFloat, width: CGFloat, unplayed: SpeechWave.Bar.Tone) -> some View {
        let samples = SpeechWave.downsample(peaks, to: count)
        let slots = samples.count
        let last = Double(slots - 1)
        let marked = Set(marks.map { (m: Double) -> Int in
            let slot = Int((m / duration * last).rounded())
            return min(max(slot, 0), slots - 1)
        })
        let clock = BeanFormat.playbackClock(time)
        let total = BeanFormat.playbackClock(duration)
        return SpeechWave(
            samples: samples,
            marks: marked,
            playedFraction: time / duration,
            barHeight: height,
            barWidth: width,
            unplayedTone: unplayed,
            accessibilitySummary: String(localized: "Position"),
            accessibilityValueText: String(localized: "\(clock) of \(total)"),
            onScrub: { fraction, ended in
                if ended {
                    scrub = nil
                    controls.seek(fraction * duration)
                } else {
                    scrub = fraction
                }
            },
            onAccessibilityAdjust: { direction in
                switch direction {
                case .increment: controls.skip(15)
                case .decrement: controls.skip(-15)
                @unknown default: break
                }
            }
        )
    }

    private var buttonRow: some View {
        HStack(spacing: 0) {
            speedMenu
            Spacer(minLength: 0)
            skipButton("gobackward.15", label: "Back 15 seconds", by: -15)
            Spacer(minLength: 0)
            playButton(size: 56)
            Spacer(minLength: 0)
            skipButton("goforward.15", label: "Forward 15 seconds", by: 15)
            Spacer(minLength: 0)
            followButton
        }
    }

    private var speedMenu: some View {
        Menu {
            Picker("Speed", selection: Binding(get: { controls.rate }, set: { controls.setRate($0) })) {
                ForEach(Playback.rates, id: \.self) { Text(verbatim: Self.rateText($0)).tag($0) }
            }
        } label: {
            Text(verbatim: Self.rateText(controls.rate))
                .font(BeanTheme.note.monospacedDigit().weight(.semibold))
                .foregroundStyle(BeanTheme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Playback speed")
        .accessibilityValue(Self.rateText(controls.rate))
    }

    private func skipButton(_ symbol: String, label: LocalizedStringKey, by seconds: Double) -> some View {
        Button { controls.skip(seconds) } label: {
            Image(systemName: symbol)
                .font(.system(size: 26))
                .foregroundStyle(BeanTheme.ink)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func playButton(size: CGFloat) -> some View {
        Button(action: controls.toggle) {
            Image(systemName: controls.playing ? "pause.fill" : "play.fill")
                .font(.system(size: size * 0.42))
                .foregroundStyle(BeanTheme.onAccent)
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                .frame(width: size, height: size)
                .background(BeanTheme.accent, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(controls.playing ? Text("Pause") : Text("Play"))
    }

    @ViewBuilder private var followButton: some View {
        if let follow {
            Button { follow.wrappedValue.toggle() } label: {
                Image(systemName: "text.alignleft")
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(follow.wrappedValue ? BeanTheme.ink : BeanTheme.quiet)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(follow.wrappedValue
                                ? Text("Stop following playback")
                                : Text("Follow playback in the transcript"))
        } else {
            Color.clear.frame(width: 44, height: 44)
        }
    }

    static func rateText(_ r: Float) -> String {
        r == r.rounded() ? "\(Int(r))×" : String(format: "%g×", r)
    }
}
