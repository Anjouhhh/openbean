// SPDX-License-Identifier: Apache-2.0

import Foundation
import Network
@testable import OpenBeanVoice
import XCTest

final class AudioUploadClientTests: XCTestCase {
    func testParseOpenAIVerboseJSONSegments() throws {
        let json = """
        {
          "text": "Hello world. Second sentence.",
          "duration": 5.4,
          "segments": [
            {"id": 0, "start": 0.2, "end": 2.1, "text": " Hello world. "},
            {"id": 1, "start": 2.3, "end": 5.4, "text": "Second sentence."}
          ]
        }
        """
        let segs = try AudioUploadClient.parseOpenAITranscription(Data(json.utf8))
        XCTAssertEqual(segs.count, 2)
        XCTAssertEqual(segs[0].start, 0.2, accuracy: 0.001)
        XCTAssertEqual(segs[0].text, "Hello world.")
        XCTAssertEqual(segs[1].end, 5.4, accuracy: 0.001)
    }

    func testParseOpenAIPlainTextFallback() throws {
        let json = #"{"text": "Only plain text", "duration": 3.0}"#
        let segs = try AudioUploadClient.parseOpenAITranscription(Data(json.utf8))
        XCTAssertEqual(segs.count, 1)
        XCTAssertEqual(segs[0].text, "Only plain text")
        XCTAssertEqual(segs[0].end, 3.0, accuracy: 0.001)
    }

    func testParseWebhookResponseWithSummaryAndSegments() {
        let json = """
        {
          "id": "rec_abc123",
          "segments": [{"start": 0.0, "end": 4.5, "text": "测试语音"}],
          "summary": {
            "title": "测试会议",
            "summary": "讨论了同步流程。",
            "key_points": ["支持后台自动同步"],
            "action_items": ["验证真机蓝牙"]
          }
        }
        """
        let resp = AudioUploadClient.parseWebhookResponse(Data(json.utf8))
        XCTAssertEqual(resp.remoteId, "rec_abc123")
        XCTAssertEqual(resp.segments?.count, 1)
        XCTAssertEqual(resp.summary?.title, "测试会议")
        XCTAssertEqual(resp.summary?.actionItems, ["验证真机蓝牙"])
    }

    func testUploadOpenAITranscriptionEndToEndWithRawServer() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("ob-audio-\(UUID().uuidString).ogg")
        try Data("OggS-fake-opus-payload".utf8).write(to: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let server = try RawUploadStubServer { req in
            XCTAssertEqual(req.method, "POST")
            XCTAssertEqual(req.path, "/v1/audio/transcriptions")
            XCTAssertEqual(req.headers["authorization"], "Bearer test-secret")
            XCTAssertTrue(req.body.contains("OggS-fake-opus-payload"))
            XCTAssertTrue(req.body.contains("whisper-1"))
            return (200, #"{"text":"Hi there","segments":[{"start":0.0,"end":1.5,"text":"Hi there"}]}"#)
        }
        defer { server.stop() }

        let url = server.baseURL.appendingPathComponent("v1/audio/transcriptions")
        let resp = try await AudioUploadClient.upload(
            audioURL: tmp,
            target: .openAITranscription(endpoint: url, apiKey: "test-secret", model: "whisper-1", language: "zh", prompt: "OpenBean")
        )
        XCTAssertEqual(resp.segments?.count, 1)
        XCTAssertEqual(resp.segments?.first?.text, "Hi there")
    }

    func testUploadWebhookEndToEndWithRawServer() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("ob-hook-\(UUID().uuidString).ogg")
        try Data("OggS-webhook-data".utf8).write(to: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let server = try RawUploadStubServer { req in
            XCTAssertEqual(req.method, "POST")
            XCTAssertEqual(req.path, "/ingest")
            XCTAssertEqual(req.headers["authorization"], "Bearer hook-token")
            XCTAssertTrue(req.body.contains("OggS-webhook-data"))
            XCTAssertTrue(req.body.contains("\"recordingId\":1700000100"))
            return (200, #"{"job_id":"job_99","segments":[{"start":0.5,"end":2.0,"text":"归档完成"}]}"#)
        }
        defer { server.stop() }

        let meta = AudioUploadMetadata(recordingId: 1_700_000_100, start: Date(timeIntervalSince1970: 1_700_000_100), durationMs: 2500, marks: [1.0])
        let resp = try await AudioUploadClient.upload(
            audioURL: tmp,
            target: .webhook(endpoint: server.baseURL.appendingPathComponent("ingest"), bearerToken: "hook-token", metadata: meta)
        )
        XCTAssertEqual(resp.remoteId, "job_99")
        XCTAssertEqual(resp.segments?.first?.text, "归档完成")
    }
}

private final class RawUploadStubServer: @unchecked Sendable {
    struct Req {
        let method: String
        let path: String
        let headers: [String: String]
        let body: String
    }

    private let listener: NWListener
    private let handler: (Req) -> (Int, String)
    let baseURL: URL

    init(handler: @escaping (Req) -> (Int, String)) throws {
        self.handler = handler
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: params)
        self.listener = listener
        let box = Box()
        listener.newConnectionHandler = { c in box.server?.serve(c) }
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        listener.start(queue: .global())
        _ = ready.wait(timeout: .now() + 5)
        baseURL = URL(string: "http://127.0.0.1:\(listener.port?.rawValue ?? 0)")!
        box.server = self
    }

    func stop() { listener.cancel() }

    private final class Box: @unchecked Sendable { weak var server: RawUploadStubServer? }

    private func serve(_ c: NWConnection) {
        c.start(queue: .global())
        read(c, Data())
    }

    private func read(_ c: NWConnection, _ buf: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] d, _, done, err in
            guard let self else { return }
            var buf = buf
            if let d { buf.append(d) }
            if let end = buf.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: buf[..<end.lowerBound], as: UTF8.self)
                let lines = head.components(separatedBy: "\r\n")
                var headers: [String: String] = [:]
                for line in lines.dropFirst() {
                    if let idx = line.firstIndex(of: ":") {
                        let k = line[..<idx].trimmingCharacters(in: .whitespaces).lowercased()
                        let v = line[line.index(after: idx)...].trimmingCharacters(in: .whitespaces)
                        headers[k] = v
                    }
                }
                let len = Int(headers["content-length"] ?? "") ?? 0
                let body = buf[end.upperBound...]
                if body.count >= len {
                    let first = lines.first?.components(separatedBy: " ") ?? []
                    let method = first.first ?? "GET"
                    let path = first.count > 1 ? first[1] : "/"
                    let req = Req(method: method, path: path, headers: headers, body: String(decoding: body.prefix(len), as: UTF8.self))
                    let (code, text) = self.handler(req)
                    let out = Data(text.utf8)
                    var resp = Data("HTTP/1.1 \(code) OK\r\nContent-Type: application/json\r\nContent-Length: \(out.count)\r\nConnection: close\r\n\r\n".utf8)
                    resp.append(out)
                    c.send(content: resp, completion: .contentProcessed { _ in c.cancel() })
                    return
                }
            }
            if done || err != nil { c.cancel(); return }
            self.read(c, buf)
        }
    }
}
