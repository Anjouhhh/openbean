// SPDX-License-Identifier: Apache-2.0

import CryptoKit
import Foundation
import Security

/// Errors returned when a 03.5x / 03.6x recorder refuses commands before binding-key authentication.
public enum RecorderBindingError: Error, Equatable, CustomStringConvertible {
    /// Device answered a protected command (`1B/0E`, `1A/0E`, `1A/07`, etc.) with a single `0xFF` byte.
    case unauthorized
    /// Device answered with `0xFE` (recorder is unbound and has no binding key).
    case unbound
    /// Existing credentials file would be overwritten unless `overwrite: true` is passed.
    case alreadyExists(String)
    /// Malformed credentials JSON or key hex.
    case invalidCredentials

    public var description: String {
        switch self {
        case .unauthorized:
            return "Recorder refused the command (0xFF): firmware requires binding-key authentication."
        case .unbound:
            return "Recorder is not bound (0xFE): bind the recorder first."
        case let .alreadyExists(path):
            return "Binding credentials already exist at \(path)."
        case .invalidCredentials:
            return "Invalid binding credentials (expected JSON with accountId and 64-char bindingKeyHex)."
        }
    }
}

/// Persistent binding credentials for firmware 03.5x / 03.6x (`0B/87` -> `0B/88` bind, `0B/8B` per-connection auth).
/// Firmware 04.82 does not require binding credentials.
public struct BindingCredentials: Equatable, Sendable {
    /// 40 ASCII characters chosen by the host at bind time (vendor app uses hex).
    public let accountId: String
    /// 32 bytes: HKDF-SHA256 of the ECDH secret from `0B/88`.
    public let key: [UInt8]

    public init(accountId: String, key: [UInt8]) {
        self.accountId = accountId
        self.key = key
    }

    public var keyHex: String { RecorderBinding.compactHex(key) }

    /// `~/Library/Application Support/openbean/d3200-auth.json`.
    public static var defaultURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("openbean/d3200-auth.json")
    }

    /// Parse `{"accountId": "…", "bindingKeyHex": "…64 hex chars…"}`.
    public static func parseJSON(_ data: Data) -> BindingCredentials? {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let acc = j["accountId"] as? String, !acc.isEmpty, acc.utf8.count <= 250,
              let hex = j["bindingKeyHex"] as? String, hex.utf8.count == 64 else { return nil }
        var key: [UInt8] = []
        key.reserveCapacity(32)
        var i = hex.startIndex
        while i < hex.endIndex {
            let n = hex.index(i, offsetBy: 2)
            guard let b = UInt8(hex[i..<n], radix: 16) else { return nil }
            key.append(b)
            i = n
        }
        return BindingCredentials(accountId: acc, key: key)
    }

    public static func parseJSON(_ string: String) -> BindingCredentials? {
        parseJSON(Data(string.utf8))
    }

    public func encodedJSON(pretty: Bool = false) throws -> Data {
        let obj: [String: Any] = ["accountId": accountId, "bindingKeyHex": keyHex]
        let opts: JSONSerialization.WritingOptions = pretty ? [.prettyPrinted, .sortedKeys] : [.sortedKeys]
        return try JSONSerialization.data(withJSONObject: obj, options: opts)
    }

    #if os(iOS)
    private static var keychainService: String {
        if let bundleId = Bundle.main.bundleIdentifier, !bundleId.isEmpty {
            return "\(bundleId).recorder-binding"
        }
        return "openbean.recorder-binding"
    }

    private static let keychainAccount = "d3200-auth"

    private static func keychainBaseQuery() -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecAttrSynchronizable as String: false,
        ]
    }
    #endif

    public static func load(from url: URL = defaultURL) -> BindingCredentials? {
        #if os(iOS)
        _ = url
        var q = keychainBaseQuery()
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let d = out as? Data else { return nil }
        return parseJSON(d)
        #else
        guard let d = try? Data(contentsOf: url) else { return nil }
        return parseJSON(d)
        #endif
    }

    public static func exists(at url: URL = defaultURL) -> Bool {
        #if os(iOS)
        _ = url
        return load() != nil
        #else
        FileManager.default.fileExists(atPath: url.path)
        #endif
    }

    /// Writes binding credentials. On iOS, stores only in the non-synchronizable device-only Keychain
    /// (accessible after first unlock for background BLE) with no disk fallback.
    /// On other platforms, writes owner-only (`0o600`) JSON credentials.
    /// Refuses to overwrite existing credentials unless `overwrite: true`.
    public func save(to url: URL = defaultURL, overwrite: Bool = false) throws {
        #if os(iOS)
        _ = url
        let json = try encodedJSON()
        var addQuery = Self.keychainBaseQuery()
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        addQuery[kSecValueData as String] = json
        let status = SecItemAdd(addQuery as CFDictionary, nil)
        if status == errSecDuplicateItem {
            guard overwrite else {
                throw RecorderBindingError.alreadyExists("Keychain")
            }
            let updateAttrs: [String: Any] = [
                kSecValueData as String: json,
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            ]
            let updateStatus = SecItemUpdate(Self.keychainBaseQuery() as CFDictionary, updateAttrs as CFDictionary)
            guard updateStatus == errSecSuccess else {
                throw LinkError.missing("could not update binding credentials in Keychain (\(updateStatus))")
            }
            return
        }
        guard status == errSecSuccess else {
            throw LinkError.missing("could not save binding credentials in Keychain (\(status))")
        }
        #else
        if !overwrite, FileManager.default.fileExists(atPath: url.path) {
            throw RecorderBindingError.alreadyExists(url.path)
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let json = try encodedJSON()
        if overwrite, FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        guard FileManager.default.createFile(atPath: url.path, contents: json, attributes: [.posixPermissions: 0o600]) else {
            throw LinkError.missing("could not write \(url.path)")
        }
        #endif
    }

    public static func remove(at url: URL = defaultURL) throws {
        #if os(iOS)
        _ = url
        var q = keychainBaseQuery()
        q[kSecAttrSynchronizable as String] = kSecAttrSynchronizableAny
        let status = SecItemDelete(q as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw LinkError.missing("could not remove binding credentials from Keychain (\(status))")
        }
        #else
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.removeItem(at: url)
        #endif
    }
}

/// Namespace for 03.5x / 03.6x binding-key authentication payloads and response checks.
/// Named `RecorderBinding` (not `Binding`) to avoid colliding with `SwiftUI.Binding` in app targets.
public enum RecorderBinding {
    /// Result byte of `0B/8B`.
    public enum AuthResult: Equatable, Sendable, CustomStringConvertible {
        case ok              // 00
        case rejected        // FF: wrong key, or timestamp too far from recorder's clock
        case noKeyOnDevice   // FD: recorder is not bound with a key
        case other(UInt8)    // FE and anything else

        public init(code: UInt8) {
            switch code {
            case 0x00: self = .ok
            case 0xFF: self = .rejected
            case 0xFD: self = .noKeyOnDevice
            default: self = .other(code)
            }
        }

        public var description: String {
            switch self {
            case .ok: return "ok"
            case .rejected: return "rejected (0xFF)"
            case .noKeyOnDevice: return "noKeyOnDevice (0xFD)"
            case let .other(c): return String(format: "other (0x%02X)", c)
            }
        }
    }

    static func compactHex(_ b: [UInt8]) -> String { b.map { String(format: "%02x", $0) }.joined() }

    public static func randomAccountId() -> String {
        var b = [UInt8](repeating: 0, count: 20)
        _ = SecRandomCopyBytes(kSecRandomDefault, b.count, &b)
        return compactHex(b)
    }

    /// `0B/87` key bind: `01 | len | accountId | timestamp u32 LE | 41 | P-256 public key (65, uncompressed)`.
    public static func bindPayload(accountId: String, timestamp: UInt32, publicKey: [UInt8]) -> [UInt8] {
        let id = Array(accountId.utf8)
        return [0x01, UInt8(id.count)] + id + u32le(timestamp) + [UInt8(publicKey.count)] + publicKey
    }

    /// `0B/88` payload: `01 | 41 | device public key (65) | 20 | ECDH secret (32)`.
    public static func parseBindConfirm(_ p: [UInt8]) -> (devicePublicKey: [UInt8], shared: [UInt8])? {
        guard p.count >= 100, p[1] == 0x41, p[67] == 0x20 else { return nil }
        return (Array(p[2..<67]), Array(p[68..<100]))
    }

    /// Same HKDF parameters as `2E/01` session key derivation.
    public static func deriveKey(shared: [UInt8]) -> [UInt8] {
        SessionCrypto.hkdf(shared, salt: [1, 2, 3], info: [1, 2, 3], length: 32)
    }

    /// `0B/8B`: `len | AES-256-CTR(key, nonce, accountId ‖ timestamp u32 LE) | 10 | nonce (16)`.
    public static func authPayload(_ c: BindingCredentials, timestamp: UInt32, nonce: [UInt8]) throws -> [UInt8] {
        let ct = try AESCTR.apply(key: c.key, iv: nonce, data: Array(c.accountId.utf8) + u32le(timestamp))
        return [UInt8(ct.count)] + ct + [UInt8(nonce.count)] + nonce
    }

    /// Checks whether a file-list reply payload is a one-byte refusal (`0xFF` unauthorized or `0xFE` unbound)
    /// rather than a valid list or an empty `1B/0E` fallback trigger.
    public static func listRefusalError(payload: [UInt8]) -> RecorderBindingError? {
        guard payload.count == 1 else { return nil }
        switch payload[0] {
        case 0xFF: return .unauthorized
        case 0xFE: return .unbound
        default: return nil
        }
    }
}

extension D3200Session {
    /// Sends `0B/8B` when credentials are configured; a no-op otherwise (firmware 04.82 needs none).
    @discardableResult
    public func authenticateIfConfigured(credentials: BindingCredentials? = BindingCredentials.load()) async -> RecorderBinding.AuthResult? {
        authResult = nil
        guard let c = credentials else { return nil }
        var nonce = [UInt8](repeating: 0, count: 16)
        guard SecRandomCopyBytes(kSecRandomDefault, nonce.count, &nonce) == errSecSuccess,
              let payload = try? RecorderBinding.authPayload(c, timestamp: UInt32(Date().timeIntervalSince1970), nonce: nonce),
              let r = try? await link.request(Frame.encode(type: 0x0B, id: 0x8B, payload: payload), label: "0B/8B", match: {
                  $0.type == 0x0B && $0.id == 0x8B
              }), let code = r.payload.first else { return nil }
        authResult = RecorderBinding.AuthResult(code: code)
        return authResult
    }

    /// Binds an unbound 03.5x / 03.6x recorder to this host and returns the new credentials.
    /// Waits for the user to press the charging-case button (`0B/88` confirmation).
    public func bind(accountId: String = RecorderBinding.randomAccountId(), timeout: Double = 60) async throws -> BindingCredentials {
        let priv = P256.KeyAgreement.PrivateKey()
        let payload = RecorderBinding.bindPayload(accountId: accountId, timestamp: UInt32(Date().timeIntervalSince1970),
                                                  publicKey: Array(priv.publicKey.x963Representation))
        let r = try await link.request(Frame.encode(type: 0x0B, id: 0x87, payload: payload), timeout: timeout, label: "0B/87 → 0B/88") {
            $0.type == 0x0B && ($0.id == 0x88 || ($0.id == 0x87 && !$0.isSuccess))
        }
        guard r.id == 0x88, let c = RecorderBinding.parseBindConfirm(Array(r.payload)) else {
            throw LinkError.missing("0B/88 (bind refused or unexpected reply: \(r))")
        }
        let peer = try P256.KeyAgreement.PublicKey(x963Representation: c.devicePublicKey)
        let mine = try priv.sharedSecretFromKeyAgreement(with: peer).withUnsafeBytes { Array($0) }
        guard mine == c.shared else { throw LinkError.missing("matching ECDH secret in 0B/88") }
        return BindingCredentials(accountId: accountId, key: RecorderBinding.deriveKey(shared: c.shared))
    }
}
