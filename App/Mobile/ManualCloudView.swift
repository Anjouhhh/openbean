// SPDX-License-Identifier: Apache-2.0

import SwiftUI
import UIKit

/// Optional, single-recording manual cloud AI sheet.
/// Never sends automatically, never retries, and never logs secrets or transcript text.
struct ManualCloudView: View {
    let recordingFolder: URL
    let initialTranscript: String
    let onSavedResultChanged: () -> Void

    @Environment(\.dismiss) private var dismiss

    private let settingsStore: ManualCloudSettingsStore
    private let keyStore: ManualCloudKeychainStore

    @State private var draft: ManualCloudDraft
    @State private var pendingSnapshot: ManualCloudRequestSnapshot?
    @State private var inFlightTask: Task<Void, Never>?
    @State private var inFlightRequestID: UUID?
    @State private var inFlightHost: String?
    @State private var latestResult: ManualCloudResult?
    @State private var savedResult: ManualCloudSavedResult?
    @State private var errorMessage: String?
    @State private var statusBanner: String?
    @State private var confirmForgetAll = false
    @State private var confirmDeleteSaved = false

    private var language: ManualCloudLanguage { ManualCloudLanguage.current() }
    private var isSending: Bool { inFlightTask != nil }

    private func t(_ zh: String, _ en: String) -> String {
        ManualCloudCopy.pick(zh, en, language: language)
    }

    init(recordingFolder: URL, initialTranscript: String, onSavedResultChanged: @escaping () -> Void) {
        self.recordingFolder = recordingFolder
        self.initialTranscript = initialTranscript
        self.onSavedResultChanged = onSavedResultChanged
        let settingsStore = ManualCloudSettingsStore()
        let keyStore = ManualCloudKeychainStore()
        self.settingsStore = settingsStore
        self.keyStore = keyStore
        _draft = State(initialValue: ManualCloudDraft.load(
            initialTranscript: initialTranscript,
            defaultInstructions: ManualCloudCopy.defaultInstructions(),
            settingsStore: settingsStore,
            keyStore: keyStore
        ))
        _savedResult = State(initialValue: ManualCloudResultStore.load(in: recordingFolder))
    }

    var body: some View {
        NavigationStack {
            Form {
                privacyNoticeSection
                configurationSection
                instructionsSection
                transcriptPreviewSection
                sendSection
                if let latestResult {
                    latestResultSection(latestResult)
                }
                if let savedResult {
                    savedResultSection(savedResult)
                }
            }
            .scrollContentBackground(.hidden)
            .background(BeanTheme.canvas.ignoresSafeArea())
            .tint(BeanTheme.accent)
            .navigationTitle(ManualCloudCopy.entryButtonTitle(language: language))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(t("关闭", "Close")) {
                        cancelInFlight(showStatus: false)
                        dismiss()
                    }
                }
            }
            .onDisappear {
                cancelInFlight(showStatus: false)
            }
            .sheet(item: $pendingSnapshot) { snapshot in
                ManualCloudConfirmSheet(
                    snapshot: snapshot,
                    language: language,
                    onCancel: { pendingSnapshot = nil },
                    onConfirmSend: {
                        // A second tap while the sheet is closing must not send again.
                        guard pendingSnapshot?.id == snapshot.id else { return }
                        pendingSnapshot = nil
                        sendConfirmed(snapshot)
                    }
                )
            }
            .confirmationDialog(
                t("清除所有已保存的云端配置和密钥？", "Forget all saved cloud settings and keys?"),
                isPresented: $confirmForgetAll,
                titleVisibility: .visible
            ) {
                Button(t("清除全部", "Forget all"), role: .destructive) {
                    forgetAll()
                }
                Button(t("取消", "Cancel"), role: .cancel) {}
            } message: {
                Text(t(
                    "将删除已保存的接口地址、模型以及本机钥匙串中保存的所有手动云端 API 密钥，并将指令重置为默认。当前转写预览不会被修改。",
                    "This removes your saved API URL, model, and all manual cloud API keys from this device's Keychain, and resets instructions to the default. The transcript preview is kept."
                ))
            }
            .confirmationDialog(
                t("删除本地保存的 AI 整理结果？", "Delete saved AI result?"),
                isPresented: $confirmDeleteSaved,
                titleVisibility: .visible
            ) {
                Button(t("删除", "Delete"), role: .destructive) {
                    deleteSavedResult()
                }
                Button(t("取消", "Cancel"), role: .cancel) {}
            } message: {
                Text(t(
                    "仅删除此录音文件夹中保存的 AI 整理结果，不影响原始转写和音频。",
                    "Removes only the saved AI result from this recording's folder. Your transcript and audio are unchanged."
                ))
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    // MARK: - Sections

    private var privacyNoticeSection: some View {
        Section {
            Label {
                Text(t(
                    "此功能默认关闭且仅在您手动确认后发送一次。仅发送下方编辑后的指令与当前这条录音的转写文本，不包含音频、词表、元数据或其他录音。",
                    "Optional and manual only. Nothing is sent until you confirm. Only the edited instructions and this single transcript below are sent over HTTPS—never audio, glossary, metadata, or other recordings."
                ))
                .font(.footnote)
                .foregroundStyle(BeanTheme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "lock.shield")
                    .foregroundStyle(BeanTheme.accent)
            }
        }
    }

    private var configurationSection: some View {
        Section {
            TextField(
                "https://api.example.com/v1/chat/completions",
                text: Binding(
                    get: { draft.endpointText },
                    set: {
                        errorMessage = nil
                        statusBanner = nil
                        draft.updateEndpoint($0, keyStore: keyStore)
                    }
                )
            )
            .textContentType(.URL)
            .keyboardType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .disabled(isSending)

            if let endpointError = draft.endpointValidationError {
                Label(
                    ManualCloudCopy.validationMessage(endpointError, language: language),
                    systemImage: "exclamationmark.triangle"
                )
                .font(.caption)
                .foregroundStyle(BeanTheme.ochre)
            }

            TextField(
                t("模型名称（如 gpt-4o-mini）", "Model (e.g. gpt-4o-mini)"),
                text: $draft.modelText
            )
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .disabled(isSending)

            SecureField(
                t("API 密钥", "API key"),
                text: Binding(
                    get: { draft.apiKeyText },
                    set: {
                        errorMessage = nil
                        statusBanner = nil
                        draft.updateAPIKey($0)
                    }
                )
            )
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .disabled(isSending || draft.parsedEndpoint == nil)

            if draft.parsedEndpoint == nil {
                Text(t(
                    "请先输入有效的 HTTPS 接口地址，再输入该地址对应的 API 密钥。",
                    "Enter a valid HTTPS API URL first so the API key binds strictly to that exact endpoint."
                ))
                .font(.caption)
                .foregroundStyle(BeanTheme.inkSecondary)
            } else if draft.staleKeyClearedNotice {
                Label(
                    t(
                        "接口地址已更改，已清空之前的密钥以防发送到新地址。",
                        "Endpoint changed. Cleared the previous API key so it cannot be forwarded to the new URL."
                    ),
                    systemImage: "key.slash"
                )
                .font(.caption)
                .foregroundStyle(BeanTheme.ochre)
            } else if draft.hasStoredKeyForCurrentEndpoint {
                Label(
                    t(
                        "此精确地址的密钥保存在本机钥匙串（仅限此设备，不同步云端）。",
                        "Key stored in ThisDeviceOnly Keychain bound to this exact endpoint."
                    ),
                    systemImage: "checkmark.shield"
                )
                .font(.caption)
                .foregroundStyle(BeanTheme.sage)
            }

            if draft.hasStoredKeyForCurrentEndpoint || !draft.apiKeyText.isEmpty {
                Button(role: .destructive) {
                    forgetCurrentKey()
                } label: {
                    Label(t("忘记此地址的 API 密钥", "Forget key for this endpoint"), systemImage: "key.slash")
                }
                .disabled(isSending)
            }

            Button(role: .destructive) {
                confirmForgetAll = true
            } label: {
                Label(t("清除所有已保存配置和密钥", "Forget saved settings & keys"), systemImage: "trash")
            }
            .disabled(isSending)
        } header: {
            Text(t("OpenAI 兼容接口（仅 HTTPS）", "OpenAI-compatible endpoint (HTTPS only)"))
        } footer: {
            Text(t(
                "发送确认后仅保存接口地址和模型，不保存自定义指令；API 密钥仅存本机钥匙串并与精确接口地址绑定，不写入 UserDefaults。",
                "Only the endpoint and model are remembered after you confirm a send; custom instructions are never saved. The API key is stored only in ThisDeviceOnly Keychain bound to the exact endpoint."
            ))
        }
    }

    private var instructionsSection: some View {
        let charCount = draft.instructionsText.trimmingCharacters(in: .whitespacesAndNewlines).count
        return Section {
            TextEditor(text: $draft.instructionsText)
                .frame(minHeight: 88)
                .disabled(isSending)
        } header: {
            HStack {
                Text(t("整理指令（可编辑）", "Instructions (editable)"))
                Spacer()
                Button(t("恢复默认", "Reset")) {
                    draft.instructionsText = ManualCloudCopy.defaultInstructions(language: language)
                }
                .font(.caption)
                .buttonStyle(.borderless)
                .disabled(isSending)
            }
        } footer: {
            Text(t(
                "作为唯一系统指令原样发送，不附加任何隐藏提示词，且不会保存到本地或跨录音保留。当前 \(charCount) 字。",
                "Sent verbatim as the only system instruction with no hidden prompt text. Custom instructions are never saved or carried across recordings. \(charCount) chars."
            ))
        }
    }

    private var transcriptPreviewSection: some View {
        let charCount = draft.transcriptText.trimmingCharacters(in: .whitespacesAndNewlines).count
        return Section {
            TextEditor(text: $draft.transcriptText)
                .frame(minHeight: 160)
                .disabled(isSending)
        } header: {
            HStack {
                Text(t("当前录音转写预览（可编辑删敏）", "Transcript preview (editable)"))
                Spacer()
                Button(t("恢复原文", "Restore")) {
                    draft.transcriptText = initialTranscript
                }
                .font(.caption)
                .buttonStyle(.borderless)
                .disabled(isSending || draft.transcriptText == initialTranscript)
            }
        } footer: {
            Text(t(
                "您可以在发送前删去敏感姓名或内容，此处的编辑不会改动本地保存的原始转写。当前 \(charCount) 字。",
                "Redact or trim before sending. Edits here only affect what is sent and do not change your local transcript. \(charCount) chars."
            ))
        }
    }

    private var sendSection: some View {
        Section {
            if isSending {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text(t("正在向 \(inFlightHost ?? "") 发送一次请求…", "Sending once to \(inFlightHost ?? "")…"))
                            .font(.callout)
                            .foregroundStyle(BeanTheme.inkSecondary)
                    }
                    Button(role: .destructive) {
                        cancelInFlight(showStatus: true)
                    } label: {
                        Label(t("取消请求", "Cancel request"), systemImage: "xmark.circle")
                    }
                    .buttonStyle(.bordered)
                }
            } else {
                Button {
                    prepareConfirmation()
                } label: {
                    HStack {
                        Spacer()
                        Label(t("预览确认并发送一次…", "Review & send once…"), systemImage: "paperplane.fill")
                            .fontWeight(.semibold)
                        Spacer()
                    }
                }
            }

            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(BeanTheme.ochre)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let statusBanner {
                Label(statusBanner, systemImage: "checkmark.circle")
                    .font(.footnote)
                    .foregroundStyle(BeanTheme.sage)
            }
        }
    }

    @ViewBuilder
    private func literalResultText(_ text: String) -> some View {
        Text(verbatim: text)
            .font(BeanTheme.editorialBody)
            .lineSpacing(6)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func latestResultSection(_ result: ManualCloudResult) -> some View {
        let alreadySaved = savedResult?.text == result.text
            && savedResult?.model == result.model
            && savedResult?.endpointHost == result.endpointHost
        return Section {
            VStack(alignment: .leading, spacing: 10) {
                literalResultText(result.text)

                Text(verbatim: "\(result.model) · \(result.endpointHost)")
                    .font(.caption)
                    .foregroundStyle(BeanTheme.inkSecondary)

                HStack(spacing: 12) {
                    Button {
                        saveLatestResult(result)
                    } label: {
                        Label(
                            alreadySaved
                                ? t("已保存到此录音", "Saved to recording")
                                : (savedResult == nil
                                    ? t("保存到此录音", "Save to recording")
                                    : t("覆盖已保存结果", "Replace saved result")),
                            systemImage: alreadySaved ? "checkmark.circle.fill" : "square.and.arrow.down"
                        )
                        .font(.callout.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .disabled(alreadySaved)

                    Spacer()

                    Button {
                        UIPasteboard.general.string = result.text
                        statusBanner = t("已复制返回结果。", "Copied result.")
                    } label: {
                        Label(t("复制", "Copy"), systemImage: "doc.on.doc")
                            .font(.callout)
                    }
                    .buttonStyle(.borderless)
                }
            }
            .padding(.vertical, 4)
        } header: {
            Text(t("本次返回结果（原文显示）", "Response (literal text)"))
        } footer: {
            Text(t(
                "仅在您点击“保存到此录音”后才会写入本机录音文件夹。",
                "Nothing is saved to disk until you tap Save to recording."
            ))
        }
    }

    private func savedResultSection(_ saved: ManualCloudSavedResult) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                literalResultText(saved.text)

                Text(verbatim: "\(saved.model) · \(saved.endpointHost) · \(saved.savedAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption)
                    .foregroundStyle(BeanTheme.inkSecondary)

                HStack(spacing: 12) {
                    Button {
                        UIPasteboard.general.string = saved.text
                        statusBanner = t("已复制已保存结果。", "Copied saved result.")
                    } label: {
                        Label(t("复制", "Copy"), systemImage: "doc.on.doc")
                            .font(.callout)
                    }
                    .buttonStyle(.borderless)

                    Spacer()

                    Button(role: .destructive) {
                        confirmDeleteSaved = true
                    } label: {
                        Label(t("删除本地结果", "Delete saved"), systemImage: "trash")
                            .font(.callout)
                    }
                    .buttonStyle(.borderless)
                }
            }
            .padding(.vertical, 4)
        } header: {
            Text(t("此录音已保存的结果", "Saved on this recording"))
        }
    }

    // MARK: - Actions

    private func prepareConfirmation() {
        errorMessage = nil
        statusBanner = nil
        do {
            pendingSnapshot = try draft.buildSnapshot()
        } catch let error as ManualCloudValidationError {
            errorMessage = ManualCloudCopy.validationMessage(error, language: language)
        } catch {
            errorMessage = ManualCloudCopy.errorMessage(.invalidResponse, language: language)
        }
    }

    private func sendConfirmed(_ snapshot: ManualCloudRequestSnapshot) {
        cancelInFlight(showStatus: false)
        errorMessage = nil
        statusBanner = nil

        do {
            try draft.persistConfiguration(for: snapshot, settingsStore: settingsStore, keyStore: keyStore)
        } catch {
            errorMessage = ManualCloudCopy.errorMessage(.storageFailed, language: language)
            return
        }

        let requestID = snapshot.id
        inFlightRequestID = requestID
        inFlightHost = snapshot.endpoint.host

        inFlightTask = Task {
            do {
                let result = try await ManualCloudClient.send(snapshot)
                await MainActor.run {
                    finishInFlight(requestID) { latestResult = result }
                }
            } catch let error as ManualCloudError {
                await MainActor.run {
                    finishInFlight(requestID) {
                        if error == .cancelled {
                            statusBanner = ManualCloudCopy.errorMessage(.cancelled, language: language)
                        } else {
                            errorMessage = ManualCloudCopy.errorMessage(error, language: language)
                        }
                    }
                }
            } catch {
                await MainActor.run {
                    finishInFlight(requestID) {
                        errorMessage = ManualCloudCopy.errorMessage(.networkFailed(code: -1), language: language)
                    }
                }
            }
        }
    }

    private func finishInFlight(_ requestID: UUID, update: () -> Void) {
        guard inFlightRequestID == requestID else { return }
        inFlightTask = nil
        inFlightRequestID = nil
        inFlightHost = nil
        update()
    }

    private func cancelInFlight(showStatus: Bool) {
        guard let task = inFlightTask else { return }
        inFlightRequestID = nil
        inFlightTask = nil
        inFlightHost = nil
        task.cancel()
        if showStatus {
            statusBanner = ManualCloudCopy.errorMessage(.cancelled, language: language)
        }
    }

    private func saveLatestResult(_ result: ManualCloudResult) {
        errorMessage = nil
        let toSave = ManualCloudSavedResult(
            text: result.text,
            model: result.model,
            endpointHost: result.endpointHost,
            savedAt: Date()
        )
        do {
            try ManualCloudResultStore.save(toSave, in: recordingFolder)
            savedResult = toSave
            statusBanner = t("已保存到此录音文件夹。", "Saved inside this recording folder.")
            onSavedResultChanged()
        } catch {
            errorMessage = ManualCloudCopy.errorMessage(.storageFailed, language: language)
        }
    }

    private func deleteSavedResult() {
        errorMessage = nil
        do {
            try ManualCloudResultStore.delete(in: recordingFolder)
            savedResult = nil
            statusBanner = t("已删除本地保存的整理结果。", "Deleted saved AI result.")
            onSavedResultChanged()
        } catch {
            errorMessage = ManualCloudCopy.errorMessage(.storageFailed, language: language)
        }
    }

    private func forgetCurrentKey() {
        errorMessage = nil
        do {
            try draft.forgetCurrentKey(keyStore: keyStore)
            statusBanner = t("已清除当前地址的 API 密钥。", "Cleared API key for this endpoint.")
        } catch {
            errorMessage = ManualCloudCopy.errorMessage(.storageFailed, language: language)
        }
    }

    private func forgetAll() {
        errorMessage = nil
        do {
            try draft.forgetAllSaved(
                defaultInstructions: ManualCloudCopy.defaultInstructions(language: language),
                settingsStore: settingsStore,
                keyStore: keyStore
            )
            statusBanner = t("已清除所有手动云端配置和密钥。", "Cleared all saved manual cloud settings and keys.")
        } catch {
            errorMessage = ManualCloudCopy.errorMessage(.storageFailed, language: language)
        }
    }
}

private struct ManualCloudConfirmSheet: View {
    let snapshot: ManualCloudRequestSnapshot
    let language: ManualCloudLanguage
    let onCancel: () -> Void
    let onConfirmSend: () -> Void

    private func t(_ zh: String, _ en: String) -> String {
        ManualCloudCopy.pick(zh, en, language: language)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(t("实际发送目标", "Actual destination")) {
                    LabeledContent(t("主机", "Host")) {
                        Text(verbatim: snapshot.endpoint.host)
                            .fontWeight(.semibold)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(t("完整地址", "Exact URL"))
                            .font(.caption)
                            .foregroundStyle(BeanTheme.inkSecondary)
                        Text(verbatim: snapshot.endpoint.canonicalString)
                            .font(.footnote.monospaced())
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    LabeledContent(t("模型", "Model")) {
                        Text(verbatim: snapshot.model)
                    }
                }

                Section(t("发送内容说明", "Text disclosure")) {
                    Text(ManualCloudCopy.confirmationDisclosure(for: snapshot, language: language))
                        .font(.footnote)
                        .foregroundStyle(BeanTheme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    LabeledContent(t("整理指令", "Instructions")) {
                        Text(t("\(snapshot.instructionsCharacterCount) 字", "\(snapshot.instructionsCharacterCount) chars"))
                            .monospacedDigit()
                    }
                    LabeledContent(t("转写预览", "Transcript")) {
                        Text(t("\(snapshot.transcriptCharacterCount) 字", "\(snapshot.transcriptCharacterCount) chars"))
                            .monospacedDigit()
                    }
                    LabeledContent(t("请求体大小", "Payload size")) {
                        Text(t("\(snapshot.payloadByteCount) 字节", "\(snapshot.payloadByteCount) bytes"))
                            .monospacedDigit()
                    }
                }

                Section {
                    Button {
                        onConfirmSend()
                    } label: {
                        HStack {
                            Spacer()
                            Label(
                                t("确认发送到 \(snapshot.endpoint.host)", "Send once to \(snapshot.endpoint.host)"),
                                systemImage: "paperplane.fill"
                            )
                            .fontWeight(.semibold)
                            Spacer()
                        }
                    }

                    Button(role: .cancel) {
                        onCancel()
                    } label: {
                        HStack {
                            Spacer()
                            Text(t("取消", "Cancel"))
                            Spacer()
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(BeanTheme.canvas.ignoresSafeArea())
            .tint(BeanTheme.accent)
            .navigationTitle(t("确认发送", "Confirm send"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(t("取消", "Cancel"), action: onCancel)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
