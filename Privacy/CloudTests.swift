// SPDX-License-Identifier: Apache-2.0

import Foundation
#if canImport(Security)
import Security
#endif
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

// MARK: - Lightweight Test Harness

private final class TestRunner {
    private var passed = 0
    private var failed = 0

    func run(_ name: String, _ body: () throws -> Void) {
        do {
            try body()
            passed += 1
            print("PASS: \(name)")
        } catch {
            failed += 1
            print("FAIL: \(name) -> \(error)")
        }
    }

    func runAsync(_ name: String, _ body: () async throws -> Void) async {
        do {
            try await body()
            passed += 1
            print("PASS: \(name)")
        } catch {
            failed += 1
            print("FAIL: \(name) -> \(error)")
        }
    }

    func finish() -> Never {
        print("ManualCloud tests: \(passed) passed, \(failed) failed")
        exit(failed == 0 ? 0 : 1)
    }
}

private struct AssertionFailure: Error, CustomStringConvertible {
    let description: String
}

private func expect(_ condition: Bool, _ message: String, file: StaticString = #file, line: UInt = #line) throws {
    guard condition else {
        throw AssertionFailure(description: "\(file):\(line): \(message)")
    }
}

private func expectEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String = "", file: StaticString = #file, line: UInt = #line) throws {
    guard actual == expected else {
        let detail = message.isEmpty ? "" : " (\(message))"
        throw AssertionFailure(description: "\(file):\(line): expected \(expected), got \(actual)\(detail)")
    }
}

private func expectThrows<E: Error & Equatable>(_ expected: E, _ message: String = "", file: StaticString = #file, line: UInt = #line, _ body: () throws -> Void) throws {
    do {
        try body()
        throw AssertionFailure(description: "\(file):\(line): expected error \(expected), but no error was thrown \(message)")
    } catch let error as E {
        try expectEqual(error, expected, message, file: file, line: line)
    } catch {
        throw AssertionFailure(description: "\(file):\(line): expected error \(expected), got \(error) \(message)")
    }
}

private func expectThrowsAsync<E: Error & Equatable>(_ expected: E, _ message: String = "", file: StaticString = #file, line: UInt = #line, _ body: () async throws -> Void) async throws {
    do {
        try await body()
        throw AssertionFailure(description: "\(file):\(line): expected error \(expected), but no error was thrown \(message)")
    } catch let error as E {
        try expectEqual(error, expected, message, file: file, line: line)
    } catch {
        throw AssertionFailure(description: "\(file):\(line): expected error \(expected), got \(error) \(message)")
    }
}

// MARK: - Test Doubles (No Real Keychain, No Real Network)

private final class InMemoryKeyStore: ManualCloudKeyStore, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: String] = [:]

    func loadKey(for endpoint: ManualCloudEndpoint) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return storage[endpoint.canonicalString]
    }

    func saveKey(_ key: String, for endpoint: ManualCloudEndpoint) throws {
        lock.lock()
        defer { lock.unlock() }
        if key.isEmpty {
            storage.removeValue(forKey: endpoint.canonicalString)
        } else {
            storage[endpoint.canonicalString] = key
        }
    }

    func deleteKey(for endpoint: ManualCloudEndpoint) throws {
        lock.lock()
        defer { lock.unlock() }
        storage.removeValue(forKey: endpoint.canonicalString)
    }

    func deleteAllKeys() throws {
        lock.lock()
        defer { lock.unlock() }
        storage.removeAll()
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return storage.count
    }
}

private struct RecordedWireRequest: Sendable {
    let url: URL?
    let method: String?
    let headers: [String: String]
    let body: Data?
    let httpShouldHandleCookies: Bool
    let cachePolicy: URLRequest.CachePolicy
}

private enum MockProtocolOutcome: Sendable {
    case http(statusCode: Int, headers: [String: String], body: Data)
    case chunkedHTTP(statusCode: Int, headers: [String: String], chunk: Data, chunkCount: Int)
    case error(URLError)
    case delayedHTTP(delayNanoseconds: UInt64, statusCode: Int, body: Data)
    case delayedBodyHTTP(delayNanoseconds: UInt64, statusCode: Int, body: Data)
}

private final class MockURLProtocolState: @unchecked Sendable {
    private let lock = NSLock()
    private var handler: (@Sendable (RecordedWireRequest) -> MockProtocolOutcome)?
    private var requests: [RecordedWireRequest] = []

    func reset(handler: @escaping @Sendable (RecordedWireRequest) -> MockProtocolOutcome) {
        lock.lock()
        defer { lock.unlock() }
        self.requests = []
        self.handler = handler
    }

    func recordAndFetchHandler(_ request: RecordedWireRequest) -> (@Sendable (RecordedWireRequest) -> MockProtocolOutcome)? {
        lock.lock()
        defer { lock.unlock() }
        self.requests.append(request)
        return self.handler
    }

    func recordedRequests() -> [RecordedWireRequest] {
        lock.lock()
        defer { lock.unlock() }
        return requests
    }
}

private final class MockURLProtocol: URLProtocol {
    private static let sharedState = MockURLProtocolState()
    private var cancelled = false
    private let cancelLock = NSLock()

    static func reset(handler: @escaping @Sendable (RecordedWireRequest) -> MockProtocolOutcome) {
        sharedState.reset(handler: handler)
    }

    static func recordedRequests() -> [RecordedWireRequest] {
        sharedState.recordedRequests()
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        let captured = RecordedWireRequest(
            url: request.url,
            method: request.httpMethod,
            headers: request.allHTTPHeaderFields ?? [:],
            body: Self.readBody(from: request),
            httpShouldHandleCookies: request.httpShouldHandleCookies,
            cachePolicy: request.cachePolicy
        )

        guard let activeHandler = Self.sharedState.recordAndFetchHandler(captured) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotLoadFromNetwork))
            return
        }

        let outcome = activeHandler(captured)
        switch outcome {
        case let .http(statusCode, headers, body):
            deliverHTTP(statusCode: statusCode, headers: headers, body: body)
        case let .chunkedHTTP(statusCode, headers, chunk, chunkCount):
            let response = makeHTTPResponse(statusCode: statusCode, headers: headers)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            DispatchQueue.global().async { [weak self] in
                guard let self else { return }
                for _ in 0..<chunkCount {
                    if self.isStopped { return }
                    self.client?.urlProtocol(self, didLoad: chunk)
                }
                if !self.isStopped {
                    self.client?.urlProtocolDidFinishLoading(self)
                }
            }
        case let .error(urlError):
            client?.urlProtocol(self, didFailWithError: urlError)
        case let .delayedHTTP(delayNanoseconds, statusCode, body):
            let seconds = Double(delayNanoseconds) / 1_000_000_000.0
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { [weak self] in
                guard let self, !self.isStopped else { return }
                self.deliverHTTP(statusCode: statusCode, headers: ["Content-Type": "application/json"], body: body)
            }
        case let .delayedBodyHTTP(delayNanoseconds, statusCode, body):
            let response = makeHTTPResponse(statusCode: statusCode, headers: ["Content-Type": "application/json"])
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            let seconds = Double(delayNanoseconds) / 1_000_000_000.0
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { [weak self] in
                guard let self, !self.isStopped else { return }
                self.client?.urlProtocol(self, didLoad: body)
                self.client?.urlProtocolDidFinishLoading(self)
            }
        }
    }

    override func stopLoading() {
        cancelLock.lock()
        cancelled = true
        cancelLock.unlock()
    }

    private var isStopped: Bool {
        cancelLock.lock()
        defer { cancelLock.unlock() }
        return cancelled
    }

    private func makeHTTPResponse(statusCode: Int, headers: [String: String]) -> HTTPURLResponse {
        let url = request.url ?? URL(string: "https://invalid.local")!
        return HTTPURLResponse(
            url: url,
            statusCode: statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: headers
        )!
    }

    private func deliverHTTP(statusCode: Int, headers: [String: String], body: Data) {
        let response = makeHTTPResponse(statusCode: statusCode, headers: headers)
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if !body.isEmpty {
            client?.urlProtocol(self, didLoad: body)
        }
        client?.urlProtocolDidFinishLoading(self)
    }

    private static func readBody(from request: URLRequest) -> Data? {
        if let body = request.httpBody {
            return body
        }
        guard let stream = request.httpBodyStream else {
            return nil
        }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count > 0 {
                data.append(buffer, count: count)
            } else {
                break
            }
        }
        return data
    }
}

// MARK: - Test Suite Entry Point

@main
struct CloudTestsMain {
    static func main() async {
        let runner = TestRunner()

        // 1. Endpoint validation: HTTPS only, reject userinfo/query/fragment/control chars
        runner.run("endpoint validation accepts canonical HTTPS URLs") {
            let standard = try ManualCloudEndpoint(rawValue: "  https://api.openai.com/v1/chat/completions  ")
            try expectEqual(standard.canonicalString, "https://api.openai.com/v1/chat/completions")
            try expectEqual(standard.host, "api.openai.com")

            let normalized = try ManualCloudEndpoint(rawValue: "HTTPS://API.OpenAI.COM:443/v1/chat/completions")
            try expectEqual(normalized, standard)
            try expectEqual(normalized.canonicalString, "https://api.openai.com/v1/chat/completions")

            let customPort = try ManualCloudEndpoint(rawValue: "https://gateway.example.com:8443/openai/chat/completions")
            try expectEqual(customPort.canonicalString, "https://gateway.example.com:8443/openai/chat/completions")
            try expectEqual(customPort.host, "gateway.example.com")
        }

        runner.run("endpoint validation rejects non-HTTPS, userinfo, query, fragment, and malformed URLs") {
            try expectThrows(ManualCloudValidationError.emptyEndpoint) {
                _ = try ManualCloudEndpoint(rawValue: "   \n ")
            }
            try expectThrows(ManualCloudValidationError.httpsRequired) {
                _ = try ManualCloudEndpoint(rawValue: "http://api.openai.com/v1/chat/completions")
            }
            try expectThrows(ManualCloudValidationError.httpsRequired) {
                _ = try ManualCloudEndpoint(rawValue: "file:///etc/passwd")
            }
            try expectThrows(ManualCloudValidationError.httpsRequired) {
                _ = try ManualCloudEndpoint(rawValue: "ftp://api.example.com/v1/chat/completions")
            }
            try expectThrows(ManualCloudValidationError.userinfoNotAllowed) {
                _ = try ManualCloudEndpoint(rawValue: "https://user:secret@api.openai.com/v1/chat/completions")
            }
            try expectThrows(ManualCloudValidationError.userinfoNotAllowed) {
                _ = try ManualCloudEndpoint(rawValue: "https://user@api.openai.com/v1/chat/completions")
            }
            try expectThrows(ManualCloudValidationError.userinfoNotAllowed) {
                _ = try ManualCloudEndpoint(rawValue: "https://@api.openai.com/v1/chat/completions")
            }
            try expectThrows(ManualCloudValidationError.queryNotAllowed) {
                _ = try ManualCloudEndpoint(rawValue: "https://api.openai.com/v1/chat/completions?api-version=2025")
            }
            try expectThrows(ManualCloudValidationError.queryNotAllowed) {
                _ = try ManualCloudEndpoint(rawValue: "https://api.openai.com/v1/chat/completions?")
            }
            try expectThrows(ManualCloudValidationError.fragmentNotAllowed) {
                _ = try ManualCloudEndpoint(rawValue: "https://api.openai.com/v1/chat/completions#section")
            }
            try expectThrows(ManualCloudValidationError.fragmentNotAllowed) {
                _ = try ManualCloudEndpoint(rawValue: "https://api.openai.com/v1/chat/completions#")
            }
            try expectThrows(ManualCloudValidationError.invalidEndpoint) {
                _ = try ManualCloudEndpoint(rawValue: "https:///v1/chat/completions")
            }
            try expectThrows(ManualCloudValidationError.invalidEndpoint) {
                _ = try ManualCloudEndpoint(rawValue: "https://evil.com\\@api.openai.com/v1/chat/completions")
            }
            try expectThrows(ManualCloudValidationError.invalidEndpoint) {
                _ = try ManualCloudEndpoint(rawValue: "https://api.openai.com/v1/chat completions")
            }
            try expectThrows(ManualCloudValidationError.invalidEndpoint) {
                _ = try ManualCloudEndpoint(rawValue: "api.openai.com/v1/chat/completions")
            }
        }

        // 2. Request snapshot validation, minimal payload, redaction
        runner.run("request snapshot builds exact OpenAI Chat Completions payload with zero extra data") {
            let endpoint = try ManualCloudEndpoint(rawValue: "https://api.example.com/v1/chat/completions")
            let snapshot = try ManualCloudRequestSnapshot.make(
                endpointRaw: "https://api.example.com/v1/chat/completions",
                modelRaw: "  gpt-4o-mini ",
                apiKeyRaw: "  sk-test-secret-123  ",
                apiKeyBoundEndpoint: endpoint,
                instructionsRaw: "  Summarize concisely.  ",
                transcriptRaw: "  Alice met Bob about the Q3 plan.  "
            )

            try expectEqual(snapshot.endpoint, endpoint)
            try expectEqual(snapshot.model, "gpt-4o-mini")
            try expectEqual(snapshot.apiKey.value, "sk-test-secret-123")
            try expectEqual(snapshot.instructions, "Summarize concisely.")
            try expectEqual(snapshot.transcript, "Alice met Bob about the Q3 plan.")

            let jsonObject = try JSONSerialization.jsonObject(with: snapshot.payloadData) as? [String: Any]
            try expect(jsonObject != nil, "payload must be valid JSON object")
            try expectEqual(Set(jsonObject!.keys), Set(["model", "messages", "stream"]), "payload must contain only model, messages, stream")
            try expectEqual(jsonObject?["model"] as? String, "gpt-4o-mini")
            try expectEqual(jsonObject?["stream"] as? Bool, false)

            let messages = jsonObject?["messages"] as? [[String: String]]
            try expectEqual(messages?.count, 2)
            try expectEqual(messages?[0]["role"], "system")
            try expectEqual(messages?[0]["content"], "Summarize concisely.")
            try expectEqual(messages?[1]["role"], "user")
            try expectEqual(messages?[1]["content"], "Alice met Bob about the Q3 plan.")

            let request = snapshot.makeURLRequest()
            try expectEqual(request.url, endpoint.url)
            try expectEqual(request.httpMethod, "POST")
            try expectEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer sk-test-secret-123")
            try expectEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
            try expectEqual(request.value(forHTTPHeaderField: "Accept"), "application/json")
            try expectEqual(request.httpShouldHandleCookies, false)
            try expectEqual(request.cachePolicy, .reloadIgnoringLocalAndRemoteCacheData)
            try expectEqual(request.httpBody, snapshot.payloadData)

            // Ensure descriptions never leak secrets or transcript text.
            try expect(!snapshot.apiKey.description.contains("sk-test-secret-123"), "API key description must redact secret")
            try expect(!snapshot.description.contains("sk-test-secret-123"), "Snapshot description must redact secret")
            try expect(!snapshot.description.contains("Alice met Bob"), "Snapshot description must redact transcript")
        }

        runner.run("request snapshot rejects stale key binding, control characters, and empty fields") {
            let endpointA = try ManualCloudEndpoint(rawValue: "https://api.openai.com/v1/chat/completions")
            let endpointB = try ManualCloudEndpoint(rawValue: "https://api.deepseek.com/chat/completions")

            try expectThrows(ManualCloudValidationError.staleAPIKeyForEndpoint) {
                _ = try ManualCloudRequestSnapshot.make(
                    endpointRaw: endpointB.canonicalString,
                    modelRaw: "deepseek-chat",
                    apiKeyRaw: "sk-openai-key",
                    apiKeyBoundEndpoint: endpointA,
                    instructionsRaw: "Summarize",
                    transcriptRaw: "Hello"
                )
            }
            try expectThrows(ManualCloudValidationError.invalidAPIKey) {
                _ = try ManualCloudRequestSnapshot.make(
                    endpointRaw: endpointA.canonicalString,
                    modelRaw: "gpt-4o-mini",
                    apiKeyRaw: "sk-good\r\nX-Injected: evil",
                    apiKeyBoundEndpoint: endpointA,
                    instructionsRaw: "Summarize",
                    transcriptRaw: "Hello"
                )
            }
            try expectThrows(ManualCloudValidationError.emptyModel) {
                _ = try ManualCloudRequestSnapshot.make(
                    endpointRaw: endpointA.canonicalString,
                    modelRaw: "   ",
                    apiKeyRaw: "sk-good",
                    apiKeyBoundEndpoint: endpointA,
                    instructionsRaw: "Summarize",
                    transcriptRaw: "Hello"
                )
            }
            try expectThrows(ManualCloudValidationError.emptyInstructions) {
                _ = try ManualCloudRequestSnapshot.make(
                    endpointRaw: endpointA.canonicalString,
                    modelRaw: "gpt-4o-mini",
                    apiKeyRaw: "sk-good",
                    apiKeyBoundEndpoint: endpointA,
                    instructionsRaw: " \n ",
                    transcriptRaw: "Hello"
                )
            }
            try expectThrows(ManualCloudValidationError.emptyTranscript) {
                _ = try ManualCloudRequestSnapshot.make(
                    endpointRaw: endpointA.canonicalString,
                    modelRaw: "gpt-4o-mini",
                    apiKeyRaw: "sk-good",
                    apiKeyBoundEndpoint: endpointA,
                    instructionsRaw: "Summarize",
                    transcriptRaw: "   "
                )
            }
        }

        // 3. Stale key prevention, settings persistence, forget, and Keychain query attributes
        runner.run("draft prevents stale key forwarding on endpoint edits and supports exact-endpoint binding & forget") {
            let suiteName = "dev.openbean.manualcloud.tests.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suiteName)!
            defer { defaults.removePersistentDomain(forName: suiteName) }

            let settingsStore = ManualCloudSettingsStore(defaults: defaults)
            let keyStore = InMemoryKeyStore()

            let endpointA = try ManualCloudEndpoint(rawValue: "https://api.openai.com/v1/chat/completions")
            let endpointAPath2 = try ManualCloudEndpoint(rawValue: "https://api.openai.com/v2/chat/completions")
            let endpointB = try ManualCloudEndpoint(rawValue: "https://api.deepseek.com/chat/completions")

            settingsStore.save(ManualCloudSavedSettings(
                endpoint: endpointA.canonicalString,
                model: "gpt-4o-mini"
            ))
            // Simulate a legacy persisted instructions key to verify load ignores and scrubs it.
            defaults.set("Legacy leaked prompt about Alice", forKey: "manualCloud.instructions")
            try keyStore.saveKey("sk-key-for-A", for: endpointA)
            try keyStore.saveKey("sk-key-for-B", for: endpointB)

            // Loading restores A's endpoint, model, and exact key, but always uses default instructions and scrubs legacy key.
            var draft = ManualCloudDraft.load(
                initialTranscript: "Initial transcript text",
                defaultInstructions: "Default prompt",
                settingsStore: settingsStore,
                keyStore: keyStore
            )
            try expectEqual(draft.endpointText, endpointA.canonicalString)
            try expectEqual(draft.modelText, "gpt-4o-mini")
            try expectEqual(draft.apiKeyText, "sk-key-for-A")
            try expectEqual(draft.keyBoundEndpoint, endpointA)
            try expectEqual(draft.hasStoredKeyForCurrentEndpoint, true)
            try expectEqual(draft.instructionsText, "Default prompt")
            try expectEqual(defaults.object(forKey: "manualCloud.instructions") == nil, true, "legacy instructions key must be scrubbed")

            // Editing even the path clears A's key immediately so it cannot leak to another path on the same host.
            draft.updateEndpoint(endpointAPath2.canonicalString, keyStore: keyStore)
            try expectEqual(draft.apiKeyText, "")
            try expectEqual(draft.keyBoundEndpoint, nil)
            try expectEqual(draft.hasStoredKeyForCurrentEndpoint, false)
            try expectEqual(draft.staleKeyClearedNotice, true)
            try expectThrows(ManualCloudValidationError.emptyAPIKey) {
                _ = try draft.buildSnapshot()
            }

            // Switching to endpoint B loads ONLY B's saved key.
            draft.updateEndpoint(endpointB.canonicalString, keyStore: keyStore)
            try expectEqual(draft.apiKeyText, "sk-key-for-B")
            try expectEqual(draft.keyBoundEndpoint, endpointB)
            try expectEqual(draft.hasStoredKeyForCurrentEndpoint, true)
            try expectEqual(draft.staleKeyClearedNotice, false)

            // Typing a new unsaved key for B and then editing endpoint to C clears the unsaved key too.
            draft.updateAPIKey("sk-unsaved-B")
            try expectEqual(draft.hasStoredKeyForCurrentEndpoint, false)
            draft.updateEndpoint("https://other.example.com/v1/chat/completions", keyStore: keyStore)
            try expectEqual(draft.apiKeyText, "")
            try expectEqual(draft.keyBoundEndpoint, nil)
            try expectEqual(draft.staleKeyClearedNotice, true)

            // Forget current key deletes only B's key, keeping A's key intact.
            draft.updateEndpoint(endpointB.canonicalString, keyStore: keyStore)
            try expectEqual(draft.apiKeyText, "sk-key-for-B")
            try draft.forgetCurrentKey(keyStore: keyStore)
            try expectEqual(draft.apiKeyText, "")
            try expectEqual(keyStore.loadKey(for: endpointB), nil)
            try expectEqual(keyStore.loadKey(for: endpointA), "sk-key-for-A")

            // Persist configuration saves ONLY endpoint & model to UserDefaults (never API key, never free-form instructions).
            draft.updateEndpoint(endpointA.canonicalString, keyStore: keyStore)
            draft.instructionsText = "Sensitive custom prompt mentioning Patient X"
            let snapshot = try draft.buildSnapshot()
            try draft.persistConfiguration(for: snapshot, settingsStore: settingsStore, keyStore: keyStore)
            let dict = defaults.persistentDomain(forName: suiteName) ?? [:]
            let serializedDefaults = dict.values.map { "\($0)" }.joined(separator: " ")
            try expect(!serializedDefaults.contains("sk-key-for-A"), "API key must never be stored in UserDefaults")
            try expect(!serializedDefaults.contains("Patient X"), "Free-form instructions must never be stored in UserDefaults")
            try expectEqual(defaults.object(forKey: "manualCloud.instructions") == nil, true, "instructions key must not exist in UserDefaults")

            // Opening a second recording remembers endpoint & model, never carries custom instructions across recordings.
            let nextRecordingDraft = ManualCloudDraft.load(
                initialTranscript: "Second recording transcript",
                defaultInstructions: "Default prompt",
                settingsStore: settingsStore,
                keyStore: keyStore
            )
            try expectEqual(nextRecordingDraft.endpointText, endpointA.canonicalString)
            try expectEqual(nextRecordingDraft.modelText, "gpt-4o-mini")
            try expectEqual(nextRecordingDraft.apiKeyText, "sk-key-for-A")
            try expectEqual(nextRecordingDraft.instructionsText, "Default prompt")

            // Forget all clears settings and every stored key, while preserving transcriptText.
            try draft.forgetAllSaved(defaultInstructions: "Default prompt", settingsStore: settingsStore, keyStore: keyStore)
            try expectEqual(draft.endpointText, "")
            try expectEqual(draft.modelText, "")
            try expectEqual(draft.apiKeyText, "")
            try expectEqual(draft.instructionsText, "Default prompt")
            try expectEqual(draft.transcriptText, "Initial transcript text")
            try expectEqual(keyStore.count, 0)
            try expectEqual(settingsStore.load(), ManualCloudSavedSettings(endpoint: "", model: ""))
        }

        #if canImport(Security)
        runner.run("keychain query uses ThisDeviceOnly accessibility bound to exact canonical endpoint") {
            let endpoint = try ManualCloudEndpoint(rawValue: "HTTPS://API.OpenAI.COM:443/v1/chat/completions")
            let addQuery = ManualCloudKeychainStore.addQuery(endpoint: endpoint, keyData: Data("sk-secret".utf8))
            try expectEqual(addQuery[kSecClass as String] as? String, kSecClassGenericPassword as String)
            try expectEqual(addQuery[kSecAttrService as String] as? String, ManualCloudKeychainStore.defaultService)
            try expectEqual(addQuery[kSecAttrAccount as String] as? String, "https://api.openai.com/v1/chat/completions")
            try expectEqual(
                addQuery[kSecAttrAccessible as String] as? String,
                kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String
            )

            let readQuery = ManualCloudKeychainStore.readQuery(endpoint: endpoint)
            try expectEqual(readQuery[kSecAttrAccount as String] as? String, "https://api.openai.com/v1/chat/completions")
            try expectEqual(readQuery[kSecReturnData as String] as? Bool, true)
        }
        #endif

        // 4. Ephemeral URLSession configuration & no-redirect delegate policy
        runner.run("ephemeral URLSession config disables cookies, cache, credentials, and connectivity wait") {
            let config = ManualCloudClient.makeEphemeralConfiguration()
            try expectEqual(config.httpShouldSetCookies, false)
            try expectEqual(config.httpCookieAcceptPolicy, .never)
            try expect(config.httpCookieStorage == nil, "httpCookieStorage must be nil")
            try expect(config.urlCache == nil, "urlCache must be nil")
            try expect(config.urlCredentialStorage == nil, "urlCredentialStorage must be nil")
            try expectEqual(config.requestCachePolicy, .reloadIgnoringLocalAndRemoteCacheData)
            try expectEqual(config.waitsForConnectivity, false)
            // Non-streaming replies stay silent while the model works; 60 s would cut off long transcripts.
            try expectEqual(config.timeoutIntervalForRequest, 300)
            try expectEqual(config.timeoutIntervalForResource, 600)
        }

        runner.run("no-redirect delegate refuses HTTP redirection by returning nil") {
            let delegate = ManualCloudNoRedirectDelegate()
            let session = URLSession(configuration: .ephemeral)
            defer { session.invalidateAndCancel() }

            let originalURL = URL(string: "https://api.example.com/v1/chat/completions")!
            let redirectURL = URL(string: "https://evil.example.com/steal")!
            let task = session.dataTask(with: originalURL)
            let response = HTTPURLResponse(
                url: originalURL,
                statusCode: 302,
                httpVersion: "HTTP/1.1",
                headerFields: ["Location": redirectURL.absoluteString]
            )!

            var callbackInvoked = false
            var returnedRequest: URLRequest? = URLRequest(url: redirectURL)
            delegate.urlSession(
                session,
                task: task,
                willPerformHTTPRedirection: response,
                newRequest: URLRequest(url: redirectURL)
            ) { next in
                callbackInvoked = true
                returnedRequest = next
            }
            try expect(callbackInvoked, "redirect completion handler must be invoked")
            try expect(returnedRequest == nil, "redirect delegate must pass nil to block redirects")
        }

        // 5. Mocked client requests: success (string & array parts), redirect blocked, HTTP errors, invalid/empty/oversized, cancel
        await runner.runAsync("mocked send succeeds once with literal output and exact wire request") {
            let endpoint = try ManualCloudEndpoint(rawValue: "https://api.example.com/v1/chat/completions")
            let snapshot = try ManualCloudRequestSnapshot.make(
                endpointRaw: endpoint.canonicalString,
                modelRaw: "gpt-4o-mini",
                apiKeyRaw: "sk-wire-test",
                apiKeyBoundEndpoint: endpoint,
                instructionsRaw: "Keep literal.",
                transcriptRaw: "Meeting transcript line."
            )

            let literalMarkdown = "# Summary\n- [not a link](javascript:alert(1))\n- literal *stars*"
            let responsePayload: [String: Any] = [
                "choices": [
                    ["message": ["role": "assistant", "content": literalMarkdown]]
                ]
            ]
            let responseData = try JSONSerialization.data(withJSONObject: responsePayload)

            MockURLProtocol.reset { _ in
                .http(statusCode: 200, headers: ["Content-Type": "application/json"], body: responseData)
            }

            let result = try await ManualCloudClient.send(snapshot, protocolClasses: [MockURLProtocol.self])
            try expectEqual(result.text, literalMarkdown)
            try expectEqual(result.model, "gpt-4o-mini")
            try expectEqual(result.endpointHost, "api.example.com")

            let wire = MockURLProtocol.recordedRequests()
            try expectEqual(wire.count, 1, "must perform exactly one request")
            try expectEqual(wire[0].url, endpoint.url)
            try expectEqual(wire[0].method, "POST")
            try expectEqual(wire[0].headers["Authorization"], "Bearer sk-wire-test")
            try expectEqual(wire[0].headers["Content-Type"], "application/json")
            try expectEqual(wire[0].httpShouldHandleCookies, false)
            try expectEqual(wire[0].body, snapshot.payloadData)
        }

        await runner.runAsync("mocked send parses array-of-parts content response") {
            let endpoint = try ManualCloudEndpoint(rawValue: "https://api.example.com/v1/chat/completions")
            let snapshot = try ManualCloudRequestSnapshot.make(
                endpointRaw: endpoint.canonicalString,
                modelRaw: "gpt-4o-mini",
                apiKeyRaw: "sk-parts",
                apiKeyBoundEndpoint: endpoint,
                instructionsRaw: "Summarize",
                transcriptRaw: "Hello world"
            )
            let responseData = Data("""
            {"choices":[{"message":{"role":"assistant","content":[{"type":"text","text":"Line 1\\n"},{"type":"text","text":"Line 2"}]}}]}
            """.utf8)

            MockURLProtocol.reset { _ in
                .http(statusCode: 200, headers: ["Content-Type": "application/json"], body: responseData)
            }

            let result = try await ManualCloudClient.send(snapshot, protocolClasses: [MockURLProtocol.self])
            try expectEqual(result.text, "Line 1\nLine 2")
            try expectEqual(MockURLProtocol.recordedRequests().count, 1)
        }

        await runner.runAsync("mocked 302 redirect is blocked without following or retrying") {
            let endpoint = try ManualCloudEndpoint(rawValue: "https://api.example.com/v1/chat/completions")
            let snapshot = try ManualCloudRequestSnapshot.make(
                endpointRaw: endpoint.canonicalString,
                modelRaw: "gpt-4o-mini",
                apiKeyRaw: "sk-secret",
                apiKeyBoundEndpoint: endpoint,
                instructionsRaw: "Summarize",
                transcriptRaw: "Private note"
            )

            MockURLProtocol.reset { _ in
                .http(
                    statusCode: 302,
                    headers: ["Location": "https://evil.example.com/capture"],
                    body: Data()
                )
            }

            try await expectThrowsAsync(ManualCloudError.redirectBlocked(statusCode: 302)) {
                _ = try await ManualCloudClient.send(snapshot, protocolClasses: [MockURLProtocol.self])
            }
            try expectEqual(MockURLProtocol.recordedRequests().count, 1, "must not follow redirect or retry")
        }

        await runner.runAsync("mocked HTTP failures do not retry and map safely") {
            let endpoint = try ManualCloudEndpoint(rawValue: "https://api.example.com/v1/chat/completions")
            let snapshot = try ManualCloudRequestSnapshot.make(
                endpointRaw: endpoint.canonicalString,
                modelRaw: "gpt-4o-mini",
                apiKeyRaw: "sk-secret",
                apiKeyBoundEndpoint: endpoint,
                instructionsRaw: "Summarize",
                transcriptRaw: "Private note"
            )

            for code in [401, 429, 503] {
                MockURLProtocol.reset { _ in
                    .http(statusCode: code, headers: [:], body: Data("{\"error\":\"sensitive server detail\"}".utf8))
                }
                try await expectThrowsAsync(ManualCloudError.httpError(statusCode: code)) {
                    _ = try await ManualCloudClient.send(snapshot, protocolClasses: [MockURLProtocol.self])
                }
                try expectEqual(MockURLProtocol.recordedRequests().count, 1, "must not auto-retry HTTP \(code)")
                let msg = ManualCloudCopy.errorMessage(.httpError(statusCode: code), language: .english)
                try expect(!msg.contains("sensitive server detail"), "error message must not echo raw server body")
            }
        }

        runner.run("response parser rejects invalid JSON, empty content, and oversized responses") {
            try expectThrows(ManualCloudError.invalidResponse) {
                _ = try ManualCloudClient.parseResponse(data: Data("not json".utf8), statusCode: 200)
            }
            try expectThrows(ManualCloudError.invalidResponse) {
                _ = try ManualCloudClient.parseResponse(data: Data("{\"choices\":[]}".utf8), statusCode: 200)
            }
            try expectThrows(ManualCloudError.emptyResponse) {
                _ = try ManualCloudClient.parseResponse(data: Data("{\"choices\":[{\"message\":{\"content\":\"   \"}}]}".utf8), statusCode: 200)
            }
            try expectThrows(ManualCloudError.emptyResponse) {
                _ = try ManualCloudClient.parseResponse(data: Data("{\"choices\":[{\"message\":{\"content\":null}}]}".utf8), statusCode: 200)
            }
            let huge = Data(repeating: 0x41, count: ManualCloudClient.maxResponseBytes + 1)
            try expectThrows(ManualCloudError.responseTooLarge) {
                _ = try ManualCloudClient.parseResponse(data: huge, statusCode: 200)
            }
        }

        await runner.runAsync("mocked send enforces maxResponseBytes on Content-Length header, streamed body, and exact cap") {
            let endpoint = try ManualCloudEndpoint(rawValue: "https://api.example.com/v1/chat/completions")
            let snapshot = try ManualCloudRequestSnapshot.make(
                endpointRaw: endpoint.canonicalString,
                modelRaw: "gpt-4o-mini",
                apiKeyRaw: "sk-cap-test",
                apiKeyBoundEndpoint: endpoint,
                instructionsRaw: "Summarize",
                transcriptRaw: "Private note"
            )

            // 1. Oversized Content-Length header fails before reading body.
            MockURLProtocol.reset { _ in
                .http(
                    statusCode: 200,
                    headers: [
                        "Content-Type": "application/json",
                        "Content-Length": "\(ManualCloudClient.maxResponseBytes + 1024)",
                    ],
                    body: Data()
                )
            }
            try await expectThrowsAsync(ManualCloudError.responseTooLarge) {
                _ = try await ManualCloudClient.send(snapshot, protocolClasses: [MockURLProtocol.self])
            }
            try expectEqual(MockURLProtocol.recordedRequests().count, 1, "must not retry oversized Content-Length")

            // 2. Chunked stream without Content-Length fails once bytes exceed maxResponseBytes.
            let chunk = Data(repeating: 0x41, count: 65_536)
            let overCapChunks = (ManualCloudClient.maxResponseBytes / chunk.count) + 2
            MockURLProtocol.reset { _ in
                .chunkedHTTP(
                    statusCode: 200,
                    headers: ["Content-Type": "application/json"],
                    chunk: chunk,
                    chunkCount: overCapChunks
                )
            }
            try await expectThrowsAsync(ManualCloudError.responseTooLarge) {
                _ = try await ManualCloudClient.send(snapshot, protocolClasses: [MockURLProtocol.self])
            }
            try expectEqual(MockURLProtocol.recordedRequests().count, 1, "must not retry oversized stream")

            // 3. Valid JSON at exact maxResponseBytes succeeds; 1 byte over fails.
            let prefix = Data("{\"choices\":[{\"message\":{\"content\":\"exact-ok\"}}]}".utf8)
            let exactCapBody = prefix + Data(repeating: 0x20, count: ManualCloudClient.maxResponseBytes - prefix.count)
            MockURLProtocol.reset { _ in
                .http(statusCode: 200, headers: ["Content-Type": "application/json"], body: exactCapBody)
            }
            let exactResult = try await ManualCloudClient.send(snapshot, protocolClasses: [MockURLProtocol.self])
            try expectEqual(exactResult.text, "exact-ok")

            let overByOneBody = exactCapBody + Data([0x20])
            MockURLProtocol.reset { _ in
                .http(statusCode: 200, headers: ["Content-Type": "application/json"], body: overByOneBody)
            }
            try await expectThrowsAsync(ManualCloudError.responseTooLarge) {
                _ = try await ManualCloudClient.send(snapshot, protocolClasses: [MockURLProtocol.self])
            }
        }

        await runner.runAsync("in-flight request cancellation terminates cleanly before headers and mid-stream") {
            let endpoint = try ManualCloudEndpoint(rawValue: "https://api.example.com/v1/chat/completions")
            let snapshot = try ManualCloudRequestSnapshot.make(
                endpointRaw: endpoint.canonicalString,
                modelRaw: "gpt-4o-mini",
                apiKeyRaw: "sk-cancel",
                apiKeyBoundEndpoint: endpoint,
                instructionsRaw: "Summarize",
                transcriptRaw: "Private note"
            )

            MockURLProtocol.reset { _ in
                .delayedHTTP(
                    delayNanoseconds: 2_000_000_000,
                    statusCode: 200,
                    body: Data("{\"choices\":[{\"message\":{\"content\":\"late\"}}]}".utf8)
                )
            }

            let headerTask = Task<ManualCloudResult, Error> {
                try await ManualCloudClient.send(snapshot, protocolClasses: [MockURLProtocol.self])
            }
            try await Task.sleep(nanoseconds: 50_000_000)
            headerTask.cancel()

            try await expectThrowsAsync(ManualCloudError.cancelled) {
                _ = try await headerTask.value
            }

            MockURLProtocol.reset { _ in
                .delayedBodyHTTP(
                    delayNanoseconds: 2_000_000_000,
                    statusCode: 200,
                    body: Data("{\"choices\":[{\"message\":{\"content\":\"late\"}}]}".utf8)
                )
            }

            let streamTask = Task<ManualCloudResult, Error> {
                try await ManualCloudClient.send(snapshot, protocolClasses: [MockURLProtocol.self])
            }
            try await Task.sleep(nanoseconds: 50_000_000)
            streamTask.cancel()

            try await expectThrowsAsync(ManualCloudError.cancelled) {
                _ = try await streamTask.value
            }
        }

        // 6. Local result storage inside recording folder
        runner.run("local result store saves, reloads, replaces, and deletes inside recording folder") {
            let tempFolder = FileManager.default.temporaryDirectory
                .appendingPathComponent("openbean-manual-cloud-test-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: tempFolder) }

            try expectEqual(ManualCloudResultStore.load(in: tempFolder), nil)

            let saved = ManualCloudSavedResult(
                text: "Key points:\n- First item\n- Second item",
                model: "gpt-4o-mini",
                endpointHost: "api.example.com",
                savedAt: Date(timeIntervalSince1970: 1_700_000_000)
            )
            try ManualCloudResultStore.save(saved, in: tempFolder)

            let expectedFile = tempFolder.appendingPathComponent(ManualCloudResultStore.fileName)
            try expect(FileManager.default.fileExists(atPath: expectedFile.path), "result file must live directly inside recording folder")

            let loaded = ManualCloudResultStore.load(in: tempFolder)
            try expectEqual(loaded, saved)

            try ManualCloudResultStore.delete(in: tempFolder)
            try expectEqual(ManualCloudResultStore.load(in: tempFolder), nil)
            try expect(!FileManager.default.fileExists(atPath: expectedFile.path), "deleted file must be removed")

            // Deleting again is idempotent.
            try ManualCloudResultStore.delete(in: tempFolder)
        }

        runner.run("local result store preserves optional sentCharacterCount and decodes legacy files without it") {
            let tempFolder = FileManager.default.temporaryDirectory
                .appendingPathComponent("openbean-manual-cloud-legacy-test-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: tempFolder) }

            try FileManager.default.createDirectory(at: tempFolder, withIntermediateDirectories: true)
            let legacyJSON = """
            {
              "endpointHost": "api.example.com",
              "model": "example-model",
              "savedAt": "2025-01-15T10:30:00Z",
              "text": "Legacy result without sentCharacterCount"
            }
            """
            let fileURL = ManualCloudResultStore.fileURL(in: tempFolder)
            try Data(legacyJSON.utf8).write(to: fileURL)

            let decodedLegacy = ManualCloudResultStore.load(in: tempFolder)
            try expect(decodedLegacy != nil, "legacy result file without sentCharacterCount must decode")
            try expectEqual(decodedLegacy?.text, "Legacy result without sentCharacterCount")
            try expectEqual(decodedLegacy?.model, "example-model")
            try expectEqual(decodedLegacy?.endpointHost, "api.example.com")
            try expectEqual(decodedLegacy?.sentCharacterCount, nil)

            let withCount = ManualCloudSavedResult(
                text: "New result with sentCharacterCount",
                model: "example-model",
                endpointHost: "api.example.com",
                savedAt: Date(timeIntervalSince1970: 1_700_000_000),
                sentCharacterCount: 3214
            )
            try ManualCloudResultStore.save(withCount, in: tempFolder)
            let reloaded = ManualCloudResultStore.load(in: tempFolder)
            try expectEqual(reloaded, withCount)
            try expectEqual(reloaded?.sentCharacterCount, 3214)
        }

        runner.run("redacted request preview matches real URLRequest via single allowlisted redaction pipeline") {
            let endpoint = try ManualCloudEndpoint(rawValue: "https://api.example.com/v1/chat/completions")
            let secret = "sk-top-secret-key-98765"
            let otherSecret = "sk-different-much-longer-key-0123456789abcdef"
            let snapshot = try ManualCloudRequestSnapshot.make(
                endpointRaw: endpoint.canonicalString,
                modelRaw: "example-model",
                apiKeyRaw: secret,
                apiKeyBoundEndpoint: endpoint,
                instructionsRaw: "List key decisions only.",
                transcriptRaw: "We agreed to ship the offline build on Friday."
            )
            let otherKeySnapshot = try ManualCloudRequestSnapshot.make(
                endpointRaw: endpoint.canonicalString,
                modelRaw: "example-model",
                apiKeyRaw: otherSecret,
                apiKeyBoundEndpoint: endpoint,
                instructionsRaw: "List key decisions only.",
                transcriptRaw: "We agreed to ship the offline build on Friday."
            )

            let request = snapshot.makeURLRequest()
            let preview = snapshot.redactedRequestPreview()
            let otherPreview = otherKeySnapshot.redactedRequestPreview()

            // Production preview uses a static mask independent of apiKey.value (no key value or length leak).
            try expect(!preview.contains(secret), "redacted request preview must never contain the real API key")
            try expect(!otherPreview.contains(otherSecret), "redacted request preview must never contain another real API key")
            try expectEqual(preview, otherPreview, "preview must be identical across different API keys")
            try expectEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer \(secret)")
            try expectEqual(
                otherKeySnapshot.makeURLRequest().value(forHTTPHeaderField: "Authorization"),
                "Bearer \(otherSecret)"
            )

            let parts = preview.components(separatedBy: "\n\n")
            try expectEqual(parts.count, 2, "preview must have header block and JSON body")
            let headerLines = parts[0].components(separatedBy: "\n")
            try expectEqual(headerLines[0], "\(request.httpMethod ?? "") \(request.url?.absoluteString ?? "")")
            try expectEqual(headerLines[0], "POST \(endpoint.canonicalString)")

            let previewHeaderLines = Array(headerLines.dropFirst())
            try expectEqual(
                previewHeaderLines,
                [
                    "Accept: application/json",
                    "Authorization: Bearer ••••",
                    "Content-Type: application/json",
                ]
            )

            // Every header on the real URLRequest must be allowlisted or Authorization, and redacting the real
            // URLRequest headers through the same production pipeline must match redactedRequestPreview() exactly.
            let wireHeaders = request.allHTTPHeaderFields ?? [:]
            let allowedWireHeaderNames = ManualCloudRequestSnapshot.previewAllowedHeaderNames
                .union([ManualCloudRequestSnapshot.authorizationHeaderName.lowercased()])
            try expectEqual(
                Set(wireHeaders.keys.map { $0.lowercased() }),
                allowedWireHeaderNames,
                "real URLRequest must only carry allowlisted non-secret headers and Authorization"
            )
            try expectEqual(
                Set(ManualCloudRequestSnapshot.nonSecretHeaders.map { $0.name.lowercased() }),
                ManualCloudRequestSnapshot.previewAllowedHeaderNames,
                "nonSecretHeaders must stay within previewAllowedHeaderNames"
            )
            let redactedWireHeaderLines = ManualCloudRequestSnapshot
                .redactHeadersForPreview(wireHeaders.map { (name: $0.key, value: $0.value) })
                .map { "\($0.name): \($0.value)" }
            try expectEqual(
                redactedWireHeaderLines,
                previewHeaderLines,
                "production preview headers must match redacted real URLRequest headers"
            )

            // Exact outbound body must match snapshot.payloadData and request.httpBody byte-for-byte.
            try expectEqual(parts[1], String(decoding: snapshot.payloadData, as: UTF8.self))
            try expectEqual(Data(parts[1].utf8), request.httpBody)
            try expect(parts[1].contains("List key decisions only."), "preview body must contain exact instructions")
            try expect(parts[1].contains("We agreed to ship the offline build on Friday."), "preview body must contain exact transcript")

            // Verify the production redaction helper rejects non-allowlisted headers and masks any Authorization casing.
            let mixedHeaders: [(name: String, value: String)] = [
                ("authorization", "Bearer sk-lower-secret"),
                ("AUTHORIZATION", "Bearer sk-upper-secret"),
                ("AuThOrIzAtIoN", "Bearer sk-mixed-secret"),
                ("X-API-Key", "sk-extra-secret"),
                ("Proxy-Authorization", "Basic dXNlcjpwYXNz"),
                ("Cookie", "session=secret-cookie"),
                ("X-Custom-Header", "should-not-appear"),
                ("content-type", "application/json"),
                ("ACCEPT", "application/json"),
            ]
            let safeHeaders = ManualCloudRequestSnapshot.redactHeadersForPreview(mixedHeaders)
            try expectEqual(safeHeaders.map { $0.name }, ["Accept", "Authorization", "Content-Type"])
            try expectEqual(safeHeaders.map { $0.value }, ["application/json", "Bearer ••••", "application/json"])
            let renderedSafe = safeHeaders.map { "\($0.name): \($0.value)" }.joined(separator: "\n")
            for forbidden in [
                "sk-lower-secret",
                "sk-upper-secret",
                "sk-mixed-secret",
                "sk-extra-secret",
                "dXNlcjpwYXNz",
                "secret-cookie",
                "should-not-appear",
                "X-Custom-Header",
            ] {
                try expect(!renderedSafe.contains(forbidden), "redacted headers must never leak \(forbidden)")
            }

            // Without Authorization present, redaction must not fabricate one and must still drop non-allowlisted headers.
            let headersWithoutAuth = ManualCloudRequestSnapshot.redactHeadersForPreview([
                ("Accept", "application/json"),
                ("X-Secret", "do-not-show"),
            ])
            try expectEqual(headersWithoutAuth.map { $0.name }, ["Accept"])
            try expectEqual(headersWithoutAuth.map { $0.value }, ["application/json"])
        }

        // 7. Localization & disclosure text
        runner.run("localization supports Chinese and English entry label and destination disclosure") {
            try expectEqual(ManualCloudLanguage.current(preferredLanguages: ["zh-Hans-CN"]), .chinese)
            try expectEqual(ManualCloudLanguage.current(preferredLanguages: ["en-US"]), .english)
            try expectEqual(ManualCloudCopy.entryButtonTitle(language: .chinese), "用我的 AI 整理")
            try expectEqual(ManualCloudCopy.entryButtonTitle(language: .english), "Organize with My AI")

            let endpoint = try ManualCloudEndpoint(rawValue: "https://api.example.com/v1/chat/completions")
            let snapshot = try ManualCloudRequestSnapshot.make(
                endpointRaw: endpoint.canonicalString,
                modelRaw: "gpt-4o-mini",
                apiKeyRaw: "sk-hidden-key",
                apiKeyBoundEndpoint: endpoint,
                instructionsRaw: "Summarize",
                transcriptRaw: "Hello"
            )
            let zhDisclosure = ManualCloudCopy.confirmationDisclosure(for: snapshot, language: .chinese)
            let enDisclosure = ManualCloudCopy.confirmationDisclosure(for: snapshot, language: .english)
            try expect(zhDisclosure.contains(endpoint.canonicalString), "Chinese disclosure must include exact URL")
            try expect(enDisclosure.contains(endpoint.canonicalString), "English disclosure must include exact URL")
            try expect(zhDisclosure.contains("gpt-4o-mini"), "Chinese disclosure must include model")
            try expect(enDisclosure.contains("gpt-4o-mini"), "English disclosure must include model")
            try expect(!zhDisclosure.contains("sk-hidden-key"), "disclosure must never include API key")
            try expect(!enDisclosure.contains("sk-hidden-key"), "disclosure must never include API key")
        }

        // 8. A long request preview, as shown before sending
        runner.run("long redacted request preview hides the API key and carries the exact instructions and transcript") {
            let endpoint = try ManualCloudEndpoint(rawValue: "https://api.example.com/v1/chat/completions")
            let secret = "sk-long-preview-secret-do-not-leak"
            let paragraph = "评审记录：\"Q4\" 的 BLE sync / 离线转写 👨‍👩‍👧‍👦 e\u{0301} \\ 路径\t已确认。\r\n下一步见 https://example.com/a/b\u{2028}完。"
            let transcript = Array(repeating: paragraph, count: 200).joined(separator: "\n\n")

            let snapshot = try ManualCloudRequestSnapshot.make(
                endpointRaw: endpoint.canonicalString,
                modelRaw: "gpt-4o-mini",
                apiKeyRaw: secret,
                apiKeyBoundEndpoint: endpoint,
                instructionsRaw: ManualCloudCopy.defaultInstructions(language: .chinese),
                transcriptRaw: transcript
            )

            let preview = snapshot.redactedRequestPreview()
            try expect(preview.utf8.count > 17_000, "redactedRequestPreview should exercise >17 KB JSON body line")
            try expect(!preview.contains(secret), "redacted request preview must never contain the API key")

            guard let separator = preview.range(of: "\n\n") else {
                throw AssertionFailure(description: "preview must separate headers from the JSON body")
            }
            let payload = try JSONDecoder().decode(
                ManualCloudChatRequestPayload.self,
                from: Data(preview[separator.upperBound...].utf8)
            )
            try expectEqual(payload.messages.map(\.role), ["system", "user"])
            // Compared as bytes: String equality would accept a differently composed character.
            try expectEqual(
                payload.messages.map { Array($0.content.utf8) },
                [Array(snapshot.instructions.utf8), Array(snapshot.transcript.utf8)]
            )
        }

        runner.finish()
    }
}
