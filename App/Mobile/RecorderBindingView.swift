// SPDX-License-Identifier: Apache-2.0

import OpenBeanKit
import SwiftUI

/// Firmware 03.5x / 03.6x binding-key management on iOS:
/// - Bind an unbound recorder directly from iPhone (0B/87 → press case button → 0B/88)
/// - Import JSON credentials into this iPhone's device-only Keychain (no clipboard export)
/// Credentials stay hidden, are never logged, and demo/sample mode never reads or modifies real Keychain items.
struct RecorderBindingView: View {
    let model: MobileModel
    @State private var hasKey = false
    @State private var binding = false
    @State private var statusMessage: String?
    @State private var statusOK = false
    @State private var showImport = false
    @State private var confirmOverwrite = false
    @State private var confirmImportOverwrite = false
    @State private var submittedImport: BindingCredentials?
    @State private var pendingImport: BindingCredentials?
    @State private var confirmRemove = false

    private var device: DeviceController { model.device }
    private var isDemo: Bool { Flavor.isFake }

    var body: some View {
        BeanPage("Binding key") {
            Text("Recorders on firmware 3.5 and 3.6 check a key every time they connect. 4.82 doesn't need one.")
                .font(BeanTheme.note)
                .foregroundStyle(BeanTheme.inkSecondary)
                .padding(.top, 4)
            if isDemo {
                demoNotice
                    .padding(.top, 16)
            }
            statusGroup
                .padding(.top, 20)
            bindSection
            importSection
        }
        .onAppear { refreshKeyStatus() }
        .onDisappear { clearPendingImport() }
        .onChange(of: confirmImportOverwrite) { _, isPresented in
            if !isPresented {
                pendingImport = nil
            }
        }
        .sheet(isPresented: $showImport, onDismiss: handleImportSheetDismissed) {
            if !isDemo {
                BindingImportSheet { text in importKey(text) }
            }
        }
        .confirmationDialog("Replace existing binding key?", isPresented: $confirmOverwrite, titleVisibility: .visible) {
            Button("Replace and bind", role: .destructive) { startBind(overwrite: true) }
        } message: {
            Text("The existing saved key will be replaced. Only continue if the recorder was unbound or reset.")
        }
        .confirmationDialog(
            "Replace existing binding key?",
            isPresented: $confirmImportOverwrite,
            titleVisibility: .visible,
            presenting: pendingImport
        ) { creds in
            Button("Replace key", role: .destructive) {
                pendingImport = nil
                guard !isDemo else { return }
                commitImport(creds, overwrite: true)
            }
            Button("Cancel", role: .cancel) {
                pendingImport = nil
            }
        } message: { _ in
            Text("The existing saved key will be replaced with the imported key.")
        }
        .confirmationDialog("Remove saved binding key?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove key", role: .destructive) { removeKey() }
        } message: {
            Text("OpenBean won't be able to sync a 03.5x / 03.6x recorder until you import or bind a key again.")
        }
    }

    private var demoNotice: some View {
        DetailNotice(
            systemImage: "lock.shield",
            text: String(localized: "Sample data mode is on. Binding, importing, and removing keys are disabled so your real Keychain credentials are never read or changed.")
        )
    }

    private var statusGroup: some View {
        BeanSettingsGroup {
            BeanSettingsRow("This recorder's firmware", value: firmware, showsChevron: false)
            BeanHairline()
            BeanSettingsRow("Saved key", value: savedKeyStatus, showsChevron: false)
            if let res = device.authResult {
                BeanHairline()
                BeanSettingsRow("Last authentication", value: authLabel(res), showsChevron: false)
            }
        }
    }

    private var savedKeyStatus: String {
        if isDemo { return String(localized: "Hidden in sample mode") }
        return hasKey ? String(localized: "Installed") : String(localized: "None")
    }

    private var firmware: String {
        if let fw = device.info?.firmware, !fw.isEmpty { return fw }
        return String(localized: "Not connected")
    }

    private var bindSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            if device.authResult == nil, device.bindingRequired {
                Text("This recorder refused the recording list. Bind it or import your existing key below.")
                    .font(BeanTheme.note)
                    .foregroundStyle(BeanTheme.ink)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(BeanTheme.well, in: RoundedRectangle(cornerRadius: BeanTheme.innerRadius, style: .continuous))
                    .padding(.top, 16)
            }
            BeanSectionHeader("First time")
                .padding(.top, 28)
            Text("Unbind it in the maker's app first; unbinding erases the recordings on the recorder. Tap Start binding, then press the button on the charging case within 60 seconds.")
                .font(BeanTheme.note)
                .foregroundStyle(BeanTheme.inkSecondary)
                .padding(.top, 8)
                .padding(.bottom, 14)
            if binding {
                waiting
            } else {
                Button("Start binding") {
                    guard !isDemo else { return }
                    if hasKey { confirmOverwrite = true } else { startBind(overwrite: false) }
                }
                .buttonStyle(.beanPrimary)
                .disabled(isDemo || !device.isReady || device.activity != .idle)
            }
        }
    }

    private var waiting: some View {
        HStack(spacing: 12) {
            ProgressView()
            VStack(alignment: .leading, spacing: 2) {
                Text("Waiting for case button…")
                    .font(BeanTheme.rowTitle)
                    .foregroundStyle(BeanTheme.ink)
                Text("Press the button on the charging case once to confirm binding.")
                    .font(BeanTheme.footnote)
                    .foregroundStyle(BeanTheme.inkSecondary)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(BeanTheme.surface, in: RoundedRectangle(cornerRadius: BeanTheme.innerRadius, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var importSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            BeanSectionHeader("Already have a key")
                .padding(.top, 28)
            Text("Paste the contents of d3200-auth.json. The key stays in this iPhone's Keychain and can't be exported.")
                .font(BeanTheme.note)
                .foregroundStyle(BeanTheme.inkSecondary)
                .padding(.top, 8)
                .padding(.bottom, 14)
            Button("Import key") {
                guard !isDemo else { return }
                clearPendingImport()
                showImport = true
            }
            .buttonStyle(.beanQuiet)
            .disabled(isDemo)
            if !isDemo, hasKey {
                Button {
                    confirmRemove = true
                } label: {
                    Text("Remove saved key")
                        .font(BeanTheme.body.weight(.medium))
                        .foregroundStyle(BeanTheme.signalText)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, 8)
            }
            if let statusMessage {
                Text(verbatim: statusMessage)
                    .font(BeanTheme.footnote)
                    .foregroundStyle(statusOK ? BeanTheme.inkSecondary : BeanTheme.signalText)
                    .padding(.top, 12)
            }
        }
    }

    private func refreshKeyStatus() {
        hasKey = isDemo ? false : BindingCredentials.exists()
    }

    private func startBind(overwrite: Bool) {
        guard !isDemo else { return }
        binding = true
        statusMessage = nil
        Task {
            defer { binding = false }
            do {
                _ = try await device.bindRecorder(overwrite: overwrite)
                refreshKeyStatus()
                statusOK = true
                statusMessage = String(localized: "Recorder bound and authenticated. Syncing is now enabled.")
            } catch {
                statusOK = false
                statusMessage = "\(error)"
            }
        }
    }

    private func clearPendingImport() {
        submittedImport = nil
        pendingImport = nil
        confirmImportOverwrite = false
    }

    private func importKey(_ text: String) {
        guard showImport else { return }
        showImport = false
        clearPendingImport()
        guard !isDemo else { return }
        guard let creds = BindingCredentials.parseJSON(text) else {
            statusOK = false
            statusMessage = RecorderBindingError.invalidCredentials.description
            return
        }
        submittedImport = creds
    }

    private func handleImportSheetDismissed() {
        guard let creds = submittedImport else { return }
        submittedImport = nil
        guard !isDemo else {
            clearPendingImport()
            return
        }
        let existingKey = BindingCredentials.exists()
        hasKey = existingKey
        if existingKey {
            pendingImport = creds
            confirmImportOverwrite = true
            return
        }
        commitImport(creds, overwrite: false)
    }

    private func commitImport(_ creds: BindingCredentials, overwrite: Bool) {
        guard !isDemo else { return }
        do {
            try creds.save(overwrite: overwrite)
            refreshKeyStatus()
            Task {
                if device.isReady {
                    let res = await device.reauthenticate(credentials: creds)
                    statusOK = (res == .ok)
                    statusMessage = res == .ok
                        ? String(localized: "Key imported and authenticated with the recorder.")
                        : String(localized: "Key imported, but the recorder answered: \(res.map(\.description) ?? "no reply").")
                } else {
                    statusOK = true
                    statusMessage = String(localized: "Key imported. It will be used next time the recorder connects.")
                }
            }
        } catch RecorderBindingError.alreadyExists {
            hasKey = true
            pendingImport = creds
            confirmImportOverwrite = true
        } catch {
            statusOK = false
            statusMessage = "\(error)"
        }
    }

    private func removeKey() {
        guard !isDemo else { return }
        do {
            try BindingCredentials.remove()
            refreshKeyStatus()
            statusOK = true
            statusMessage = String(localized: "Saved binding key removed.")
        } catch {
            refreshKeyStatus()
            statusOK = false
            statusMessage = "\(error)"
        }
    }

    private func authLabel(_ r: RecorderBinding.AuthResult) -> String {
        switch r {
        case .ok: return String(localized: "Authenticated")
        case .rejected: return String(localized: "Key rejected")
        case .noKeyOnDevice: return String(localized: "Recorder is unbound")
        case let .other(c): return String(format: "0x%02X", c)
        }
    }
}

/// 导入绑定密钥的小窗：贴进来的内容始终打码隐藏，且绝不写入日志
private struct BindingImportSheet: View {
    let save: (String) -> Void
    @State private var text = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    SecureField("Paste d3200-auth.json", text: $text)
                        .font(.footnote.monospaced())
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .privacySensitive()
                        .frame(minHeight: 28)
                        .padding(12)
                        .background(BeanTheme.surface, in: RoundedRectangle(cornerRadius: BeanTheme.innerRadius, style: .continuous))
                    HStack {
                        PasteButton(payloadType: String.self) { strings in
                            text = strings.first ?? ""
                        }
                        Spacer()
                        if !text.isEmpty {
                            Button("Clear") { text = "" }
                                .font(BeanTheme.note.weight(.semibold))
                                .frame(minHeight: 44)
                        }
                    }
                    Text(#"Expected JSON with "accountId" and 64-character "bindingKeyHex"."#)
                        .font(BeanTheme.footnote)
                        .foregroundStyle(BeanTheme.inkTertiary)
                    Text("Credentials stay hidden and are never logged.")
                        .font(BeanTheme.footnote)
                        .foregroundStyle(BeanTheme.inkTertiary)
                }
                .padding(BeanTheme.pageMargin)
            }
            .background(BeanTheme.canvas.ignoresSafeArea())
            .tint(BeanTheme.accent)
            .navigationTitle("Import binding key")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        text = ""
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let payload = text
                        text = ""
                        save(payload)
                    }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onDisappear { text = "" }
        }
        .presentationDetents([.medium, .large])
    }
}
