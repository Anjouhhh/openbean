// SPDX-License-Identifier: Apache-2.0

#if canImport(ActivityKit)
import ActivityKit
import Foundation

/// Live Activity payload shared between `OpenBeanMobile` and `OpenBeanLiveActivity`.
/// Intentionally has zero dependencies on OpenBeanKit / sherpa-onnx.
struct BeanActivityAttributes: ActivityAttributes {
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

        public init(phase: Phase, startedAt: Date = Date(), progress: Double = 0, detail: String = "", pendingCount: Int = 0) {
            self.phase = phase
            self.startedAt = startedAt
            self.progress = progress
            self.detail = detail
            self.pendingCount = pendingCount
        }
    }

    public var beanName: String

    public init(beanName: String = "OpenBean") {
        self.beanName = beanName
    }
}
#endif
