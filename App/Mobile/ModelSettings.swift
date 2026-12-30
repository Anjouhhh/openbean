// SPDX-License-Identifier: Apache-2.0

import OpenBeanVoice
import SwiftUI
import UIKit

/// 端侧模型不可用的原因，给人看的话
enum OnDeviceText {
    static func unavailable(_ a: OnDeviceAvailability) -> String {
        switch a {
        case .available:
            return String(localized: "Ready on this iPhone.")
        case .unsupportedOS:
            return String(localized: "Apple's on-device model needs iOS 26 or later.")
        case .deviceNotEligible:
            return String(localized: "This iPhone can't use Apple Intelligence, or Apple Intelligence isn't offered in your region. Recording and offline transcription still work.")
        case .appleIntelligenceOff:
            return String(localized: "Turn on Apple Intelligence in the Settings app (Apple Intelligence & Siri), then come back.")
        case .modelNotReady:
            return String(localized: "Apple Intelligence is still getting its model ready. Keep the iPhone on Wi‑Fi and charging, and try again later.")
        }
    }

    static func short(_ a: OnDeviceAvailability) -> String {
        switch a {
        case .available: return String(localized: "Ready")
        case .unsupportedOS, .deviceNotEligible: return String(localized: "Not supported")
        case .appleIntelligenceOff: return String(localized: "Apple Intelligence is off")
        case .modelNotReady: return String(localized: "Not ready yet")
        }
    }
}

/// 设置 → 整理用的模型：仅苹果端侧模型或关闭
struct ModelChoiceView: View {
    let model: MobileModel

    @State private var availability = OnDeviceLLM.availability
    @State private var testing = false
    @State private var result: String?
    @State private var resultOK = false
    @Environment(\.scenePhase) private var phase

    private var settings: Settings { model.settings }
    private var choice: LLMChoice { settings.llmChoice }

    var body: some View {
        Form {
            Section {
                choiceRow(.onDevice, title: String(localized: "Apple on-device model"),
                          subtitle: availability.isAvailable ? String(localized: "Private and free. Works offline.") : OnDeviceText.short(availability))
                choiceRow(.none, title: String(localized: "Off"),
                          subtitle: String(localized: "Sync and transcribe locally without automatic summaries or diary."))
            } footer: {
                Text(settings.llmDisclosure.sentence)
            }

            if !availability.isAvailable {
                Section {
                    Label(OnDeviceText.unavailable(availability), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                    if availability.userCanFix {
                        Button("Open the Settings app") {
                            if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                        }
                    }
                } header: {
                    Text("On-device model unavailable")
                } footer: {
                    Text("OpenBean still syncs over Bluetooth and transcribes offline with bundled models. To use an external service, open a transcribed recording, choose Organize with My AI, review the text, and explicitly confirm sending.")
                }
            }

            if choice == .onDevice && availability.isAvailable {
                Section {
                    HStack {
                        Button("Test the on-device model") { test() }.disabled(testing)
                        Spacer()
                        if testing { ProgressView() }
                    }
                    if let result { Text(result).font(.footnote).foregroundStyle(resultOK ? .green : .red) }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(BeanTheme.canvas.ignoresSafeArea())
        .tint(BeanTheme.accent)
        .navigationTitle("Model for summaries")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { availability = OnDeviceLLM.availability }
        .onChange(of: phase) { _, p in if p == .active { availability = OnDeviceLLM.availability } }
    }

    private func choiceRow(_ c: LLMChoice, title: String, subtitle: String) -> some View {
        Button {
            select(c)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(.primary)
                    Text(subtitle).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer()
                if choice == c { Image(systemName: "checkmark").foregroundStyle(.tint) }
            }
        }
        .disabled(c == .onDevice && !availability.isAvailable && choice != .onDevice)
    }

    private func select(_ c: LLMChoice) {
        result = nil
        settings.llmChoiceStored = c.rawValue
        Log.write("整理用的模型：\(c.rawValue)")
    }

    private func test() {
        testing = true
        defer { testing = false }
        let a = OnDeviceLLM.availability
        availability = a
        resultOK = a.isAvailable
        result = OnDeviceText.unavailable(a)
    }
}

/// 设置 → 语音识别模型：内置 SenseVoice + VAD 与声纹模型 CAM++ 状态（只读，不下载）
struct SpeechModelView: View {
    let model: MobileModel

    private var store: ModelStore { model.models }

    var body: some View {
        Form {
            Section {
                LabeledContent("SenseVoice + VAD", value: store.state == .ready ? String(localized: "Bundled") : String(localized: "Missing"))
                LabeledContent("Speaker model (CAM++)", value: store.speakerReady ? String(localized: "Bundled") : String(localized: "Missing"))
                LabeledContent("Size", value: ByteCountFormatter.string(fromByteCount: store.installedBytes > 0 ? store.installedBytes : store.totalBytes, countStyle: .file))
            } footer: {
                Text("Speech recognition and speaker identification run offline on this iPhone using bundled models. Nothing is downloaded and audio is never uploaded.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(BeanTheme.canvas.ignoresSafeArea())
        .tint(BeanTheme.accent)
        .navigationTitle("Speech recognition")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { store.check() }
    }
}
