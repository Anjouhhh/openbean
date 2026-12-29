// SPDX-License-Identifier: Apache-2.0

import Foundation
import XCTest
@testable import OpenBeanVoice

final class LongRecordingLLMTests: XCTestCase {
    func testParseOllamaContextPrefersExplicitNumCtx() {
        let withNumCtx: [String: Any] = [
            "parameters": "temperature 0.2\nnum_ctx 16384\nstop <|im_end|>",
            "model_info": ["qwen3.context_length": 40960]
        ]
        XCTAssertEqual(LLMService.parseOllamaContext(withNumCtx), 16384)

        let modelInfoOnly: [String: Any] = [
            "parameters": "temperature 0.2",
            "model_info": ["qwen3.context_length": 40960]
        ]
        XCTAssertEqual(LLMService.parseOllamaContext(modelInfoOnly), 8192)

        let smallModelInfo: [String: Any] = [
            "model_info": ["llama.context_length": 4096]
        ]
        XCTAssertEqual(LLMService.parseOllamaContext(smallModelInfo), 4096)

        XCTAssertNil(LLMService.parseOllamaContext([:]))
    }

    func testLocalBudgetClampsAt4000AndRespectsOverride() {
        let local = LLMService(endpoint: URL(string: "http://127.0.0.1:11434/v1")!, model: "qwen3:27b")
        XCTAssertEqual(local.maxChunkBudget, 4_000)
        XCTAssertEqual(local.defaultTimeout, 600)
        XCTAssertEqual(Summarizer.budget(for: local, contextLength: 32_000, maxOutput: 1000), 4_000)
        XCTAssertEqual(Summarizer.budget(for: local, contextLength: 32_000, maxOutput: 1000, maxChunkOverride: 2_000), 2_000)
        XCTAssertEqual(Summarizer.budget(for: local, contextLength: 32_000, maxOutput: 1000, maxChunkOverride: 8_000), 8_000)

        let cloud = LLMService(endpoint: URL(string: "https://api.example.com/v1")!, apiKey: "k", model: "m")
        XCTAssertEqual(cloud.maxChunkBudget, 24_000)
        XCTAssertEqual(Summarizer.budget(for: cloud, contextLength: 64_000, maxOutput: 1000), 24_000)
    }

    func testLocalChannelSendsThinkFalseAndDisablesThinking() async throws {
        let server = try StubServer { _ in
            #"{"title":"OK","summary":"All good.","key_points":[],"action_items":[]}"#
        }
        defer { server.stop() }
        let service = LLMService(endpoint: server.url, model: "qwen3:27b")
        let channel = service.open(timeout: 10)
        let reply = try await channel.complete(LLMRequest(system: "sys", user: "hi", maxTokens: 128))
        XCTAssertTrue(reply.text.contains("OK"))

        let req = try XCTUnwrap(server.requests.first)
        XCTAssertEqual(req["think"] as? Bool, false)
        let kwargs = req["chat_template_kwargs"] as? [String: Any]
        XCTAssertEqual(kwargs?["enable_thinking"] as? Bool, false)
    }

    func testSummarizerResumesFromCheckpointAndCleansUp() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("openbean-cp-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tmp) }

        // Build long transcript so budget=200 produces multiple chunks
        let lineText = String(repeating: "This is a detailed planning meeting about shipping OpenBean quickly. ", count: 8)
        let lines = (0..<6).map { TimedLine(start: Double($0 * 30), text: lineText) }
        let hash = Summarizer.transcriptHash(lines)
        let expectedChunks = Summarizer.chunk(lines, budget: 200).count
        XCTAssertGreaterThanOrEqual(expectedChunks, 2)

        // Pre-seed chunk 0 in checkpoint
        let cachedPart = RecordingSummary(title: "Cached part", summary: "Summary from checkpoint.", keyPoints: ["k1"], actionItems: [])
        let cp = Summarizer.ChunkCheckpoint(
            transcriptHash: hash,
            model: "local",
            budget: 200,
            totalChunks: expectedChunks,
            parts: [0: cachedPart]
        )
        try JSONEncoder().encode(cp).write(to: tmp)

        let server = try StubServer { req in
            let msgs = req["messages"] as? [[String: Any]] ?? []
            let user = msgs.last?["content"] as? String ?? ""
            if user.contains("Partial summaries") {
                return #"{"title":"Final","summary":"Merged summary.","key_points":["k1","k2"],"action_items":[]}"#
            }
            return #"{"title":"Fresh","summary":"Fresh chunk summary.","key_points":["k2"],"action_items":[]}"#
        }
        defer { server.stop() }

        let s = Summarizer(service: LLMService(endpoint: server.url, model: "local"), budget: 200)
        let result = try await s.summarize(lines, checkpointURL: tmp)
        XCTAssertEqual(result.title, "Final")
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp.path), "Checkpoint should be deleted after merge succeeds")

        // Chunk 0 should have been reused (so part calls = expectedChunks - 1)
        let partCalls = server.requests.filter { req in
            let msgs = req["messages"] as? [[String: Any]] ?? []
            let user = msgs.last?["content"] as? String ?? ""
            return user.hasPrefix("Part ")
        }
        XCTAssertEqual(partCalls.count, expectedChunks - 1)
    }

    func testTranscriptPolisherStripsThinkFencesAndAppliesGlossary() async throws {
        let server = try StubServer { _ in
            """
            <think>reasoning here</think>
            ```markdown
            **Me:** We shipped open been 0.7.3 today.
            ```
            """
        }
        defer { server.stop() }

        let polisher = TranscriptPolisher(
            backend: LLMService(endpoint: server.url, model: "local"),
            glossary: ["OpenBean = open been"]
        )
        let lines = [
            TimedLine(start: 0, text: "[Me] Uh we shipped open been 0.7.3 today.")
        ]
        let polished = try await polisher.polish(lines)
        XCTAssertEqual(polished, "**Me:** We shipped OpenBean 0.7.3 today.")
    }
}
