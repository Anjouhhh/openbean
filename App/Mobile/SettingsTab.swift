// SPDX-License-Identifier: Apache-2.0

import OpenBeanVoice
import SwiftUI
import UIKit

/// 设置首页：本机离线识别模型 / 端侧整理模型 / 全天候记录与同步 / 转写与存储 / 一天从几点开始 / 硬件与诊断。
struct MobileSettingsTab: View {
    let model: MobileModel
    var isPresentedAsSheet = false
    @Environment(\.dismiss) private var dismiss
    @State private var path: [SettingsRoute] = SettingsRoute.initial
    @State private var availability = OnDeviceLLM.availability
    @Environment(\.scenePhase) private var phase

    var body: some View {
        @Bindable var settings = model.settings
        NavigationStack(path: $path) {
            Form {
                // 1. 本机离线语音与声纹模型
                Section {
                    NavigationLink(value: SettingsRoute.speech) {
                        LabeledContent("SenseVoice model", value: speechSummary)
                    }
                } header: {
                    Text("Speech recognition")
                } footer: {
                    Text("Speech recognition and speaker identification run offline on this iPhone using bundled models. Audio is never uploaded.")
                }

                // 2. 整理用的模型（仅苹果端侧模型或关闭）
                Section {
                    NavigationLink(value: SettingsRoute.model) {
                        LabeledContent("Model", value: modelSummary)
                    }
                    if settings.llmChoice == .none, !availability.isAvailable {
                        Label(OnDeviceText.unavailable(availability), systemImage: "exclamationmark.triangle")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                } header: {
                    Text("Model for summaries")
                } footer: {
                    Text(settings.llmDisclosure.sentence)
                }

                // 3. 24/7 全天候记录与自动同步
                Section {
                    NavigationLink { HeartSettingsView(model: model) } label: {
                        Label("24/7 capture & Heart mode", systemImage: "heart.text.square")
                    }
                    Toggle("Notify when bean button starts/stops recording", isOn: $settings.notifyOnButtonRecord)
                        .tint(BeanTheme.accent)
                    Toggle("Left-behind alert (3 min disconnect)", isOn: $settings.notifyOnLeftBehind)
                        .tint(BeanTheme.accent)
                    Toggle("Low battery alert", isOn: $settings.notifyOnLowBattery)
                        .tint(BeanTheme.accent)
                    Toggle("Transcribe after syncing", isOn: $settings.autoTranscribe)
                        .tint(BeanTheme.accent)
                    Toggle("Summarise after transcribing", isOn: Binding(
                        get: { settings.summarizeRecordings && settings.llmBackend != nil },
                        set: { settings.summarizeRecordings = $0 }))
                        .tint(BeanTheme.accent)
                        .disabled(settings.llmBackend == nil)
                    Toggle("Sync automatically", isOn: $settings.autoSync)
                        .tint(BeanTheme.accent)
                } header: {
                    Text("All-day capture & sync")
                } footer: {
                    if settings.llmBackend == nil {
                        Text("Summaries and the diary use Apple Intelligence on this iPhone when available.")
                    } else {
                        Text("Tip: Assign “Toggle Bean Recording” to your iPhone Action Button or call it with Siri & Shortcuts.")
                    }
                }

                // 4. 转写与词表
                Section {
                    Toggle("Clean up filler words in transcripts", isOn: $settings.cleanTranscripts)
                        .tint(BeanTheme.accent)
                    NavigationLink { WordListView() } label: {
                        Label("Personal word list", systemImage: "character.book.closed")
                    }
                    NavigationLink { StorageView(library: model.library) } label: {
                        Label("Storage", systemImage: "internaldrive")
                    }
                } header: {
                    Text("Transcripts & storage")
                } footer: {
                    Text("Hides filler words, stutters and repeats when you read, copy or share a transcript. The original text is kept; switch between Clean and Original above a transcript.")
                }

                // 5. 一天从几点开始
                Section {
                    Stepper(value: $settings.dayStartHour, in: 0...8) {
                        LabeledContent("A day starts at", value: hourText(settings.dayStartHour))
                    }
                } footer: {
                    Text("Recordings before this hour count toward the previous day, in Today and in the diary.")
                }

                // 6. 硬件与诊断
                Section {
                    NavigationLink(value: SettingsRoute.binding) {
                        Label("Firmware binding key", systemImage: "key")
                    }
                    Button {
                        MobileRouter.shared.showOnboarding = true
                    } label: {
                        Label("24/7 setup guide", systemImage: "sparkles.rectangle.stack")
                    }
                    if !Flavor.launchedWithDemoArg {
                        Toggle("Sample preview mode", isOn: Binding(
                            get: { Flavor.isInAppDemo },
                            set: { enabled in
                                DemoSessionHost.shared.setDemoMode(enabled)
                                if isPresentedAsSheet { dismiss() }
                            }
                        ))
                        .tint(BeanTheme.accent)
                    }
                    LabeledContent("Version", value: "\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") (\(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""))")
                } header: {
                    Text("Hardware & diagnostics")
                } footer: {
                    Text("OpenBean is open source. Automatic sync, transcription, and on-device summaries stay local; external AI only sends transcript text after you review and confirm in Organize with My AI.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(BeanTheme.canvas.ignoresSafeArea())
            .tint(BeanTheme.accent)
            .scrollEdgeEffectStyle(.soft, for: .all)
            .navigationTitle("Settings")
            .toolbar {
                if isPresentedAsSheet {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
            }
            .navigationDestination(for: SettingsRoute.self) { r in
                switch r {
                case .model: ModelChoiceView(model: model)
                case .speech: SpeechModelView(model: model)
                case .binding: RecorderBindingView(model: model)
                }
            }
            .onAppear { availability = OnDeviceLLM.availability }
            .onChange(of: phase) { _, p in if p == .active { availability = OnDeviceLLM.availability } }
        }
    }

    private var modelSummary: String {
        switch model.settings.llmChoice {
        case .onDevice: return String(localized: "Apple on-device")
        case .service, .none:
            return availability.isAvailable ? String(localized: "Off") : OnDeviceText.short(availability)
        }
    }

    private var speechSummary: String {
        switch model.models.state {
        case .checking: return String(localized: "Checking…")
        case .ready: return String(localized: "Bundled")
        case .missing, .downloading, .failed: return String(localized: "Missing")
        }
    }

    private func hourText(_ h: Int) -> String {
        Calendar.current.date(bySettingHour: h, minute: 0, second: 0, of: .now)?.formatted(date: .omitted, time: .shortened) ?? "\(h):00"
    }
}

/// 设置里的子页面
enum SettingsRoute: Hashable {
    case model, speech, binding

    static var initial: [SettingsRoute] {
        switch UserDefaults.standard.string(forKey: "settingsScreen") {
        case "model": return [.model]
        case "speech": return [.speech]
        case "binding": return [.binding]
        default: return []
        }
    }
}
