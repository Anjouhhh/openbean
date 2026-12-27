// SPDX-License-Identifier: Apache-2.0

import Foundation

/// How synced audio is transcribed into timestamped sentences.
public enum TranscriptionEngine: String, Codable, CaseIterable, Sendable, Hashable {
    /// On-device SenseVoice via sherpa-onnx (100% offline, private).
    case onDevice
    /// Upload synced audio to an OpenAI-compatible `/v1/audio/transcriptions` API.
    case cloudAPI
}

/// Presets for OpenAI-compatible cloud audio transcription APIs.
public struct CloudASRPreset: Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    public let endpoint: String
    public let models: [String]
    public let keyPage: String?

    public static let openai = CloudASRPreset(
        id: "openai", name: "OpenAI",
        endpoint: "https://api.openai.com/v1/audio/transcriptions",
        models: ["whisper-1", "gpt-4o-mini-transcribe", "gpt-4o-transcribe"],
        keyPage: "https://platform.openai.com/api-keys"
    )
    public static let groq = CloudASRPreset(
        id: "groq", name: "Groq",
        endpoint: "https://api.groq.com/openai/v1/audio/transcriptions",
        models: ["whisper-large-v3-turbo", "whisper-large-v3"],
        keyPage: "https://console.groq.com/keys"
    )
    public static let siliconflow = CloudASRPreset(
        id: "siliconflow", name: "SiliconFlow",
        endpoint: "https://api.siliconflow.cn/v1/audio/transcriptions",
        models: ["FunAudioLLM/SenseVoiceSmall", "TeleAI/TeleSpeechASR"],
        keyPage: "https://cloud.siliconflow.cn/account/ak"
    )
    public static let custom = CloudASRPreset(
        id: "custom", name: "Custom",
        endpoint: "", models: [], keyPage: nil
    )

    public static let all: [CloudASRPreset] = [.openai, .groq, .siliconflow, .custom]
    public static func with(id: String) -> CloudASRPreset? { all.first { $0.id == id } }
    public var isCustom: Bool { id == Self.custom.id }
}

/// Persistent status of a recording in the automatic cloud audio upload queue.
public enum UploadTaskStatus: Codable, Equatable, Sendable {
    case pending
    case uploading
    case uploaded(at: Date, remoteId: String?)
    case failed(error: String, attempts: Int, nextRetryAt: Date?)

    public var isDone: Bool {
        if case .uploaded = self { return true }
        return false
    }

    public var isActiveOrPending: Bool {
        switch self {
        case .pending, .uploading: return true
        default: return false
        }
    }

    public var isFailed: Bool {
        if case .failed = self { return true }
        return false
    }
}

public struct UploadQueueItem: Codable, Equatable, Sendable, Identifiable {
    public var id: UInt32 { recordingId }
    public var recordingId: UInt32
    public var status: UploadTaskStatus
    public var enqueuedAt: Date
    public var audioSizeBytes: Int64?

    public init(recordingId: UInt32, status: UploadTaskStatus = .pending, enqueuedAt: Date = Date(), audioSizeBytes: Int64? = nil) {
        self.recordingId = recordingId
        self.status = status
        self.enqueuedAt = enqueuedAt
        self.audioSizeBytes = audioSizeBytes
    }
}

/// Pure scheduling, retry, network-gating, and retention-safety rules for audio uploads.
public enum UploadPolicy {
    public static let maxAutoAttempts = 8

    public enum BlockReason: Equatable, Sendable {
        case offline
        case waitingForWifi
    }

    /// Exponential backoff between failed upload attempts: 30s, 60s, 2m, 4m, 8m, 16m, capped at 30m.
    public static func retryDelay(attempts: Int) -> TimeInterval {
        let clamped = max(1, attempts)
        let seconds = 30.0 * pow(2.0, Double(clamped - 1))
        return min(seconds, 30 * 60)
    }

    /// Whether an upload can start under the current network conditions.
    public static func blockReason(wifiOnly: Bool, online: Bool, onWifi: Bool) -> BlockReason? {
        guard online else { return .offline }
        if wifiOnly && !onWifi { return .waitingForWifi }
        return nil
    }

    /// Whether an item is eligible to be picked up right now.
    public static func isReady(_ item: UploadQueueItem, now: Date = Date()) -> Bool {
        switch item.status {
        case .pending:
            return true
        case let .failed(_, attempts, nextRetry):
            guard attempts < maxAutoAttempts else { return false }
            if let nextRetry, now < nextRetry { return false }
            return true
        case .uploading, .uploaded:
            return false
        }
    }

    /// Returns true if local `audio.ogg` must be preserved because an upload has not succeeded yet.
    public static func protectsLocalAudio(_ item: UploadQueueItem?) -> Bool {
        guard let item else { return false }
        return !item.status.isDone
    }

    /// Transitions an item after an upload failure.
    public static func markFailed(_ item: UploadQueueItem, error: String, now: Date = Date()) -> UploadQueueItem {
        let prevAttempts: Int
        if case let .failed(_, n, _) = item.status { prevAttempts = n } else { prevAttempts = 0 }
        let attempts = prevAttempts + 1
        let nextRetry: Date? = attempts < maxAutoAttempts ? now.addingTimeInterval(retryDelay(attempts: attempts)) : nil
        var copy = item
        copy.status = .failed(error: error, attempts: attempts, nextRetryAt: nextRetry)
        return copy
    }
}
