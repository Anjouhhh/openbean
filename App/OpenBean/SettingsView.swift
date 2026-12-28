// SPDX-License-Identifier: Apache-2.0

import OpenBeanLibrary
import OpenBeanVoice
import Carbon.HIToolbox
import SwiftUI

// 设置不再是独立窗口：各模块的设置在各自的页面里（心力模式页 HeartSettings、语音输入页 VoiceTypingSettings、
// 录音豆页 RecorderSettingsSections），侧栏底部的「设置」页（GeneralSettingsPage）只放通用的几组。
// 老链接 openbean://settings/<名字> 由 SettingsRoute 换到新位置。

// MARK: - 语音输入页的设置

struct VoiceTypingSettings: View {
    @Bindable var settings: Settings
    let nav: Navigator

    var body: some View {
        ScrollViewReader { proxy in
            Form {
                VoiceSettingsSections(settings: settings)
                CleanUpSettingsSections(settings: settings)
                Section {
                    Button("Edit personal word list…") {
                        _ = AppPaths.readGlossary()
                        NSWorkspace.shared.open(AppPaths.glossary)
                    }
                    .buttonStyle(.link)
                } header: {
                    Text("Personal word list")
                } footer: {
                    Text("One term per line: names, product names, jargon. OpenBean fixes same-sounding names and spelling to these without an LLM, in voice typing and in library transcripts (where only terms of three or more characters are fixed by sound); clean-up prefers them too. For a word it keeps mishearing, add what it hears after an equals sign: Claude Code = cloud code, 克劳德 code")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .modifier(ScrollToSettingsAnchor(nav: nav, proxy: proxy))
        }
    }
}

/// 触发、输出、停顿
private struct VoiceSettingsSections: View {
    @Bindable var settings: Settings
    @State private var trusted = Typist.trusted
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        Section("Trigger") {
            // 分段按钮按文字宽度靠右；直接给 Picker 加 fixedSize 会让整行收缩、按钮浮在中间
            LabeledContent(DeviceWord.pick(settings.mode.callsDeviceHeartBean, "Heart bean button", "Recorder button")) {
                Picker("Recorder button", selection: $settings.buttonDictates) {
                    Text("Voice typing").tag(true)
                    Text("Record only").tag(false)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            Picker("Keyboard shortcut", selection: $settings.hotkey) {
                ForEach(Hotkey.Preset.allCases) { Text($0.label).tag($0) }
            }
            if settings.hotkey == .custom { ShortcutRecorder(settings: settings) }
            Toggle(isOn: $settings.readySound) {
                Text("Play a sound when it's ready to listen")
                Text("A soft tick when the bar turns into a microphone")
            }
        }

        Section("Output") {
            Toggle(isOn: $settings.typeIntoApp) {
                Text("Type into the active app")
                Text("Needs Accessibility permission. When off, the text is copied to the clipboard.")
            }
            if settings.typeIntoApp {
                HStack(spacing: 8) {
                    Circle().fill(trusted ? Color.green : .orange).frame(width: 8, height: 8)
                    Text(trusted ? "Accessibility permission granted" : "Needs Accessibility permission")
                        .foregroundStyle(trusted ? .secondary : .primary)
                    Spacer()
                    Button("Open System Settings") { Typist.requestTrust(); Typist.openAccessibilitySettings() }
                        .buttonStyle(.link)
                }
            }
            Toggle(isOn: $settings.keepHistory) {
                Text("Keep voice typing history on this Mac")
                Text("Shown on the Voice typing page and in Today")
            }
        }
        .onReceive(tick) { _ in trusted = Typist.trusted }

        Section {
            SliderRow(title: "End a phrase after a pause of", value: $settings.sentencePause, range: 0.4...1.5)
            SliderRow(title: "New paragraph after a pause of", value: $settings.paragraphGap, range: 1.0...5.0)
            PauseTimeline(phrase: settings.sentencePause, paragraph: settings.paragraphGap)
        } header: {
            Text("Pauses and layout")
        } footer: {
            Text("A too-short phrase pause chops sentences and hurts accuracy. Restart OpenBean after changing it.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// 停顿时间轴：多久定稿、哪段算逗号、哪段算句号、多久换段
private struct PauseTimeline: View {
    let phrase: Double
    let paragraph: Double

    var body: some View {
        let comma = 0.3
        let period = max(paragraph - phrase - comma, 0.2)
        let tail = 0.8
        GeometryReader { geo in
            let total = phrase + comma + period + tail
            let w = geo.size.width / total
            HStack(spacing: 0) {
                segment(Text("\(phrase, specifier: "%.1f") s · phrase"), width: phrase * w, color: MacBeanTheme.slate.opacity(0.55))
                segment(Text("comma"), width: comma * w, color: MacBeanTheme.accent.opacity(0.55))
                segment(Text("full stop"), width: period * w, color: MacBeanTheme.accent.opacity(0.78))
                segment(Text("\(paragraph, specifier: "%.1f") s · new paragraph"), width: tail * w, color: MacBeanTheme.accent, emphasis: true)
            }
        }
        .frame(height: 30)
        .accessibilityElement(children: .combine)
    }

    private func segment(_ label: Text, width: CGFloat, color: Color, emphasis: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Rectangle().fill(color).frame(height: 3)
            label.font(.caption2).foregroundStyle(emphasis ? Color.accentColor : .secondary)
                .lineLimit(1).fixedSize()
        }
        .frame(width: width, alignment: .leading)
    }
}

struct SliderRow: View {
    let title: LocalizedStringKey
    @Binding var value: Double
    let range: ClosedRange<Double>
    var body: some View {
        LabeledContent(title) {
            HStack {
                Slider(value: $value, in: range, step: 0.1).frame(width: 180)
                Text("\(value, specifier: "%.1f") s").monospacedDigit().frame(width: 44, alignment: .trailing)
            }
        }
    }
}

// MARK: - 润色（语音输入页；心力模式的日记和段摘要也用这里设的大模型服务）

private struct CleanUpSettingsSections: View {
    @Bindable var settings: Settings
    @State private var status: Polisher.Status?
    @State private var checking = false

    private var url: URL? { URL(string: settings.polishEndpoint) }
    private var isCloud: Bool { url.map { !Polisher.isLocal($0) } ?? false }

    var body: some View {
        Section {
            Toggle(isOn: $settings.polishEnabled) {
                Text("Clean up each sentence with an LLM")
                Text("Removes filler words, fixes likely homophones using your word list and keeps your wording.")
            }
        } header: {
            Text("Clean-up")
        }
        .id(SettingsAnchor.cleanUp)
        Section {
            TextField("Server address", text: $settings.polishEndpoint, prompt: Text("http://127.0.0.1:8092"))
            SecureField("API key", text: $settings.polishAPIKey, prompt: Text("Only needed for cloud services"))
            TextField("Model name", text: $settings.polishModel)
            HStack(spacing: 8) {
                if checking {
                    ProgressView().controlSize(.small)
                } else if let status {
                    Circle().fill(status == .ok ? Color.green : .orange).frame(width: 8, height: 8)
                    statusText(status).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer()
                Button("Check connection") { Task { await check() } }
            }
            if isCloud, let host = url?.host {
                Label {
                    Text("The text of each sentence is sent to \(host). Audio and speech recognition stay on this Mac.")
                } icon: {
                    Image(systemName: "icloud").foregroundStyle(.orange)
                }
                .font(.callout)
            }
        } header: {
            Text("LLM server")
        } footer: {
            Text("Any OpenAI-compatible service works: llama.cpp (llama-server), Ollama or LM Studio on this Mac, or cloud services such as DeepSeek, Qwen, Kimi and OpenAI. The API key is kept in your keychain. Summaries and the Heart mode diary use the same service.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .task { await check() }
        .onChange(of: settings.polishEndpoint) { status = nil }
        .onChange(of: settings.polishAPIKey) { status = nil }
    }

    private func statusText(_ s: Polisher.Status) -> Text {
        switch s {
        case .ok: return Text("Connected")
        case .unauthorized: return Text("Connected, but the API key was rejected")
        case let .unreachable(why): return Text("Not reachable: \(why)")
        }
    }

    private func check() async {
        #if DEMO || DEBUG
        if Flavor.isFake { status = .ok; return } // 演示版、预览不连任何服务
        #endif
        guard let url else { status = .unreachable(String(localized: "invalid address")); return }
        checking = true
        status = await Polisher.check(url, apiKey: settings.polishAPIKey)
        checking = false
    }
}

// MARK: - 录音豆页里的设置（同步、从设备删除）

struct RecorderSettingsSections: View {
    @Bindable var settings: Settings

    var body: some View {
        let heart = settings.mode.callsDeviceHeartBean
        Section {
            // 心力模式下固定自动同步：开关锁住、显示为开（关掉心力模式后回到用户自己的选择）
            Toggle(isOn: settings.mode.autoSyncLocked ? .constant(true) : $settings.autoSync) {
                Text("Sync new recordings automatically")
                if settings.mode.autoSyncLocked {
                    Text("Always on in Heart mode")
                } else {
                    Text("Over Bluetooth, when the recorder connects or goes back in its case")
                }
            }
            .disabled(settings.mode.autoSyncLocked)
        } header: {
            Text("Sync")
        } footer: {
            Text("Large recordings can be fetched over the recorder's own Wi‑Fi: OpenBean offers it in the toolbar while a long sync is running.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .id(SettingsAnchor.recorderSync)

        Section("Deleting from the device") {
            Toggle(isOn: $settings.deleteDictationAudio) {
                if heart {
                    Text("Delete voice-typing audio from the Heart bean")
                } else {
                    Text("Delete voice-typing audio from the recorder")
                }
                Text("Only files OpenBean created for voice typing are deleted. Deleted audio can't be recovered.")
            }
            if heart {
                // 心力模式的「同步后从心力豆删除」在心力模式页的设置里
                LabeledContent {
                    Button("Heart mode settings…") { AppModel.shared.nav.open(.heart) }
                } label: {
                    Text(settings.heartDeleteFromRecorder ? "Recordings are deleted from the Heart bean after they're synced"
                                                          : "Recordings stay on the Heart bean after they're synced")
                    Text("Set in Heart mode.")
                }
            }
        }
    }
}

// MARK: - 设置页（侧栏底部）：录音库和笔记、Agent、语音模型、更新和关于

struct GeneralSettingsPage: View {
    let model: AppModel

    var body: some View {
        @Bindable var settings = model.settings
        ScrollViewReader { proxy in
            Form {
                Section {
                    Toggle(isOn: $settings.autoTranscribe) {
                        Text("Transcribe recordings after download")
                        Text("Runs on this Mac with SenseVoice")
                    }
                    Toggle(isOn: $settings.cleanTranscripts) {
                        Text("Clean up filler words in transcripts")
                        Text("Hides filler words, stutters and repeats when you read, copy or export a transcript. The original text is kept; switch between Clean and Original above a transcript.")
                    }
                    LabeledContent("Library folder") {
                        Button("Show in Finder") { NSWorkspace.shared.open(AppPaths.library) }
                    }
                    // 和心力模式设置里的是同一个设置
                    DayStartPicker(settings: settings)
                } header: {
                    Text("Library")
                } footer: {
                    Text("The day start is used to group recordings and voice typing by day.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .id(GeneralSettingsGroup.library.rawValue)
                NoteSettingsSections(settings: settings, notes: model.library.notes)
                CloudASRAndUploadSections(settings: settings, uploads: model.uploads)
                AgentSettingsSection()
                    .id(GeneralSettingsGroup.agents.rawValue)
                Section("Speech models") {
                    ModelStatusRow(models: model.models)
                }
                .id(GeneralSettingsGroup.about.rawValue)
                AboutSection(updater: model.updater, settings: settings)
            }
            .formStyle(.grouped)
            .tint(MacBeanTheme.accent)
            .modifier(ScrollToSettingsAnchor(nav: model.nav, proxy: proxy))
        }
        .navigationTitle("Settings")
    }
}

/// 转写引擎（本机 SenseVoice vs 云端 OpenAI 兼容 ASR）与自定义 Webhook 自动上传配置
private struct CloudASRAndUploadSections: View {
    @Bindable var settings: Settings
    let uploads: UploadService
    @State private var testingASR = false
    @State private var asrTestResult: String?
    @State private var asrTestOK = false
    @State private var testingWebhook = false
    @State private var webhookTestResult: String?
    @State private var webhookTestOK = false

    private var asrPreset: CloudASRPreset? { CloudASRPreset.with(id: settings.cloudASRProvider) }

    var body: some View {
        Section {
            Picker("Transcription engine", selection: $settings.transcriptionEngine) {
                Text("On-device (SenseVoice)").tag(TranscriptionEngine.onDevice)
                Text("Cloud Transcription API").tag(TranscriptionEngine.cloudAPI)
            }
            if settings.transcriptionEngine == .cloudAPI {
                Picker("Provider", selection: Binding(
                    get: { settings.cloudASRProvider },
                    set: { asrTestResult = nil; settings.selectCloudASRProvider($0) }
                )) {
                    ForEach(CloudASRPreset.all) { preset in
                        Text(preset.isCustom ? String(localized: "Custom endpoint") : preset.name).tag(preset.id)
                    }
                }
                if let preset = asrPreset, preset.isCustom {
                    TextField("Endpoint URL", text: $settings.cloudASREndpoint, prompt: Text("https://…/v1/audio/transcriptions"))
                } else if let preset = asrPreset {
                    LabeledContent("Endpoint", value: preset.endpoint)
                        .font(.caption.monospaced())
                        .foregroundStyle(MacBeanTheme.inkSecondary)
                }
                TextField("Model name", text: $settings.cloudASRModel, prompt: Text("whisper-1"))
                SecureField("API key", text: $settings.cloudASRAPIKey)
                TextField("Language hint (optional)", text: $settings.cloudASRLanguage, prompt: Text("zh / en"))
                HStack(spacing: 8) {
                    if testingASR {
                        ProgressView().controlSize(.small)
                    } else if let asrTestResult {
                        Circle().fill(asrTestOK ? MacBeanTheme.sage : MacBeanTheme.signal).frame(width: 8, height: 8)
                        Text(asrTestResult).font(.caption).foregroundStyle(asrTestOK ? MacBeanTheme.inkSecondary : MacBeanTheme.signal)
                    }
                    Spacer()
                    Button("Test connection") { Task { await testASR() } }
                        .disabled(testingASR)
                }
            }
        } header: {
            Text("Audio transcription")
        } footer: {
            Text("On-device SenseVoice runs privately offline. Cloud API uses OpenAI-compatible multipart /v1/audio/transcriptions with verbose_json timestamps. API keys are kept in Keychain.")
                .font(.caption).foregroundStyle(.secondary)
        }

        Section {
            Toggle(isOn: $settings.webhookUploadEnabled) {
                Text("Auto-upload synced recordings")
                Text("POST audio (.ogg) and metadata (JSON) to your personal server or webhook.")
            }
            if settings.webhookUploadEnabled {
                TextField("Webhook URL", text: $settings.webhookEndpoint, prompt: Text("https://my-server.example.com/upload"))
                SecureField("Bearer token (optional)", text: $settings.webhookToken)
                Toggle("Wait for transcript before uploading", isOn: $settings.webhookIncludeTranscript)
                HStack(spacing: 8) {
                    if testingWebhook {
                        ProgressView().controlSize(.small)
                    } else if let webhookTestResult {
                        Circle().fill(webhookTestOK ? MacBeanTheme.sage : MacBeanTheme.signal).frame(width: 8, height: 8)
                        Text(webhookTestResult).font(.caption).foregroundStyle(webhookTestOK ? MacBeanTheme.inkSecondary : MacBeanTheme.signal)
                    }
                    Spacer()
                    Button("Test endpoint") { Task { await testWebhook() } }
                        .disabled(testingWebhook)
                }
            }
            if uploads.uploadedCount > 0 || uploads.pendingCount > 0 || uploads.failedCount > 0 {
                HStack(spacing: 14) {
                    Text("Uploaded: \(uploads.uploadedCount)").monospacedDigit()
                    Text("Queued: \(uploads.pendingCount)").monospacedDigit()
                    if uploads.failedCount > 0 {
                        Text("Failed: \(uploads.failedCount)").monospacedDigit().foregroundStyle(MacBeanTheme.signal)
                    }
                    Spacer()
                    if uploads.failedCount > 0 {
                        Button("Retry failed") { uploads.retryAllFailed() }
                            .controlSize(.small)
                    } else if uploads.pendingCount > 0 {
                        Button("Upload now") { uploads.scheduleDrain() }
                            .controlSize(.small)
                            .disabled(uploads.isRunning)
                    }
                }
                .font(.caption)
                .foregroundStyle(MacBeanTheme.inkSecondary)
            }
        } header: {
            Text("Personal server / Webhook")
        } footer: {
            Text("If your server responds with JSON containing \"segments\" or \"summary\", OpenBean imports them automatically. Local audio is kept until upload completes.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func testASR() async {
        testingASR = true
        defer { testingASR = false }
        guard let url = settings.cloudASRURL else {
            asrTestOK = false
            asrTestResult = problemText(.invalidAddress, model: settings.cloudASRModel)
            return
        }
        #if DEMO || DEBUG
        if Flavor.isFake {
            asrTestOK = true
            asrTestResult = String(localized: "Connected. Endpoint and key look ready.")
            return
        }
        #endif
        if let problem = await AudioUploadClient.testEndpoint(url, apiKey: settings.cloudASRAPIKey, onPhone: false) {
            asrTestOK = false
            asrTestResult = problemText(problem, model: settings.cloudASRModel)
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
            webhookTestResult = problemText(.invalidAddress, model: "")
            return
        }
        #if DEMO || DEBUG
        if Flavor.isFake {
            webhookTestOK = true
            webhookTestResult = String(localized: "Server is reachable.")
            return
        }
        #endif
        if let problem = await AudioUploadClient.testEndpoint(url, apiKey: settings.webhookToken, onPhone: false) {
            webhookTestOK = false
            webhookTestResult = problemText(problem, model: "")
        } else {
            webhookTestOK = true
            webhookTestResult = String(localized: "Server is reachable.")
        }
    }

    private func problemText(_ p: LLMConnectionProblem, model: String) -> String {
        switch p {
        case .invalidAddress: return String(localized: "Not a valid URL. Start with https:// (or http:// on your local network).")
        case .pointsToThisDevice: return String(localized: "Check the server address and port.")
        case .needsHTTPS: return String(localized: "Internet services must use https://.")
        case .badKey: return String(localized: "The service rejected the API key.")
        case .noCredit: return String(localized: "The account has no credit or quota left.")
        case .rateLimited: return String(localized: "Rate limited right now. Try again shortly.")
        case let .modelNotFound(s):
            return s.isEmpty ? String(localized: "Model “\(model)” was not found.")
                             : String(localized: "Model “\(model)” not found. Available: \(s.joined(separator: ", ")).")
        case .offline: return String(localized: "This Mac is offline.")
        case .localNetwork: return String(localized: "Can't reach this local network address.")
        case .cannotFindHost: return String(localized: "Can't find this server. Check the address.")
        case .cannotConnect: return String(localized: "Connection refused. Check the address and port.")
        case .timedOut: return String(localized: "The service took too long to answer.")
        case .secureConnection: return String(localized: "A secure connection couldn't be made.")
        case let .server(code): return String(localized: "Server error (HTTP \(code)).")
        case let .unexpected(code): return String(localized: "Unexpected response (HTTP \(code)).")
        case let .other(why): return why
        }
    }
}

/// 版本、更新、源代码、日志
private struct AboutSection: View {
    @Bindable var updater: Updater
    @Bindable var settings: Settings

    private var version: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let short = info["CFBundleShortVersionString"] as? String ?? ""
        let build = info["CFBundleVersion"] as? String ?? ""
        return build.isEmpty ? short : "\(short) (\(build))"
    }

    var body: some View {
        Section("OpenBean") {
            LabeledContent("Version") {
                HStack {
                    Text(version).textSelection(.enabled)
                    Button("Check now") { updater.check() }
                        .disabled(!updater.canCheck)
                }
            }
            Toggle("Automatically check for updates", isOn: $updater.automaticallyChecks)
                .disabled(!Flavor.updates)
            Toggle(isOn: $settings.alwaysShowInDock) {
                Text("Always show in Dock")
                Text("When off, OpenBean appears in the Dock and menu bar only while its window is open, and stays quietly in the status bar when closed.")
            }
            HStack(spacing: 16) {
                Link("Source code and protocol notes", destination: URL(string: "https://github.com/imraywang/openbean")!)
                Button("Open log") { NSWorkspace.shared.open(AppPaths.log) }
                    .buttonStyle(.link)
            }
            // 菜单栏图标左键直接打开主窗口，菜单要右键才出来：这里也放一个退出，不知道右键的人也能退出
            LabeledContent {
                Button("Quit OpenBean") { NSApp.terminate(nil) }
            } label: {
                Text("OpenBean keeps running in the menu bar after you close this window. Right-click its icon for the menu.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}

struct ModelStatusRow: View {
    let models: ModelStore
    var body: some View {
        HStack {
            switch models.state {
            case .checking:
                ProgressView().controlSize(.small); Text("Checking…")
            case .missing:
                Label("Not downloaded (about 240 MB)", systemImage: "arrow.down.circle")
                Spacer()
                Button("Download") { Task { await models.download() } }
            case let .downloading(p):
                ProgressView(value: p) { Text("Downloading speech models… \(Int(p * 100))%") }
            case .ready:
                // 「正常」统一画法：绿色的图标，文字照常
                Label {
                    Text("SenseVoice and voice activity models are ready")
                } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                }
            case let .failed(e):
                Label("Download failed: \(e)", systemImage: "xmark.octagon").foregroundStyle(.red)
                Spacer()
                Button("Retry") { Task { await models.download() } }
            }
        }
    }
}

/// 录一个自定义快捷键：点按钮后按下组合键；Esc 取消。录的时候先停掉现有快捷键，免得它被触发
struct ShortcutRecorder: View {
    @Bindable var settings: Settings
    @State private var recording = false
    @State private var monitor: Any?
    @State private var hint: String?

    var body: some View {
        LabeledContent {
            HStack(spacing: 8) {
                if let hint { Text(hint).font(.caption).foregroundStyle(.secondary) }
                Button(recording ? String(localized: "Press the shortcut…")
                                 : (settings.hotkeyCustom?.label ?? String(localized: "Record shortcut"))) {
                    recording ? stop() : start()
                }
            }
        } label: {
            Text("Custom shortcut")
            Text("Click, then press the keys. Use ⌘, ⌥ or ⌃ with a key, or an F key on its own. Esc cancels.")
        }
        .onDisappear { stop() }
    }

    private func start() {
        recording = true
        hint = nil
        Hotkey.shared.register(nil)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if Int(e.keyCode) == kVK_Escape { stop(); return nil }
            guard let combo = Hotkey.Combo(event: e) else {
                hint = String(localized: "Add ⌘, ⌥ or ⌃")
                return nil
            }
            // 先试着注册：被系统或别的 App 占用就不保存
            if Hotkey.shared.register((combo.code, combo.mods)) {
                settings.hotkeyCustom = combo
                stop()
            } else {
                hint = String(localized: "\(combo.label) is taken by another app")
            }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard recording else { return }
        recording = false
        Hotkey.shared.register(settings.hotkeyKey)
    }
}
