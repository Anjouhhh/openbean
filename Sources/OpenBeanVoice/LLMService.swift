// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Offline stub preserving `LLMService.Status`, `LLMService.Failure`, and pure helpers with no network transport.
public struct LLMService: Sendable {
    public let endpoint: URL
    public let apiKey: String?
    public let model: String
    public var dialect: Dialect = .standard

    public enum Dialect: String, Sendable, Equatable {
        case standard
        case deepseek
        case openai

        public static func inferred(from endpoint: URL) -> Dialect { .standard }

        func apply(_ body: inout [String: Any]) {
            switch self {
            case .standard: break
            case .deepseek:
                body["thinking"] = ["type": "disabled"]
            case .openai:
                if let m = body.removeValue(forKey: "max_tokens") { body["max_completion_tokens"] = m }
                body["reasoning_effort"] = "none"
            }
        }
    }

    public init(endpoint: URL, apiKey: String? = nil, model: String = "local") {
        self.endpoint = endpoint
        self.apiKey = apiKey.flatMap { $0.isEmpty ? nil : $0 }
        self.model = model
        self.dialect = Dialect.inferred(from: endpoint)
    }

    public var isLocal: Bool { Self.isLocal(endpoint) }

    public enum Failure: Error, CustomStringConvertible {
        case http(Int)
        case badResponse
        public var description: String {
            switch self {
            case let .http(c): return "HTTP \(c)"
            case .badResponse: return "bad response"
            }
        }
    }

    public static func isLocal(_ base: URL) -> Bool {
        guard let h = base.host?.lowercased() else { return true }
        if ["localhost", "127.0.0.1", "::1", "0.0.0.0"].contains(h) || h.hasSuffix(".local") { return true }
        let p = h.split(separator: ".").compactMap { Int($0) }
        guard p.count == 4 else { return false }
        return p[0] == 10 || p[0] == 127 || (p[0] == 192 && p[1] == 168) || (p[0] == 172 && (16...31).contains(p[1]))
    }

    static func url(_ base: URL, _ path: String) -> URL {
        let b = base.path.hasSuffix("/") ? String(base.path.dropLast()) : base.path
        return b.hasSuffix("/v1") ? base.appendingPathComponent(path) : base.appendingPathComponent("v1").appendingPathComponent(path)
    }

    static func reply(_ d: Data, maxTokens: Int) -> LLMReply? {
        guard let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let choice = (obj["choices"] as? [[String: Any]])?.first,
              let msg = choice["message"] as? [String: Any] else { return nil }
        let text: String
        if let s = msg["content"] as? String { text = s }
        else if let parts = msg["content"] as? [[String: Any]] { text = parts.compactMap { $0["text"] as? String }.joined() }
        else if msg["content"] is NSNull || msg["content"] == nil, msg["reasoning_content"] != nil || msg["reasoning"] != nil { text = "" }
        else { return nil }
        let reasoning = (msg["reasoning_content"] as? String) ?? (msg["reasoning"] as? String) ?? ""
        let usage = obj["usage"] as? [String: Any]
        let details = usage?["completion_tokens_details"] as? [String: Any]
        return LLMReply(text: text, finishReason: choice["finish_reason"] as? String, reasoningChars: reasoning.count,
                        completionTokens: int(usage?["completion_tokens"]), reasoningTokens: int(details?["reasoning_tokens"]),
                        maxTokens: maxTokens)
    }

    public enum Status: Equatable, Sendable {
        case ok
        case unauthorized
        case unreachable(String)
    }

    public static func check(_ base: URL, apiKey: String? = nil) async -> Status {
        .unreachable("offline")
    }

    public func check() async -> Status { .unreachable("offline") }

    public func contextLength() async -> Int? { nil }

    static func parseOllamaContext(_ obj: [String: Any]) -> Int? {
        if let params = obj["parameters"] as? String {
            for rawLine in params.split(whereSeparator: \.isNewline) {
                let parts = rawLine.split(whereSeparator: { $0.isWhitespace })
                if parts.count >= 2, parts[0] == "num_ctx", let n = Int(parts[1]), n > 0 {
                    return n
                }
            }
        }
        if let info = obj["model_info"] as? [String: Any] {
            for (k, v) in info where k.hasSuffix(".context_length") {
                if let n = int(v), n > 0 {
                    return min(n, 8192)
                }
            }
        }
        return nil
    }

    static func int(_ v: Any?) -> Int? {
        if let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() { return n.intValue }
        return nil
    }
}
