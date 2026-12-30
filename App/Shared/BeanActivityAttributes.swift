// SPDX-License-Identifier: Apache-2.0

#if canImport(ActivityKit)
import ActivityKit
import Foundation

/// Live Activity payload shared between `OpenBeanMobile` and `OpenBeanLiveActivity`.
/// Intentionally has zero dependencies on OpenBeanKit / sherpa-onnx.
struct BeanActivityAttributes: ActivityAttributes {
    /// One bar of today's speech wave. Short coding keys keep the payload well under ActivityKit's 4 KB.
    public struct WaveBar: Codable, Hashable {
        public enum Tone: Int, Codable, Hashable {
            case speech
            case quiet
            case recording
            case ahead
        }

        /// 0…100; 0 draws a dot.
        public var level: Int
        public var tone: Tone
        public var marked: Bool

        public init(level: Int, tone: Tone, marked: Bool = false) {
            self.level = level
            self.tone = tone
            self.marked = marked
        }

        private enum CodingKeys: String, CodingKey {
            case level = "l"
            case tone = "t"
            case marked = "m"
        }
    }

    public struct ContentState: Codable, Hashable {
        public enum Phase: String, Codable, Hashable {
            case recording
            case syncing
            case uploading
        }

        public var phase: Phase
        public var startedAt: Date
        public var progress: Double
        public var detail: String
        public var pendingCount: Int
        /// Time left, already localized by the app.
        public var remaining: String?
        /// Today's speech as of the last update; only set while recording.
        public var wave: [WaveBar]?

        public init(phase: Phase, startedAt: Date = Date(), progress: Double = 0, detail: String = "",
                    pendingCount: Int = 0, remaining: String? = nil, wave: [WaveBar]? = nil) {
            self.phase = phase
            self.startedAt = startedAt
            self.progress = progress
            self.detail = detail
            self.pendingCount = pendingCount
            self.remaining = remaining
            self.wave = wave
        }
    }

    public var beanName: String

    public init(beanName: String = "OpenBean") {
        self.beanName = beanName
    }
}
#endif
