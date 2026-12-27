// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
import AVFoundation
import Foundation
import Observation
import OpenBeanKit
import OpenBeanLibrary
import Speech

/// 按需实时旁听字幕控制器（基于协议 `1A/07 realtime = 1`）。
/// 绝不向录音豆发送 `18/82` 暂停/停止命令；关闭时通过 `device.relinkToStopStream()` 静默断开重连，录音豆继续安全录音。
@MainActor @Observable
final class LiveListenController {
    enum Status: Equatable {
        case idle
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

    private var stream: RealtimeStream?
    private var decoder: OpusDecoder?
    private var recognizer: SFSpeechRecognizer?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var demoTask: Task<Void, Never>?

    func start(device: DeviceController, library: LibraryStore) async {
        guard status == .idle || status == .stopping else { return }
        transcriptLines = []
        livePartial = ""
        savedNotes = []
        let fid = device.activeRecordingFileId ?? device.newestFileId ?? 0
        activeFileId = fid > 0 ? fid : nil
        startedAt = device.recordingStartedAt ?? Date()
        if let id = activeFileId {
            savedNotes = library.fieldNotes(id)
        }

        if Flavor.isDemo {
            status = .listening
            startDemoStream()
            return
        }

        guard let session = device.session, device.isReady else {
            status = .unavailable(String(localized: "Connect to your bean to preview live captions."))
            return
        }

        let auth = await Self.requestSpeechPermission()
        guard auth == .authorized else {
            status = .unavailable(String(localized: "Allow Speech Recognition in Settings to preview live captions."))
            return
        }

        do {
            let dec = try OpusDecoder()
            decoder = dec
            let rec = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
            recognizer = rec
            let req = SFSpeechAudioBufferRecognitionRequest()
            req.shouldReportPartialResults = true
            recognitionRequest = req

            recognitionTask = rec?.recognitionTask(with: req) { [weak self] result, error in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if let result {
                        let text = result.bestTranscription.formattedString
                        if result.isFinal {
                            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                self.transcriptLines.append(text)
                            }
                            self.livePartial = ""
                        } else {
                            self.livePartial = text
                        }
                    }
                    if error != nil {
                        self.livePartial = ""
                    }
                }
            }

            let targetId = activeFileId ?? 0
            stream = try session.startRealtime(fileId: targetId) { [weak self] _, frame in
                guard let self, let dec = self.decoder, let req = self.recognitionRequest else { return }
                if let pcm = try? dec.decode(frame) {
                    req.append(pcm)
                }
            }
            status = .listening
            Log.write("实时旁听已开启（fileId=\(targetId)），不打断录音豆本地录音")
        } catch {
            cleanupSpeech()
            status = .unavailable(String(localized: "Couldn't start live stream: \(error.localizedDescription)"))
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

    func stop(device: DeviceController) async {
        guard status == .listening else {
            cleanupSpeech()
            status = .idle
            return
        }
        status = .stopping
        demoTask?.cancel()
        demoTask = nil
        cleanupSpeech()
        let hadRealStream = (stream != nil)
        stream = nil
        if hadRealStream && !Flavor.isDemo {
            Log.write("结束实时旁听：通过静默断开重连停止外发流（不停止录音）")
            await device.relinkToStopStream()
        }
        status = .idle
    }

    private func cleanupSpeech() {
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest = nil
        decoder = nil
    }

    private func startDemoStream() {
        let lines = [
            "We should move the onboarding checklist right into the first sync.",
            "Right, and if someone takes the bean out before lunch, it just records silently.",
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
                    try? await Task.sleep(for: .milliseconds(180))
                }
                self.transcriptLines.append(line)
                self.livePartial = ""
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    private static func requestSpeechPermission() async -> SFSpeechRecognizerAuthorizationStatus {
        await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { status in
                cont.resume(returning: status)
            }
        }
    }
}
#endif
