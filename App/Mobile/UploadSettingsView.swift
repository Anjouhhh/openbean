// SPDX-License-Identifier: Apache-2.0

import OpenBeanLibrary
import OpenBeanVoice
import SwiftUI

/// Settings → Audio Processing & Upload:
/// Configure how synced recordings are transcribed (On-Device SenseVoice vs Cloud OpenAI-compatible ASR)
/// and whether audio + metadata are automatically uploaded to a personal cloud / webhook server.
struct UploadSettingsView: View {
    let model: MobileModel
    @State private var testingASR = false
    @State private var asrTestResult: String?
    @State private var asrTestOK = false
    @State private var testingWebhook = false
    @State private var webhookTestResult: String?
    @State private var webhookTestOK = false

    private var settings: Settings { model.settings }
    private var uploads: UploadService { model.library.uploads }
    private var asrPreset: CloudASRPreset? { CloudASRPreset.with(id: settings.cloudASRProvider) }

    var body: some View {
        @Bindable var settings = model.settings
        Form {
            Section {
                engineRow(.onDevice,
                          title: String(localized: "On-device (SenseVoice)"),
                          subtitle: String(localized: "Offline and private. Audio stays on this iPhone."))
                engineRow(.cloudAPI,
                          title: String(localized: "Cloud Transcription API"),
                          subtitle: String(localized: "Upload synced audio to OpenAI Whisper, Groq, SiliconFlow, or custom API."))
            } header: {
                Text("Transcription engine")
            } footer: {
                Text(settings.transcriptionEngine == .onDevice
                     ? "Speech recognition runs locally on this iPhone using SenseVoice."
                     : "Synced audio files are uploaded to the API below to produce timestamped transcripts for your daily timeline and diary.")
            }

            if settings.transcriptionEngine == .onDevice {
                Section {
                    NavigationLink(value: SettingsRoute.speech) {
                        LabeledContent("SenseVoice model", value: speechModelLabel)
                    }
                }
            } else {
                Section("Cloud transcription service") {
                    ForEach(CloudASRPreset.all) { preset in
                        Button {
                            asrTestResult = nil
                            settings.selectCloudASRProvider(preset.id)
                        } label: {
                            HStack {
                                Text(preset.isCustom ? String(localized: "Custom endpoint") : preset.name)
                                    .foregroundStyle(.primary)
                                Spacer()
                                if settings.cloudASRProvider == preset.id {
                                    Image(systemName: "checkmark").foregroundStyle(.tint)
                                }
                            }
                        }
                    }
                }

                if let preset = asrPreset {
                    Section {
                        if preset.isCustom {
                            TextField("https://…/v1/audio/transcriptions", text: $settings.cloudASREndpoint)
                                .textContentType(.URL)
                                .keyboardType(.URL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        } else {
                            LabeledContent("Endpoint", value: preset.endpoint).font(.footnote)
                        }
                        HStack {
                            TextField("Model (e.g. whisper-1)", text: $settings.cloudASRModel)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            if !preset.models.isEmpty {
                                Menu {
                                    ForEach(preset.models, id: \.self) { m in
                                        Button(m) { settings.cloudASRModel = m }
                                    }
                                } label: { Image(systemName: "chevron.up.chevron.down") }
                            }
                        }
                        SecureField("API key", text: $settings.cloudASRAPIKey)
                        TextField("Language hint (optional, e.g. zh, en)", text: $settings.cloudASRLanguage)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        if let page = preset.keyPage, let url = URL(string: page) {
                            Link(String(localized: "Get an API key from \(preset.name)"), destination: url)
                        }
                        HStack {
                            Button("Test connection") { Task { await testASR() } }.disabled(testingASR)
                            Spacer()
                            if testingASR { ProgressView() }
                        }
                        if let asrTestResult {
                            Text(asrTestResult).font(.footnote).foregroundStyle(asrTestOK ? .green : .red)
                        }
                    } footer: {
                        Text("Stored securely in this iPhone's keychain. Uses OpenAI-compatible multipart /v1/audio/transcriptions with verbose_json timestamps.")
                    }
                }
            }

            Section {
                Toggle("Auto-upload to custom server", isOn: $settings.webhookUploadEnabled)
                    .tint(BeanTheme.accent)
                if settings.webhookUploadEnabled {
                    TextField("https://my-server.example.com/upload", text: $settings.webhookEndpoint)
                        .textContentType(.URL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Bearer token (optional)", text: $settings.webhookToken)
                    Toggle("Wait for transcript before uploading", isOn: $settings.webhookIncludeTranscript)
                        .tint(BeanTheme.accent)
                    HStack {
                        Button("Test endpoint") { Task { await testWebhook() } }.disabled(testingWebhook)
                        Spacer()
                        if testingWebhook { ProgressView() }
                    }
                    if let webhookTestResult {
                        Text(webhookTestResult).font(.footnote).foregroundStyle(webhookTestOK ? .green : .red)
                    }
                }
            } header: {
                Text("Personal server / Webhook")
            } footer: {
                Text("POSTs multipart/form-data with fields \"audio\" (.ogg) and \"metadata\" (JSON). If your server replies with JSON containing \"segments\" or \"summary\", OpenBean imports them automatically.")
            }

            Section {
                Toggle("Upload over Wi‑Fi only", isOn: $settings.uploadWifiOnly)
                    .tint(BeanTheme.accent)
                LabeledContent("Uploaded", value: "\(uploads.uploadedCount)")
                LabeledContent("Queued", value: "\(uploads.pendingCount)")
                LabeledContent("Failed", value: "\(uploads.failedCount)")
                if uploads.failedCount > 0 {
                    Button("Retry failed uploads") { uploads.retryAllFailed() }
                }
                if uploads.pendingCount > 0 {
                    Button("Upload queued now") { uploads.scheduleDrain() }
                        .disabled(uploads.isRunning)
                }
            } header: {
                Text("Upload queue")
            } footer: {
                Text("Failed uploads retry automatically in the background with backoff. Local audio is kept until upload succeeds.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(BeanTheme.canvas.ignoresSafeArea())
        .tint(BeanTheme.accent)
        .navigationTitle("Processing & upload")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func engineRow(_ engine: TranscriptionEngine, title: String, subtitle: String) -> some View {
        Button {
            settings.transcriptionEngine = engine
            Log.write("转写引擎切换为：\(engine.rawValue)")
            if engine == .onDevice { model.downloadSpeechModelIfNeeded() }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(.primary)
                    Text(subtitle).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer()
                if settings.transcriptionEngine == engine {
                    Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var speechModelLabel: String {
        switch model.models.state {
        case .checking: return String(localized: "Checking…")
        case .ready: return String(localized: "Ready")
        case .missing: return String(localized: "Not downloaded")
        case let .downloading(p): return String(localized: "Downloading… \(Int(p * 100))%")
        case .failed: return String(localized: "Download failed")
        }
    }

    private func testASR() async {
        testingASR = true
        defer { testingASR = false }
        guard let url = settings.cloudASRURL else {
            asrTestOK = false
            asrTestResult = ConnectionText.text(.invalidAddress, model: settings.cloudASRModel)
            return
        }
        if Flavor.isDemo {
            asrTestOK = true
            asrTestResult = String(localized: "Connected. Endpoint and key look ready.")
            return
        }
        if let problem = await AudioUploadClient.testEndpoint(url, apiKey: settings.cloudASRAPIKey, onPhone: true) {
            asrTestOK = false
            asrTestResult = ConnectionText.text(problem, model: settings.cloudASRModel)
        } else {
            asrTestOK = true
            asrTestResult = String(localized: "Connected. Endpoint and key look ready.")
        }
    }

    private func testWebhook() async {
        testingWebhook = true
        defer { testingWebhook = false }
        guard let url = settings.webhookURL else {
            webhookTestOK = false
            webhookTestResult = ConnectionText.text(.invalidAddress, model: "")
            return
        }
        if Flavor.isDemo {
            webhookTestOK = true
            webhookTestResult = String(localized: "Server is reachable.")
            return
        }
        if let problem = await AudioUploadClient.testEndpoint(url, apiKey: settings.webhookToken, onPhone: true) {
            webhookTestOK = false
            webhookTestResult = ConnectionText.text(problem, model: "")
        } else {
            webhookTestOK = true
            webhookTestResult = String(localized: "Server is reachable.")
        }
    }
}
