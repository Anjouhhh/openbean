// SPDX-License-Identifier: Apache-2.0

import OpenBeanLibrary
import SwiftUI
import UIKit

// MARK: - DayGlyph (Three-Bar Daily Speech Indicator)

/// Three rounded vertical bars representing morning (before 12), afternoon (12–18), and evening speech.
/// Any part with zero speech renders as a circular dot in `quietColor`.
struct DayGlyph: View {
    let levels: DaySpeech.GlyphLevels
    var color: Color = BeanTheme.inkSecondary
    var quietColor: Color = BeanTheme.quiet
    var scale: CGFloat = 1
    var animated: Bool = false
    var accessibilitySummary: String? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        levels: DaySpeech.GlyphLevels,
        color: Color = BeanTheme.inkSecondary,
        quietColor: Color = BeanTheme.quiet,
        scale: CGFloat = 1,
        animated: Bool = false,
        accessibilitySummary: String? = nil
    ) {
        self.levels = levels
        self.color = color
        self.quietColor = quietColor
        self.scale = scale
        self.animated = animated
        self.accessibilitySummary = accessibilitySummary
    }

    init(
        morning: Double,
        afternoon: Double,
        evening: Double,
        color: Color = BeanTheme.inkSecondary,
        quietColor: Color = BeanTheme.quiet,
        scale: CGFloat = 1,
        animated: Bool = false,
        accessibilitySummary: String? = nil
    ) {
        self.init(
            levels: DaySpeech.GlyphLevels(morning: morning, afternoon: afternoon, evening: evening),
            color: color,
            quietColor: quietColor,
            scale: scale,
            animated: animated,
            accessibilitySummary: accessibilitySummary
        )
    }

    var body: some View {
        let shouldAnimate = animated && !reduceMotion
        let barWidth = 4 * scale
        let gap = 3 * scale
        let maxHeight = 26 * scale
        let totalWidth = barWidth * 3 + gap * 2

        TimelineView(.animation(minimumInterval: 0.14, paused: !shouldAnimate)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            Canvas { ctx, _ in
                let rawValues = levels.values
                for i in 0..<3 {
                    let base = min(max(rawValues[i], 0), 1)
                    let value: Double
                    if shouldAnimate && base > 0 {
                        let wave = 0.45 + 0.55 * abs(sin(t * 3.8 + Double(i) * 1.15))
                        value = min(max(base * 0.4 + wave * 0.6, 0.25), 1.0)
                    } else {
                        value = base
                    }
                    let barHeight = value > 0 ? max(6 * scale, maxHeight * CGFloat(value)) : barWidth
                    let x = CGFloat(i) * (barWidth + gap)
                    let y = (maxHeight - barHeight) / 2
                    let rect = CGRect(x: x, y: y, width: barWidth, height: barHeight)
                    let path = Path(roundedRect: rect, cornerRadius: barWidth / 2)
                    ctx.fill(path, with: .color(value > 0 ? color : quietColor))
                }
            }
            .frame(width: totalWidth, height: maxHeight)
        }
        .modifier(OptionalAccessibilitySummary(summary: accessibilitySummary))
    }
}

private struct OptionalAccessibilitySummary: ViewModifier {
    let summary: String?

    func body(content: Content) -> some View {
        if let summary {
            content
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(summary)
        } else {
            content
                .accessibilityHidden(true)
        }
    }
}

// MARK: - SpeechWave (Day Timeline Wave & Playback Scrubber)

/// Row of rounded vertical bars drawn with `Canvas`.
/// Serves both as Today's 15-minute speech wave (with quiet dots, on-recorder bars, live signal bars,
/// future hairline dots, and yellow mark dots above) and as the recording playback scrubber
/// (with `playedFraction` painted in `BeanTheme.accent`).
struct SpeechWave: View {
    struct Bar: Equatable, Sendable {
        enum Tone: Equatable, Sendable {
            case ink
            case quiet
            case signal
            case accent
            case hairline
        }

        var level: Double
        var tone: Tone
        var marked: Bool

        init(level: Double, tone: Tone = .ink, marked: Bool = false) {
            self.level = level
            self.tone = tone
            self.marked = marked
        }
    }

    let bars: [Bar]
    var barHeight: CGFloat = 70
    var barWidth: CGFloat = 4
    var reserveMarkTrack: Bool = true
    var playedFraction: Double? = nil
    var unplayedTone: Bar.Tone = .quiet
    var highlightedSlots: ClosedRange<Int>? = nil
    var dragMinimumDistance: CGFloat = 0
    var accessibilitySummary: String
    var accessibilityValueText: String? = nil
    var onScrub: ((Double, Bool) -> Void)? = nil
    var onAccessibilityAdjust: ((AccessibilityAdjustmentDirection) -> Void)? = nil
    /// Set for the day wave, which sits inside a vertically scrolling page: scrubbing then uses a
    /// UIKit pan that only begins for mostly horizontal movement, so the page still scrolls.
    var insideScrollView = false

    @State private var horizontalDragActive = false

    private var markTrackHeight: CGFloat { reserveMarkTrack ? 12 : 0 }
    private var visualHeight: CGFloat { barHeight + markTrackHeight }

    init(
        bars: [Bar],
        barHeight: CGFloat = 70,
        barWidth: CGFloat = 4,
        reserveMarkTrack: Bool = true,
        playedFraction: Double? = nil,
        unplayedTone: Bar.Tone = .quiet,
        highlightedSlots: ClosedRange<Int>? = nil,
        dragMinimumDistance: CGFloat = 0,
        accessibilitySummary: String,
        accessibilityValueText: String? = nil,
        onScrub: ((Double, Bool) -> Void)? = nil,
        onAccessibilityAdjust: ((AccessibilityAdjustmentDirection) -> Void)? = nil
    ) {
        self.bars = bars
        self.barHeight = barHeight
        self.barWidth = barWidth
        self.reserveMarkTrack = reserveMarkTrack
        self.playedFraction = playedFraction
        self.unplayedTone = unplayedTone
        self.highlightedSlots = highlightedSlots
        self.dragMinimumDistance = dragMinimumDistance
        self.accessibilitySummary = accessibilitySummary
        self.accessibilityValueText = accessibilityValueText
        self.onScrub = onScrub
        self.onAccessibilityAdjust = onAccessibilityAdjust
    }

    /// Day wave initializer backed by `DaySpeech.Wave`.
    init(
        wave: DaySpeech.Wave,
        barHeight: CGFloat = 70,
        barWidth: CGFloat = 4,
        highlightedSlots: ClosedRange<Int>? = nil,
        dragMinimumDistance: CGFloat = 8,
        accessibilitySummary: String,
        accessibilityValueText: String? = nil,
        onScrub: ((Double, Bool) -> Void)? = nil,
        onAccessibilityAdjust: ((AccessibilityAdjustmentDirection) -> Void)? = nil
    ) {
        let hasActivity = wave.hasActivity
        let currentIdx = wave.currentSlotIndex
        let mapped: [Bar] = wave.slots.enumerated().map { idx, slot in
            switch slot.state {
            case .recording:
                return Bar(level: slot.level, tone: .signal, marked: slot.hasMark)
            case .speech:
                return Bar(level: slot.level, tone: .ink, marked: slot.hasMark)
            case .onRecorder:
                return Bar(level: slot.level, tone: .quiet, marked: slot.hasMark)
            case .future:
                return Bar(level: 0, tone: .hairline, marked: slot.hasMark)
            case .quiet:
                if !hasActivity, idx == currentIdx {
                    return Bar(level: 0.5, tone: .accent, marked: slot.hasMark)
                }
                return Bar(level: 0, tone: .quiet, marked: slot.hasMark)
            }
        }
        self.init(
            bars: mapped,
            barHeight: barHeight,
            barWidth: barWidth,
            reserveMarkTrack: true,
            playedFraction: nil,
            unplayedTone: .quiet,
            highlightedSlots: highlightedSlots,
            dragMinimumDistance: dragMinimumDistance,
            accessibilitySummary: accessibilitySummary,
            accessibilityValueText: accessibilityValueText,
            onScrub: onScrub,
            onAccessibilityAdjust: onAccessibilityAdjust
        )
        insideScrollView = true
    }

    /// Sampled waveform initializer (playback scrubber, mini waves, search hit waves).
    init(
        samples: [Double],
        marks: Set<Int> = [],
        playedFraction: Double? = nil,
        barHeight: CGFloat = 40,
        barWidth: CGFloat = 3,
        tone: Bar.Tone = .ink,
        unplayedTone: Bar.Tone = .quiet,
        reserveMarkTrack: Bool = true,
        highlightedSlots: ClosedRange<Int>? = nil,
        dragMinimumDistance: CGFloat = 0,
        accessibilitySummary: String,
        accessibilityValueText: String? = nil,
        onScrub: ((Double, Bool) -> Void)? = nil,
        onAccessibilityAdjust: ((AccessibilityAdjustmentDirection) -> Void)? = nil
    ) {
        let mapped = samples.enumerated().map { i, v in
            Bar(level: v, tone: v > 0 ? tone : .quiet, marked: marks.contains(i))
        }
        self.init(
            bars: mapped,
            barHeight: barHeight,
            barWidth: barWidth,
            reserveMarkTrack: reserveMarkTrack,
            playedFraction: playedFraction,
            unplayedTone: unplayedTone,
            highlightedSlots: highlightedSlots,
            dragMinimumDistance: dragMinimumDistance,
            accessibilitySummary: accessibilitySummary,
            accessibilityValueText: accessibilityValueText,
            onScrub: onScrub,
            onAccessibilityAdjust: onAccessibilityAdjust
        )
    }

    /// Downsamples a raw peak array (such as `peaks.json`) into `count` normalized bars (`0…1`).
    static func downsample(_ peaks: [Float], to count: Int) -> [Double] {
        guard count > 0 else { return [] }
        guard !peaks.isEmpty else { return Array(repeating: 0, count: count) }
        if peaks.count <= count {
            return peaks.map { Double(min(max($0, 0), 1)) }
        }
        return (0..<count).map { i in
            let lo = i * peaks.count / count
            let hi = max(lo + 1, (i + 1) * peaks.count / count)
            var peak: Float = 0
            for j in lo..<min(hi, peaks.count) {
                peak = max(peak, peaks[j])
            }
            return Double(min(max(peak, 0), 1))
        }
    }

    var body: some View {
        let interactive = onScrub != nil
        let targetHeight = interactive ? max(visualHeight, 44) : visualHeight

        GeometryReader { geo in
            waveCanvas
                .frame(width: geo.size.width, height: visualHeight)
                .frame(width: geo.size.width, height: targetHeight, alignment: .center)
                .contentShape(Rectangle())
                .modifier(WaveScrubModifier(
                    width: geo.size.width,
                    minimumDistance: dragMinimumDistance,
                    horizontalDragActive: $horizontalDragActive,
                    insideScrollView: insideScrollView,
                    onScrub: onScrub
                ))
        }
        .frame(height: targetHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
        .modifier(WaveAccessibilityValueModifier(value: accessibilityValueText))
        .modifier(WaveAdjustableModifier(
            playedFraction: playedFraction,
            onScrub: onScrub,
            onAdjust: onAccessibilityAdjust
        ))
    }

    private var waveCanvas: some View {
        Canvas { ctx, size in
            let count = bars.count
            guard count > 0, size.width > 0 else { return }

            let effectiveWidth = min(barWidth, max(1.5, (size.width / CGFloat(count)) * 0.65))
            let step: CGFloat = count > 1 ? (size.width - effectiveWidth) / CGFloat(count - 1) : 0
            let barCenterY = markTrackHeight + barHeight / 2
            let dotSize: CGFloat = 5

            for i in 0..<count {
                let bar = bars[i]
                let clamped = min(max(bar.level, 0), 1)
                let h = clamped > 0 ? max(effectiveWidth + 2, barHeight * CGFloat(clamped)) : effectiveWidth
                let x = count > 1 ? CGFloat(i) * step : (size.width - effectiveWidth) / 2
                let y = barCenterY - h / 2
                let rect = CGRect(x: x, y: y, width: effectiveWidth, height: h)
                let barPath = Path(roundedRect: rect, cornerRadius: effectiveWidth / 2)

                ctx.fill(barPath, with: .color(resolvedColor(for: bar, index: i, count: count)))

                if bar.marked && reserveMarkTrack {
                    let dotRect = CGRect(
                        x: x + (effectiveWidth - dotSize) / 2,
                        y: 1,
                        width: dotSize,
                        height: dotSize
                    )
                    ctx.fill(Path(ellipseIn: dotRect), with: .color(BeanTheme.mark))
                }
            }
        }
    }

    private func resolvedColor(for bar: Bar, index: Int, count: Int) -> Color {
        if let played = playedFraction {
            let threshold = min(max(played, 0), 1)
            let position = count > 1 ? Double(index) / Double(count - 1) : 0
            if threshold > 0 && position <= threshold {
                return BeanTheme.accent
            }
            return color(for: unplayedTone)
        }

        if let highlighted = highlightedSlots {
            if highlighted.contains(index) {
                if bar.level > 0 && bar.tone != .signal {
                    return BeanTheme.accent
                }
            } else if bar.tone == .ink {
                return BeanTheme.ink.opacity(0.35)
            }
        }

        return color(for: bar.tone)
    }

    private func color(for tone: Bar.Tone) -> Color {
        switch tone {
        case .ink: return BeanTheme.ink
        case .quiet: return BeanTheme.quiet
        case .signal: return BeanTheme.signal
        case .accent: return BeanTheme.accent
        case .hairline: return BeanTheme.hairline
        }
    }
}

private struct WaveScrubModifier: ViewModifier {
    let width: CGFloat
    let minimumDistance: CGFloat
    @Binding var horizontalDragActive: Bool
    let insideScrollView: Bool
    let onScrub: ((Double, Bool) -> Void)?

    private func fraction(for x: CGFloat) -> Double {
        guard width > 0 else { return 0 }
        return min(max(Double(x / width), 0), 1)
    }

    func body(content: Content) -> some View {
        if let onScrub {
            if insideScrollView {
                content
                    .gesture(HorizontalPanGesture { x, ended in
                        onScrub(fraction(for: x), ended)
                    })
                    .simultaneousGesture(
                        SpatialTapGesture(coordinateSpace: .local)
                            .onEnded { value in
                                onScrub(fraction(for: value.location.x), true)
                            }
                    )
            } else if minimumDistance <= 0 {
                content
                    .gesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .local)
                            .onChanged { value in
                                onScrub(fraction(for: value.location.x), false)
                            }
                            .onEnded { value in
                                onScrub(fraction(for: value.location.x), true)
                            }
                    )
            } else {
                content
                    .gesture(
                        DragGesture(minimumDistance: minimumDistance, coordinateSpace: .local)
                            .onChanged { value in
                                if !horizontalDragActive {
                                    guard abs(value.translation.width) >= abs(value.translation.height) else { return }
                                    horizontalDragActive = true
                                }
                                onScrub(fraction(for: value.location.x), false)
                            }
                            .onEnded { value in
                                guard horizontalDragActive else { return }
                                horizontalDragActive = false
                                onScrub(fraction(for: value.location.x), true)
                            }
                    )
                    .simultaneousGesture(
                        SpatialTapGesture(coordinateSpace: .local)
                            .onEnded { value in
                                onScrub(fraction(for: value.location.x), true)
                            }
                    )
            }
        } else {
            content
        }
    }
}

/// A pan that begins only for mostly horizontal movement. The enclosing scroll view waits for it
/// to fail, so a vertical drag that starts on the wave still scrolls the page.
private struct HorizontalPanGesture: UIGestureRecognizerRepresentable {
    /// Local x position, and whether the finger has lifted.
    let onPan: (CGFloat, Bool) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.x) > abs(velocity.y)
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            otherGestureRecognizer.view is UIScrollView
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator()
    }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {}

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began, .changed:
            onPan(context.converter.localLocation.x, false)
        case .ended, .cancelled:
            onPan(context.converter.localLocation.x, true)
        default:
            break
        }
    }
}

private struct WaveAccessibilityValueModifier: ViewModifier {
    let value: String?

    func body(content: Content) -> some View {
        if let value {
            content.accessibilityValue(value)
        } else {
            content
        }
    }
}

private struct WaveAdjustableModifier: ViewModifier {
    let playedFraction: Double?
    let onScrub: ((Double, Bool) -> Void)?
    let onAdjust: ((AccessibilityAdjustmentDirection) -> Void)?

    func body(content: Content) -> some View {
        if let onAdjust {
            content.accessibilityAdjustableAction(onAdjust)
        } else if let played = playedFraction, let onScrub {
            content.accessibilityAdjustableAction { direction in
                switch direction {
                case .increment:
                    onScrub(min(played + 0.05, 1), true)
                case .decrement:
                    onScrub(max(played - 0.05, 0), true)
                @unknown default:
                    break
                }
            }
        } else {
            content
        }
    }
}
