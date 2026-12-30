// SPDX-License-Identifier: Apache-2.0

import SwiftUI

/// 「我的 AI」存着的服务：地址、模型、有没有密钥。只读写本机偏好和钥匙串，这里不联网。
/// 演示与示例模式下完全隔离到 `MyAIDemo` 的演示存储，不读写正式偏好和真实钥匙串。
struct AIService: Equatable {
    var endpoint = ""
    var model = ""
    var host: String?
    var hasKey = false

    static func settingsStore() -> ManualCloudSettingsStore {
        Flavor.isFake ? MyAIDemo.settingsStore : ManualCloudSettingsStore()
    }

    static func keyStore() -> any ManualCloudKeyStore {
        Flavor.isFake ? MyAIDemo.keyStore : ManualCloudKeychainStore()
    }

    static func load() -> AIService {
        let saved = settingsStore().load()
        guard let endpoint = try? ManualCloudEndpoint(rawValue: saved.endpoint) else {
            return AIService(endpoint: saved.endpoint, model: saved.model)
        }
        let key = keyStore().loadKey(for: endpoint)
        return AIService(endpoint: saved.endpoint, model: saved.model, host: endpoint.host,
                         hasKey: !(key ?? "").isEmpty)
    }

    static var savedHost: String? { load().host }

    /// 删掉当前地址的密钥；失败返回 false
    static func forgetKey() -> Bool {
        guard let endpoint = try? ManualCloudEndpoint(rawValue: settingsStore().load().endpoint) else {
            return true
        }
        do {
            try keyStore().deleteKey(for: endpoint)
            return true
        } catch {
            return false
        }
    }
}

/// 设置 → 我的 AI 服务：填接口地址、模型和密钥。存下来不等于发送，发送仍然要在单条录音里逐次确认
struct AIServiceView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: ManualCloudDraft?
    @State private var confirmForgetKey = false
    @State private var confirmForgetAll = false
    @State private var problem: String?
    @FocusState private var focusedEndpoint: Bool

    private var settingsStore: ManualCloudSettingsStore { AIService.settingsStore() }
    private var keyStore: any ManualCloudKeyStore { AIService.keyStore() }

    var body: some View {
        BeanPage("My AI service") {
            Text("Any service with an OpenAI-compatible API works, including your own.")
                .font(BeanTheme.note)
                .foregroundStyle(BeanTheme.inkSecondary)
                .padding(.top, 4)
            endpointField
            modelField
            keyField
            forgetButtons
        }
        .safeAreaInset(edge: .bottom) { saveBar }
        .onAppear { load() }
        .confirmationDialog("Forget the API key?", isPresented: $confirmForgetKey, titleVisibility: .visible) {
            Button("Forget key", role: .destructive) { forgetKey() }
        } message: {
            Text("My AI can't send anything until you enter a key again.")
        }
        .confirmationDialog("Forget all services and keys?", isPresented: $confirmForgetAll, titleVisibility: .visible) {
            Button("Forget all", role: .destructive) { forgetAll() }
        } message: {
            Text("The saved address, model and every My AI key are removed from this iPhone.")
        }
    }

    private var endpointField: some View {
        BeanFieldSection("API address", note: endpointNote) {
            TextField(
                text: endpointText,
                prompt: Text(verbatim: "https://api.example.com/v1/chat/completions"),
                axis: .vertical
            ) {
                Text("API address")
            }
            .font(BeanTheme.note)
            .lineLimit(1...6)
            .submitLabel(.done)
            .focused($focusedEndpoint)
            .onSubmit { focusedEndpoint = false }
            .textContentType(.URL)
            .keyboardType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var endpointNote: String {
        if let error = draft?.endpointValidationError { return ManualCloudCopy.validationMessage(error) }
        return String(localized: "Must be a complete https address")
    }

    private var modelField: some View {
        BeanFieldSection("Model name") {
            TextField("Model name", text: modelText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
    }

    private var keyField: some View {
        BeanFieldSection("API key", note: String(localized: "The key is kept only in this iPhone's Keychain and only sent to the address above. Changing the address clears it.")) {
            SecureField("API key", text: keyText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .disabled(draft?.parsedEndpoint == nil)
        }
    }

    private var forgetButtons: some View {
        VStack(spacing: 0) {
            if draft?.hasStoredKeyForCurrentEndpoint == true {
                destructive("Forget this key") { confirmForgetKey = true }
            }
            if !(draft?.endpointText.isEmpty ?? true) {
                destructive("Forget all services and keys") { confirmForgetAll = true }
            }
        }
        .padding(.top, 12)
    }

    private func destructive(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(BeanTheme.body.weight(.medium))
                .foregroundStyle(BeanTheme.signalText)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var saveBar: some View {
        VStack(spacing: 8) {
            if let problem {
                Text(verbatim: problem)
                    .font(BeanTheme.footnote)
                    .foregroundStyle(BeanTheme.signalText)
            }
            Button("Save service") { save() }
                .buttonStyle(.beanPrimary)
                .disabled(!canSave)
        }
        .padding(.horizontal, BeanTheme.pageMargin)
        .padding(.vertical, 8)
        .background(BeanTheme.canvas)
    }

    private var canSave: Bool {
        guard let draft, draft.parsedEndpoint != nil else { return false }
        return !draft.modelText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !draft.apiKeyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var endpointText: Binding<String> {
        Binding(get: { draft?.endpointText ?? "" },
                set: { newValue in
                    let current = draft?.endpointText ?? ""
                    if newValue == current + "\n" || newValue == current + "\r\n" {
                        focusedEndpoint = false
                        return
                    }
                    problem = nil
                    draft?.updateEndpoint(newValue, keyStore: keyStore)
                })
    }

    private var modelText: Binding<String> {
        Binding(get: { draft?.modelText ?? "" }, set: { problem = nil; draft?.modelText = $0 })
    }

    private var keyText: Binding<String> {
        Binding(get: { draft?.apiKeyText ?? "" }, set: { problem = nil; draft?.updateAPIKey($0) })
    }

    private func load() {
        guard draft == nil else { return }
        draft = ManualCloudDraft.load(initialTranscript: "", settingsStore: settingsStore, keyStore: keyStore)
    }

    private func save() {
        guard let draft, let endpoint = draft.parsedEndpoint else { return }
        do {
            let key = try ManualCloudBoundAPIKey(rawValue: draft.apiKeyText, boundTo: endpoint)
            try keyStore.saveKey(key.value, for: endpoint)
            settingsStore.save(ManualCloudSavedSettings(
                endpoint: endpoint.canonicalString,
                model: draft.modelText.trimmingCharacters(in: .whitespacesAndNewlines)))
            dismiss()
        } catch let error as ManualCloudValidationError {
            problem = ManualCloudCopy.validationMessage(error)
        } catch {
            problem = String(localized: "Couldn't save the key to the Keychain.")
        }
    }

    private func forgetKey() {
        do {
            try draft?.forgetCurrentKey(keyStore: keyStore)
        } catch {
            problem = String(localized: "Couldn't remove the key from the Keychain.")
        }
    }

    private func forgetAll() {
        do {
            try draft?.forgetAllSaved(settingsStore: settingsStore, keyStore: keyStore)
        } catch {
            problem = String(localized: "Couldn't remove the key from the Keychain.")
        }
    }
}
