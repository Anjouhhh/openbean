// SPDX-License-Identifier: Apache-2.0

import SwiftUI

/// 首次启动：连接录音豆 → 下载语音模型 → 打字权限 → 试一试
struct OnboardingView: View {
    let model: AppModel
    @State private var step: Int
    @State private var trusted = Typist.trusted
    @State private var tryText = ""
    @Environment(\.dismissWindow) private var dismiss
    @Environment(\.openWindow) private var openWindow
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    private let steps = 4

    /// step：从第几步开始（预览用；正常都从 0 开始）
    init(model: AppModel, step: Int = 0) {
        self.model = model
        _step = State(initialValue: step)
    }

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch step {
                case 0: welcome
                case 1: recorder
                case 2: speech
                default: micSetup
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(28)

            MacHairline()
            HStack {
                HStack(spacing: 6) {
                    ForEach(0..<steps, id: \.self) { i in
                        Circle().fill(i == step ? MacBeanTheme.accent : MacBeanTheme.inkTertiary.opacity(0.35)).frame(width: 7, height: 7)
                    }
                }
                Spacer()
                if step > 0 { Button("Back") { step -= 1 } }
                if step < steps - 1 {
                    Button(step == 0 ? "Get started" : "Continue") { step += 1 }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Done") {
                        model.settings.onboardingDone = true
                        dismiss(id: "onboarding")
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(16)
            .background(MacBeanTheme.surface)
        }
        .frame(width: 560, height: 430)
        .background(MacBeanTheme.canvas)
        .tint(MacBeanTheme.accent)
        .onReceive(tick) { _ in trusted = Typist.trusted }
        #if DEMO
        .onChange(of: DemoState.shared.onboardingStep, initial: true) { _, s in step = s; trusted = Typist.trusted }
        #endif
    }

    private func header(_ icon: String, _ title: LocalizedStringKey, _ text: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if icon == "bean" {
                MacBeanHardwareGlyph(mode: model.device.isReady ? .wearing : .inCase, size: 58)
            } else {
                Image(systemName: icon).font(.system(size: 32)).foregroundStyle(MacBeanTheme.accent)
            }
            Text(title).font(.title.weight(.bold)).foregroundStyle(MacBeanTheme.ink)
            Text(text).foregroundStyle(MacBeanTheme.inkSecondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 18) {
            header("bean", "Welcome to OpenBean",
                   "Your all-day personal record and Mac microphone companion — private, offline, and cloud-free.")
            VStack(alignment: .leading, spacing: 9) {
                Label("Take the bean out and press its button to capture notes or feed your Mac voice apps.", systemImage: "waveform.and.mic")
                Label("Put it back in its case to sync, transcribe, and organize your day.", systemImage: "arrow.triangle.2.circlepath")
                Label("Speech recognition runs privately on this Mac, offline.", systemImage: "lock.shield")
            }
            .labelStyle(FixedIconLabel())
            .foregroundStyle(MacBeanTheme.ink)
        }
    }

    private var recorder: some View {
        VStack(alignment: .leading, spacing: 18) {
            header("bean", "Connect your recorder",
                   "Take the recorder out of its case. OpenBean finds it over Bluetooth — no pairing in System Settings needed. If macOS asks for Bluetooth access, allow it.")
            HStack(spacing: 10) {
                switch model.device.state {
                case .ready:
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text("Connected to \(model.device.deviceName)")
                case let .failed(e):
                    ProgressView().controlSize(.small)
                    Text("Still looking… \(model.device.problem?.advice ?? e)").foregroundStyle(.secondary)
                default:
                    ProgressView().controlSize(.small)
                    Text("Searching…").foregroundStyle(.secondary)
                }
            }
        }
    }

    private var speech: some View {
        VStack(alignment: .leading, spacing: 18) {
            header("square.and.arrow.down", "Download speech models",
                   "SenseVoice turns your speech into punctuated text on this Mac. The download is about 240 MB and happens once.")
            ModelStatusRow(models: model.models)
        }
    }

    private var micSetup: some View {
        VStack(alignment: .leading, spacing: 18) {
            header("waveform.and.mic", "Set up OpenBean Microphone",
                   "Install the virtual microphone driver to use your bean in Doubao, WeType, Zoom, or any voice app on this Mac.")
            HStack(spacing: 12) {
                if model.virtualMic.installing {
                    ProgressView().controlSize(.small)
                    Text("Installing driver…").foregroundStyle(.secondary)
                } else if model.virtualMic.driverStatus.isReady {
                    Label("Ready", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    Text("Select OpenBean Microphone in your voice app.").font(.caption).foregroundStyle(.secondary)
                } else {
                    Button("Install OpenBean Microphone…") {
                        Task { await model.virtualMic.installDriver() }
                    }
                    .buttonStyle(.borderedProminent)
                    Text("You can also do this later in Microphone.").font(.caption).foregroundStyle(.secondary)
                }
            }
            if let err = model.virtualMic.lastError, !err.isEmpty {
                Text(err).font(.caption).foregroundStyle(MacBeanTheme.signal)
            }
        }
        .onAppear { model.virtualMic.refreshDriverStatus() }
    }

    /* Legacy built-in voice typing onboarding steps disabled.
    private var typing: some View {
        VStack(alignment: .leading, spacing: 18) {
            header("keyboard", "Allow typing into other apps",
                   "To put text where your cursor is, macOS needs to let OpenBean send keystrokes. Turn on OpenBean under Privacy & Security → Accessibility (on some versions: Device Control and Data Access).")
            HStack {
                if trusted {
                    Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Button("Open System Settings") { Typist.requestTrust(); Typist.openAccessibilitySettings() }
                    Text("You can skip this; text then only appears in OpenBean.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var tryIt: some View {
        VStack(alignment: .leading, spacing: 14) {
            header("hand.tap", "Try it",
                   "Click in the box, press the recorder's button, wait for “Listening”, then speak. Press the button again to finish. The keyboard shortcut \(model.settings.hotkeyLabel) does the same.")
            TextEditor(text: $tryText)
                .font(.body)
                .frame(height: 110)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
        }
    }
    */
}

/// 图标列固定宽度：几个图标宽窄不一，文字也能左对齐
private struct FixedIconLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            configuration.icon.frame(width: 22, alignment: .center)
            configuration.title
        }
    }
}
