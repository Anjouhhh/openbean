// SPDX-License-Identifier: Apache-2.0

import OpenBeanKit
import SwiftUI
import UIKit

/// Firmware 03.5x / 03.6x binding-key management on iOS:
/// - Bind an unbound recorder directly from iPhone (0B/87 → press case button → 0B/88)
/// - Import/export JSON credentials to share the same key between Mac and iPhone
struct RecorderBindingView: View {
    let model: MobileModel
    @State private var hasKey = BindingCredentials.exists()
    @State private var binding = false
    @State private var statusMessage: String?
    @State private var statusOK = false
    @State private var showImport = false
    @State private var importText = ""
    @State private var confirmOverwrite = false
    @State private var confirmRemove = false
    @State private var copied = false

    private var device: DeviceController { model.device }

    var body: some View {
        Form {
            Section {
                LabeledContent("Saved key", value: hasKey ? String(localized: "Installed") : String(localized: "None"))
                if let fw = device.info?.firmware, !fw.isEmpty {
                    LabeledContent("Recorder firmware", value: fw)
                }
                if let res = device.authResult {
                    LabeledContent("Last authentication") {
                        Text(authLabel(res))
                            .foregroundStyle(res == .ok ? .green : .orange)
                    }
                } else if device.bindingRequired {
                    Label("This recorder refused the recording list. Bind it or import your existing key below.", systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
            } header: {
                Text("Status")
            } footer: {
                Text("Firmware 04.82 does not need a binding key. Firmware 03.5x / 03.6x (such as 03.68) requires authenticating with a binding key on every connection.")
            }

            Section {
                if binding {
                    HStack(spacing: 12) {
                        ProgressView()
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Waiting for case button…").font(.headline)
                            Text("Press the button on the charging case once to confirm binding.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                } else {
                    Button {
                        if hasKey { confirmOverwrite = true } else { startBind(overwrite: false) }
                    } label: {
                        Label("Bind unbound recorder", systemImage: "key.radiowaves.forward")
                    }
                    .disabled(!device.isReady || device.activity != .idle)
                }
                if let statusMessage {
                    Text(statusMessage)
                        .font(.footnote)
                        .foregroundStyle(statusOK ? .green : .red)
                }
            } header: {
                Text("Bind from this iPhone")
            } footer: {
                Text("Only an unbound recorder accepts binding. Unlink it in the official soundcore app first (note: unlinking in the official app erases recordings on the recorder). After tapping Bind, press the charging case button within 60 seconds.")
            }

            Section {
                Button {
                    importText = ""
                    showImport = true
                } label: {
                    Label("Import key JSON", systemImage: "square.and.arrow.down")
                }
                if hasKey, let creds = BindingCredentials.load(), let json = try? String(data: creds.encodedJSON(pretty: true), encoding: .utf8) {
                    Button {
                        UIPasteboard.general.string = json
                        copied = true
                    } label: {
                        Label(copied ? "Copied key JSON" : "Copy key JSON (for Mac)", systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                    Button("Remove saved key", systemImage: "trash", role: .destructive) {
                        confirmRemove = true
                    }
                }
            } header: {
                Text("Share key with Mac")
            } footer: {
                Text("One recorder has one binding key. Copy or paste the contents of d3200-auth.json to use the same recorder on both Mac and iPhone.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(BeanTheme.canvas.ignoresSafeArea())
        .navigationTitle("Binding key")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { hasKey = BindingCredentials.exists() }
        .sheet(isPresented: $showImport) {
            NavigationStack {
                Form {
                    Section {
                        TextEditor(text: $importText)
                            .font(.caption.monospaced())
                            .frame(minHeight: 140)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                    } header: {
                        Text("Paste d3200-auth.json")
                    } footer: {
                        Text(#"Expected JSON with "accountId" and 64-character "bindingKeyHex"."#)
                    }
                }
                .navigationTitle("Import binding key")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showImport = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") { importKey() }
                            .disabled(importText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            .presentationDetents([.medium])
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
