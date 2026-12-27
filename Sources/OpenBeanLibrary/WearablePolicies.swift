// SPDX-License-Identifier: Apache-2.0

import Foundation

/// 误触/静音短片段折叠策略：在日常全天候佩戴中自动折叠无转写且极短的片段，避免污染记忆列表。
public enum SilentClipPolicy {
    public static let defaultMaxDuration: Double = 10

    public static func isAccidentalBlank(
        duration: Double,
        transcriptText: String,
        markCount: Int,
        maxDuration: Double = defaultMaxDuration
    ) -> Bool {
        duration <= maxDuration
            && markCount == 0
            && transcriptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// 录音豆与充电仓电池健康估算（64 kbps Opus 连续录音估算约 8 小时满电续航）。
public enum BatteryHealthPolicy {
    public static let fullChargeHours: Double = 8.0
    public static let lowBatteryThreshold: Int = 20

    public static func estimatedRecordingHours(batteryPercent: Int?) -> Double? {
        guard let pct = batteryPercent else { return nil }
        let clamped = max(0, min(100, pct))
        return (Double(clamped) / 100.0) * fullChargeHours
    }

    public static func needsLowBatteryAlert(
        batteryPercent: Int?,
        isCharging: Bool,
        isRecording: Bool,
        threshold: Int = lowBatteryThreshold
    ) -> Bool {
        guard let pct = batteryPercent, !isCharging else { return false }
        if isRecording { return pct <= threshold }
        return pct <= max(10, threshold - 5)
    }
}

/// RSSI 雷达距离分档。
public enum ProximityBand: String, Sendable, Equatable {
    case withinArm
    case nearby
    case acrossRoom
    case distant
    case unknown

    public init(rssi: Int?) {
        guard let rssi else { self = .unknown; return }
        switch rssi {
        case (-55)...: self = .withinArm
        case -70..<(-55): self = .nearby
        case -82..<(-70): self = .acrossRoom
        default: self = .distant
        }
    }

    /// 0...1 归一化信号强度，用于驱动雷达圆环与进度视觉。
    public static func strength(rssi: Int?) -> Double {
        guard let rssi else { return 0 }
        let clamped = max(-95, min(-40, rssi))
        return Double(clamped + 95) / 55.0
    }
}

/// 随手现场笔记：在实时转写预览或复盘时给录音某时刻打上的短文字备注。
public struct FieldNote: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let offsetSeconds: Double
    public let text: String
    public let createdAt: Date

    public init(id: UUID = UUID(), offsetSeconds: Double, text: String, createdAt: Date = Date()) {
        self.id = id
        self.offsetSeconds = max(0, offsetSeconds)
        self.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        self.createdAt = createdAt
    }
}
