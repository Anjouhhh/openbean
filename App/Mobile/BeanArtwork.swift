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
