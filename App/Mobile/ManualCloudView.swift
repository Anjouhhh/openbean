// SPDX-License-Identifier: Apache-2.0

import SwiftUI
import UIKit

/// Optional, single-recording manual cloud AI sheet: choose the service, edit the instructions and the text,
/// confirm, send once. Never sends automatically, never retries, and never logs secrets or transcript text.
struct ManualCloudView: View {
    private enum Route: Hashable { case service }

    let initialTranscript: String
    /// The reply, not yet saved. The recording page shows it and offers to save it.
    let onResult: (ManualCloudSavedResult) -> Void

    @Environment(\.dismiss) private var dismiss

    private var settingsStore: ManualCloudSettingsStore { AIService.settingsStore() }
    private var keyStore: any ManualCloudKeyStore { AIService.keyStore() }

    @State private var draft: ManualCloudDraft
    @State private var path: [Route] = []
    @State private var pendingSnapshot: ManualCloudRequestSnapshot?
    @State private var initialDemoConfirmSnapshot: ManualCloudRequestSnapshot?
    @State private var inFlightTask: Task<Void, Never>?
    @State private var inFlightRequestID: UUID?
    @State private var inFlightHost: String?
    @State private var errorMessage: String?
    @State private var statusBanner: String?
    @State private var demoApplied = false
    @FocusState private var editing: Bool
    @ScaledMetric(relativeTo: .subheadline) private var instructionsHeight: CGFloat = 100
    @ScaledMetric(relativeTo: .subheadline) private var textHeight: CGFloat = 270

    private var language: ManualCloudLanguage { ManualCloudLanguage.current() }
    private var isSending: Bool { inFlightTask != nil }

    init(initialTranscript: String, onResult: @escaping (ManualCloudSavedResult) -> Void) {
        self.initialTranscript = initialTranscript
        self.onResult = onResult
        let initialDraft = Self.loadDraft(transcript: initialTranscript)
        _draft = State(initialValue: initialDraft)
        let demoConfirmSnapshot: ManualCloudRequestSnapshot? =
            (Flavor.isFake && MyAIDemo.state == .confirm)
            ? (try? initialDraft.buildSnapshot())
            : nil
        _initialDemoConfirmSnapshot = State(initialValue: demoConfirmSnapshot)
    }

    private static func loadDraft(transcript: String) -> ManualCloudDraft {
        // Sample data never reads the real settings or Keychain.
        if Flavor.isFake { return MyAIDemo.draft(initialTranscript: transcript) }
        return ManualCloudDraft.load(
            initialTranscript: transcript,
            defaultInstructions: ManualCloudCopy.defaultInstructions(),
            settingsStore: ManualCloudSettingsStore(),
            keyStore: ManualCloudKeychainStore()
        )
    }

    var body: some View {
        ZStack {
            if let demoSnapshot = initialDemoConfirmSnapshot, Flavor.isFake {
                ManualCloudConfirmSheet(
                    snapshot: demoSnapshot,
                    onCancel: {
                        guard initialDemoConfirmSnapshot?.id == demoSnapshot.id else { return }
                        initialDemoConfirmSnapshot = nil
                    },
                    onConfirmSend: {
                        // A second tap while leaving the initial demo confirmation must not send again.
                        guard Flavor.isFake,
                              initialDemoConfirmSnapshot?.id == demoSnapshot.id else { return }
                        initialDemoConfirmSnapshot = nil
                        sendDemoConfirmed(demoSnapshot)
                    }
                )
            } else {
                composeView
            }
        }
        // On the outer container, not on a child branch or inner page: leaving the initial demo
        // confirmation or opening the service page must not count as closing the sheet.
        .onDisappear {
            cancelInFlight(showStatus: false)
        }
        .task { await showDemoState() }
    }

    private var composeView: some View {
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

        if Flavor.isFake {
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

    /// Initial `-aiDemo confirm` confirmation: demo-only, single-shot local sample, never touches network or Keychain.
    private func sendDemoConfirmed(_ snapshot: ManualCloudRequestSnapshot) {
        guard Flavor.isFake else { return }
        cancelInFlight(showStatus: false)
        errorMessage = nil
        statusBanner = nil
        sendSample(snapshot)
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
        guard !demoApplied,
              let state = MyAIDemo.state,
              state == .sending || state == .error else { return }
        demoApplied = true
        try? await Task.sleep(for: .milliseconds(700)) // let this sheet finish presenting
        guard !Task.isCancelled else { return }
        switch state {
        case .sending:
            if let snapshot = try? draft.buildSnapshot() { sendSample(snapshot) }
        case .error:
            errorMessage = ManualCloudCopy.errorMessage(.httpError(statusCode: 401), language: language)
        default:
            break
        }
    }
}

// MARK: - Second confirmation

/// The slip that lists everything about to leave the iPhone. Sending takes the button on it, once.
private struct ManualCloudConfirmSheet: View {
    let snapshot: ManualCloudRequestSnapshot
    let onCancel: () -> Void
    let onConfirmSend: () -> Void

    private let requestPreview: String

    @State private var showingRequest = Probe.on("probeRequest")
    @State private var confirmed = false
    @Environment(\.dynamicTypeSize) private var typeSize

    init(
        snapshot: ManualCloudRequestSnapshot,
        onCancel: @escaping () -> Void,
        onConfirmSend: @escaping () -> Void
    ) {
        self.snapshot = snapshot
        self.onCancel = onCancel
        self.onConfirmSend = onConfirmSend
        self.requestPreview = snapshot.redactedRequestPreview()
        try? Data(snapshot.transcript.utf8).write(to: FileManager.default.temporaryDirectory.appendingPathComponent("probe-transcript.txt"))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                heading
                dashes
                OutboundRow(label: "Model", value: snapshot.model)
                OutboundRow(label: "Request size",
                            value: String(localized: "\(snapshot.payloadByteCount) bytes"))
                dashes
                outboundTextSection(
                    title: "Your instructions",
                    count: snapshot.instructionsCharacterCount,
                    text: snapshot.instructions
                )
                outboundTextSection(
                    title: "Recording text",
                    count: snapshot.transcriptCharacterCount,
                    text: snapshot.transcript
                )
                .padding(.top, 16)
                dashes
                Text("No audio, vocabulary, recording time or other recordings are sent. It is sent only once and is not retried if it fails.")
                    .font(BeanTheme.note)
                    .lineSpacing(4)
                    .foregroundStyle(BeanTheme.outboundInkSecondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                exactRequest
                    .padding(.top, 6)
            }
            .padding(.horizontal, 24)
            .padding(.top, 26)
            .padding(.bottom, 16)
        }
        .background(BeanTheme.outbound.ignoresSafeArea())
        .scrollBounceBehavior(.basedOnSize)
        .defaultScrollAnchor(Probe.on("probeBottom") ? .bottom : .top)
        .safeAreaInset(edge: .bottom) { buttons }
        .presentationDetents([.large])
        .presentationBackground(BeanTheme.outbound)
        .presentationDragIndicator(.hidden)
        .demoConfirmReadinessSignal()
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("This text will leave your iPhone")
                .font(BeanTheme.note)
                .foregroundStyle(BeanTheme.outboundInkSecondary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            Text(verbatim: snapshot.endpoint.host)
                .font(BeanTheme.pageTitle)
                .foregroundStyle(BeanTheme.outboundInk)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
                .accessibilityAddTraits(.isHeader)
            Text(verbatim: snapshot.endpoint.canonicalString)
                .font(BeanTheme.footnote)
                .foregroundStyle(BeanTheme.outboundInkSecondary)
                .multilineTextAlignment(.leading)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var dashes: some View {
        DashLine()
            .stroke(BeanTheme.outboundLine, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            .frame(height: 1.5)
            .padding(.vertical, 12)
            .accessibilityHidden(true)
    }

    private func outboundTextSection(title: LocalizedStringKey, count: Int, text: String) -> some View {
        let headerLayout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        return VStack(alignment: .leading, spacing: 8) {
            headerLayout {
                Text(title)
                    .font(BeanTheme.note.weight(.semibold))
                    .foregroundStyle(BeanTheme.outboundInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                Text("\(count) characters")
                    .font(BeanTheme.footnote.monospacedDigit())
                    .foregroundStyle(BeanTheme.outboundInkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            OutboundText(text: text, style: .prose)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(BeanTheme.outboundLine.opacity(0.24))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(BeanTheme.outboundLine.opacity(0.75), lineWidth: 1)
                )
        }
    }

    private var exactRequest: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                showingRequest.toggle()
            } label: {
                HStack(spacing: 6) {
                    Text(showingRequest ? "Hide the exact request" : "Show the exact request")
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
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
                OutboundText(text: requestPreview, style: .request)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(BeanTheme.outboundLine.opacity(0.24))
                    )
            }
        }
    }

    private var buttons: some View {
        VStack(spacing: 4) {
            Rectangle()
                .fill(BeanTheme.outboundLine.opacity(0.6))
                .frame(height: 0.5)
                .padding(.bottom, 10)
                .accessibilityHidden(true)
            Button {
                guard !confirmed else { return }
                confirmed = true
                onConfirmSend()
            } label: {
                Text("Send to \(snapshot.endpoint.host)")
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.beanOnOutbound)
            .disabled(confirmed)
            Button(action: onCancel) {
                Text("Don't send yet")
                    .font(BeanTheme.body.weight(.medium))
                    .foregroundStyle(BeanTheme.outboundInk)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(confirmed)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 10)
        .background(BeanTheme.outbound)
    }
}

// MARK: - Outbound text

/// One whole piece of outbound text in a single TextKit 1 view that does not scroll itself. A lazy stack
/// left parts of long text blank after a scroll jump, and this page must show every word before it is sent.
private struct OutboundText: UIViewRepresentable {
    enum Style { case prose, request }

    let text: String
    let style: Style

    @Environment(\.dynamicTypeSize) var typeSize

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> CopyOnlyTextView {
        let view = CopyOnlyTextView(usingTextLayoutManager: false)
        view.isEditable = false
        view.isSelectable = true
        view.isScrollEnabled = false
        view.scrollsToTop = false // leaves the status-bar tap to the page itself
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.dataDetectorTypes = []
        view.writingToolsBehavior = UIWritingToolsBehavior.none
        view.accessibilityTraits = .staticText
        view.delegate = context.coordinator
        view.textDragDelegate = context.coordinator
        if Probe.value("probeCopy") == "own" { view.addInteraction(UIEditMenuInteraction(delegate: context.coordinator)) }
        NotificationCenter.default.addObserver(forName: UIPasteboard.changedNotification, object: nil, queue: .main) { _ in
            let f = FileManager.default.temporaryDirectory.appendingPathComponent("probe-pasted-\(Probe.value("probeCopy")).txt")
            try? Data((UIPasteboard.general.string ?? "").utf8).write(to: f)
        }
        return view
    }

    /// Runs often and the text can be very long, so the text is set again only when it or the text size changed.
    /// The colours are dynamic and follow light and dark by themselves.
    func updateUIView(_ uiView: CopyOnlyTextView, context: Context) {
        let shown = context.coordinator
        guard shown.typeSize != typeSize || shown.text != text else { return }
        shown.typeSize = typeSize
        shown.text = text
        uiView.attributedText = NSAttributedString(string: text, attributes: attributes)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: CopyOnlyTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        let fitted = uiView.sizeThatFits(CGSize(width: width, height: CGFloat.greatestFiniteMagnitude))
        return CGSize(width: width, height: fitted.height.rounded(.up))
    }

    private var attributes: [NSAttributedString.Key: Any] {
        let category: UIContentSizeCategory? = UIContentSizeCategory(typeSize)
        let traits = UITraitCollection(preferredContentSizeCategory: category ?? .large)
        let paragraph = NSMutableParagraphStyle()
        let font: UIFont
        let color: Color
        switch style {
        case .prose:
            font = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traits)
            color = BeanTheme.outboundInk
            paragraph.lineSpacing = 4
        case .request:
            let size = UIFont.preferredFont(forTextStyle: .footnote, compatibleWith: traits).pointSize
            font = UIFont.monospacedSystemFont(ofSize: size, weight: .regular)
            color = BeanTheme.outboundInkSecondary
        }
        return [.font: font, .foregroundColor: UIColor(color), .paragraphStyle: paragraph]
    }

    final class Coordinator: NSObject, UITextViewDelegate, UITextDragDelegate, UIEditMenuInteractionDelegate {
        func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration,
                                 suggestedActions: [UIMenuElement]) -> UIMenu? {
            UIMenu(children: copyCommands(in: suggestedActions))
        }

        var text: String?
        var typeSize: DynamicTypeSize?

        /// Copy from the suggested menu, our own Select All, and nothing else.
        func textView(_ textView: UITextView, editMenuForTextIn range: NSRange,
                      suggestedActions: [UIMenuElement]) -> UIMenu? {
            func tree(_ e: [UIMenuElement], _ d: Int) -> String {
                e.map { x in
                    let pad = String(repeating: "  ", count: d)
                    if let m = x as? UIMenu { return pad + "menu \(m.identifier.rawValue) [\(m.title)]\n" + tree(m.children, d + 1) }
                    if let c = x as? UICommand { return pad + "command \(c.action) [\(c.title)]\n" }
                    return pad + "\(type(of: x)) [\(x.title)]\n"
                }.joined()
            }
            let f = FileManager.default.temporaryDirectory.appendingPathComponent("probe-menu.txt")
            let before = (try? String(contentsOf: f, encoding: .utf8)) ?? ""
            let can = textView.canPerformAction(#selector(UIResponderStandardEditActions.selectAll(_:)), withSender: nil)
            try? (before + "range \(range) of \(textView.textStorage.length), can select all: \(can)\n" + tree(suggestedActions, 1)).write(to: f, atomically: true, encoding: .utf8)
            var items = copyCommands(in: suggestedActions)
            if range.length < textView.textStorage.length {
                items.append(UIAction(title: String(localized: "Select All")) { [weak textView] _ in
                    guard let textView else { return }
                    let how = Probe.value("probeCopy")
                    if how != "later" { textView.selectAll(nil) }
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(400))
                        if how == "later" { textView.selectAll(nil); return }
                        let menus = textView.interactions.compactMap { $0 as? UIEditMenuInteraction }
                        Probe.log("copy=\(how) edit menus=\(menus.count) interactions=\(textView.interactions.map { String(describing: type(of: $0)) })")
                        guard how == "present" || how == "own", let window = textView.window else { return }
                        let seen = textView.convert(window.bounds, from: nil).intersection(textView.bounds)
                        let menu = how == "own" ? menus.last : menus.first
                        menu?.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: CGPoint(x: seen.midX, y: seen.midY)))
                    }
                })
            }
            return UIMenu(children: items)
        }

        private func copyCommands(in elements: [UIMenuElement]) -> [UIMenuElement] {
            elements.flatMap { element -> [UIMenuElement] in
                if let menu = element as? UIMenu { return copyCommands(in: menu.children) }
                guard let command = element as? UICommand,
                      command.action == #selector(UIResponderStandardEditActions.copy(_:)) else { return [] }
                return [command]
            }
        }

        /// Unconfirmed text cannot be dragged into another app.
        func textDraggableView(_ textDraggableView: UIView & UITextDraggable,
                               itemsForDrag dragRequest: UITextDragRequest) -> [UIDragItem] {
            []
        }
    }
}

/// No Look Up, Translate, Search Web or Share for text that has not been confirmed for sending.
private final class CopyOnlyTextView: UITextView {
    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        let allowed = action == #selector(UIResponderStandardEditActions.copy(_:))
            || action == #selector(UIResponderStandardEditActions.selectAll(_:))
        return allowed && super.canPerformAction(action, withSender: sender)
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

private extension View {
    @ViewBuilder
    func demoConfirmReadinessSignal() -> some View {
        #if targetEnvironment(simulator)
        if let token = DemoConfirmReadinessSignal.requestedToken {
            background {
                DemoConfirmReadinessObserver(token: token)
                    .frame(width: 0, height: 0)
                    .accessibilityHidden(true)
            }
        } else {
            self
        }
        #else
        self
        #endif
    }
}

#if targetEnvironment(simulator)
/// Simulator-only readiness signal for automated `-demo YES -aiDemo confirm` UI screenshots.
/// Emits only the caller-supplied opaque per-launch token once the real `ManualCloudConfirmSheet`
/// has appeared and settled in a visible window. Never compiled into physical device builds and
/// never records transcript text, instructions, keys, endpoints, or user data.
private enum DemoConfirmReadinessSignal {
    static let launchArgFlag = "-aiDemoReadyToken"
    static let fileName = "openbean-ai-demo-confirm-ready.txt"

    static var requestedToken: String? {
        guard Flavor.launchedWithDemoArg,
              MyAIDemo.state == .confirm,
              let raw = launchArgumentValue(named: launchArgFlag),
              isValidToken(raw) else {
            return nil
        }
        return raw
    }

    static func launchArgumentValue(
        named flag: String,
        in arguments: [String] = ProcessInfo.processInfo.arguments
    ) -> String? {
        guard let index = arguments.firstIndex(of: flag),
              index + 1 < arguments.count else {
            return nil
        }
        return arguments[index + 1]
    }

    static func isValidToken(_ token: String) -> Bool {
        guard !token.isEmpty, token.count <= 128 else { return false }
        return token.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 0x30 && scalar.value <= 0x39)
                || (scalar.value >= 0x41 && scalar.value <= 0x5A)
                || (scalar.value >= 0x61 && scalar.value <= 0x7A)
                || scalar == "-" || scalar == "_"
        }
    }

    static func emit(token: String) {
        guard isValidToken(token) else { return }
        let directory = FileManager.default.temporaryDirectory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(fileName)
        let payload = "confirm:\(token) \(String(format: "%.2f", Date().timeIntervalSince(Probe.requestedAt ?? .distantPast)))\n"
        try? Data(payload.utf8).write(to: url, options: .atomic)
    }
}

private struct DemoConfirmReadinessObserver: UIViewControllerRepresentable {
    let token: String

    func makeUIViewController(context: Context) -> Controller {
        Controller(token: token)
    }

    func updateUIViewController(_ uiViewController: Controller, context: Context) {
        uiViewController.scheduleSignalIfVisible()
    }

    static func dismantleUIViewController(_ uiViewController: Controller, coordinator: ()) {
        uiViewController.cancelPendingCheck()
    }

    final class Controller: UIViewController {
        private let token: String
        private var didEmit = false
        private var checkTask: Task<Void, Never>?

        init(token: String) {
            self.token = token
            super.init(nibName: nil, bundle: nil)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func viewDidLoad() {
            super.viewDidLoad()
            view.isHidden = true
            view.isUserInteractionEnabled = false
            view.backgroundColor = .clear
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            scheduleSignalIfVisible()
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            if parent != nil {
                scheduleSignalIfVisible()
            }
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            cancelPendingCheck()
        }

        func cancelPendingCheck() {
            checkTask?.cancel()
            checkTask = nil
        }

        func scheduleSignalIfVisible() {
            guard !didEmit, checkTask == nil else { return }
            if let coordinator = activeTransitionCoordinator() {
                let attached = coordinator.animate(alongsideTransition: nil) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        self?.scheduleSignalIfVisible()
                    }
                }
                if attached { return }
            }
            checkTask = Task { @MainActor [weak self] in
                defer { self?.checkTask = nil }
                for _ in 0..<100 {
                    guard let self, !self.didEmit, !Task.isCancelled else { return }
                    if self.activeTransitionCoordinator() == nil, self.isSettledInWindow() {
                        // Allow one render pass after presentation settles before emitting readiness.
                        try? await Task.sleep(for: .milliseconds(50))
                        guard !self.didEmit,
                              !Task.isCancelled,
                              self.activeTransitionCoordinator() == nil,
                              self.isSettledInWindow() else {
                            continue
                        }
                        self.didEmit = true
                        DemoConfirmReadinessSignal.emit(token: self.token)
                        if let name = Probe.scrollName { await ProbeScroller.run(name: name, from: self) }
                        return
                    }
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
        }

        private func isSettledInWindow() -> Bool {
            guard let view = viewIfLoaded,
                  let window = view.window,
                  !window.isHidden,
                  !isBeingDismissed,
                  !isMovingFromParent else {
                return false
            }
            var hasLaidOutContainer = false
            var cursor: UIViewController? = self
            while let vc = cursor {
                if vc.isBeingPresented || vc.isBeingDismissed || vc.isMovingToParent || vc.isMovingFromParent {
                    return false
                }
                if vc !== self,
                   let vcView = vc.viewIfLoaded,
                   vcView.window != nil,
                   vcView.bounds.width > 0,
                   vcView.bounds.height > 0 {
                    hasLaidOutContainer = true
                }
                cursor = vc.parent
            }
            if let nav = navigationController, nav.transitionCoordinator != nil {
                return false
            }
            if let presenting = presentingViewController, presenting.transitionCoordinator != nil {
                return false
            }
            return hasLaidOutContainer
        }

        private func activeTransitionCoordinator() -> UIViewControllerTransitionCoordinator? {
            var cursor: UIViewController? = self
            while let vc = cursor {
                if let coordinator = vc.transitionCoordinator { return coordinator }
                cursor = vc.parent
            }
            if let navCoordinator = navigationController?.transitionCoordinator { return navCoordinator }
            if let tabCoordinator = tabBarController?.transitionCoordinator { return tabCoordinator }
            if let presentingCoordinator = presentingViewController?.transitionCoordinator { return presentingCoordinator }
            return nil
        }
    }
}
#endif

enum Probe {
    static func on(_ k: String) -> Bool { UserDefaults.standard.string(forKey: k) == "YES" }
    nonisolated(unsafe) static var requestedAt: Date?
    static var scrollName: String? { UserDefaults.standard.string(forKey: "probeScroll") }
}

#if targetEnvironment(simulator)
/// Scrolls the real confirmation page like a drag, a flick and a scroll-bar jump, saving what is on screen each time.
@MainActor
private enum ProbeScroller {
    static func largestScrollView(in view: UIView) -> UIScrollView? {
        var found: UIScrollView?
        if let scroll = view as? UIScrollView, !(view is UITextView) { found = scroll }
        for child in view.subviews {
            if let inner = largestScrollView(in: child),
               inner.contentSize.height > (found?.contentSize.height ?? 0) { found = inner }
        }
        return found
    }

    static func run(name: String, from controller: UIViewController) async {
        var top: UIViewController = controller
        while let parent = top.parent { top = parent }
        guard let sheet = top.viewIfLoaded else { return }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("probe-scroll", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let done = dir.appendingPathComponent("\(name)-done.txt")
        guard let scroll = largestScrollView(in: sheet) else {
            try? Data("no scroll view".utf8).write(to: done)
            return
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        var index = 0
        var log = ""
        func shot(_ tag: String) {
            index += 1
            let renderer = UIGraphicsImageRenderer(bounds: sheet.bounds, format: format)
            let image = renderer.image { _ in
                _ = sheet.drawHierarchy(in: sheet.bounds, afterScreenUpdates: false)
            }
            let file = String(format: "%@-%02d-%@.png", name, index, tag)
            try? image.pngData()?.write(to: dir.appendingPathComponent(file))
            log += "\(file)\t\(Int(scroll.contentOffset.y))\t\(Int(scroll.contentSize.height))\n"
        }
        func minY() -> CGFloat { -scroll.adjustedContentInset.top }
        func maxY() -> CGFloat {
            max(minY(), scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height)
        }
        func go(_ y: CGFloat) {
            scroll.setContentOffset(CGPoint(x: 0, y: min(max(y, minY()), maxY())), animated: false)
        }
        func pause(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }

        shot("open")
        var y = minY()
        for step in 1...100 {
            y += 24
            go(y)
            await pause(16)
            if step % 25 == 0 { shot("drag") }
        }
        var step = 0
        while y < maxY(), step < 500 {
            step += 1
            y += 240
            go(y)
            await pause(16)
            if step % 20 == 0 { shot("flick") }
        }
        await pause(700)
        shot("end")
        for f in [50, 10, 90, 30, 70, 0, 100, 45, 55, 20, 80, 50] {
            go(minY() + (maxY() - minY()) * CGFloat(f) / 100)
            await pause(700)
            shot("jump\(f)")
        }
        try? Data(log.utf8).write(to: done)
    }
}
#endif
