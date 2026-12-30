// SPDX-License-Identifier: Apache-2.0

import Foundation

/// 本机离线语音识别模型：打包内置 SenseVoice + Silero VAD，不联网下载。
/// 其余枚举项仅保留以兼容已存设置与外部调用方类型。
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
                FileSpec(url: "", path: "sensevoice/model.int8.onnx", bytes: 239_233_841),
                FileSpec(url: "", path: "sensevoice/tokens.txt", bytes: 315_894),
            ]
        case .fireRedASR2:
            return [
                FileSpec(url: "", path: "firered-asr2/model.int8.onnx", bytes: 775_861_420),
                FileSpec(url: "", path: "firered-asr2/tokens.txt", bytes: 79_172),
            ]
        case .whisperTurbo:
            return [
                FileSpec(url: "", path: "whisper-turbo/turbo-encoder.int8.onnx", bytes: 674_716_297),
                FileSpec(url: "", path: "whisper-turbo/turbo-decoder.int8.onnx", bytes: 361_080_764),
                FileSpec(url: "", path: "whisper-turbo/turbo-tokens.txt", bytes: 816_730),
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
        case .senseVoice: return String(localized: "Bundled offline model (~240 MB) · Mandarin, English, Cantonese, Japanese & Korean")
        case .fireRedASR2: return String(localized: "Not bundled in this offline build")
        case .whisperTurbo: return String(localized: "Not bundled in this offline build")
        }
    }

    public var folderName: String {
        rawValue
    }

    public func isInstalled(in modelsDir: URL) -> Bool {
        guard self == .senseVoice else { return false }
        let fm = FileManager.default
        let vadPath = modelsDir.appendingPathComponent("vad/silero_vad.onnx").path
        guard fm.fileExists(atPath: vadPath) else { return false }
        return files.allSatisfy { fm.fileExists(atPath: modelsDir.appendingPathComponent($0.path).path) }
    }

    public func formattedSize() -> String {
        let mb = Double(totalBytes) / 1_000_000.0
        if mb >= 1000 {
            return String(format: "%.2f GB", mb / 1000.0)
        }
        return String(format: "%.0f MB", mb)
    }
}
