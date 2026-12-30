// SPDX-License-Identifier: Apache-2.0

import Foundation

/// How synced audio is transcribed into timestamped sentences.
public enum TranscriptionEngine: String, Codable, CaseIterable, Sendable, Hashable {
    /// On-device SenseVoice via sherpa-onnx (offline, local).
    case onDevice
    /// Retained for decoding legacy UserDefaults values; never activated in the offline build.
    case cloudAPI
}

/// Retained for API compatibility with `Support.swift`; contains no endpoint URLs.
public struct CloudASRPreset: Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    public let endpoint: String
    public let models: [String]
    public let keyPage: String?

    public static let openai = CloudASRPreset(id: "openai", name: "OpenAI", endpoint: "", models: [], keyPage: nil)
    public static let groq = CloudASRPreset(id: "groq", name: "Groq", endpoint: "", models: [], keyPage: nil)
    public static let siliconflow = CloudASRPreset(id: "siliconflow", name: "SiliconFlow", endpoint: "", models: [], keyPage: nil)
    public static let custom = CloudASRPreset(id: "custom", name: "Custom", endpoint: "", models: [], keyPage: nil)

    public static let all: [CloudASRPreset] = [.openai, .groq, .siliconflow, .custom]
    public static func with(id: String) -> CloudASRPreset? { nil }
    public var isCustom: Bool { id == Self.custom.id }
}
