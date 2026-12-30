// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Offline stub preserving `Polisher` API compatibility with no network transport.
public final class Polisher: @unchecked Sendable {
    public struct Result {
        public let text: String
        public let ms: Double
        public let fellBack: Bool
    }

    public static let defaultPrompt = """
    你是语音输入法的润色器。
    """

    public init(endpoint: URL, apiKey: String? = nil, model: String = "local", prompt: String = Polisher.defaultPrompt,
                glossary: [String] = []) {}

    public static func isLocal(_ base: URL) -> Bool { LLMService.isLocal(base) }

    static func url(_ base: URL, _ path: String) -> URL { LLMService.url(base, path) }

    public func resetContext() {}

    public typealias Status = LLMService.Status

    public static func check(_ base: URL, apiKey: String? = nil) async -> Status {
        .unreachable("offline")
    }

    public static func isUp(_ base: URL, apiKey: String? = nil) async -> Bool {
        false
    }

    public func polish(_ raw: String) async -> Result {
        Result(text: raw, ms: 0, fellBack: true)
    }
}
