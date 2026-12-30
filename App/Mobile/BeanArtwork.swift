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

/// Compact animated 4-bar acoustic visualizer for live recording & playback.
struct LiveWaveformBars: View {
    var color: Color = BeanTheme.signal
    var active: Bool = true
    var height: CGFloat = 14
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let staticWaves: [Double] = [0.45, 0.95, 0.6, 0.8]

    var body: some View {
        let shouldAnimate = active && !reduceMotion
        TimelineView(.animation(minimumInterval: 0.12, paused: !shouldAnimate)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(spacing: 2.5) {
                ForEach(0..<4, id: \.self) { i in
                    let wave: Double = if shouldAnimate {
                        0.35 + 0.65 * abs(sin(t * 4.2 + Double(i) * 1.15))
                    } else if active {
                        Self.staticWaves[i]
                    } else {
                        0.25
                    }
                    Capsule()
                        .fill(color)
                        .frame(width: 2.5, height: max(3, height * wave))
                }
            }
            .frame(height: height)
        }
    }
}
