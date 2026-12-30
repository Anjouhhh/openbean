// SPDX-License-Identifier: Apache-2.0

import Foundation
import Observation
import OpenBeanVoice

/// 内置离线语音与声纹模型状态检查（`AppPaths.models` 指向随 App 打包的 Models/ 目录）：
/// SenseVoice + Silero VAD + 3D-Speaker CAM++，完全离线，不联网下载，不触发系统语言资源安装。
@MainActor @Observable
final class ModelStore: NSObject {
    enum State: Equatable {
        case checking, missing, downloading(Double), ready
        case failed(String)
    }

    private(set) var state: State = .checking
    private(set) var appleReady = true
    private(set) var speaker: State = .checking

    struct Item { let path: String; let bytes: Int64 }

    private let items = [
        Item(path: "sensevoice/model.int8.onnx", bytes: 239_233_841),
        Item(path: "sensevoice/tokens.txt", bytes: 315_894),
        Item(path: "vad/silero_vad.onnx", bytes: 643_854),
    ]

    static let speakerItem = Item(path: SpeakerEmbedder.modelPath, bytes: 28_281_164)

    var totalBytes: Int64 { items.reduce(0) { $0 + $1.bytes } + Self.speakerItem.bytes }

    var installedBytes: Int64 {
        let allItems = items + [Self.speakerItem]
        return allItems.reduce(0) { sum, item in
            let size = (try? FileManager.default.attributesOfItem(atPath: AppPaths.models.appendingPathComponent(item.path).path)[.size]
                        as? NSNumber)?.int64Value ?? 0
            return sum + size
        }
    }

    var speakerReady: Bool { speaker == .ready }
    var isDownloading: Bool { false }
    var onReady: () -> Void = {}

    func state(for model: LocalASRModel) -> State {
        model == .senseVoice ? state : .missing
    }

    func isReady(_ model: LocalASRModel) -> Bool {
        model == .senseVoice && state == .ready
    }

    #if DEMO || DEBUG || os(iOS)
    func demoSet(_ s: State) {
        state = s
        speaker = s
        appleReady = true
    }
    #endif

    func check() {
        let fm = FileManager.default
        let ok = items.allSatisfy { fm.fileExists(atPath: AppPaths.models.appendingPathComponent($0.path).path) }
        state = ok ? .ready : .missing
        checkSpeaker()
        appleReady = true
    }

    func checkSpeaker() {
        speaker = FileManager.default.fileExists(atPath: AppPaths.models.appendingPathComponent(Self.speakerItem.path).path) ? .ready : .missing
    }

    func checkApple() async {
        appleReady = true
    }

    /// 离线内置版不联网下载；仅复核内置模型文件是否就绪
    func download(wifiOnly: Bool = false) async {
        check()
        if state == .ready { onReady() }
    }

    func download(_ model: LocalASRModel, wifiOnly: Bool = false) async {
        guard model == .senseVoice else { return }
        await download(wifiOnly: wifiOnly)
    }

    func downloadSpeaker(wifiOnly: Bool = false) async {
        checkSpeaker()
    }

    func redownload(wifiOnly: Bool = false) async {
        check()
        if state == .ready { onReady() }
    }

    func remove(_ model: LocalASRModel) {}

    func installApple() async {
        appleReady = true
    }
}
