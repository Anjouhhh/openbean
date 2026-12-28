// SPDX-License-Identifier: Apache-2.0

import AppKit
import OpenBeanKit
import SwiftUI

/// Firmware 03.5x / 03.6x binding-key management sheet on macOS.
struct MacBindingSheet: View {
    let device: DeviceController
    @Environment(\.dismiss) private var dismiss

    @State private var hasKey = BindingCredentials.exists()
    @State private var binding = false
    @State private var statusMessage: String?
    @State private var statusOK = false
    @State private var showImport = false
    @State private var importText = ""
    @State private var confirmOverwrite = false
    @State private var confirmRemove = false
    @State private var copied = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Binding key")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(MacBeanTheme.ink)
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(18)

            MacHairline()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // Status card
                    MacPaperCard(padding: 16) {
                        VStack(alignment: .leading, spacing: 10) {
                            MacSectionKicker(title: "Status")
                            row(label: "Saved key", value: hasKey ? String(localized: "Installed") : String(localized: "None"))
                            if let fw = device.info?.firmware, !fw.isEmpty {
                                MacHairline()
                                row(label: "Recorder firmware", value: fw)
                            }
                            if let res = device.authResult {
                                MacHairline()
                                HStack {
                                    Text("Last authentication")
                                        .font(.callout)
                                        .foregroundStyle(MacBeanTheme.inkSecondary)
                                    Spacer()
                                    Text(authLabel(res))
                                        .font(.callout.weight(.medium))
                                        .foregroundStyle(res == .ok ? MacBeanTheme.sage : MacBeanTheme.ochre)
                                }
                            } else if device.bindingRequired {
                                Label("This recorder refused the recording list. Bind it or import your existing key below.", systemImage: "exclamationmark.triangle.fill")
                                    .font(.caption)
                                    .foregroundStyle(MacBeanTheme.ochre)
                            }
                            Text("Firmware 04.82 does not need a binding key. Firmware 03.5x / 03.6x (such as 03.68) requires authenticating with a binding key on every connection.")
                                .font(.caption)
                                .foregroundStyle(MacBeanTheme.inkTertiary)
                        }
                    }

                    // Bind card
                    MacPaperCard(padding: 16) {
                        VStack(alignment: .leading, spacing: 10) {
                            MacSectionKicker(title: "Bind from this Mac")
                            if binding {
                                HStack(spacing: 10) {
                                    ProgressView().controlSize(.small).tint(MacBeanTheme.accent)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Waiting for case button…")
                                            .font(.callout.weight(.semibold))
                                        Text("Press the button on the charging case once within 60 seconds.")
                                            .font(.caption)
                                            .foregroundStyle(MacBeanTheme.inkSecondary)
                                    }
                                }
                            } else {
                                Button {
                                    if hasKey { confirmOverwrite = true } else { startBind(overwrite: false) }
                                } label: {
                                    Label("Bind unbound recorder", systemImage: "key.radiowaves.forward")
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(!device.isReady || device.activity != .idle)
                            }
                            if let statusMessage {
                                Text(statusMessage)
                                    .font(.caption)
                                    .foregroundStyle(statusOK ? MacBeanTheme.sage : MacBeanTheme.signal)
                            }
                            Text("Only an unbound recorder accepts binding. Unlink it in the official app first if needed (which erases recordings on the recorder).")
                                .font(.caption)
                                .foregroundStyle(MacBeanTheme.inkTertiary)
                        }
                    }

                    // Import / export card
                    MacPaperCard(padding: 16) {
                        VStack(alignment: .leading, spacing: 10) {
                            MacSectionKicker(title: "Share key across devices")
                            HStack(spacing: 10) {
                                Button {
                                    importText = ""
                                    showImport = true
                                } label: {
                                    Label("Import key JSON", systemImage: "square.and.arrow.down")
                                }
                                if hasKey, let creds = BindingCredentials.load(),
                                   let json = try? String(data: creds.encodedJSON(pretty: true), encoding: .utf8) {
                                    Button {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(json, forType: .string)
                                        copied = true
                                    } label: {
                                        Label(copied ? "Copied" : "Copy key JSON", systemImage: copied ? "checkmark" : "doc.on.doc")
                                    }
                                }
                                Spacer()
                                if hasKey {
                                    Button("Remove", role: .destructive) { confirmRemove = true }
                                        .foregroundStyle(MacBeanTheme.signal)
                                }
                            }
                            if showImport {
                                VStack(alignment: .leading, spacing: 8) {
                                    TextEditor(text: $importText)
                                        .font(.caption.monospaced())
                                        .frame(height: 92)
                                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(MacBeanTheme.hairline))
                                    HStack {
                                        Text(#"Paste d3200-auth.json ("accountId" & "bindingKeyHex")."#)
                                            .font(.caption2)
                                            .foregroundStyle(MacBeanTheme.inkTertiary)
                                        Spacer()
                                        Button("Cancel") { showImport = false }
                                        Button("Save") { importKey() }
                                            .buttonStyle(.borderedProminent)
                                            .controlSize(.small)
                                            .disabled(importText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(18)
            }
        }
        .frame(width: 500, height: 480)
        .background(MacBeanTheme.canvas)
        .tint(MacBeanTheme.accent)
        .onAppear { hasKey = BindingCredentials.exists() }
        .confirmationDialog("Replace existing binding key?", isPresented: $confirmOverwrite) {
            Button("Replace and bind", role: .destructive) { startBind(overwrite: true) }
        } message: {
            Text("The existing saved key will be replaced. Only continue if the recorder was unbound or reset.")
        }
        .confirmationDialog("Remove saved binding key?", isPresented: $confirmRemove) {
            Button("Remove key", role: .destructive) { removeKey() }
        } message: {
            Text("OpenBean won't be able to sync a 03.5x / 03.6x recorder until you import or bind a key again.")
        }
    }

    private func row(label: LocalizedStringKey, value: String) -> some View {
        HStack {
            Text(label).font(.callout).foregroundStyle(MacBeanTheme.inkSecondary)
            Spacer()
            Text(verbatim: value).font(.callout.monospacedDigit()).foregroundStyle(MacBeanTheme.ink)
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

    private func importKey() {
        guard let creds = BindingCredentials.parseJSON(importText) else {
            statusOK = false
            statusMessage = RecorderBindingError.invalidCredentials.description
            showImport = false
            return
        }
        do {
            try creds.save(overwrite: true)
            hasKey = true
            showImport = false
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
            showImport = false
        }
    }

    private func removeKey() {
        try? BindingCredentials.remove()
        hasKey = false
        statusOK = true
        statusMessage = String(localized: "Saved binding key removed.")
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
