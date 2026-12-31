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

/// 设置 → 摘要和手记：仅苹果端侧模型或关闭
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
        BeanPage("Summaries and journal") {
            VStack(alignment: .leading, spacing: 26) {
                choiceGroup
                if !availability.isAvailable { unavailableGroup }
                automaticGroup
                if choice == .onDevice && availability.isAvailable { testGroup }
            }
            .padding(.top, 20)
        }
        .onAppear { availability = OnDeviceLLM.availability }
        .onChange(of: phase) { _, p in if p == .active { availability = OnDeviceLLM.availability } }
    }

    private var choiceGroup: some View {
        VStack(alignment: .leading, spacing: 8) {
            BeanSettingsGroup {
                choiceRow(.onDevice, title: String(localized: "Apple on-device model"),
                          subtitle: availability.isAvailable ? String(localized: "Private and free. Works offline.") : OnDeviceText.short(availability))
                BeanHairline()
                choiceRow(.none, title: String(localized: "Off"),
                          subtitle: String(localized: "Sync and transcribe locally without automatic summaries or diary."))
            }
            Text(verbatim: settings.llmDisclosure.sentence)
                .font(BeanTheme.footnote)
                .foregroundStyle(BeanTheme.inkTertiary)
                .padding(.horizontal, 16)
        }
    }

    private var unavailableGroup: some View {
        BeanSettingsGroup(title: "On-device model unavailable",
                          footer: "OpenBean still syncs over Bluetooth and transcribes offline with bundled models. To use an external service, open a transcribed recording, choose Organize with My AI, review the text, and explicitly confirm sending.") {
            Text(verbatim: OnDeviceText.unavailable(availability))
                .font(BeanTheme.body)
                .foregroundStyle(BeanTheme.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 14)
            if availability.userCanFix {
                BeanHairline()
                Button {
                    if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                } label: {
                    BeanSettingsRow("Open the Settings app", titleColor: BeanTheme.accent)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var automaticGroup: some View {
        BeanSettingsGroup(footer: "Summaries and the diary use Apple Intelligence on this iPhone when available.") {
            BeanSettingsToggleRow(title: "Summarise after transcribing", isOn: Binding(
                get: { settings.summarizeRecordings && settings.llmBackend != nil },
                set: { settings.summarizeRecordings = $0 }))
                .disabled(settings.llmBackend == nil)
        }
    }

    private var testGroup: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button("Test the on-device model") { test() }
                .buttonStyle(.beanQuiet)
                .disabled(testing)
            if let result {
                Text(verbatim: result)
                    .font(BeanTheme.footnote)
                    .foregroundStyle(resultOK ? BeanTheme.inkSecondary : BeanTheme.signalText)
                    .padding(.horizontal, 16)
            }
        }
    }

    private func choiceRow(_ c: LLMChoice, title: String, subtitle: String) -> some View {
        Button {
            select(c)
        } label: {
            HStack(spacing: 12) {
                BeanSettingsRow(verbatim: title, subtitle: subtitle, showsChevron: false)
                Spacer(minLength: 0)
                Image(systemName: "checkmark")
                    .font(BeanTheme.body.weight(.semibold))
                    .foregroundStyle(BeanTheme.accent)
                    .opacity(choice == c ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(c == .onDevice && !availability.isAvailable && choice != .onDevice)
        .accessibilityAddTraits(choice == c ? .isSelected : [])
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

/// 设置 → 说话人和我的声音
struct VoiceSettingsView: View {
    let model: MobileModel

    var body: some View {
        BeanPage("Speakers and my voice") {
            VStack(alignment: .leading, spacing: 26) {
                MyVoiceSection(speakers: model.library.speakers)
                BeanSettingsGroup(footer: "Transcripts and speaker labels use built-in models and work offline.") {
                    NavigationLink { SpeechModelView(model: model) } label: {
                        BeanSettingsRow("Built-in speech models",
                                        value: model.models.state == .ready ? String(localized: "Bundled") : String(localized: "Missing"))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 20)
        }
        .onAppear { model.models.check() }
    }
}

/// 设置 → 语音识别模型：内置 SenseVoice + VAD 与声纹模型 CAM++ 状态（只读，不下载）
struct SpeechModelView: View {
    let model: MobileModel

    private var store: ModelStore { model.models }

    var body: some View {
        BeanPage("Speech recognition") {
            BeanSettingsGroup(footer: "Speech recognition and speaker identification run offline on this iPhone using bundled models. Nothing is downloaded and audio is never uploaded.") {
                BeanSettingsRow("SenseVoice + VAD", value: store.state == .ready ? String(localized: "Bundled") : String(localized: "Missing"),
                                showsChevron: false)
                BeanHairline()
                BeanSettingsRow("Speaker model (CAM++)", value: store.speakerReady ? String(localized: "Bundled") : String(localized: "Missing"),
                                showsChevron: false)
                BeanHairline()
                BeanSettingsRow("Size", value: StorageView.size(store.installedBytes > 0 ? store.installedBytes : store.totalBytes),
                                showsChevron: false)
            }
            .padding(.top, 20)
        }
        .onAppear { store.check() }
    }
}
