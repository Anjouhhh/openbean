// SPDX-License-Identifier: Apache-2.0

import Foundation

/// 可切换的本机离线语音识别模型（均基于 sherpa-onnx，默认 SenseVoice）。
/// 实时字幕仍固定使用轻量的 SenseVoice；此处选择的模型用于录音文件的离线转写。
public enum LocalASRModel: String, CaseIterable, Codable, Identifiable, Sendable {
    case senseVoice = "sensevoice"
    case fireRedASR2 = "firered-asr2"
    case whisperTurbo = "whisper-turbo"

    public var id: String { rawValue }

    public struct FileSpec: Sendable, Equatable {
        public let url: String
        public let path: String
        public let bytes: Int64

        public init(url: String, path: String, bytes: Int64) {
            self.url = url
            self.path = path
            self.bytes = bytes
        }
    }

    public var files: [FileSpec] {
        switch self {
        case .senseVoice:
            return [
                FileSpec(
                    url: "https://huggingface.co/csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17/resolve/main/model.int8.onnx",
                    path: "sensevoice/model.int8.onnx",
                    bytes: 239_233_841
                ),
                FileSpec(
                    url: "https://huggingface.co/csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17/resolve/main/tokens.txt",
                    path: "sensevoice/tokens.txt",
                    bytes: 315_894
                ),
            ]
        case .fireRedASR2:
            return [
                FileSpec(
                    url: "https://huggingface.co/csukuangfj2/sherpa-onnx-fire-red-asr2-ctc-zh_en-int8-2026-02-25/resolve/main/model.int8.onnx",
                    path: "firered-asr2/model.int8.onnx",
                    bytes: 775_861_420
                ),
                FileSpec(
                    url: "https://huggingface.co/csukuangfj2/sherpa-onnx-fire-red-asr2-ctc-zh_en-int8-2026-02-25/resolve/main/tokens.txt",
                    path: "firered-asr2/tokens.txt",
                    bytes: 79_172
                ),
            ]
        case .whisperTurbo:
            return [
                FileSpec(
                    url: "https://huggingface.co/csukuangfj/sherpa-onnx-whisper-turbo/resolve/main/turbo-encoder.int8.onnx",
                    path: "whisper-turbo/turbo-encoder.int8.onnx",
                    bytes: 674_716_297
                ),
                FileSpec(
                    url: "https://huggingface.co/csukuangfj/sherpa-onnx-whisper-turbo/resolve/main/turbo-decoder.int8.onnx",
                    path: "whisper-turbo/turbo-decoder.int8.onnx",
                    bytes: 361_080_764
                ),
                FileSpec(
                    url: "https://huggingface.co/csukuangfj/sherpa-onnx-whisper-turbo/resolve/main/turbo-tokens.txt",
                    path: "whisper-turbo/turbo-tokens.txt",
                    bytes: 816_730
                ),
            ]
        }
    }

    public var totalBytes: Int64 {
        files.reduce(0) { $0 + $1.bytes }
    }

    public var displayName: String {
        switch self {
        case .senseVoice: return "SenseVoice"
        case .fireRedASR2: return "FireRedASR2-CTC"
        case .whisperTurbo: return "Whisper Large-v3-Turbo"
        }
    }

    public var subtitle: String {
        switch self {
        case .senseVoice: return String(localized: "Fast & compact (~240 MB) · Great for Mandarin, English, Cantonese, Japanese & Korean")
        case .fireRedASR2: return String(localized: "Higher Chinese accuracy (~776 MB) · Stronger on accents & noisy meetings")
        case .whisperTurbo: return String(localized: "Multilingual powerhouse (~1.04 GB) · Best for mixed accents & 99 languages")
        }
    }

    public var folderName: String {
        rawValue
    }

    public func isInstalled(in modelsDir: URL) -> Bool {
        let fm = FileManager.default
        let vadPath = modelsDir.appendingPathComponent("vad/silero_vad.onnx").path
        guard fm.fileExists(atPath: vadPath) else { return false }
        return files.allSatisfy { fm.fileExists(atPath: modelsDir.appendingPathComponent($0.path).path) }
    }

    /// 供界面展示的模型文件大小（十进制 MB/GB，与系统访达一致）。
    public func formattedSize() -> String {
        let mb = Double(totalBytes) / 1_000_000.0
        if mb >= 1000 {
            return String(format: "%.2f GB", mb / 1000.0)
        }
        return String(format: "%.0f MB", mb)
    }
}
