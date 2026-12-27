// SPDX-License-Identifier: Apache-2.0

import Foundation
import OpenBeanLibrary

/// Metadata sent alongside `audio.ogg` when uploading to a custom webhook / personal processing server.
public struct AudioUploadMetadata: Codable, Equatable, Sendable {
    public var recordingId: UInt32
    public var start: Date
    public var end: Date?
    public var durationMs: UInt32
    public var title: String?
    public var marks: [Double]
    public var deviceSerial: String?
    public var firmware: String?
    public var transcript: [TranscriptSegment]?

    public init(recordingId: UInt32, start: Date, end: Date? = nil, durationMs: UInt32, title: String? = nil,
                marks: [Double] = [], deviceSerial: String? = nil, firmware: String? = nil,
                transcript: [TranscriptSegment]? = nil) {
        self.recordingId = recordingId
        self.start = start
        self.end = end
        self.durationMs = durationMs
        self.title = title
        self.marks = marks
        self.deviceSerial = deviceSerial
        self.firmware = firmware
        self.transcript = transcript
    }
}

/// Optional structured result returned by a cloud transcription API or custom webhook server.
public struct AudioUploadResponse: Equatable, Sendable {
    public var remoteId: String?
    public var segments: [TranscriptSegment]?
    public var summary: RecordingSummary?

    public init(remoteId: String? = nil, segments: [TranscriptSegment]? = nil, summary: RecordingSummary? = nil) {
        self.remoteId = remoteId
        self.segments = segments
        self.summary = summary
    }
}

public enum AudioUploadError: Error, Equatable, CustomStringConvertible {
    case invalidEndpoint
    case missingAudioFile
    case httpError(Int, String)
    case invalidResponse(String)
    case network(String)

    public var description: String {
        switch self {
        case .invalidEndpoint: return "Upload endpoint URL is invalid."
        case .missingAudioFile: return "Audio file is missing on this device."
        case let .httpError(code, detail):
            return detail.isEmpty ? "Server returned HTTP \(code)." : "Server returned HTTP \(code): \(detail)"
        case let .invalidResponse(why): return "Unexpected response from upload server: \(why)"
        case let .network(why): return why
        }
    }
}

/// Uploads recorded `audio.ogg` files over HTTPS (or local LAN HTTP) to:
/// 1) an OpenAI-compatible `/v1/audio/transcriptions` API (returning timestamped `TranscriptSegment`s), or
/// 2) a custom personal cloud / webhook server (multipart `audio` + `metadata` JSON, optionally returning segments & summary).
public final class AudioUploadClient: NSObject, Sendable {
    public enum Target: Sendable {
        /// OpenAI-compatible `/v1/audio/transcriptions` endpoint (`verbose_json`).
        case openAITranscription(endpoint: URL, apiKey: String?, model: String, language: String? = nil, prompt: String? = nil)
        /// Personal cloud / custom webhook (`multipart/form-data` with `audio` + `metadata`).
        case webhook(endpoint: URL, bearerToken: String?, metadata: AudioUploadMetadata)
    }

    public static func upload(audioURL: URL, target: Target, wifiOnly: Bool = false, timeout: TimeInterval = 300,
                              onProgress: (@Sendable (Double) -> Void)? = nil) async throws -> AudioUploadResponse {
        guard FileManager.default.fileExists(atPath: audioURL.path) else { throw AudioUploadError.missingAudioFile }
        let boundary = "OpenBean-\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))"
        let (endpoint, authHeader, bodyURL) = try buildMultipartFile(audioURL: audioURL, target: target, boundary: boundary)
        defer { try? FileManager.default.removeItem(at: bodyURL) }

        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let authHeader { req.setValue(authHeader, forHTTPHeaderField: "Authorization") }

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = min(timeout, 120)
        cfg.timeoutIntervalForResource = timeout
        if wifiOnly {
            cfg.allowsCellularAccess = false
            cfg.allowsExpensiveNetworkAccess = false
        }
        let delegate = UploadProgressDelegate(onProgress: onProgress)
        let session = URLSession(configuration: cfg, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.upload(for: req, fromFile: bodyURL)
        } catch {
            throw AudioUploadError.network(error.localizedDescription)
        }

        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status) else {
            let excerpt = String(decoding: data.prefix(240), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw AudioUploadError.httpError(status, excerpt)
        }

        switch target {
        case .openAITranscription:
            let segments = try parseOpenAITranscription(data)
            return AudioUploadResponse(remoteId: nil, segments: segments, summary: nil)
        case .webhook:
            return parseWebhookResponse(data)
        }
    }

    /// Lightweight connectivity check without uploading a recording.
    public static func testEndpoint(_ url: URL, apiKey: String?, onPhone: Bool = true) async -> LLMConnectionProblem? {
        if let p = LLMConnectionTest.precheck(url, onPhone: onPhone) { return p }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = LLMService.isLocal(url) ? 5 : 10
        let s = URLSession(configuration: cfg)
        defer { s.finishTasksAndInvalidate() }

        // For OpenAI-compatible `/audio/transcriptions`, check sibling `/models` first when possible
        let probeURL: URL
        let path = url.path
        if let range = path.range(of: "/audio/transcriptions") {
            var comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
            comps?.path = String(path[..<range.lowerBound]) + "/models"
            probeURL = comps?.url ?? url
        } else {
            probeURL = url
        }

        var req = URLRequest(url: probeURL)
        req.httpMethod = probeURL == url ? "HEAD" : "GET"
        if let k = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines), !k.isEmpty {
            req.setValue("Bearer \(k)", forHTTPHeaderField: "Authorization")
        }
        do {
            let (d, r) = try await s.data(for: req)
            let code = (r as? HTTPURLResponse)?.statusCode ?? 0
            // Many webhook endpoints accept POST only and return 405 on HEAD/GET — that still proves reachability & auth!
            if (200...299).contains(code) || code == 405 { return nil }
            if code == 401 || code == 403 { return .badKey }
            if code == 404 && probeURL == url { return .unexpected(404) }
            return LLMConnectionTest.classify(status: code, body: d, model: "")
        } catch {
            return LLMConnectionTest.classify(error, endpoint: probeURL)
        }
    }

    // MARK: - Multipart builder (streams to a temporary file so large recordings don't spike memory)

    static func buildMultipartFile(audioURL: URL, target: Target, boundary: String) throws -> (URL, String?, URL) {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("openbean-upload-\(UUID().uuidString).multipart")
        FileManager.default.createFile(atPath: tmp.path, contents: nil)
        let handle = try FileHandle(forWritingTo: tmp)
        defer { try? handle.close() }

        func write(_ s: String) throws { try handle.write(contentsOf: Data(s.utf8)) }
        func addField(_ name: String, _ value: String) throws {
            try write("--\(boundary)\r\n")
            try write("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n")
            try write("\(value)\r\n")
        }
        func addJSONField(_ name: String, data: Data) throws {
            try write("--\(boundary)\r\n")
            try write("Content-Disposition: form-data; name=\"\(name)\"\r\n")
            try write("Content-Type: application/json; charset=utf-8\r\n\r\n")
            try handle.write(contentsOf: data)
            try write("\r\n")
        }
        func addFile(fieldName: String, filename: String, mimeType: String, fileURL: URL) throws {
            try write("--\(boundary)\r\n")
            try write("Content-Disposition: form-data; name=\"\(fieldName)\"; filename=\"\(filename)\"\r\n")
            try write("Content-Type: \(mimeType)\r\n\r\n")
            let reader = try FileHandle(forReadingFrom: fileURL)
            defer { try? reader.close() }
            while true {
                let chunk = reader.readData(ofLength: 256 * 1024)
                if chunk.isEmpty { break }
                try handle.write(contentsOf: chunk)
            }
            try write("\r\n")
        }

        let endpoint: URL
        let authHeader: String?

        switch target {
        case let .openAITranscription(url, apiKey, model, language, prompt):
            endpoint = url
            let trimmed = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            authHeader = trimmed.isEmpty ? nil : "Bearer \(trimmed)"
            try addField("model", model)
            try addField("response_format", "verbose_json")
            if let language, !language.isEmpty { try addField("language", language) }
            if let prompt, !prompt.isEmpty { try addField("prompt", prompt) }
            try addFile(fieldName: "file", filename: audioURL.lastPathComponent, mimeType: "audio/ogg", fileURL: audioURL)

        case let .webhook(url, bearerToken, metadata):
            endpoint = url
            let trimmed = bearerToken?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            authHeader = trimmed.isEmpty ? nil : "Bearer \(trimmed)"
            let enc = JSONEncoder()
            enc.dateEncodingStrategy = .iso8601
            let metaData = try enc.encode(metadata)
            try addJSONField("metadata", data: metaData)
            try addFile(fieldName: "audio", filename: "\(metadata.recordingId).ogg", mimeType: "audio/ogg", fileURL: audioURL)
        }

        try write("--\(boundary)--\r\n")
        return (endpoint, authHeader, tmp)
    }

    // MARK: - Response parsers

    public static func parseOpenAITranscription(_ data: Data) throws -> [TranscriptSegment] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AudioUploadError.invalidResponse("body is not JSON")
        }
        if let rawSegs = obj["segments"] as? [[String: Any]], !rawSegs.isEmpty {
            let parsed = rawSegs.compactMap { seg -> TranscriptSegment? in
                guard let text = (seg["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
                let start = (seg["start"] as? NSNumber)?.doubleValue ?? 0
                let end = max((seg["end"] as? NSNumber)?.doubleValue ?? start, start)
                return TranscriptSegment(start: start, end: end, text: text)
            }
            if !parsed.isEmpty { return parsed }
        }
        if let fullText = (obj["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !fullText.isEmpty {
            let duration = (obj["duration"] as? NSNumber)?.doubleValue ?? 0
            return [TranscriptSegment(start: 0, end: max(duration, 0), text: fullText)]
        }
        // Valid empty speech response (e.g. silent audio)
        if obj["text"] is String { return [] }
        throw AudioUploadError.invalidResponse("missing 'segments' or 'text'")
    }

    public static func parseWebhookResponse(_ data: Data) -> AudioUploadResponse {
        guard !data.isEmpty, let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return AudioUploadResponse()
        }
        let remoteId = (obj["id"] as? String)
            ?? (obj["recording_id"] as? String)
            ?? (obj["job_id"] as? String)
            ?? (obj["id"] as? NSNumber)?.stringValue

        var segments: [TranscriptSegment]?
        if let rawSegs = obj["segments"] as? [[String: Any]] {
            let parsed = rawSegs.compactMap { seg -> TranscriptSegment? in
                guard let text = (seg["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
                let start = (seg["start"] as? NSNumber)?.doubleValue ?? 0
                let end = max((seg["end"] as? NSNumber)?.doubleValue ?? start, start)
                return TranscriptSegment(start: start, end: end, text: text)
            }
            if !parsed.isEmpty { segments = parsed }
        } else if let text = ((obj["transcript"] as? String) ?? (obj["text"] as? String))?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            segments = [TranscriptSegment(start: 0, end: 0, text: text)]
        }

        var summary: RecordingSummary?
        if let s = obj["summary"] as? [String: Any], let body = s["summary"] as? String, !body.isEmpty {
            let title = (s["title"] as? String) ?? ""
            let kp = (s["keyPoints"] as? [String]) ?? (s["key_points"] as? [String]) ?? []
            let ai = (s["actionItems"] as? [String]) ?? (s["action_items"] as? [String]) ?? []
            summary = RecordingSummary(title: title, summary: body, keyPoints: kp, actionItems: ai)
        }
        return AudioUploadResponse(remoteId: remoteId, segments: segments, summary: summary)
    }
}

private final class UploadProgressDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let onProgress: (@Sendable (Double) -> Void)?
    init(onProgress: (@Sendable (Double) -> Void)?) { self.onProgress = onProgress }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        guard totalBytesExpectedToSend > 0 else { return }
        onProgress?(min(1.0, Double(totalBytesSent) / Double(totalBytesExpectedToSend)))
    }
}
