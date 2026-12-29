// SPDX-License-Identifier: Apache-2.0

import Foundation

/// AI 成稿整理：把原始口语转写分块整理成通顺、易读、带段落结构的书面稿。
/// 不改动原始 transcript.json 与时间戳，也不编造不存在的事实或数字。
public struct TranscriptPolisher: Sendable {
    public let backend: any LLMBackend
    public let budget: Int
    public let maxOutput: Int
    public let timeout: TimeInterval
    public let glossary: [String]

    public init(backend: any LLMBackend, budget: Int? = nil, maxOutput: Int? = nil, timeout: TimeInterval? = nil,
                glossary: [String] = []) {
        self.backend = backend
        let localCap = (backend as? LLMService)?.isLocal == true ? 3_000 : 6_000
        let chosen = budget ?? min(backend.maxChunkBudget, localCap)
        self.budget = min(max(chosen, 600), localCap)
        self.maxOutput = max(maxOutput ?? backend.preferredMaxOutput ?? 2400, 2400)
        self.timeout = timeout ?? backend.defaultTimeout
        self.glossary = glossary
    }

    static let systemPrompt = """
    You edit raw speech-recognition transcripts into clean, readable, well-punctuated prose.
    Rules:
    - Keep every concrete fact, decision, number, name, and example. Never invent facts, advice, or commentary.
    - Fix homophone and accent-related recognition errors using surrounding context.
    - Remove filler words, stutters, false starts, and meaningless repetition while preserving the speaker's natural meaning and tone.
    - Group sentences into clear, logical paragraphs. For longer multi-topic passages, add brief Markdown `###` subheadings where the topic clearly shifts.
    - When lines start with a speaker tag such as `[Me]`, `[Speaker 1]`, or `[Alice]`, keep speaker turns clearly labeled using bold prefixes like `**Me:**` or `**Speaker 1:**`.
    - Output ONLY the polished text. Do not add introductions, explanations, or code fences.
    """

    public func polish(_ lines: [TimedLine], progress: (@Sendable (Double) -> Void)? = nil) async throws -> String {
        let chunks = Summarizer.chunk(lines, budget: budget)
        guard !chunks.isEmpty else { throw Summarizer.Failure.empty }
        guard Summarizer.estimateTokens(lines.map(\.text).joined()) >= 12 else { throw Summarizer.Failure.tooShort }

        let sample = lines.map(\.text).joined()
        let lang = Summarizer.languageLine(for: sample).replacingOccurrences(of: "JSON values", with: "output")
        let system = Self.systemPrompt + "\n" + lang + Summarizer.termsLine(glossary)
        let corrector = GlossaryCorrector(terms: glossary)
        let session = backend.open(timeout: timeout)

        var pieces: [String] = []
        for (idx, chunk) in chunks.enumerated() {
            let body = chunk.map(\.text).joined(separator: "\n")
            let user = chunks.count > 1
                ? "Part \(idx + 1) of \(chunks.count). Raw transcript:\n\n\(body)"
                : "Raw transcript:\n\n\(body)"
            let reply = try await session.complete(
                LLMRequest(system: system, user: user, maxTokens: maxOutput, temperature: 0.2)
            )
            let cleaned = Self.stripThinkAndFences(reply.text)
            guard !cleaned.isEmpty else { throw Summarizer.Failure.unusable }
            pieces.append(corrector.correct(cleaned).text)
            progress?(Double(idx + 1) / Double(chunks.count))
        }
        return pieces.joined(separator: "\n\n")
    }

    static func stripThinkAndFences(_ raw: String) -> String {
        var text = raw
        if let r = text.range(of: "</think>", options: .backwards) {
            text = String(text[r.upperBound...])
        } else if text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("<think>") {
            return ""
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") {
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            if lines.count >= 2, lines.last?.trimmingCharacters(in: .whitespaces) == "```" {
                text = lines.dropFirst().dropLast().joined(separator: "\n")
            }
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
