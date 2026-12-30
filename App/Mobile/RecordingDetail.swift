// SPDX-License-Identifier: Apache-2.0

import OpenBeanLibrary
import OpenBeanVoice
import SwiftUI
import UIKit

/// 一条录音：标题和时间，摘要 / 全文 / 我的 AI 三段，底部是播放器。
/// 全文里点一句从那里播，正在播的那句标亮并跟着滚动
///
/// 演示数据的启动参数：`-detailSegment summary|transcript|ai`、`-demoSpeakers YES`、`-aiDemo …`（见 MyAIDemo）
struct RecordingDetail: View {
    enum Segment: String, Hashable { case summary, transcript, ai }
    private enum PendingAIAction { case summarize, polish }
    private enum Sheet: Identifiable {
        case onDeviceSetup, compose, service
        var id: Self { self }
    }

    let library: LibraryStore
    let id: UInt32
    /// 从搜索点进来：转写里标出这个词，并滚到第一处
    var query = ""

    /// nil：还没点过分段控件，用进来时该看的那一段
    @State private var picked: Segment?
    @State private var sheet: Sheet?
    @State private var renaming = false
    @State private var newTitle = ""
    @State private var confirmDelete = false
    @State private var follow = true
    @State private var scrolledToHit = false
    @State private var showPolished = false
    @State private var pendingAIAction: PendingAIAction?
    @State private var editingSpeaker: Int?
    @State private var speakerDraft = ""
    @State private var toast: String?
    @State private var service = AIService()
    @State private var saved: ManualCloudSavedResult?
    @State private var latest: ManualCloudSavedResult?
    @State private var confirmDeleteSaved = false
    @State private var confirmDiscardLatest = false
    @State private var demoShown = false
    @State private var demoHostReady = false
    @State private var demoSheetDidAppear = false
    @State private var demoSheetDismissed = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var playback: Playback { Playback.shared }
    private var recording: Recording? { library.recordings.first { $0.id == id && !$0.isDictation } }
    private var heart: Bool { library.settings.mode.callsDeviceHeartBean }
    private var hasLocalPlayer: Bool { recording.map(Playback.hasAudio) ?? false }

    var body: some View {
        Group {
            if let r = recording {
                content(r)
            } else {
                ContentUnavailableView("Recording deleted", systemImage: "trash", description: Text("This recording is no longer on this iPhone."))
            }
        }
        .suppressBottomAccessory(hasLocalPlayer)
    }

    private func content(_ r: Recording) -> some View {
        let segs = transcript(r)
        // 每句显示的文字（干净版或原文，跟着设置）；下标和 segs 一一对应
        let shown = r.transcribed ? library.readingLines(r.id) : []
        let marks = r.downloaded ? library.marks(r.id) : []
        let sections = TranscriptLayout(segs, conversations: r.transcribed ? library.conversations.conversations(r.id) : [])
        let selected = picked ?? initialSegment(segs)
        return page(r, segs: segs, shown: shown, marks: marks, sections: sections, selected: selected)
            .navigationTitle(library.listTitle(r))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(removing: .title)
            .toolbar(.hidden, for: .tabBar)
            .toolbar { toolbar(r) }
            .onAppear {
                if Playback.hasAudio(r) { playback.open(r, library: library) }
                demoPlay(r)
            }
            .task(id: r.id) {
                saved = ManualCloudResultStore.load(in: library.folder(r.id))
                refreshService()
                applyDemoAIResult(segs: segs, shown: shown)
            }
            .task(id: demoHostReady) {
                await presentDemoSheetIfNeeded()
            }
            .background {
                if demoTargetSheet != nil, !demoSheetDidAppear, !demoSheetDismissed {
                    DemoSheetHostObserver {
                        demoHostReady = true
                    }
                    .frame(width: 0, height: 0)
                    .accessibilityHidden(true)
                }
            }
            .sheet(item: $sheet, onDismiss: {
                if demoTargetSheet != nil, demoSheetDidAppear {
                    demoSheetDismissed = true
                }
                refreshService()
            }) { which in
                sheetContent(which, r: r, segs: segs, shown: shown)
            }
            .modifier(RecordingDialogs(
                renaming: $renaming, newTitle: $newTitle, onRename: { rename(r) },
                confirmDelete: $confirmDelete, deleteMessage: DeleteText.message([r], heart: heart), onDelete: { delete(r) },
                editingSpeaker: $editingSpeaker, speakerDraft: $speakerDraft,
                onSpeakerName: { library.setSpeakerName(r.id, speaker: $0, name: speakerDraft) }
            ))
            .confirmationDialog("Delete saved AI result?", isPresented: $confirmDeleteSaved, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { deleteSaved(r) }
            } message: {
                Text("Removes only the saved AI result from this recording's folder. Your transcript and audio are unchanged.")
            }
            .confirmationDialog("Discard this result?", isPresented: $confirmDiscardLatest, titleVisibility: .visible) {
                Button("Discard", role: .destructive) { latest = nil }
            } message: {
                Text("It hasn't been saved. Getting it again means sending the text again.")
            }
    }

    private func page(_ r: Recording, segs: [TranscriptSegment], shown: [String], marks: [Double],
                      sections: TranscriptLayout, selected: Segment) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    DetailHeader(title: library.listTitle(r),
                                 facts: DetailHeader.facts(from: r.start, to: r.start.addingTimeInterval(r.duration)))
                    notices(r)
                    BeanSegmentedControl(
                        selection: Binding(get: { selected }, set: { picked = $0 }),
                        options: [Segment.summary, .transcript, .ai],
                        title: { Self.title($0) }
                    )
                    .padding(.top, 16)
                    segmentContent(r, segs: segs, shown: shown, marks: marks, sections: sections, selected: selected)
                }
                .padding(.horizontal, BeanTheme.pageMargin)
                .padding(.top, 6)
                .padding(.bottom, 24)
            }
            .background(BeanTheme.canvas.ignoresSafeArea())
            .background {
                PlaybackFollower(recording: r.id, segs: segs, sections: sections,
                                 active: follow && selected == .transcript && !showPolished, proxy: proxy)
            }
            .tint(BeanTheme.accent)
            .scrollEdgeEffectStyle(.soft, for: .all)
            .environment(\.openURL, OpenURLAction { url in seek(url, segs: segs) })
            .task(id: selected) { await scrollToHit(segs: segs, sections: sections, selected: selected, proxy: proxy) }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    if let toast { DetailToast(text: toast) }
                    if Playback.hasAudio(r) {
                        RecordingPlayer(library: library, recording: r, marks: marks,
                                        inTranscript: selected == .transcript, follow: $follow)
                    }
                }
            }
            .task(id: toast) {
                guard let message = toast else { return }
                UIAccessibility.post(notification: .announcement, argument: message)
                try? await Task.sleep(for: .seconds(2.5))
                if !Task.isCancelled { toast = nil }
            }
        }
    }

    private static func title(_ segment: Segment) -> String {
        switch segment {
        case .summary: return String(localized: "Summary")
        case .transcript: return String(localized: "Transcript")
        case .ai: return String(localized: "My AI")
        }
    }

    @ViewBuilder
    private func segmentContent(_ r: Recording, segs: [TranscriptSegment], shown: [String], marks: [Double],
                                sections: TranscriptLayout, selected: Segment) -> some View {
        switch selected {
        case .summary:
            SummarySegment(library: library, recording: r, segs: segs, shown: shown, marks: marks,
                           onSummarize: { summarize(r) },
                           onTranscribe: { transcribe(r) },
                           onPlay: { play(r, from: $0) })
                .padding(.top, 20)
        case .transcript:
            RecordingTranscript(library: library, recording: r, segs: segs, shown: shown, sections: sections,
                                marks: marks, query: query, showPolished: $showPolished,
                                onEditSpeaker: { speaker in
                                    speakerDraft = library.speakerNames(r.id)[speaker] ?? ""
                                    editingSpeaker = speaker
                                },
                                onPlay: { play(r, from: $0) },
                                onPolish: { polish(r) },
                                onTranscribe: { transcribe(r) },
                                onCopy: { copy($0, message: $1) })
        case .ai:
            aiSegment(r, segs: segs, shown: shown)
                .padding(.top, 28)
        }
    }

    private func aiSegment(_ r: Recording, segs: [TranscriptSegment], shown: [String]) -> some View {
        let text = segs.isEmpty ? "" : Self.manualCloudTranscript(segs: segs, shown: shown)
        return MyAISegment(
            service: service,
            characterCount: text.trimmingCharacters(in: .whitespacesAndNewlines).count,
            transcribed: r.transcribed,
            transcribing: library.transcribing[r.id],
            canTranscribe: r.downloaded && !r.audioRemoved,
            saved: saved,
            latest: latest,
            onReview: { sheet = .compose },
            onChooseService: { sheet = .service },
            onTranscribe: { transcribe(r) },
            onSave: { saveLatest(r) },
            onDiscardLatest: { confirmDiscardLatest = true },
            onDeleteSaved: { confirmDeleteSaved = true },
            onCopy: { copy($0, message: String(localized: "Copied AI result")) }
        )
    }

    // MARK: 状态提示

    @ViewBuilder
    private func notices(_ r: Recording) -> some View {
        if r.audioRemoved, let at = r.audioDeletedAt {
            DetailNotice(
                systemImage: "waveform.slash",
                text: String(localized: "Audio removed on \(at.formatted(date: .abbreviated, time: .omitted)) under all-day journal audio retention. The transcript and summary are kept.")
            )
            .padding(.top, 14)
        }
        if !r.downloaded {
            downloadNotice(r)
                .padding(.top, 14)
        }
    }

    private func downloadNotice(_ r: Recording) -> some View {
        var progress: Double?
        var detail = String(localized: "About \(BeanFormat.duration(library.downloadSeconds(r))) over Bluetooth.")
        switch library.sync {
        case let .downloading(current, _, _, fraction, _) where current == r.id:
            progress = fraction
        case let .failed(message):
            detail = message
        default:
            break
        }
        return DetailNotice(systemImage: "arrow.down.circle",
                            text: String(localized: "This recording is still on your recorder."),
                            detail: progress == nil ? detail : nil) {
            if let progress {
                DetailProgress(label: "Downloading from the recorder…", value: progress)
            } else {
                Button("Download over Bluetooth") { Task { await library.syncAll(ids: [r.id]) } }
                    .buttonStyle(.beanPrimary(compact: true))
                    .disabled(Flavor.isFake || !library.recorderIdle)
            }
        }
    }

    // MARK: 弹出的页面

    @ViewBuilder
    private func sheetContent(_ which: Sheet, r: Recording, segs: [TranscriptSegment], shown: [String]) -> some View {
        switch which {
        case .onDeviceSetup:
            MobileQuickAISetupSheet(
                settings: library.settings,
                onConfigured: {
                    switch pendingAIAction {
                    case .polish:
                        library.notes.polish(r.id)
                        showPolished = true
                    case .summarize:
                        library.notes.summarize(r.id)
                    case nil:
                        break
                    }
                    pendingAIAction = nil
                },
                onCopyForAI: {
                    copy(library.markdown(r.id), message: String(localized: "Copied for AI"))
                }
            )
        case .compose:
            ManualCloudView(
                initialTranscript: Self.manualCloudTranscript(segs: segs, shown: shown),
                onResult: {
                    latest = $0
                    picked = .ai
                }
            )
            .onAppear {
                if demoTargetSheet != nil { demoSheetDidAppear = true }
            }
        case .service:
            AIServiceSheet()
                .onAppear {
                    if demoTargetSheet != nil { demoSheetDidAppear = true }
                }
        }
    }

    // MARK: 动作

    private func summarize(_ r: Recording) {
        if library.notes.backend == nil {
            pendingAIAction = .summarize
            sheet = .onDeviceSetup
        } else {
            library.notes.summarize(r.id)
        }
    }

    private func polish(_ r: Recording) {
        picked = .transcript
        if library.notes.backend == nil {
            pendingAIAction = .polish
            sheet = .onDeviceSetup
        } else {
            library.notes.polish(r.id)
            showPolished = true
        }
    }

    private func transcribe(_ r: Recording) {
        if Flavor.isFake { DemoLibrary.fakeTranscribe(r.id, library: library); return }
        Task { await library.transcribe(r.id) }
    }

    private func identifySpeakers(_ r: Recording) {
        picked = .transcript
        Task { await library.speakers.diarizeRecording(r.id) }
    }

    private func play(_ r: Recording, from t: Double) {
        guard Playback.hasAudio(r) else { return }
        playback.open(r, library: library)
        playback.play(from: t)
    }

    private func copy(_ text: String, message: String) {
        UIPasteboard.general.string = text
        toast = message
    }

    private func rename(_ r: Recording) {
        library.rename(r.id, to: newTitle.trimmingCharacters(in: .whitespacesAndNewlines))
        if let now = recording { playback.retitle(now) }
    }

    private func delete(_ r: Recording) {
        playback.forget([r.id])
        library.deleteLocal(r.id)
        dismiss()
    }

    private func refreshService() {
        service = MyAIDemo.state == .unset ? AIService() : AIService.load()
    }

    private func saveLatest(_ r: Recording) {
        guard let latest else { return }
        let result = ManualCloudSavedResult(text: latest.text, model: latest.model, endpointHost: latest.endpointHost,
                                            savedAt: Date(), sentCharacterCount: latest.sentCharacterCount)
        do {
            try ManualCloudResultStore.save(result, in: library.folder(r.id))
            saved = result
            self.latest = nil
            toast = String(localized: "Saved inside this recording folder.")
        } catch {
            toast = ManualCloudCopy.errorMessage(.storageFailed)
        }
    }

    private func deleteSaved(_ r: Recording) {
        do {
            try ManualCloudResultStore.delete(in: library.folder(r.id))
            saved = nil
        } catch {
            toast = ManualCloudCopy.errorMessage(.storageFailed)
        }
    }

    // MARK: 文字

    private func transcript(_ r: Recording) -> [TranscriptSegment] {
        guard r.transcribed else { return [] }
        var segs = library.transcript(r.id)
        // 演示数据没有分过说话人：只在界面上摆几个标签，不写回
        if Flavor.isDemo, UserDefaults.standard.bool(forKey: "demoSpeakers") {
            let cycle = [1, 0, 1, 2, 0]
            for i in segs.indices { segs[i].speaker = cycle[i % cycle.count] }
        }
        return segs
    }

    /// 仅提取当前录音的转写正文（不含标题、时间戳、说话人、标记、词表、音频或其他录音）
    private static func manualCloudTranscript(segs: [TranscriptSegment], shown: [String]) -> String {
        func build(using lines: [String]) -> String {
            var paragraphs: [String] = []
            for range in TranscriptParagraphs.group(segs) {
                var paragraph = ""
                for index in range {
                    let piece = index < lines.count ? lines[index] : segs[index].text
                    guard !piece.isEmpty else { continue }
                    if !paragraph.isEmpty {
                        paragraph += TranscriptParagraphs.joiner(after: paragraph, before: piece)
                    }
                    paragraph += piece
                }
                if !paragraph.isEmpty { paragraphs.append(paragraph) }
            }
            return paragraphs.joined(separator: "\n\n")
        }
        let preferred = build(using: shown)
        return preferred.isEmpty ? build(using: segs.map(\.text)) : preferred
    }

    /// 点了转写里的链接：openbean-seek://<句子下标>
    private func seek(_ url: URL, segs: [TranscriptSegment]) -> OpenURLAction.Result {
        guard url.scheme == "openbean-seek" else { return .systemAction }
        guard let r = recording, let i = Int(url.host() ?? ""), segs.indices.contains(i) else { return .handled }
        if Playback.hasAudio(r) {
            follow = true
            play(r, from: segs[i].start)
        }
        return .handled
    }

    private func scrollToHit(segs: [TranscriptSegment], sections: TranscriptLayout, selected: Segment,
                             proxy: ScrollViewProxy) async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard selected == .transcript, !scrolledToHit, !q.isEmpty,
              let i = segs.firstIndex(where: { LibraryStore.sentence($0.text, contains: q) }),
              let p = sections.paragraph(containing: i) else { return }
        scrolledToHit = true
        follow = false
        try? await Task.sleep(for: .milliseconds(300))
        if reduceMotion {
            proxy.scrollTo(ParagraphID(index: p), anchor: .center)
        } else {
            withAnimation { proxy.scrollTo(ParagraphID(index: p), anchor: .center) }
        }
    }

    /// 时间 t 落在哪一句（最后一句开始时间不晚于 t 的）
    static func sentence(at t: Double, in segs: [TranscriptSegment]) -> Int? {
        var lo = 0, hi = segs.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if segs[mid].start <= t + 0.05 { lo = mid + 1 } else { hi = mid }
        }
        return lo == 0 ? nil : lo - 1
    }

    // MARK: 工具栏

    @ToolbarContentBuilder
    private func toolbar(_ r: Recording) -> some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button("Rename", systemImage: "pencil") {
                    newTitle = r.title ?? ""
                    renaming = true
                }
                noteActions(r)
                if r.transcribed {
                    if !library.transcript(r.id).isEmpty {
                        Button(ManualCloudCopy.entryButtonTitle(), systemImage: "paperplane") {
                            picked = .ai
                            sheet = .compose
                        }
                    }
                    Button("Copy for AI", systemImage: "doc.on.doc") {
                        copy(library.markdown(r.id), message: String(localized: "Copied for AI"))
                    }
                }
                shareSection(r)
                Section {
                    Button("Delete from this iPhone", systemImage: "trash", role: .destructive) { confirmDelete = true }
                }
            } label: {
                Label("More", systemImage: "ellipsis")
            }
        }
    }

    @ViewBuilder
    private func noteActions(_ r: Recording) -> some View {
        if library.notes.canSummarize(r) {
            Button(library.notes.summary(r.id) == nil ? "Summarise" : "Summarise again", systemImage: "sparkles") {
                picked = .summary
                summarize(r)
            }
            .disabled(library.notes.summarizing[r.id] != nil)
        }
        if r.transcribed, !library.transcript(r.id).isEmpty {
            let hasPolished = library.notes.polished(r.id) != nil
            Button(hasPolished ? "Re-polish" : "Polish draft", systemImage: "text.badge.star") {
                polish(r)
            }
            .disabled(library.notes.polishing[r.id] != nil)
        }
        if r.downloaded, !r.audioRemoved, r.transcribed {
            Button("Identify speakers", systemImage: "person.2.wave.2") { identifySpeakers(r) }
                .disabled(library.speakers.diarizing.contains(r.id))
            Button("Transcribe again", systemImage: "text.bubble") {
                picked = .transcript
                transcribe(r)
            }
            .disabled(library.transcribing[r.id] != nil)
        }
    }

    private func shareSection(_ r: Recording) -> some View {
        Section("Share") {
            let name = library.exportName(r)
            ShareLink(item: MarkdownExport(name: name, text: library.markdown(r.id)),
                      preview: SharePreview(Text(verbatim: "\(name).md"))) {
                Label("Transcript (Markdown)", systemImage: "doc.richtext")
            }
            .disabled(!r.transcribed)
            ShareLink(item: PlainTextExport(name: name, text: library.plainText(r.id)),
                      preview: SharePreview(Text(verbatim: "\(name).txt"))) {
                Label("Transcript (plain text)", systemImage: "doc.plaintext")
            }
            .disabled(!r.transcribed)
            if Playback.hasAudio(r) {
                ShareLink(item: AudioExport(name: name, url: library.audioURL(r.id)),
                          preview: SharePreview(Text(verbatim: "\(name).ogg"))) {
                    Label("Audio (Ogg Opus)", systemImage: "waveform")
                }
            }
        }
    }

    // MARK: 演示数据

    private func initialSegment(_ segs: [TranscriptSegment]) -> Segment {
        if MyAIDemo.state != nil { return .ai }
        if Flavor.isDemo, let s = UserDefaults.standard.string(forKey: "detailSegment").flatMap(Segment.init(rawValue:)) {
            return s
        }
        let q = query.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty, segs.contains(where: { LibraryStore.sentence($0.text, contains: q) }) { return .transcript }
        if Flavor.isDemo, UserDefaults.standard.string(forKey: "playAt") != nil { return .transcript }
        return .summary
    }

    /// 演示数据截图用：启动参数 -playAt <秒> 让详情页一打开就在那里播
    private func demoPlay(_ r: Recording) {
        guard Flavor.isFake, Playback.hasAudio(r), !playback.playing,
              let t = UserDefaults.standard.string(forKey: "playAt").flatMap(Double.init) else { return }
        if let rate = UserDefaults.standard.string(forKey: "playRate").flatMap(Float.init) { playback.rate = rate }
        playback.play(from: t)
    }

    private var demoTargetSheet: Sheet? {
        guard Flavor.isDemo, let state = MyAIDemo.state else { return nil }
        switch state {
        case .setup:
            return .service
        case .compose, .confirm, .sending, .error:
            return .compose
        case .unset, .ready, .result:
            return nil
        }
    }

    /// -aiDemo：摆出「我的 AI」的静态结果状态。只改界面，不存不发
    private func applyDemoAIResult(segs: [TranscriptSegment], shown: [String]) {
        guard Flavor.isDemo, MyAIDemo.state == .result, !demoShown else { return }
        demoShown = true
        saved = MyAIDemo.savedResult(sentCharacterCount: Self.manualCloudTranscript(segs: segs, shown: shown).count)
    }

    /// -aiDemo：在详情页导航推进完成后再弹 sheet；若 UIKit 因并发转场丢弃首次弹出，
    /// 则在真正出现前做有上限的退避重试。sheet 一旦出现或被用户关闭，永不再自动重弹。
    private func presentDemoSheetIfNeeded() async {
        guard demoHostReady,
              let target = demoTargetSheet,
              !demoSheetDidAppear,
              !demoSheetDismissed else { return }

        try? await Task.sleep(for: .milliseconds(150))
        guard !Task.isCancelled, !demoSheetDidAppear, !demoSheetDismissed else { return }

        let retryDelaysMs = [600, 900, 1200, 1500]
        for attempt in 0...retryDelaysMs.count {
            guard !Task.isCancelled, !demoSheetDidAppear, !demoSheetDismissed else { return }
            if sheet != nil {
                sheet = nil
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled, !demoSheetDidAppear, !demoSheetDismissed else { return }
            }
            sheet = target
            guard attempt < retryDelaysMs.count else { break }
            try? await Task.sleep(for: .milliseconds(retryDelaysMs[attempt]))
        }
    }
}

/// Demo-only observer that reports once the pushed detail view controller is settled in a window
/// with no in-flight navigation or presentation transition.
private struct DemoSheetHostObserver: UIViewControllerRepresentable {
    let onReady: () -> Void

    func makeUIViewController(context: Context) -> Controller {
        Controller(onReady: onReady)
    }

    func updateUIViewController(_ uiViewController: Controller, context: Context) {
        uiViewController.onReady = onReady
        uiViewController.scheduleReadyCheck()
    }

    static func dismantleUIViewController(_ uiViewController: Controller, coordinator: ()) {
        uiViewController.cancelPendingCheck()
    }

    final class Controller: UIViewController {
        var onReady: () -> Void
        private var didSignal = false
        private var checkTask: Task<Void, Never>?

        init(onReady: @escaping () -> Void) {
            self.onReady = onReady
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
            scheduleReadyCheck()
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            if parent != nil {
                scheduleReadyCheck()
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

        func scheduleReadyCheck() {
            guard !didSignal, checkTask == nil else { return }
            if let coordinator = activeTransitionCoordinator() {
                let attached = coordinator.animate(alongsideTransition: nil) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        self?.scheduleReadyCheck()
                    }
                }
                if attached { return }
            }
            checkTask = Task { @MainActor [weak self] in
                defer { self?.checkTask = nil }
                for _ in 0..<100 {
                    guard let self, !self.didSignal, !Task.isCancelled else { return }
                    if self.activeTransitionCoordinator() == nil, self.isSettledInWindow() {
                        self.didSignal = true
                        self.onReady()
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
            var cursor: UIViewController? = self
            while let vc = cursor {
                if vc.isBeingPresented || vc.isBeingDismissed || vc.isMovingToParent || vc.isMovingFromParent {
                    return false
                }
                cursor = vc.parent
            }
            if let nav = navigationController, nav.transitionCoordinator != nil {
                return false
            }
            return true
        }

        private func activeTransitionCoordinator() -> UIViewControllerTransitionCoordinator? {
            var cursor: UIViewController? = self
            while let vc = cursor {
                if let coordinator = vc.transitionCoordinator { return coordinator }
                cursor = vc.parent
            }
            if let navCoordinator = navigationController?.transitionCoordinator { return navCoordinator }
            if let tabCoordinator = tabBarController?.transitionCoordinator { return tabCoordinator }
            return nil
        }
    }
}

// MARK: - 播放器和跟随（单独成视图：播放位置每 0.1 秒变一次，别让整页跟着重算）

private struct RecordingPlayer: View {
    let library: LibraryStore
    let recording: Recording
    let marks: [Double]
    let inTranscript: Bool
    @Binding var follow: Bool

    private var playback: Playback { Playback.shared }

    var body: some View {
        let active = playback.id == recording.id
        PlayerCard(
            controls: PlayerControls(
                time: active ? playback.time : 0,
                duration: active ? playback.duration : recording.duration,
                playing: active && playback.playing,
                rate: playback.rate,
                toggle: { open(); playback.toggle() },
                seek: { open(); playback.seek($0) },
                skip: { open(); playback.skip(by: $0) },
                setRate: { playback.rate = $0 }
            ),
            peaks: library.peaks(recording.id) ?? [],
            marks: marks,
            expanded: inTranscript || (active && playback.playing),
            follow: inTranscript ? $follow : nil
        )
        .task(id: recording.id) { await library.loadPeaks(recording.id) }
    }

    /// 别的录音占着播放器时，先换成这一条
    private func open() {
        playback.open(recording, library: library)
    }
}

/// 播到下一段时把它滚到中间
private struct PlaybackFollower: View {
    let recording: UInt32
    let segs: [TranscriptSegment]
    let sections: TranscriptLayout
    let active: Bool
    let proxy: ScrollViewProxy
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let playback = Playback.shared
        var paragraph: Int?
        if active, playback.id == recording, playback.playing,
           let i = RecordingDetail.sentence(at: playback.time, in: segs) {
            paragraph = sections.paragraph(containing: i)
        }
        return Color.clear
            .onChange(of: paragraph) { _, p in
                guard let p else { return }
                if reduceMotion {
                    proxy.scrollTo(ParagraphID(index: p), anchor: .center)
                } else {
                    withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(ParagraphID(index: p), anchor: .center) }
                }
            }
            .accessibilityHidden(true)
    }
}

// MARK: - 重命名、删除、说话人改名

private struct RecordingDialogs: ViewModifier {
    @Binding var renaming: Bool
    @Binding var newTitle: String
    let onRename: () -> Void
    @Binding var confirmDelete: Bool
    let deleteMessage: String
    let onDelete: () -> Void
    @Binding var editingSpeaker: Int?
    @Binding var speakerDraft: String
    let onSpeakerName: (Int) -> Void

    func body(content: Content) -> some View {
        content
            .alert("Rename recording", isPresented: $renaming) {
                TextField("Title", text: $newTitle)
                Button("Cancel", role: .cancel) {}
                Button("Save", action: onRename)
            } message: {
                Text("Leave it empty to show the date and time.")
            }
            .confirmationDialog("Delete this recording from this iPhone?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive, action: onDelete)
            } message: {
                Text(deleteMessage)
            }
            .alert("Rename speaker", isPresented: Binding(
                get: { editingSpeaker != nil },
                set: { if !$0 { editingSpeaker = nil } }
            )) {
                TextField(
                    editingSpeaker == 0 ? String(localized: "Me") : String(localized: "Speaker \(editingSpeaker ?? 1)"),
                    text: $speakerDraft
                )
                Button("Cancel", role: .cancel) { editingSpeaker = nil }
                Button("Save") {
                    if let sp = editingSpeaker { onSpeakerName(sp) }
                    editingSpeaker = nil
                }
            }
    }
}

/// 从「我的 AI」一段直接打开填服务的页面（和设置里是同一页）
struct AIServiceSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            AIServiceView()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { dismiss() } label: { Image(systemName: "xmark") }
                            .accessibilityLabel("Close")
                    }
                }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }
}
