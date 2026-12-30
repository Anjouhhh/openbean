// SPDX-License-Identifier: Apache-2.0

import SwiftUI

/// Optional, single-recording manual cloud AI sheet: choose the service, edit the instructions and the text,
/// confirm, send once. Never sends automatically, never retries, and never logs secrets or transcript text.
struct ManualCloudView: View {
    private enum Route: Hashable { case service }

    let initialTranscript: String
    /// The reply, not yet saved. The recording page shows it and offers to save it.
    let onResult: (ManualCloudSavedResult) -> Void

    @Environment(\.dismiss) private var dismiss

    private let settingsStore = ManualCloudSettingsStore()
    private let keyStore = ManualCloudKeychainStore()

    @State private var draft: ManualCloudDraft
    @State private var path: [Route] = []
    @State private var pendingSnapshot: ManualCloudRequestSnapshot?
    @State private var inFlightTask: Task<Void, Never>?
    @State private var inFlightRequestID: UUID?
    @State private var inFlightHost: String?
    @State private var errorMessage: String?
    @State private var statusBanner: String?
    @FocusState private var editing: Bool
    @ScaledMetric(relativeTo: .subheadline) private var instructionsHeight: CGFloat = 100
    @ScaledMetric(relativeTo: .subheadline) private var textHeight: CGFloat = 270

    private var language: ManualCloudLanguage { ManualCloudLanguage.current() }
    private var isSending: Bool { inFlightTask != nil }

    init(initialTranscript: String, onResult: @escaping (ManualCloudSavedResult) -> Void) {
        self.initialTranscript = initialTranscript
        self.onResult = onResult
        _draft = State(initialValue: Self.loadDraft(transcript: initialTranscript))
    }

    private static func loadDraft(transcript: String) -> ManualCloudDraft {
        // Sample data never reads the real settings or Keychain.
        if Flavor.isDemo { return MyAIDemo.draft(initialTranscript: transcript) }
        return ManualCloudDraft.load(
            initialTranscript: transcript,
            defaultInstructions: ManualCloudCopy.defaultInstructions(),
            settingsStore: ManualCloudSettingsStore(),
            keyStore: ManualCloudKeychainStore()
        )
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    serviceRow.padding(.top, 6)
                    instructionsEditor.padding(.top, 26)
                    textEditor.padding(.top, 24)
                }
                .padding(.horizontal, BeanTheme.pageMargin)
                .padding(.bottom, 16)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(BeanTheme.canvas.ignoresSafeArea())
            .tint(BeanTheme.accent)
            .safeAreaInset(edge: .bottom) { bottomBar }
            .navigationTitle(Text(verbatim: ManualCloudCopy.entryButtonTitle(language: language)))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        cancelInFlight(showStatus: false)
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel("Close")
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button {
                        editing = false
                    } label: {
                        Image(systemName: "keyboard.chevron.compact.down")
                    }
                    .accessibilityLabel("Hide keyboard")
                }
            }
            .navigationDestination(for: Route.self) { _ in AIServiceView() }
        }
        // On the stack, not on the page inside it: opening the service page must not count as closing.
        .onDisappear {
            cancelInFlight(showStatus: false)
        }
        .onChange(of: path) { _, p in
            if p.isEmpty { reloadService() }
        }
        .sheet(item: $pendingSnapshot) { snapshot in
            ManualCloudConfirmSheet(
                snapshot: snapshot,
                onCancel: { pendingSnapshot = nil },
                onConfirmSend: {
                    // A second tap while the sheet is closing must not send again.
                    guard pendingSnapshot?.id == snapshot.id else { return }
                    pendingSnapshot = nil
                    sendConfirmed(snapshot)
                }
            )
        }
        .task { await showDemoState() }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    /// Back from the service page: take the saved service, keep what was typed here.
    private func reloadService() {
        var fresh = Self.loadDraft(transcript: draft.transcriptText)
        fresh.instructionsText = draft.instructionsText
        draft = fresh
        errorMessage = nil
        statusBanner = nil
    }

    // MARK: - Compose

    private var configured: Bool {
        draft.parsedEndpoint != nil && !draft.modelText.isEmpty && !draft.apiKeyText.isEmpty
    }

    private var serviceRow: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: draft.parsedEndpoint?.host ?? String(localized: "No service yet"))
                    .font(BeanTheme.rowTitle)
                    .foregroundStyle(BeanTheme.ink)
                Text(verbatim: configured
                     ? String(localized: "\(draft.modelText), key in this iPhone's keychain")
                     : String(localized: "Add an address, model and key"))
                    .font(BeanTheme.footnote)
                    .foregroundStyle(BeanTheme.inkTertiary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            Button(configured ? "Change" : "Choose") {
                editing = false
                path = [.service]
            }
            .buttonStyle(.beanQuiet(compact: true))
            .disabled(isSending)
        }
    }

    private var instructionsEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                fieldTitle("Your instructions")
                Spacer(minLength: 0)
                accentButton("Restore default") {
                    draft.instructionsText = ManualCloudCopy.defaultInstructions(language: language)
                }
            }
            editor($draft.instructionsText, height: instructionsHeight)
                .accessibilityLabel("Your instructions")
        }
    }

    private var textEditor: some View {
        let count = draft.transcriptText.trimmingCharacters(in: .whitespacesAndNewlines).count
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                fieldTitle("Text to send")
                Spacer(minLength: 0)
                if draft.transcriptText != initialTranscript {
                    accentButton("Restore original") { draft.transcriptText = initialTranscript }
                }
                Text("\(count) characters")
                    .font(BeanTheme.note.monospacedDigit())
                    .foregroundStyle(BeanTheme.inkSecondary)
            }
            editor($draft.transcriptText, height: textHeight)
                .accessibilityLabel("Text to send")
            Text("Delete anything you don't want to send right here. The original transcript stays as it is.")
                .font(BeanTheme.footnote)
                .foregroundStyle(BeanTheme.inkTertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
        }
    }

    private func fieldTitle(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(BeanTheme.rowTitle)
            .foregroundStyle(BeanTheme.ink)
            .accessibilityAddTraits(.isHeader)
    }

    private func accentButton(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(BeanTheme.note.weight(.medium))
                .foregroundStyle(BeanTheme.accent)
                .padding(.vertical, 12)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.vertical, -12)
        .disabled(isSending)
    }

    private func editor(_ text: Binding<String>, height: CGFloat) -> some View {
        TextEditor(text: text)
            .focused($editing)
            .font(BeanTheme.note)
            .lineSpacing(6)
            .foregroundStyle(BeanTheme.ink)
            .scrollContentBackground(.hidden)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .frame(height: height)
            .background(BeanTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .disabled(isSending)
    }

    // MARK: - Bottom bar

    private var bottomBar: some View {
        VStack(spacing: 8) {
            if let errorMessage {
                DetailNotice(systemImage: "exclamationmark.triangle", text: errorMessage)
            }
            if let statusBanner {
                Text(verbatim: statusBanner)
                    .font(BeanTheme.footnote)
                    .foregroundStyle(BeanTheme.inkSecondary)
            }
            if isSending {
                sendingSlip
            } else {
                Button("Check what will be sent", action: prepareConfirmation)
                    .buttonStyle(.beanOutbound)
            }
        }
        .padding(.horizontal, BeanTheme.pageMargin)
        .padding(.vertical, 8)
        .background(BeanTheme.canvas)
    }

    private var sendingSlip: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                ProgressView().tint(BeanTheme.outboundInk)
                Text("Sending once to \(inFlightHost ?? "")…")
                    .font(BeanTheme.note)
                    .foregroundStyle(BeanTheme.outboundInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            Button("Cancel request") { cancelInFlight(showStatus: true) }
                .buttonStyle(.beanOnOutbound)
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(BeanTheme.outbound, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    // MARK: - Actions

    private func prepareConfirmation() {
        editing = false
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

        if Flavor.isDemo {
            sendSample(snapshot)
            return
        }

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
                    finishInFlight(requestID) {
                        deliver(text: result.text, model: result.model, host: result.endpointHost,
                                sent: snapshot.transcriptCharacterCount)
                    }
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

    /// Sample data: nothing is stored and nothing is sent; a fixed reply arrives after a moment.
    private func sendSample(_ snapshot: ManualCloudRequestSnapshot) {
        let requestID = snapshot.id
        inFlightRequestID = requestID
        inFlightHost = snapshot.endpoint.host
        let wait: Double = MyAIDemo.state == .sending ? 3600 : 1
        inFlightTask = Task {
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            finishInFlight(requestID) {
                deliver(text: MyAIDemo.resultText, model: snapshot.model, host: snapshot.endpoint.host,
                        sent: snapshot.transcriptCharacterCount)
            }
        }
    }

    private func deliver(text: String, model: String, host: String, sent: Int) {
        onResult(ManualCloudSavedResult(text: text, model: model, endpointHost: host, savedAt: Date(),
                                        sentCharacterCount: sent))
        dismiss()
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

    private func showDemoState() async {
        guard let state = MyAIDemo.state, state == .confirm || state == .sending || state == .error else { return }
        try? await Task.sleep(for: .milliseconds(700)) // let this sheet finish presenting
        switch state {
        case .confirm: prepareConfirmation()
        case .sending: if let snapshot = try? draft.buildSnapshot() { sendSample(snapshot) }
        case .error: errorMessage = ManualCloudCopy.errorMessage(.httpError(statusCode: 401), language: language)
        default: break
        }
    }
}

// MARK: - Second confirmation

/// The slip that lists what is about to leave the iPhone. Sending takes the button on it, once.
private struct ManualCloudConfirmSheet: View {
    let snapshot: ManualCloudRequestSnapshot
    let onCancel: () -> Void
    let onConfirmSend: () -> Void

    @State private var height: CGFloat = 600
    @State private var showingRequest = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                heading
                dashes
                OutboundRow(label: "Model", value: snapshot.model)
                OutboundRow(label: "Your instructions",
                            value: String(localized: "\(snapshot.instructionsCharacterCount) characters"))
                OutboundRow(label: "Recording text",
                            value: String(localized: "\(snapshot.transcriptCharacterCount) characters"))
                OutboundRow(label: "Request size",
                            value: String(localized: "\(snapshot.payloadByteCount) bytes"))
                exactRequest
                dashes
                Text("No audio, vocabulary, recording time or other recordings are sent. It is sent only once and is not retried if it fails.")
                    .font(BeanTheme.note)
                    .lineSpacing(4)
                    .foregroundStyle(BeanTheme.outboundInkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                buttons
            }
            .padding(.horizontal, 24)
            .padding(.top, 26)
            .padding(.bottom, 12)
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.height
            } action: {
                height = $0
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents([.height(height), .large])
        .presentationBackground(BeanTheme.outbound)
        .presentationDragIndicator(.hidden)
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("This text will leave your iPhone")
                .font(BeanTheme.note)
                .foregroundStyle(BeanTheme.outboundInkSecondary)
            Text(verbatim: snapshot.endpoint.host)
                .font(BeanTheme.pageTitle)
                .foregroundStyle(BeanTheme.outboundInk)
                .padding(.top, 2)
            Text(verbatim: snapshot.endpoint.canonicalString)
                .font(BeanTheme.footnote)
                .foregroundStyle(BeanTheme.outboundInkSecondary)
                .textSelection(.enabled)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var dashes: some View {
        DashLine()
            .stroke(BeanTheme.outboundLine, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            .frame(height: 1.5)
            .padding(.vertical, 12)
            .accessibilityHidden(true)
    }

    private var exactRequest: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                showingRequest.toggle()
            } label: {
                HStack(spacing: 6) {
                    Text(showingRequest ? "Hide the exact request" : "Show the exact request")
                    Image(systemName: showingRequest ? "chevron.up" : "chevron.down")
                        .accessibilityHidden(true)
                }
                .font(BeanTheme.note.weight(.medium))
                .foregroundStyle(BeanTheme.outboundInk)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if showingRequest {
                Text(verbatim: requestText)
                    .font(.footnote.monospaced())
                    .foregroundStyle(BeanTheme.outboundInkSecondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The request as it is built for sending, with the key blanked out.
    private var requestText: String {
        let request = snapshot.makeURLRequest()
        let headers = (request.allHTTPHeaderFields ?? [:])
            .sorted { $0.key < $1.key }
            .map { name, value in name == "Authorization" ? "\(name): Bearer ••••" : "\(name): \(value)" }
        let head = ["\(request.httpMethod ?? "POST") \(snapshot.endpoint.canonicalString)"] + headers
        return head.joined(separator: "\n") + "\n\n" + String(decoding: snapshot.payloadData, as: UTF8.self)
    }

    private var buttons: some View {
        VStack(spacing: 4) {
            Button("Send to \(snapshot.endpoint.host)", action: onConfirmSend)
                .buttonStyle(.beanOnOutbound)
            Button(action: onCancel) {
                Text("Don't send yet")
                    .font(BeanTheme.body.weight(.medium))
                    .foregroundStyle(BeanTheme.outboundInk)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.top, 20)
    }
}

private struct DashLine: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.midY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return p
    }
}
