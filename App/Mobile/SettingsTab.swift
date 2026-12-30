// SPDX-License-Identifier: Apache-2.0

import OpenBeanKit
import OpenBeanVoice
import SwiftUI
import UIKit

/// 设置首页：什么会离开手机 / 录音 / 转写和整理 / 提醒 / 其他。
struct MobileSettingsTab: View {
    let model: MobileModel
    var isPresentedAsSheet = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var path: [SettingsRoute] = SettingsRoute.initial
    @State private var availability = OnDeviceLLM.availability
    @State private var usedBytes: Int64?
    @State private var wordCount = 0
    @State private var serviceHost: String?
    @State private var hasBindingKey = false

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    privacyCard
                    recordingGroup
                    transcriptGroup
                    alertsGroup
                    otherGroup
                }
                .padding(.horizontal, BeanTheme.pageMargin)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
            .background(BeanTheme.canvas.ignoresSafeArea())
            .tint(BeanTheme.accent)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                if isPresentedAsSheet {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { dismiss() } label: { Image(systemName: "xmark") }
                            .accessibilityLabel(Text("Close"))
                    }
                }
            }
            .navigationDestination(for: SettingsRoute.self) { destination($0) }
            .onAppear { refresh() }
            .onChange(of: phase) { _, p in if p == .active { refresh() } }
            // 从子页面回来时重新读一遍右侧的值
            .onChange(of: path) { _, p in if p.isEmpty { refresh() } }
            .task(id: path.isEmpty) { await measure() }
        }
    }

    // MARK: 分组

    private var privacyCard: some View {
        NavigationLink(value: SettingsRoute.privacy) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("What leaves this iPhone")
                        .font(BeanTheme.rowTitle)
                        .foregroundStyle(BeanTheme.outboundInk)
                    Text("Only text you confirm and send yourself")
                        .font(BeanTheme.footnote)
                        .foregroundStyle(BeanTheme.outboundInkSecondary)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(BeanTheme.footnote.weight(.semibold))
                    .foregroundStyle(BeanTheme.outboundInkSecondary)
                    .accessibilityHidden(true)
            }
            .padding(EdgeInsets(top: 14, leading: 18, bottom: 14, trailing: 16))
            .background(BeanTheme.outbound, in: RoundedRectangle(cornerRadius: BeanTheme.groupRadius, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var recordingGroup: some View {
        @Bindable var settings = model.settings
        let locked = settings.mode.autoSyncLocked
        return BeanSettingsGroup(title: "Recording") {
            BeanSettingsToggleRow(
                title: "Sync when back in the case",
                subtitle: locked ? "Always on while all-day journal is on" : nil,
                isOn: Binding(get: { settings.mode.autoSync }, set: { settings.autoSync = $0 }))
                .disabled(locked)
            BeanHairline()
            DeleteAfterSyncRow(settings: settings)
            BeanHairline()
            KeepAudioRow(library: model.library)
            BeanHairline()
            DayStartRow(settings: settings)
            BeanHairline()
            link(.journal, BeanSettingsRow("All-day journal", value: onOff(settings.heartMode)))
        }
    }

    private var transcriptGroup: some View {
        @Bindable var settings = model.settings
        return BeanSettingsGroup(title: "Transcripts and notes",
                                 footer: "Transcripts and speaker labels use built-in models and work offline.") {
            BeanSettingsToggleRow(title: "Transcribe after syncing", isOn: $settings.autoTranscribe)
            BeanHairline()
            BeanSettingsToggleRow(title: "Remove filler words and repeats", isOn: $settings.cleanTranscripts)
            BeanHairline()
            link(.model, BeanSettingsRow("Summaries and journal", value: modelSummary))
            BeanHairline()
            link(.words, BeanSettingsRow("Personal word list", value: String(localized: "\(wordCount) terms")))
            BeanHairline()
            link(.voice, BeanSettingsRow("Speakers and my voice"))
        }
    }

    private var alertsGroup: some View {
        @Bindable var settings = model.settings
        return BeanSettingsGroup(title: "Alerts") {
            NotificationPermissionRow()
            BeanSettingsToggleRow(title: "Recording starts and stops", isOn: $settings.notifyOnButtonRecord)
            BeanHairline()
            BeanSettingsToggleRow(title: "Recorder left behind", subtitle: "After 3 minutes disconnected",
                                  isOn: $settings.notifyOnLeftBehind)
            BeanHairline()
            BeanSettingsToggleRow(title: "Low battery", isOn: $settings.notifyOnLowBattery)
        }
    }

    private var otherGroup: some View {
        VStack(spacing: 8) {
            BeanSettingsGroup(title: "Other") {
                link(.aiService, BeanSettingsRow("My AI service", value: serviceHost ?? String(localized: "Not set up")))
                BeanHairline()
                link(.storage, BeanSettingsRow("Storage", value: usedBytes.map { StorageView.size($0) }))
                BeanHairline()
                link(.binding, BeanSettingsRow("Recorder binding key", value: bindingSummary))
                BeanHairline()
                Button {
                    MobileRouter.shared.showOnboarding = true
                } label: {
                    BeanSettingsRow("Show the setup guide again")
                }
                .buttonStyle(.plain)
                if !Flavor.launchedWithDemoArg {
                    BeanHairline()
                    sampleDataRow
                }
            }
            aboutLink
        }
    }

    private var sampleDataRow: some View {
        BeanSettingsToggleRow(title: "Preview with sample data", isOn: Binding(
            get: { Flavor.isInAppDemo },
            set: { enabled in
                DemoSessionHost.shared.setDemoMode(enabled)
                if isPresentedAsSheet { dismiss() }
            }))
    }

    private var aboutLink: some View {
        NavigationLink(value: SettingsRoute.about) {
            Text("OpenBean Private \(AboutView.version), open source")
                .font(BeanTheme.footnote)
                .foregroundStyle(BeanTheme.inkTertiary)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .padding(.horizontal, 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func link(_ route: SettingsRoute, _ row: BeanSettingsRow) -> some View {
        NavigationLink(value: route) { row }
            .buttonStyle(.plain)
    }

    @ViewBuilder
    private func destination(_ route: SettingsRoute) -> some View {
        switch route {
        case .privacy: PrivacyView()
        case .model: ModelChoiceView(model: model)
        case .speech: SpeechModelView(model: model)
        case .journal: HeartSettingsView(model: model)
        case .words: WordListView()
        case .voice: VoiceSettingsView(model: model)
        case .aiService: AIServiceView()
        case .storage: StorageView(library: model.library)
        case .binding: RecorderBindingView(model: model)
        case .about: AboutView()
        case .licences: LicencesView()
        }
    }

    // MARK: 右侧的值

    private var modelSummary: String {
        switch model.settings.llmChoice {
        case .onDevice: return String(localized: "Apple on-device")
        case .service, .none:
            return availability.isAvailable ? String(localized: "Off") : OnDeviceText.short(availability)
        }
    }

    private var bindingSummary: String? {
        if model.device.bindingRequired { return String(localized: "Required") }
        return hasBindingKey ? String(localized: "Installed") : nil
    }

    private func onOff(_ on: Bool) -> String {
        on ? String(localized: "On") : String(localized: "Off")
    }

    private func refresh() {
        availability = OnDeviceLLM.availability
        wordCount = GlossaryFile.load().entries.count
        serviceHost = AIService.savedHost
        hasBindingKey = Flavor.isFake ? !model.device.bindingRequired : BindingCredentials.exists()
    }

    private func measure() async {
        guard path.isEmpty else { return }
        let fake = Flavor.isFake
        usedBytes = await Task.detached(priority: .utility) {
            StorageUsage.measure(library: AppPaths.library, models: AppPaths.models, removable: [],
                                 transcriptOnly: 0, fakeModels: fake).total
        }.value
    }
}

/// 设置里的子页面。截图用启动参数 `-settingsScreen <名字>` 直接打开（只在演示版里认）
enum SettingsRoute: String, Hashable {
    case privacy, model, speech, journal, words, voice, aiService, storage, binding, about, licences

    static var initial: [SettingsRoute] {
        guard Flavor.isDemo, let name = UserDefaults.standard.string(forKey: "settingsScreen"),
              let route = SettingsRoute(rawValue: name) else { return [] }
        switch route {
        case .speech: return [.voice, .speech]
        case .licences: return [.about, .licences]
        default: return [route]
        }
    }
}
