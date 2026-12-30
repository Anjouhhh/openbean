// SPDX-License-Identifier: Apache-2.0

import OpenBeanKit
import SwiftUI

/// Firmware 03.5x / 03.6x binding-key management on iOS:
/// - Bind an unbound recorder directly from iPhone (0B/87 → press case button → 0B/88)
/// - Import JSON credentials into this iPhone's device-only Keychain (no clipboard export)
/// The saved key is never shown; a pasted one stays hidden until the person asks to see it. Never log it.
struct RecorderBindingView: View {
    let model: MobileModel
    @State private var hasKey = BindingCredentials.exists()
    @State private var binding = false
    @State private var statusMessage: String?
    @State private var statusOK = false
    @State private var showImport = false
    @State private var confirmOverwrite = false
    @State private var confirmRemove = false

    private var device: DeviceController { model.device }

    var body: some View {
        BeanPage("Binding key") {
            Text("Recorders on firmware 3.5 and 3.6 check a key every time they connect. 4.82 doesn't need one.")
                .font(BeanTheme.note)
                .foregroundStyle(BeanTheme.inkSecondary)
                .padding(.top, 4)
            statusGroup
                .padding(.top, 20)
            bindSection
            importSection
        }
        .onAppear { hasKey = BindingCredentials.exists() }
        .sheet(isPresented: $showImport) {
            BindingImportSheet { text in importKey(text) }
        }
        .confirmationDialog("Replace existing binding key?", isPresented: $confirmOverwrite, titleVisibility: .visible) {
            Button("Replace and bind", role: .destructive) { startBind(overwrite: true) }
        } message: {
            Text("The existing saved key will be replaced. Only continue if the recorder was unbound or reset.")
        }
        .confirmationDialog("Remove saved binding key?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove key", role: .destructive) { removeKey() }
        } message: {
            Text("OpenBean won't be able to sync a 03.5x / 03.6x recorder until you import or bind a key again.")
        }
    }

    private var statusGroup: some View {
        BeanSettingsGroup {
            BeanSettingsRow("This recorder's firmware", value: firmware, showsChevron: false)
            BeanHairline()
            BeanSettingsRow("Saved key", value: hasKey ? String(localized: "Installed") : String(localized: "None"),
                            showsChevron: false)
            if let res = device.authResult {
                BeanHairline()
                BeanSettingsRow("Last authentication", value: authLabel(res), showsChevron: false)
            }
        }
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
                    if hasKey { confirmOverwrite = true } else { startBind(overwrite: false) }
                }
                .buttonStyle(.beanPrimary)
                .disabled(!device.isReady || device.activity != .idle)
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
            Button("Import key") { showImport = true }
                .buttonStyle(.beanQuiet)
            if hasKey {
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

    private func startBind(overwrite: Bool) {
        binding = true
        statusMessage = nil
        Task {
            defer { binding = false }
            do {
                _ = try await device.bindRecorder(overwrite: overwrite)
                hasKey = BindingCredentials.exists()
                statusOK = true
                statusMessage = String(localized: "Recorder bound and authenticated. Syncing is now enabled.")
            } catch {
                statusOK = false
                statusMessage = "\(error)"
            }
        }
    }

    private func importKey(_ text: String) {
        showImport = false
        guard let creds = BindingCredentials.parseJSON(text) else {
            statusOK = false
            statusMessage = RecorderBindingError.invalidCredentials.description
            return
        }
        do {
            try creds.save(overwrite: true)
            hasKey = BindingCredentials.exists()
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
        } catch {
            statusOK = false
            statusMessage = "\(error)"
        }
    }

    private func removeKey() {
        do {
            try BindingCredentials.remove()
            hasKey = BindingCredentials.exists()
            statusOK = true
            statusMessage = String(localized: "Saved binding key removed.")
        } catch {
            hasKey = BindingCredentials.exists()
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

/// 导入绑定密钥的小窗：贴进来的内容默认打码，点「显示密钥」才看得到
private struct BindingImportSheet: View {
    let save: (String) -> Void
    @State private var text = ""
    @State private var revealed = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    field
                        .font(.footnote.monospaced())
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .privacySensitive()
                        .padding(12)
                        .background(BeanTheme.surface, in: RoundedRectangle(cornerRadius: BeanTheme.innerRadius, style: .continuous))
                    HStack {
                        PasteButton(payloadType: String.self) { strings in
                            text = strings.first ?? ""
                        }
                        Spacer()
                        Button(revealed ? "Hide key" : "Show key") { revealed.toggle() }
                            .font(BeanTheme.note.weight(.semibold))
                            .frame(minHeight: 44)
                    }
                    Text(#"Expected JSON with "accountId" and 64-character "bindingKeyHex"."#)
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
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(text) }
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder private var field: some View {
        if revealed {
            TextEditor(text: $text)
                .frame(minHeight: 140)
                .scrollContentBackground(.hidden)
                .accessibilityLabel(Text("Paste d3200-auth.json"))
        } else {
            SecureField("Paste d3200-auth.json", text: $text)
                .frame(minHeight: 28)
        }
    }
}
