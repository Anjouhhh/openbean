// SPDX-License-Identifier: Apache-2.0

import AVFoundation
import Foundation
import Observation
import OpenBeanKit
import OpenBeanLibrary
import OpenBeanVoice

/// Freshly decoded PCM buffer transferred once from `svQueue` to `@MainActor`.
private struct SendablePCMBuffer: @unchecked Sendable {
    let buffer: AVAudioPCMBuffer
}

private struct FinalizedSentence: Sendable {
    let text: String
    let end: Double
}

private struct StreamChunkResult: Sendable {
    let pcm: SendablePCMBuffer
    let level: Float
    let sentences: [FinalizedSentence]
}

/// Serial, off-main-thread audio decode + 48k→16k resample + SenseVoice pipeline.
/// All mutable fields are accessed strictly on `LiveListenController.svQueue`.
private final class OfflineStreamPipeline: @unchecked Sendable {
    let decoder: OpusDecoder
    let converter: AVAudioConverter
    let targetFormat: AVAudioFormat
    let recognizer: SentenceRecognizer
    let glossary: GlossaryCorrector

    init(modelsDir: URL, minSilence: Float, glossaryTerms: [String]) throws {
        let dec = try OpusDecoder()
        guard let targetFmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false),
              let conv = AVAudioConverter(from: dec.outputFormat, to: targetFmt)
        else {
            throw VoiceError.initFailed("AVAudioConverter")
        }
        let rec = try SentenceRecognizer(modelsDir: modelsDir, minSilence: minSilence)
        rec.adaptiveGain = AdaptiveGain()
        self.decoder = dec
        self.converter = conv
        self.targetFormat = targetFmt
        self.recognizer = rec
        self.glossary = GlossaryCorrector(terms: glossaryTerms)
    }

    /// Decodes one Opus frame, computes normalized RMS level, resamples to 16 kHz,
    /// and returns the 48 kHz buffer (for word-by-word streaming) plus any newly finalized sentences.
    func process(frame: [UInt8]) -> StreamChunkResult? {
        guard let pcm48 = try? decoder.decode(frame), pcm48.frameLength > 0 else { return nil }

        // Compute normalized RMS level from 48 kHz buffer
        var level: Float = 0
        if let ch = pcm48.floatChannelData {
            let n = Int(pcm48.frameLength)
            var sum: Float = 0
            for i in 0..<n {
                let v = ch[0][i]
                sum += v * v
            }
            let rms = sqrt(sum / Float(n))
            let db = 20 * log10(max(rms, 1e-6))
            level = min(1, max(0, (db + 54) / 40))
        }

        // Resample 48 kHz → 16 kHz mono Float32 for SenseVoice
        let ratio = targetFormat.sampleRate / pcm48.format.sampleRate
        let outCap = AVAudioFrameCount(Double(pcm48.frameLength) * ratio + 32)
        guard let pcm16 = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outCap) else {
            return StreamChunkResult(pcm: SendablePCMBuffer(buffer: pcm48), level: level, sentences: [])
        }
        var fed = false
        var error: NSError?
        let status = converter.convert(to: pcm16, error: &error) { _, outStatus in
            if fed {
                outStatus.pointee = .noDataNow
                return nil
            }
            fed = true
            outStatus.pointee = .haveData
            return pcm48
        }
        guard status != .error, pcm16.frameLength > 0, let data = pcm16.floatChannelData else {
            return StreamChunkResult(pcm: SendablePCMBuffer(buffer: pcm48), level: level, sentences: [])
        }

        let samples = Array(UnsafeBufferPointer(start: data[0], count: Int(pcm16.frameLength)))
        let sentences = recognizer.accept(samples).compactMap { makeFinalized($0) }
        return StreamChunkResult(pcm: SendablePCMBuffer(buffer: pcm48), level: level, sentences: sentences)
    }

    func flush() -> [FinalizedSentence] {
        recognizer.flush().compactMap { makeFinalized($0) }
    }

    private func makeFinalized(_ s: SentenceRecognizer.Sentence) -> FinalizedSentence? {
        let (corrected, _) = glossary.correct(s.text)
        let trimmed = corrected.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.contains(where: { $0.isLetter || $0.isNumber }) else { return nil }
        return FinalizedSentence(text: trimmed, end: s.end)
    }
}

/// 按需实时旁听字幕控制器（基于协议 `1A/07 realtime = 1` + 双通道本地离线识别）：
/// - 第一遍（逐字流式）：Apple 设备端 `SpeechAnalyzer` / `LiveTranscriber`，边说边出临时灰字；
/// - 第二遍（整句定稿）：本地 `SenseVoice` + `TwoPassText` 按时间戳精确裁掉已定稿文字，零重复。
/// 绝不向录音豆发送 `18/82` 暂停/停止命令；关闭时通过 `device.relinkToStopStream()` 静默断开重连，录音豆继续安全录音。
@MainActor @Observable
final class LiveListenController {
    enum Status: Equatable {
        case idle
        case loading
        case listening
        case unavailable(String)
        case stopping
    }

    private(set) var status: Status = .idle
    private(set) var transcriptLines: [String] = []
    private(set) var livePartial = ""
    private(set) var savedNotes: [FieldNote] = []
    private(set) var activeFileId: UInt32?
    private(set) var startedAt: Date?
    private(set) var hasAudioActivity = false
    private(set) var audioLevel: Float = 0

    private let svQueue = DispatchQueue(label: "openbean.livelisten.sv", qos: .userInitiated)
    nonisolated(unsafe) private var pipeline: OfflineStreamPipeline?
    private var transcriber: LiveTranscriber?
    private var twoPass = TwoPassText()
    private var stream: RealtimeStream?
    private var fallbackTask: Task<Void, Never>?
    private var demoTask: Task<Void, Never>?
    private var sessionToken = UUID()

    func start(device: DeviceController, library: LibraryStore) async {
        guard status == .idle || status == .stopping || {
            if case .unavailable = status { return true }
            return false
        }() else { return }

        let token = UUID()
        sessionToken = token
        transcriptLines = []
        livePartial = ""
        twoPass = TwoPassText()
        savedNotes = []
        hasAudioActivity = false
        audioLevel = 0
        fallbackTask?.cancel()
        fallbackTask = nil

        let fid = device.activeRecordingFileId ?? device.newestFileId ?? 0
        activeFileId = fid > 0 ? fid : nil
        startedAt = device.recordingStartedAt ?? Date()
        if let id = activeFileId {
            savedNotes = library.fieldNotes(id)
        }

        if Flavor.isDemo {
            status = .listening
            hasAudioActivity = true
            startDemoStream()
            return
        }

        guard let session = device.session, device.isReady else {
            #if os(iOS)
            status = .unavailable(String(localized: "Connect to your recorder to preview live captions."))
            #else
            status = .unavailable(String(localized: "Connect to your bean to preview live captions."))
            #endif
            return
        }

        status = .loading
        let modelsDir = AppPaths.models
        let glossaryTerms = AppPaths.readGlossary()

        // Launch SenseVoice loading and Apple on-device LiveTranscriber setup concurrently.
        async let svLoad: Result<OfflineStreamPipeline, Error> = withCheckedContinuation { cont in
            svQueue.async {
                do {
                    let p = try OfflineStreamPipeline(
                        modelsDir: modelsDir,
                        minSilence: 0.6,
                        glossaryTerms: glossaryTerms
                    )
                    cont.resume(returning: .success(p))
                } catch {
                    cont.resume(returning: .failure(error))
                }
            }
        }

        async let liveLoad: LiveTranscriber? = Self.makeStreamingTranscriber()

        let (loadResult, builtTranscriber) = await (svLoad, liveLoad)

        // Cancelled / stopped while loading models
        guard sessionToken == token, status == .loading else {
            if let builtTranscriber {
                Task { @MainActor in await builtTranscriber.finish() }
            }
            return
        }

        let builtPipeline: OfflineStreamPipeline
        switch loadResult {
        case let .success(p):
            builtPipeline = p
        case let .failure(error):
            if let builtTranscriber {
                Task { @MainActor in await builtTranscriber.finish() }
            }
            if case VoiceError.missingModel = error {
                status = .unavailable(String(localized: "Bundled speech model is missing from this build."))
            } else {
                status = .unavailable(String(localized: "Couldn't start live stream: \(error.localizedDescription)"))
            }
            return
        }

        var targetId = activeFileId ?? 0
        if targetId == 0 {
            targetId = (try? await session.listFiles().first?.id) ?? 0
            if targetId > 0 {
                activeFileId = targetId
                savedNotes = library.fieldNotes(targetId)
            }
        }

        guard sessionToken == token, status == .loading else {
            if let builtTranscriber {
                Task { @MainActor in await builtTranscriber.finish() }
            }
            return
        }

        pipeline = builtPipeline
        if let builtTranscriber {
            builtTranscriber.onUpdate = { [weak self] u in
                guard let self, self.sessionToken == token, self.status == .listening else { return }
                self.twoPass.apple(
                    isFinal: u.isFinal,
                    runs: u.runs,
                    text: u.text,
                    audioStart: u.audioStart,
                    audioEnd: u.audioEnd
                )
                self.livePartial = self.twoPass.pendingText
            }
            transcriber = builtTranscriber
        }

        openStream(session: session, fileId: targetId, token: token)
        guard stream != nil else {
            let p = pipeline
            pipeline = nil
            svQueue.async { _ = p }
            let t = transcriber
            transcriber = nil
            if let t { Task { @MainActor in await t.finish() } }
            status = .unavailable(String(localized: "Couldn't start live stream: \(String(localized: "Unable to open realtime stream."))"))
            return
        }

        status = .listening
        scheduleFallback(session: session, requestedId: targetId, token: token)
        Log.write("双通道本地实时字幕已开启（fileId=\(targetId)，逐字流式=\(transcriber != nil)，SenseVoice 定稿），不打断录音豆本地录音")
    }

    private static func makeStreamingTranscriber() async -> LiveTranscriber? {
        let locale: Locale = Locale.preferredLanguages.first?.hasPrefix("zh") == true
            ? Locale(identifier: "zh_CN")
            : Locale.current
        do {
            return try await LiveTranscriber(locale: locale, engine: .dictation) { Log.write($0) }
        } catch {
            Log.write("实时字幕 LiveTranscriber(.dictation) 不可用：\(error)")
        }
        do {
            return try await LiveTranscriber(locale: locale, engine: .speech) { Log.write($0) }
        } catch {
            Log.write("实时字幕 LiveTranscriber(.speech) 不可用，退回 SenseVoice 整句模式：\(error)")
            return nil
        }
    }

    private func openStream(session: D3200Session, fileId: UInt32, token: UUID) {
        let queue = svQueue
        let activePipeline = pipeline
        stream = try? session.startRealtime(fileId: fileId) { [weak self] _, frame in
            guard let activePipeline else { return }
            queue.async { [weak self] in
                guard let result = activePipeline.process(frame: frame) else { return }
                Task { @MainActor [weak self] in
                    guard let self, self.sessionToken == token, self.status == .listening else { return }
                    self.transcriber?.append(result.pcm.buffer)
                    self.hasAudioActivity = true
                    self.audioLevel = result.level
                    if !result.sentences.isEmpty {
                        for s in result.sentences {
                            self.twoPass.commit(text: s.text, end: s.end + 0.1)
                            self.transcriptLines.append(s.text)
                        }
                        self.livePartial = self.twoPass.pendingText
                    }
                }
            }
        }
    }

    private func scheduleFallback(session: D3200Session, requestedId: UInt32, token: UUID) {
        fallbackTask?.cancel()
        fallbackTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard let self, !Task.isCancelled, self.sessionToken == token,
                  self.status == .listening, !self.hasAudioActivity,
                  let newest = try? await session.listFiles().first?.id,
                  newest != requestedId, newest != 0,
                  self.sessionToken == token, self.status == .listening, !self.hasAudioActivity
            else { return }
            Log.write("实时字幕 1.5 秒无音频，按最新文件号 \(newest) 重试（原 \(requestedId)）")
            self.activeFileId = newest
            self.stream?.stop()
            self.openStream(session: session, fileId: newest, token: token)
        }
    }

    func addNote(text: String, library: LibraryStore) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let offset = max(0, Date().timeIntervalSince(startedAt ?? Date()))
        let note = FieldNote(offsetSeconds: offset, text: trimmed)
        savedNotes.append(note)
        if let fid = activeFileId ?? library.recordings.first?.id {
            library.addFieldNote(fid, offset: offset, text: trimmed)
        }
    }

    func stop(device: DeviceController, relink: Bool = true) async {
        guard status == .listening || status == .loading else {
            cleanupTasks()
            if case .unavailable = status {
                // Keep unavailable message visible until next start attempt
            } else {
                status = .idle
            }
            return
        }

        status = .stopping
        sessionToken = UUID()
        cleanupTasks()

        let hadRealStream = (stream != nil)
        stream?.stop()
        stream = nil

        let activeTranscriber = transcriber
        transcriber = nil
        await activeTranscriber?.finish()

        if let p = pipeline {
            pipeline = nil
            let flushed: [FinalizedSentence] = await withCheckedContinuation { cont in
                svQueue.async {
                    cont.resume(returning: p.flush())
                }
            }
            for s in flushed {
                twoPass.commit(text: s.text, end: s.end + 0.1)
                transcriptLines.append(s.text)
            }
        }

        let leftover = twoPass.pendingText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !leftover.isEmpty {
            transcriptLines.append(leftover)
        }

        let stillRecording = device.isRecording || device.info?.recording == true
        if relink && hadRealStream && !Flavor.isDemo && stillRecording {
            Log.write("结束实时字幕：通过静默断开重连停止外发流（不停止录音）")
            await device.relinkToStopStream()
        }

        twoPass = TwoPassText()
        audioLevel = 0
        hasAudioActivity = false
        livePartial = ""
        status = .idle
    }

    private func cleanupTasks() {
        fallbackTask?.cancel()
        fallbackTask = nil
        demoTask?.cancel()
        demoTask = nil
    }

    private func startDemoStream() {
        #if os(iOS)
        let secondLine = "Right, and if someone takes the recorder out before lunch, it just records silently."
        #else
        let secondLine = "Right, and if someone takes the bean out before lunch, it just records silently."
        #endif
        let lines = [
            "We should move the onboarding checklist right into the first sync.",
            secondLine,
            "Let's double-check whether the Pearl White ceramic finish shows up clearly in the card.",
            "Action item: ship the Live Activity glance by Friday afternoon."
        ]
        demoTask = Task { [weak self] in
            for line in lines {
                guard !Task.isCancelled, let self else { return }
                let words = line.split(separator: " ")
                var built = ""
                for w in words {
                    guard !Task.isCancelled else { return }
                    built = built.isEmpty ? String(w) : "\(built) \(w)"
                    self.livePartial = built
                    try? await Task.sleep(for: .milliseconds(160))
                }
                self.transcriptLines.append(line)
                self.livePartial = ""
                try? await Task.sleep(for: .milliseconds(450))
            }
        }
    }
}
