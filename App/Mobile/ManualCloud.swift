// SPDX-License-Identifier: Apache-2.0

import Foundation
#if canImport(Security)
import Security
#endif

// MARK: - Language & Localization

enum ManualCloudLanguage: Equatable, Sendable {
    case chinese
    case english

    static func current(preferredLanguages: [String] = Locale.preferredLanguages) -> ManualCloudLanguage {
        if let first = preferredLanguages.first?.lowercased(), first.hasPrefix("zh") {
            return .chinese
        }
        return .english
    }
}

enum ManualCloudCopy {
    static func pick(_ zh: String, _ en: String, language: ManualCloudLanguage = .current()) -> String {
        language == .chinese ? zh : en
    }

    static func entryButtonTitle(language: ManualCloudLanguage = .current()) -> String {
        pick("用我的 AI 整理", "Organize with My AI", language: language)
    }

    static func savedSectionTitle(language: ManualCloudLanguage = .current()) -> String {
        pick("我的 AI 整理", "My AI Note", language: language)
    }

    static func defaultInstructions(language: ManualCloudLanguage = .current()) -> String {
        pick(
            "请整理这段转写内容，提炼核心摘要、要点和待办事项。请严格依据原文，不要补充未提及的信息。",
            "Organize this transcript into a concise summary, key points, and action items. Stay strictly faithful to the source text and do not invent details.",
            language: language
        )
    }

    static func validationMessage(_ error: ManualCloudValidationError, language: ManualCloudLanguage = .current()) -> String {
        switch error {
        case .emptyEndpoint:
            return pick("请输入 HTTPS 接口地址。", "Enter an HTTPS API URL.", language: language)
        case .invalidEndpoint:
            return pick("接口地址格式无效。", "The API URL is invalid.", language: language)
        case .httpsRequired:
            return pick("仅支持 HTTPS 接口地址。", "Only HTTPS URLs are allowed.", language: language)
        case .userinfoNotAllowed:
            return pick("接口地址中不能包含用户名或密码。", "Userinfo is not allowed in the URL.", language: language)
        case .queryNotAllowed:
            return pick("接口地址中不能包含查询参数（?）。", "Query parameters (?) are not allowed in the URL.", language: language)
        case .fragmentNotAllowed:
            return pick("接口地址中不能包含片段标识（#）。", "Fragments (#) are not allowed in the URL.", language: language)
        case .emptyModel:
            return pick("请输入模型名称。", "Enter a model name.", language: language)
        case .invalidModel:
            return pick("模型名称包含无效字符。", "The model name contains invalid characters.", language: language)
        case .emptyAPIKey:
            return pick("请输入此接口地址对应的 API 密钥。", "Enter the API key for this endpoint.", language: language)
        case .invalidAPIKey:
            return pick("API 密钥包含无效控制字符。", "The API key contains invalid control characters.", language: language)
        case .staleAPIKeyForEndpoint:
            return pick("接口地址已更改，请重新输入新地址对应的 API 密钥。", "The endpoint changed. Enter the API key for the new endpoint.", language: language)
        case .emptyInstructions:
            return pick("请输入整理指令。", "Enter instructions before sending.", language: language)
        case .emptyTranscript:
            return pick("转写内容为空，无法发送。", "The transcript preview is empty.", language: language)
        }
    }

    static func errorMessage(_ error: ManualCloudError, language: ManualCloudLanguage = .current()) -> String {
        switch error {
        case let .validation(validation):
            return validationMessage(validation, language: language)
        case .cancelled:
            return pick("已取消发送。", "Request cancelled.", language: language)
        case let .redirectBlocked(code):
            return pick(
                "已拦截重定向响应（HTTP \(code)）。为保护密钥和转写文本，不会自动跳转。",
                "Blocked redirect response (HTTP \(code)). Redirects are disabled to protect your key and transcript.",
                language: language
            )
        case let .httpError(code):
            switch code {
            case 401, 403:
                return pick("认证失败（HTTP \(code)），请检查该接口地址的 API 密钥和权限。", "Authentication failed (HTTP \(code)). Check the API key and permissions for this endpoint.", language: language)
            case 404:
                return pick("接口路径或模型不存在（HTTP 404），请检查地址和模型名称。", "Endpoint or model not found (HTTP 404). Check the API URL and model name.", language: language)
            case 429:
                return pick("请求过于频繁或额度不足（HTTP 429），未自动重试。", "Rate limited or quota exceeded (HTTP 429). No automatic retry was performed.", language: language)
            case 500...599:
                return pick("远端服务暂时不可用（HTTP \(code)），未自动重试。", "Remote service error (HTTP \(code)). No automatic retry was performed.", language: language)
            default:
                return pick("请求失败（HTTP \(code)），未自动重试。", "Request failed (HTTP \(code)). No automatic retry was performed.", language: language)
            }
        case .invalidResponse:
            return pick("服务端返回了无法解析的响应格式。", "The server returned an unreadable response format.", language: language)
        case .emptyResponse:
            return pick("模型未返回文本内容。", "The model returned empty content.", language: language)
        case .responseTooLarge:
            return pick("服务端返回内容过大，已安全中止读取。", "The response exceeded the safe size limit.", language: language)
        case let .networkFailed(code):
            switch code {
            case URLError.timedOut.rawValue:
                return pick("请求超时，未自动重试。", "The request timed out. No automatic retry was performed.", language: language)
            case URLError.notConnectedToInternet.rawValue, URLError.networkConnectionLost.rawValue:
                return pick("网络不可用，未自动重试。", "No internet connection. No automatic retry was performed.", language: language)
            case URLError.secureConnectionFailed.rawValue,
                 URLError.serverCertificateHasBadDate.rawValue,
                 URLError.serverCertificateUntrusted.rawValue,
                 URLError.serverCertificateHasUnknownRoot.rawValue,
                 URLError.serverCertificateNotYetValid.rawValue:
                return pick("TLS 安全连接验证失败，已中止发送。", "TLS certificate verification failed. Request aborted.", language: language)
            default:
                return pick("网络请求失败（错误码 \(code)），未自动重试。", "Network request failed (code \(code)). No automatic retry was performed.", language: language)
            }
        case .storageFailed:
            return pick("本地存储操作失败。", "Local storage operation failed.", language: language)
        }
    }

    static func confirmationDisclosure(for snapshot: ManualCloudRequestSnapshot, language: ManualCloudLanguage = .current()) -> String {
        pick(
            "将向 \(snapshot.endpoint.canonicalString) 发送一次 HTTPS 请求（模型：\(snapshot.model)）。仅发送当前编辑后的整理指令（\(snapshot.instructionsCharacterCount) 字）和当前录音转写预览（\(snapshot.transcriptCharacterCount) 字），请求体共 \(snapshot.payloadByteCount) 字节。不会发送音频、词表、录音元数据或其他录音，也不会自动重试或跟随重定向。",
            "This will send one HTTPS request to \(snapshot.endpoint.canonicalString) using model \(snapshot.model). Only your edited instructions (\(snapshot.instructionsCharacterCount) chars) and this recording's edited transcript (\(snapshot.transcriptCharacterCount) chars) will be sent (\(snapshot.payloadByteCount) bytes total). No audio, glossary, recording metadata, or other recordings are sent, and no retries or redirects will occur.",
            language: language
        )
    }
}

// MARK: - Validation & Domain Types

enum ManualCloudValidationError: Error, Equatable, Sendable {
    case emptyEndpoint
    case invalidEndpoint
    case httpsRequired
    case userinfoNotAllowed
    case queryNotAllowed
    case fragmentNotAllowed
    case emptyModel
    case invalidModel
    case emptyAPIKey
    case invalidAPIKey
    case staleAPIKeyForEndpoint
    case emptyInstructions
    case emptyTranscript
}

enum ManualCloudError: Error, Equatable, Sendable {
    case validation(ManualCloudValidationError)
    case cancelled
    case redirectBlocked(statusCode: Int)
    case httpError(statusCode: Int)
    case invalidResponse
    case emptyResponse
    case responseTooLarge
    case networkFailed(code: Int)
    case storageFailed
}

struct ManualCloudEndpoint: Equatable, Hashable, Sendable {
    let url: URL
    let canonicalString: String
    let host: String

    init(rawValue: String) throws {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw ManualCloudValidationError.emptyEndpoint
        }
        guard !trimmed.unicodeScalars.contains(where: {
            $0.value <= 0x20 || $0.value == 0x7F || $0 == "\\" || CharacterSet.whitespacesAndNewlines.contains($0)
        }) else {
            throw ManualCloudValidationError.invalidEndpoint
        }
        guard var components = URLComponents(string: trimmed) else {
            throw ManualCloudValidationError.invalidEndpoint
        }
        guard let scheme = components.scheme?.lowercased(), !scheme.isEmpty else {
            throw ManualCloudValidationError.invalidEndpoint
        }
        guard scheme == "https" else {
            throw ManualCloudValidationError.httpsRequired
        }
        if components.user != nil
            || components.password != nil
            || components.percentEncodedUser != nil
            || components.percentEncodedPassword != nil
            || Self.authorityContainsAtSign(trimmed)
        {
            throw ManualCloudValidationError.userinfoNotAllowed
        }
        if components.query != nil || components.percentEncodedQuery != nil || trimmed.contains("?") {
            throw ManualCloudValidationError.queryNotAllowed
        }
        if components.fragment != nil || components.percentEncodedFragment != nil || trimmed.contains("#") {
            throw ManualCloudValidationError.fragmentNotAllowed
        }
        guard let rawHost = components.host, !rawHost.isEmpty else {
            throw ManualCloudValidationError.invalidEndpoint
        }
        let loweredHost = rawHost.lowercased()
        if !loweredHost.contains(":") {
            guard loweredHost != ".",
                  loweredHost != "..",
                  !loweredHost.hasPrefix("."),
                  !loweredHost.hasSuffix("."),
                  !loweredHost.contains("..")
            else {
                throw ManualCloudValidationError.invalidEndpoint
            }
            components.host = loweredHost
        } else if let encodedHost = components.percentEncodedHost {
            components.percentEncodedHost = encodedHost.lowercased()
        }
        if let port = components.port {
            guard (1...65535).contains(port) else {
                throw ManualCloudValidationError.invalidEndpoint
            }
            if port == 443 {
                components.port = nil
            }
        }
        components.scheme = "https"

        guard let finalURL = components.url,
              finalURL.scheme == "https",
              let finalHost = finalURL.host,
              !finalHost.isEmpty,
              finalURL.user == nil,
              finalURL.password == nil,
              finalURL.query == nil,
              finalURL.fragment == nil
        else {
            throw ManualCloudValidationError.invalidEndpoint
        }

        self.url = finalURL
        self.canonicalString = finalURL.absoluteString
        self.host = finalHost.lowercased()
    }

    private static func authorityContainsAtSign(_ raw: String) -> Bool {
        guard let schemeRange = raw.range(of: "://") else { return false }
        let afterScheme = raw[schemeRange.upperBound...]
        let authorityEnd = afterScheme.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? afterScheme.endIndex
        return afterScheme[..<authorityEnd].contains("@")
    }
}

private func containsControlCharacters(_ text: String) -> Bool {
    text.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7F }
}

struct ManualCloudBoundAPIKey: Equatable, Sendable {
    let endpoint: ManualCloudEndpoint
    let value: String

    init(rawValue: String, boundTo endpoint: ManualCloudEndpoint) throws {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw ManualCloudValidationError.emptyAPIKey
        }
        guard !containsControlCharacters(trimmed) else {
            throw ManualCloudValidationError.invalidAPIKey
        }
        self.endpoint = endpoint
        self.value = trimmed
    }
}

extension ManualCloudBoundAPIKey: CustomStringConvertible, CustomDebugStringConvertible {
    var description: String {
        "ManualCloudBoundAPIKey(host: \(endpoint.host), value: <redacted>)"
    }

    var debugDescription: String { description }
}

// MARK: - OpenAI-Compatible Payload & Immutable Request Snapshot

struct ManualCloudChatMessage: Codable, Equatable, Sendable {
    let role: String
    let content: String
}

struct ManualCloudChatRequestPayload: Codable, Equatable, Sendable {
    let model: String
    let messages: [ManualCloudChatMessage]
    let stream: Bool
}

struct ManualCloudRequestSnapshot: Equatable, Sendable, Identifiable {
    let id: UUID
    let createdAt: Date
    let endpoint: ManualCloudEndpoint
    let model: String
    let apiKey: ManualCloudBoundAPIKey
    let instructions: String
    let transcript: String
    let payloadData: Data

    var payloadByteCount: Int { payloadData.count }
    var instructionsCharacterCount: Int { instructions.count }
    var transcriptCharacterCount: Int { transcript.count }

    static func make(
        endpointRaw: String,
        modelRaw: String,
        apiKeyRaw: String,
        apiKeyBoundEndpoint: ManualCloudEndpoint?,
        instructionsRaw: String,
        transcriptRaw: String,
        id: UUID = UUID(),
        createdAt: Date = Date()
    ) throws -> ManualCloudRequestSnapshot {
        let endpoint = try ManualCloudEndpoint(rawValue: endpointRaw)

        let model = modelRaw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else {
            throw ManualCloudValidationError.emptyModel
        }
        guard !containsControlCharacters(model) else {
            throw ManualCloudValidationError.invalidModel
        }

        let trimmedKey = apiKeyRaw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            throw ManualCloudValidationError.emptyAPIKey
        }
        guard let boundEndpoint = apiKeyBoundEndpoint, boundEndpoint == endpoint else {
            throw ManualCloudValidationError.staleAPIKeyForEndpoint
        }
        let boundKey = try ManualCloudBoundAPIKey(rawValue: trimmedKey, boundTo: endpoint)

        let instructions = instructionsRaw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !instructions.isEmpty else {
            throw ManualCloudValidationError.emptyInstructions
        }

        let transcript = transcriptRaw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !transcript.isEmpty else {
            throw ManualCloudValidationError.emptyTranscript
        }

        let payload = ManualCloudChatRequestPayload(
            model: model,
            messages: [
                ManualCloudChatMessage(role: "system", content: instructions),
                ManualCloudChatMessage(role: "user", content: transcript),
            ],
            stream: false
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let payloadData = try encoder.encode(payload)

        return ManualCloudRequestSnapshot(
            id: id,
            createdAt: createdAt,
            endpoint: endpoint,
            model: model,
            apiKey: boundKey,
            instructions: instructions,
            transcript: transcript,
            payloadData: payloadData
        )
    }

    static let httpMethod = "POST"
    static let authorizationHeaderName = "Authorization"
    static let nonSecretHeaders: [(name: String, value: String)] = [
        ("Accept", "application/json"),
        ("Content-Type", "application/json"),
    ]
    static let previewAllowedHeaderNames: Set<String> = ["accept", "content-type"]
    static let redactedAuthorizationHeader = (name: authorizationHeaderName, value: "Bearer ••••")

    func makeURLRequest() -> URLRequest {
        var request = URLRequest(url: endpoint.url)
        request.httpMethod = Self.httpMethod
        request.httpShouldHandleCookies = false
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        for header in Self.nonSecretHeaders {
            request.setValue(header.value, forHTTPHeaderField: header.name)
        }
        request.setValue("Bearer \(apiKey.value)", forHTTPHeaderField: Self.authorizationHeaderName)
        request.httpBody = payloadData
        return request
    }

    /// Single header-redaction pipeline used by `redactedRequestPreview()`: keeps only explicitly
    /// allowlisted non-secret headers (canonicalizing names) and replaces any `Authorization` header
    /// (matched case-insensitively) with the static redacted mask. Unknown or secret headers are
    /// omitted and authorization header values are never copied into the preview.
    static func redactHeadersForPreview(_ headers: [(name: String, value: String)]) -> [(name: String, value: String)] {
        let canonicalNames = Dictionary(
            nonSecretHeaders.map { ($0.name.lowercased(), $0.name) },
            uniquingKeysWith: { first, _ in first }
        )
        var safeByLowered: [String: (name: String, value: String)] = [:]
        var hasAuthorization = false
        for (name, value) in headers {
            let lowered = name.lowercased()
            if lowered == authorizationHeaderName.lowercased() {
                hasAuthorization = true
            } else if previewAllowedHeaderNames.contains(lowered) {
                safeByLowered[lowered] = (name: canonicalNames[lowered] ?? name, value: value)
            }
        }
        var result = Array(safeByLowered.values)
        if hasAuthorization {
            result.append(redactedAuthorizationHeader)
        }
        return result.sorted { $0.name.lowercased() < $1.name.lowercased() }
    }

    /// Renders the exact outbound HTTP request for inspection without reading `apiKey.value`.
    func redactedRequestPreview() -> String {
        let previewHeaders = Self.redactHeadersForPreview(
            Self.nonSecretHeaders + [(name: Self.authorizationHeaderName, value: "")]
        )
        let head = ["\(Self.httpMethod) \(endpoint.canonicalString)"]
            + previewHeaders.map { "\($0.name): \($0.value)" }
        return head.joined(separator: "\n") + "\n\n" + String(decoding: payloadData, as: UTF8.self)
    }
}

extension ManualCloudRequestSnapshot: CustomStringConvertible, CustomDebugStringConvertible {
    var description: String {
        "ManualCloudRequestSnapshot(host: \(endpoint.host), model: \(model), payloadBytes: \(payloadByteCount))"
    }

    var debugDescription: String { description }
}

// MARK: - Settings Persistence & Endpoint-Bound Keychain Store

struct ManualCloudSavedSettings: Equatable, Sendable {
    var endpoint: String
    var model: String
}

final class ManualCloudSettingsStore: @unchecked Sendable {
    private let defaults: UserDefaults
    private let prefix: String

    init(defaults: UserDefaults = .standard, prefix: String = "manualCloud.") {
        self.defaults = defaults
        self.prefix = prefix
    }

    private var endpointKey: String { prefix + "endpoint" }
    private var modelKey: String { prefix + "model" }
    private var legacyInstructionsKey: String { prefix + "instructions" }

    func load() -> ManualCloudSavedSettings {
        if defaults.object(forKey: legacyInstructionsKey) != nil {
            defaults.removeObject(forKey: legacyInstructionsKey)
        }
        return ManualCloudSavedSettings(
            endpoint: defaults.string(forKey: endpointKey) ?? "",
            model: defaults.string(forKey: modelKey) ?? ""
        )
    }

    func save(_ settings: ManualCloudSavedSettings) {
        defaults.set(settings.endpoint, forKey: endpointKey)
        defaults.set(settings.model, forKey: modelKey)
        defaults.removeObject(forKey: legacyInstructionsKey)
    }

    func clear() {
        defaults.removeObject(forKey: endpointKey)
        defaults.removeObject(forKey: modelKey)
        defaults.removeObject(forKey: legacyInstructionsKey)
    }
}

enum ManualCloudKeyStoreError: Error, Equatable, Sendable {
    case operationFailed(Int32)
}

protocol ManualCloudKeyStore: Sendable {
    func loadKey(for endpoint: ManualCloudEndpoint) -> String?
    func saveKey(_ key: String, for endpoint: ManualCloudEndpoint) throws
    func deleteKey(for endpoint: ManualCloudEndpoint) throws
    func deleteAllKeys() throws
}

#if canImport(Security)
struct ManualCloudKeychainStore: ManualCloudKeyStore {
    static let defaultService = "dev.openbean.manual-cloud.api-key"

    let service: String

    init(service: String = defaultService) {
        self.service = service
    }

    static func baseQuery(service: String = defaultService, endpoint: ManualCloudEndpoint) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: endpoint.canonicalString,
        ]
    }

    static func addQuery(service: String = defaultService, endpoint: ManualCloudEndpoint, keyData: Data) -> [String: Any] {
        var query = baseQuery(service: service, endpoint: endpoint)
        query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        query[kSecValueData as String] = keyData
        return query
    }

    static func readQuery(service: String = defaultService, endpoint: ManualCloudEndpoint) -> [String: Any] {
        var query = baseQuery(service: service, endpoint: endpoint)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        return query
    }

    static func deleteAllQuery(service: String = defaultService) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
        ]
    }

    func loadKey(for endpoint: ManualCloudEndpoint) -> String? {
        var result: CFTypeRef?
        let status = SecItemCopyMatching(Self.readQuery(service: service, endpoint: endpoint) as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    private func deleteItems(matching query: [String: Any]) throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw ManualCloudKeyStoreError.operationFailed(status)
        }
    }

    func saveKey(_ key: String, for endpoint: ManualCloudEndpoint) throws {
        try deleteItems(matching: Self.baseQuery(service: service, endpoint: endpoint))
        guard !key.isEmpty else { return }
        let query = Self.addQuery(service: service, endpoint: endpoint, keyData: Data(key.utf8))
        let addStatus = SecItemAdd(query as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw ManualCloudKeyStoreError.operationFailed(addStatus)
        }
    }

    func deleteKey(for endpoint: ManualCloudEndpoint) throws {
        try deleteItems(matching: Self.baseQuery(service: service, endpoint: endpoint))
    }

    func deleteAllKeys() throws {
        try deleteItems(matching: Self.deleteAllQuery(service: service))
    }
}
#endif

// MARK: - Form Draft State Machine (Stale Key Prevention)

struct ManualCloudDraft: Equatable, Sendable {
    var endpointText: String
    var modelText: String
    var apiKeyText: String
    private(set) var keyBoundEndpoint: ManualCloudEndpoint?
    private(set) var hasStoredKeyForCurrentEndpoint: Bool
    private(set) var staleKeyClearedNotice: Bool
    var instructionsText: String
    var transcriptText: String

    var parsedEndpoint: ManualCloudEndpoint? {
        try? ManualCloudEndpoint(rawValue: endpointText)
    }

    var endpointValidationError: ManualCloudValidationError? {
        let trimmed = endpointText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        do {
            _ = try ManualCloudEndpoint(rawValue: trimmed)
            return nil
        } catch let error as ManualCloudValidationError {
            return error
        } catch {
            return .invalidEndpoint
        }
    }

    static func load(
        initialTranscript: String,
        defaultInstructions: String = ManualCloudCopy.defaultInstructions(),
        settingsStore: ManualCloudSettingsStore,
        keyStore: ManualCloudKeyStore
    ) -> ManualCloudDraft {
        let saved = settingsStore.load()
        var draft = ManualCloudDraft(
            endpointText: saved.endpoint,
            modelText: saved.model,
            apiKeyText: "",
            keyBoundEndpoint: nil,
            hasStoredKeyForCurrentEndpoint: false,
            staleKeyClearedNotice: false,
            instructionsText: defaultInstructions,
            transcriptText: initialTranscript
        )
        _ = draft.loadStoredKey(for: try? ManualCloudEndpoint(rawValue: saved.endpoint), keyStore: keyStore)
        return draft
    }

    mutating func updateEndpoint(_ newText: String, keyStore: ManualCloudKeyStore) {
        endpointText = newText
        let newEndpoint = try? ManualCloudEndpoint(rawValue: newText)
        guard newEndpoint != keyBoundEndpoint else { return }

        let hadKey = !apiKeyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        clearKeyState()
        if !loadStoredKey(for: newEndpoint, keyStore: keyStore) {
            staleKeyClearedNotice = hadKey
        }
    }

    mutating func updateAPIKey(_ newText: String) {
        apiKeyText = newText
        hasStoredKeyForCurrentEndpoint = false
        staleKeyClearedNotice = false
        if let validEndpoint = try? ManualCloudEndpoint(rawValue: endpointText),
           !newText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            keyBoundEndpoint = validEndpoint
        } else {
            keyBoundEndpoint = nil
        }
    }

    func buildSnapshot(id: UUID = UUID(), createdAt: Date = Date()) throws -> ManualCloudRequestSnapshot {
        try ManualCloudRequestSnapshot.make(
            endpointRaw: endpointText,
            modelRaw: modelText,
            apiKeyRaw: apiKeyText,
            apiKeyBoundEndpoint: keyBoundEndpoint,
            instructionsRaw: instructionsText,
            transcriptRaw: transcriptText,
            id: id,
            createdAt: createdAt
        )
    }

    mutating func persistConfiguration(
        for snapshot: ManualCloudRequestSnapshot,
        settingsStore: ManualCloudSettingsStore,
        keyStore: ManualCloudKeyStore
    ) throws {
        settingsStore.save(
            ManualCloudSavedSettings(
                endpoint: snapshot.endpoint.canonicalString,
                model: snapshot.model
            )
        )
        try keyStore.saveKey(snapshot.apiKey.value, for: snapshot.endpoint)
        hasStoredKeyForCurrentEndpoint = (parsedEndpoint == snapshot.endpoint)
    }

    mutating func forgetCurrentKey(keyStore: ManualCloudKeyStore) throws {
        if let validEndpoint = parsedEndpoint {
            try keyStore.deleteKey(for: validEndpoint)
        }
        clearKeyState()
    }

    mutating func forgetAllSaved(
        defaultInstructions: String = ManualCloudCopy.defaultInstructions(),
        settingsStore: ManualCloudSettingsStore,
        keyStore: ManualCloudKeyStore
    ) throws {
        settingsStore.clear()
        try keyStore.deleteAllKeys()
        endpointText = ""
        modelText = ""
        clearKeyState()
        instructionsText = defaultInstructions
    }

    private mutating func clearKeyState() {
        apiKeyText = ""
        keyBoundEndpoint = nil
        hasStoredKeyForCurrentEndpoint = false
        staleKeyClearedNotice = false
    }

    private mutating func loadStoredKey(for endpoint: ManualCloudEndpoint?, keyStore: ManualCloudKeyStore) -> Bool {
        guard let endpoint,
              let storedKey = keyStore.loadKey(for: endpoint),
              !storedKey.isEmpty
        else {
            return false
        }
        apiKeyText = storedKey
        keyBoundEndpoint = endpoint
        hasStoredKeyForCurrentEndpoint = true
        staleKeyClearedNotice = false
        return true
    }
}

// MARK: - Ephemeral HTTP Client (No Redirects, No Cookies, No Retries, No Logs)

final class ManualCloudNoRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

struct ManualCloudResult: Equatable, Sendable {
    let text: String
    let model: String
    let endpointHost: String
    let receivedAt: Date
}

enum ManualCloudClient {
    static let maxResponseBytes = 2 * 1024 * 1024
    /// Non-streaming replies send no bytes until the model finishes, so the idle timeout must cover the whole generation.
    static let defaultRequestTimeout: TimeInterval = 300
    static let defaultResourceTimeout: TimeInterval = 600

    static func makeEphemeralConfiguration(
        protocolClasses: [URLProtocol.Type]? = nil,
        requestTimeout: TimeInterval = defaultRequestTimeout,
        resourceTimeout: TimeInterval = defaultResourceTimeout
    ) -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.waitsForConnectivity = false
        config.timeoutIntervalForRequest = requestTimeout
        config.timeoutIntervalForResource = resourceTimeout
        if let protocolClasses {
            config.protocolClasses = protocolClasses.map { $0 as AnyClass }
        }
        return config
    }

    static func send(
        _ snapshot: ManualCloudRequestSnapshot,
        protocolClasses: [URLProtocol.Type]? = nil,
        requestTimeout: TimeInterval = defaultRequestTimeout,
        resourceTimeout: TimeInterval = defaultResourceTimeout
    ) async throws -> ManualCloudResult {
        if Task.isCancelled {
            throw ManualCloudError.cancelled
        }

        let config = makeEphemeralConfiguration(
            protocolClasses: protocolClasses,
            requestTimeout: requestTimeout,
            resourceTimeout: resourceTimeout
        )
        let delegate = ManualCloudNoRedirectDelegate()
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        let request = snapshot.makeURLRequest()
        let data: Data
        let statusCode: Int
        do {
            let (bytes, response) = try await session.bytes(for: request, delegate: delegate)
            if Task.isCancelled {
                throw ManualCloudError.cancelled
            }
            guard let http = response as? HTTPURLResponse else {
                throw ManualCloudError.invalidResponse
            }
            try validateStatusCode(http.statusCode)
            if http.expectedContentLength > Int64(maxResponseBytes) {
                throw ManualCloudError.responseTooLarge
            }

            var buffer = Data()
            if http.expectedContentLength > 0 {
                buffer.reserveCapacity(Int(min(http.expectedContentLength, 65_536)))
            }
            for try await byte in bytes {
                if Task.isCancelled {
                    throw ManualCloudError.cancelled
                }
                if buffer.count >= maxResponseBytes {
                    throw ManualCloudError.responseTooLarge
                }
                buffer.append(byte)
            }
            data = buffer
            statusCode = http.statusCode
        } catch let error as ManualCloudError {
            throw error
        } catch is CancellationError {
            throw ManualCloudError.cancelled
        } catch let urlError as URLError {
            if urlError.code == .cancelled {
                throw ManualCloudError.cancelled
            }
            throw ManualCloudError.networkFailed(code: urlError.code.rawValue)
        } catch {
            throw ManualCloudError.networkFailed(code: -1)
        }

        let literalText = try parseResponse(data: data, statusCode: statusCode)
        return ManualCloudResult(
            text: literalText,
            model: snapshot.model,
            endpointHost: snapshot.endpoint.host,
            receivedAt: Date()
        )
    }

    private static func validateStatusCode(_ statusCode: Int) throws {
        if (300...399).contains(statusCode) {
            throw ManualCloudError.redirectBlocked(statusCode: statusCode)
        }
        guard (200...299).contains(statusCode) else {
            throw ManualCloudError.httpError(statusCode: statusCode)
        }
    }

    static func parseResponse(data: Data, statusCode: Int) throws -> String {
        try validateStatusCode(statusCode)
        guard data.count <= maxResponseBytes else {
            throw ManualCloudError.responseTooLarge
        }

        let decoded: ManualCloudChatResponsePayload
        do {
            decoded = try JSONDecoder().decode(ManualCloudChatResponsePayload.self, from: data)
        } catch {
            throw ManualCloudError.invalidResponse
        }

        guard let firstChoice = decoded.choices.first else {
            throw ManualCloudError.invalidResponse
        }
        guard let literalText = firstChoice.message.content?.literalText else {
            throw ManualCloudError.emptyResponse
        }
        guard !literalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ManualCloudError.emptyResponse
        }
        return literalText
    }
}

private struct ManualCloudChatResponsePayload: Decodable {
    let choices: [ManualCloudChatChoice]
}

private struct ManualCloudChatChoice: Decodable {
    let message: ManualCloudChatResponseMessage
}

private struct ManualCloudChatResponseMessage: Decodable {
    let content: ManualCloudMessageContent?
}

private struct ManualCloudContentPart: Decodable {
    let type: String?
    let text: String?
}

private enum ManualCloudMessageContent: Decodable {
    case text(String)
    case parts([ManualCloudContentPart])
    case null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let string = try? container.decode(String.self) {
            self = .text(string)
        } else if let parts = try? container.decode([ManualCloudContentPart].self) {
            self = .parts(parts)
        } else {
            throw DecodingError.typeMismatch(
                ManualCloudMessageContent.self,
                DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Unsupported content value")
            )
        }
    }

    var literalText: String? {
        switch self {
        case let .text(string):
            return string
        case let .parts(parts):
            return parts.compactMap { part in
                if let type = part.type, type != "text" { return nil }
                return part.text
            }.joined()
        case .null:
            return nil
        }
    }
}

// MARK: - Local Result Persistence Inside Recording Folder

struct ManualCloudSavedResult: Codable, Equatable, Sendable {
    let text: String
    let model: String
    let endpointHost: String
    let savedAt: Date
    /// Shown on the result only: how many transcript characters were sent. Absent in older files.
    var sentCharacterCount: Int? = nil
}

enum ManualCloudResultStore {
    static let fileName = "manual-cloud-result.json"

    static func fileURL(in folder: URL) -> URL {
        folder.appendingPathComponent(fileName)
    }

    static func load(in folder: URL) -> ManualCloudSavedResult? {
        let url = fileURL(in: folder)
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(ManualCloudSavedResult.self, from: data)
    }

    static func save(_ result: ManualCloudSavedResult, in folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(result)
        let url = fileURL(in: folder)
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: url, options: .atomic)
        #endif
    }

    static func delete(in folder: URL) throws {
        let url = fileURL(in: folder)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.removeItem(at: url)
    }
}

// MARK: - Lossless Display Blocks

/// One displayable slice of outbound text for lazy rendering.
/// Each block keeps its visible text plus the exact line separator that followed it (if any),
/// so `ManualCloudDisplayBlock.rejoin(ManualCloudDisplayBlock.split(text)) == text`.
struct ManualCloudDisplayBlock: Equatable, Hashable, Identifiable, Sendable {
    static let defaultMaxBlockLength = 1_000

    let id: Int
    let text: String
    let trailingNewline: String

    var isBlankLine: Bool { text.isEmpty && !trailingNewline.isEmpty }

    static func rejoin(_ blocks: [ManualCloudDisplayBlock]) -> String {
        var result = ""
        result.reserveCapacity(blocks.reduce(0) { $0 + $1.text.utf8.count + $1.trailingNewline.utf8.count })
        for block in blocks {
            result.append(block.text)
            result.append(block.trailingNewline)
        }
        return result
    }

    static func split(_ text: String, maxBlockLength: Int = defaultMaxBlockLength) -> [ManualCloudDisplayBlock] {
        guard !text.isEmpty else { return [] }
        let limit = max(1, maxBlockLength)
        let preferredFloor = limit / 2

        var blocks: [ManualCloudDisplayBlock] = []
        var lineStart = text.startIndex
        var cursor = text.startIndex

        func appendLine(_ line: Substring, trailingNewline: String) {
            if line.isEmpty {
                blocks.append(ManualCloudDisplayBlock(id: blocks.count, text: "", trailingNewline: trailingNewline))
                return
            }

            var chunkStart = line.startIndex
            while chunkStart < line.endIndex {
                var chunkEnd = chunkStart
                var count = 0
                var lastBreakEnd: String.Index?

                while chunkEnd < line.endIndex && count < limit {
                    let ch = line[chunkEnd]
                    let next = line.index(after: chunkEnd)
                    count += 1
                    if count > preferredFloor && isPreferredBreakAfter(ch) {
                        lastBreakEnd = next
                    }
                    chunkEnd = next
                }

                if chunkEnd == line.endIndex {
                    blocks.append(
                        ManualCloudDisplayBlock(
                            id: blocks.count,
                            text: String(line[chunkStart..<chunkEnd]),
                            trailingNewline: trailingNewline
                        )
                    )
                    break
                }

                let splitEnd = lastBreakEnd ?? chunkEnd
                blocks.append(
                    ManualCloudDisplayBlock(
                        id: blocks.count,
                        text: String(line[chunkStart..<splitEnd]),
                        trailingNewline: ""
                    )
                )
                chunkStart = splitEnd
            }
        }

        while cursor < text.endIndex {
            let ch = text[cursor]
            let next = text.index(after: cursor)
            if ch.isNewline {
                appendLine(text[lineStart..<cursor], trailingNewline: String(ch))
                lineStart = next
            }
            cursor = next
        }

        if lineStart < text.endIndex {
            appendLine(text[lineStart..<text.endIndex], trailingNewline: "")
        }

        return blocks
    }

    private static func isPreferredBreakAfter(_ character: Character) -> Bool {
        if character.isWhitespace { return true }
        switch character {
        case ".", "!", "?", ";", "。", "！", "？", "；", "…":
            return true
        default:
            return false
        }
    }
}
