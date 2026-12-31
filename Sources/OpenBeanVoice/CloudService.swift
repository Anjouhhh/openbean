// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Retained for API compatibility; contains no endpoint URLs.
public struct CloudPreset: Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    public let endpoint: String
    public let models: [String]
    public let keyPage: String?
    public var dialect: LLMService.Dialect = .standard

    public static let deepseek = CloudPreset(id: "deepseek", name: "DeepSeek", endpoint: "", models: [], keyPage: nil, dialect: .deepseek)
    public static let qwen = CloudPreset(id: "qwen", name: "Qwen", endpoint: "", models: [], keyPage: nil, dialect: .standard)
    public static let openai = CloudPreset(id: "openai", name: "OpenAI", endpoint: "", models: [], keyPage: nil, dialect: .openai)
    public static let openrouter = CloudPreset(id: "openrouter", name: "OpenRouter", endpoint: "", models: [], keyPage: nil)
    public static let custom = CloudPreset(id: "custom", name: "Custom", endpoint: "", models: [], keyPage: nil)

    public static let all: [CloudPreset] = [.custom]

    public static func with(id: String) -> CloudPreset? { nil }

    public var isCustom: Bool { id == Self.custom.id }
}

public enum LLMConnectionProblem: Sendable, Equatable {
    case invalidAddress
    case pointsToThisDevice
    case needsHTTPS
    case badKey
    case noCredit
    case rateLimited
    case modelNotFound(suggestions: [String])
    case offline
    case localNetwork(denied: Bool)
    case cannotFindHost
    case cannotConnect
    case timedOut
    case secureConnection
    case server(Int)
    case unexpected(Int)
    case other(String)
}

/// Offline stub: legacy automatic LLM connection tests are disabled at source.
public enum LLMConnectionTest {
    public static func run(_ service: LLMService, onPhone: Bool) async -> LLMConnectionProblem? {
        .offline
    }

    public static func precheck(_ endpoint: URL, onPhone: Bool) -> LLMConnectionProblem? {
        guard let scheme = endpoint.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = endpoint.host?.lowercased(), !host.isEmpty else { return .invalidAddress }
        if onPhone, ["localhost", "127.0.0.1", "::1", "0.0.0.0"].contains(host) { return .pointsToThisDevice }
        if scheme == "http", !LLMService.isLocal(endpoint) { return .needsHTTPS }
        return nil
    }

    public static func classify(status: Int, body: Data?, model: String) -> LLMConnectionProblem {
        let text = body.map { String(decoding: $0, as: UTF8.self).lowercased() } ?? ""
        let mentionsModel = text.contains("model") && (text.contains("not found") || text.contains("not exist")
            || text.contains("does not exist") || text.contains("invalid") || text.contains("unknown") || text.contains("not a valid")
            || text.contains("model_not_found") || text.contains("no endpoints"))
        let mentionsCredit = ["insufficient_quota", "insufficient balance", "insufficient credits", "credit_balance",
                              "quota", "balance", "billing", "credits"].contains { text.contains($0) }
        switch status {
        case 401, 403: return mentionsCredit ? .noCredit : .badKey
        case 402: return .noCredit
        case 429: return mentionsCredit ? .noCredit : .rateLimited
        case 400, 404, 422: return mentionsModel ? .modelNotFound(suggestions: []) : .unexpected(status)
        case 500...599: return .server(status)
        default: return .unexpected(status)
        }
    }

    public static func classify(_ error: Error, endpoint: URL) -> LLMConnectionProblem {
        let lan = LLMService.isLocal(endpoint)
        guard let u = error as? URLError else { return .other(error.localizedDescription) }
        switch u.code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff:
            return lan ? .localNetwork(denied: false) : .offline
        case .timedOut:
            return lan ? .localNetwork(denied: false) : .timedOut
        case .cannotConnectToHost:
            return lan ? .localNetwork(denied: false) : .cannotConnect
        case .cannotFindHost, .dnsLookupFailed:
            return .cannotFindHost
        case .appTransportSecurityRequiresSecureConnection:
            return .needsHTTPS
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid,
             .serverCertificateHasUnknownRoot, .clientCertificateRejected, .clientCertificateRequired:
            return .secureConnection
        case .badURL, .unsupportedURL:
            return .invalidAddress
        default:
            return .other(u.localizedDescription)
        }
    }

    static func modelIDs(_ d: Data) -> [String] {
        guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [] }
        let list = (o["data"] as? [[String: Any]]) ?? (o["models"] as? [[String: Any]]) ?? []
        return list.compactMap { ($0["id"] as? String) ?? ($0["name"] as? String) ?? ($0["model"] as? String) }
    }

    static func suggestions(for model: String, in listed: [String]) -> [String] {
        let m = model.lowercased()
        let stem = m.split(whereSeparator: { "-/:._".contains($0) }).first.map(String.init) ?? m
        let close = listed.filter { id in
            let i = id.lowercased()
            return i.contains(m) || m.contains(i) || (!stem.isEmpty && i.contains(stem))
        }
        return Array((close.isEmpty ? listed : close).prefix(3))
    }
}
