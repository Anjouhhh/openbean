// SPDX-License-Identifier: Apache-2.0

import OpenBeanVoice
import SwiftUI
import UIKit

/// 零配置场景下的 iOS 就地 AI 连接引导：当用户点击「摘要 / AI 成稿 / 写日记」而尚未配置 AI 引擎时弹出，
/// 配置完成后立刻继续刚才的动作，不打断心流。
struct MobileQuickAISetupSheet: View {
    @Bindable var settings: Settings
    let onConfigured: () -> Void
    var onCopyForAI: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var selectedPresetID: String = CloudPreset.deepseek.id
    @State private var apiKeyDraft = ""
    @State private var modelDraft = CloudPreset.deepseek.models.first ?? ""
    @State private var endpointDraft = ""
    @State private var testing = false
    @State private var errorMessage: String?

    private var appleAvailable: Bool { OnDeviceLLM.availability.isAvailable }
    private var selectedPreset: CloudPreset { CloudPreset.with(id: selectedPresetID) ?? .deepseek }

    private var connectDisabled: Bool {
        if testing { return true }
        let trimmedEndpoint = endpointDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedKey = apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if selectedPreset.isCustom { return trimmedEndpoint.isEmpty }
        return trimmedKey.isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                if appleAvailable {
                    Section {
                        Button {
                            settings.llmChoiceStored = LLMChoice.onDevice.rawValue
                            dismiss()
                            onConfigured()
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "apple.intelligence")
                                    .font(.title2)
                                    .foregroundStyle(BeanTheme.accent)
                                    .frame(width: 32)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Use Apple Intelligence (On-device)")
                                        .font(.callout.weight(.semibold))
                                        .foregroundStyle(BeanTheme.ink)
                                    Text("Private, free, and instant. No API key needed.")
                                        .font(.caption)
                                        .foregroundStyle(BeanTheme.inkSecondary)
                                }
                                Spacer()
                                Image(systemName: "arrow.right.circle.fill")
                                    .font(.title3)
                                    .foregroundStyle(BeanTheme.accent)
                            }
                            .padding(.vertical, 4)
                        }
                        .buttonStyle(.plain)
                    } footer: {
                        Text("Choose how OpenBean summarizes and polishes transcripts. You can change this anytime in Settings.")
                    }
                }

                Section {
                    Picker("Provider", selection: $selectedPresetID) {
                        ForEach(CloudPreset.all) { preset in
                            Text(preset.isCustom ? String(localized: "Custom address") : preset.name).tag(preset.id)
                        }
                    }
                    .onChange(of: selectedPresetID) { _, newID in
                        errorMessage = nil
                        if let p = CloudPreset.with(id: newID) {
                            modelDraft = p.models.first ?? ""
                            endpointDraft = p.isCustom ? "" : p.endpoint
                        }
                    }

                    if selectedPreset.isCustom {
                        TextField("https://… or http://192.168.…", text: $endpointDraft)
                            .textContentType(.URL)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }

                    HStack {
                        TextField("Model", text: $modelDraft)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        if !selectedPreset.models.isEmpty {
                            Menu {
                                ForEach(selectedPreset.models, id: \.self) { m in
                                    Button(m) { modelDraft = m }
                                }
                            } label: {
                                Image(systemName: "chevron.up.chevron.down")
                                    .foregroundStyle(BeanTheme.inkSecondary)
                            }
                        }
                    }

                    SecureField(
                        selectedPreset.isCustom ? String(localized: "API key (if the server needs one)") : String(localized: "API key"),
                        text: $apiKeyDraft
                    )

                    if let page = selectedPreset.keyPage, let u = URL(string: page) {
                        Link(String(localized: "Get an API key from \(selectedPreset.name)"), destination: u)
                    }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(BeanTheme.ochre)
                    }

                    Button {
                        Task { await connectCloud() }
                    } label: {
                        HStack {
                            Spacer()
                            if testing {
                                ProgressView()
                            } else {
                                Text("Connect & continue")
                                    .fontWeight(.semibold)
                            }
                            Spacer()
                        }
                    }
                    .disabled(connectDisabled)
                } header: {
                    Text("Or use a cloud or network service")
                } footer: {
                    if !appleAvailable {
                        Text("Choose how OpenBean summarizes and polishes transcripts. You can change this anytime in Settings.")
                    }
                }

                if let onCopyForAI {
                    Section {
                        Button {
                            dismiss()
                            onCopyForAI()
                        } label: {
                            Label("Skip — copy for my AI", systemImage: "doc.on.doc")
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(BeanTheme.canvas.ignoresSafeArea())
            .tint(BeanTheme.accent)
            .navigationTitle("Connect an AI engine")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onAppear {
                endpointDraft = selectedPreset.isCustom ? "" : selectedPreset.endpoint
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private func connectCloud() async {
        errorMessage = nil
        let ep = (selectedPreset.isCustom ? endpointDraft : selectedPreset.endpoint)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: ep), url.scheme != nil, url.host != nil else {
            errorMessage = ConnectionText.text(.invalidAddress, model: modelDraft)
            return
        }
        let chosenModel = modelDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (selectedPreset.models.first ?? "")
            : modelDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        var service = LLMService(endpoint: url, apiKey: key, model: chosenModel.isEmpty ? "local" : chosenModel)
        if !selectedPreset.isCustom { service.dialect = selectedPreset.dialect }

        if !Flavor.isDemo {
            testing = true
            let problem = await LLMConnectionTest.run(service, onPhone: true)
            testing = false
            if let problem {
                errorMessage = ConnectionText.text(problem, model: chosenModel)
                return
            }
        }

        settings.llmChoiceStored = LLMChoice.service.rawValue
        settings.cloudConfirmed = true
        settings.selectProvider(selectedPreset.id)
        if selectedPreset.isCustom { settings.polishEndpoint = ep }
        settings.polishModel = chosenModel
        settings.polishAPIKey = key
        dismiss()
        onConfigured()
    }
}

/// 说话人标签胶囊（iOS）：点击触发重命名弹窗
struct MobileSpeakerChip: View {
    let recordingID: UInt32
    let speaker: Int
    let library: LibraryStore
    let onTap: () -> Void

    private var tint: Color {
        switch speaker {
        case 0: return BeanTheme.accent
        case 1: return BeanTheme.sage
        case 2: return BeanTheme.ochre
        default: return BeanTheme.slate
        }
    }

    var body: some View {
        let label = library.speakerLabel(recordingID, speaker: speaker)
        Button(action: onTap) {
            HStack(spacing: 5) {
                Circle().fill(tint).frame(width: 6, height: 6)
                Text(label)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tint)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Capsule().fill(tint.opacity(0.12)))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Double-tap to rename this speaker")
    }
}
