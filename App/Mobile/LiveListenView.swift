// SPDX-License-Identifier: Apache-2.0

import OpenBeanLibrary
import SwiftUI

/// On-demand Live Captions & Field Notes sheet (`1A/07 realtime = 1`).
/// Preview-only live stream: closing disconnects & relinks silently without interrupting the recorder's recording.
struct LiveListenView: View {
    let model: MobileModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var controller = LiveListenController()
    @State private var draftNote = ""
    @State private var hapticCount = 0
    /// 最近一段时间的音量，画声波用
    @State private var levels: [Double] = Flavor.launchedWithDemoArg ? LiveListenView.demoLevels : []
    /// 每条手记插在第几句转写后面；打开面板之前记的排在最前
    @State private var notePlaces: [UUID: Int] = [:]
    @ScaledMetric(relativeTo: .largeTitle) private var clockSize: CGFloat = 44
    @ScaledMetric(relativeTo: .title3) private var captionSize: CGFloat = 22
    @ScaledMetric(relativeTo: .title3) private var captionSpacing: CGFloat = 9

    private var device: DeviceController { model.device }
    private var library: LibraryStore { model.library }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            timeHeader
            feed
        }
        .safeAreaInset(edge: .bottom) { noteComposer }
        .background(BeanTheme.canvas.ignoresSafeArea())
        .tint(BeanTheme.accent)
        .sensoryFeedback(.impact(weight: .light), trigger: hapticCount)
        .task { await controller.start(device: device, library: library) }
        .task { await sampleLevels() }
        .onDisappear {
            Task { await controller.stop(device: device) }
        }
    }

    // MARK: 顶上

    private var topBar: some View {
        HStack {
            Button {
                Task {
                    await controller.stop(device: device)
                    dismiss()
                }
            } label: {
                Image(systemName: "xmark")
                    .font(BeanTheme.body.weight(.semibold))
                    .foregroundStyle(BeanTheme.ink)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .accessibilityLabel(Text("Close"))

            Spacer()

            if device.isRecording {
                Button {
                    hapticCount += 1
                    Task { await stopRecording() }
                } label: {
                    Label("Stop recording", systemImage: "stop.fill")
                        .labelStyle(.titleAndIcon)
                }
                .buttonStyle(.beanRecord(compact: true))
            }
        }
        .padding(.horizontal, BeanTheme.pageMargin)
        .padding(.top, 16)
    }

    private var timeHeader: some View {
        VStack(spacing: 4) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .lastTextBaseline, spacing: 12) {
                    elapsed
                    Spacer(minLength: 8)
                    previewNote
                }
                VStack(alignment: .leading, spacing: 2) {
                    elapsed
                    previewNote
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            SpeechWave(bars: bars, barHeight: 44, barWidth: 4, reserveMarkTrack: false,
                       accessibilitySummary: String(localized: "Sound level from the recorder"))
        }
        .padding(.horizontal, BeanTheme.pageMargin)
        .padding(.top, 10)
    }

    private var elapsed: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let seconds = max(0, ctx.date.timeIntervalSince(controller.startedAt ?? ctx.date))
            Text(verbatim: BeanFormat.playbackClock(seconds))
                .font(.system(size: clockSize, weight: .bold).monospacedDigit())
                .foregroundStyle(BeanTheme.ink)
                .lineLimit(1)
                .fixedSize()
        }
    }

    private var previewNote: some View {
        Text("Just a preview. The full recording is on the recorder.")
            .font(BeanTheme.footnote)
            .foregroundStyle(BeanTheme.inkTertiary)
    }

    // MARK: 声波

    private static let waveSlots = 52
    private static let waveAhead = 6
    nonisolated private static let demoLevels: [Double] = [
        0.2, 0.35, 0.6, 0.4, 0.75, 0.5, 0.3, 0.62, 0.8, 0.45, 0.2, 0.1, 0.55, 0.7, 0.9, 0.5, 0.36, 0.64, 0.4, 0.85,
        0.6, 0.3, 0.5, 0.7, 0.42, 0.2, 0.6, 0.95, 0.7, 0.5, 0.3, 0.66, 0.8, 0.45, 0.6, 0.9, 0.5, 0.72, 0.35, 0.6,
        0.8, 0.55, 0.9, 0.6, 1.0,
    ]

    private var bars: [SpeechWave.Bar] {
        let past = Array(levels.suffix(Self.waveSlots - Self.waveAhead))
        let firstLive = device.isRecording ? past.count - 5 : past.count
        var bars = past.enumerated().map { index, level in
            SpeechWave.Bar(level: max(level, 0.08), tone: index >= firstLive ? .signal : .ink)
        }
        bars += Array(repeating: SpeechWave.Bar(level: 0, tone: .quiet), count: Self.waveSlots - bars.count)
        return bars
    }

    private func sampleLevels() async {
        guard !Flavor.launchedWithDemoArg else { return }
        while !Task.isCancelled {
            if controller.status == .listening {
                // 演示流没有音量，随便摆一点
                levels.append(Flavor.isDemo ? Double.random(in: 0.2...0.9) : Double(controller.audioLevel))
                if levels.count > Self.waveSlots { levels.removeFirst(levels.count - Self.waveSlots) }
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    // MARK: 字幕

    private var feed: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    statusBlock
                    captions
                    Color.clear.frame(height: 1).id("bottom")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, BeanTheme.pageMargin)
                .padding(.top, 20)
            }
            .onChange(of: controller.livePartial) { _, _ in scrollToEnd(proxy) }
            .onChange(of: controller.transcriptLines.count) { _, _ in scrollToEnd(proxy) }
            .onChange(of: controller.savedNotes.count) { _, _ in scrollToEnd(proxy) }
        }
    }

    private func scrollToEnd(_ proxy: ScrollViewProxy) {
        if reduceMotion {
            proxy.scrollTo("bottom", anchor: .bottom)
        } else {
            withAnimation(.easeOut(duration: 0.2)) {
                proxy.scrollTo("bottom", anchor: .bottom)
            }
        }
    }

    @ViewBuilder private var statusBlock: some View {
        switch controller.status {
        case let .unavailable(message):
            BeanWarningCard(title: String(localized: "Live captions aren't available"), message: message,
                            symbol: "exclamationmark.triangle")
        case .loading:
            HStack(spacing: 10) {
                ProgressView()
                Text("Getting the speech model ready…")
                    .font(BeanTheme.note)
                    .foregroundStyle(BeanTheme.inkSecondary)
            }
        case .listening where controller.transcriptLines.isEmpty && controller.livePartial.isEmpty:
            Text("Listening for speech from the recorder…")
                .font(BeanTheme.body)
                .foregroundStyle(BeanTheme.inkTertiary)
        default:
            EmptyView()
        }
    }

    @ViewBuilder private var captions: some View {
        notes(at: 0)
        let lines = controller.transcriptLines
        ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
            caption(Text(verbatim: line))
                .foregroundStyle(index == lines.count - 1 ? BeanTheme.ink : BeanTheme.inkTertiary)
            notes(at: index + 1)
        }
        if !controller.livePartial.isEmpty {
            caption(Text(partialWithCaret))
                .fontWeight(.medium)
                .foregroundStyle(BeanTheme.ink)
        }
    }

    private func caption(_ text: Text) -> some View {
        text
            .font(.system(size: captionSize))
            .lineSpacing(captionSpacing)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var partialWithCaret: AttributedString {
        var text = AttributedString(controller.livePartial)
        var caret = AttributedString("\u{258E}")
        caret.foregroundColor = BeanTheme.signal
        text += caret
        return text
    }

    private func notes(at place: Int) -> some View {
        ForEach(shownNotes.filter { (notePlaces[$0.id] ?? demoPlace($0)) == place }) { note in
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "pencil")
                    .foregroundStyle(BeanTheme.inkSecondary)
                    .accessibilityHidden(true)
                Text(verbatim: note.text)
                    .foregroundStyle(BeanTheme.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(verbatim: BeanFormat.playbackClock(note.offsetSeconds))
                    .font(BeanTheme.footnote.monospacedDigit())
                    .foregroundStyle(BeanTheme.inkTertiary)
            }
            .font(BeanTheme.note)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(BeanTheme.well, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: 手记

    nonisolated private static let demoNoteID = UUID()

    /// 截图用：按启动参数打开时，第一句后面带一条示例手记（不写进录音库）
    private var shownNotes: [FieldNote] {
        guard Flavor.launchedWithDemoArg else { return controller.savedNotes }
        let sample = FieldNote(id: Self.demoNoteID, offsetSeconds: 828,
                               text: String(localized: "Check last week's first-sync success rate"))
        return [sample] + controller.savedNotes
    }

    private func demoPlace(_ note: FieldNote) -> Int {
        note.id == Self.demoNoteID ? 1 : 0
    }

    // MARK: 记一笔

    private var trimmedNote: String { draftNote.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var noteComposer: some View {
        HStack(spacing: 8) {
            TextField("Jot a note, it gets a timestamp", text: $draftNote)
                .font(BeanTheme.body)
                .foregroundStyle(BeanTheme.ink)
                .onSubmit { submitNote() }

            Button(action: submitNote) {
                Image(systemName: "arrow.up")
                    .font(BeanTheme.body.weight(.bold))
                    .foregroundStyle(trimmedNote.isEmpty ? BeanTheme.inkTertiary : BeanTheme.onAccent)
                    .frame(width: 44, height: 44)
                    .background(trimmedNote.isEmpty ? BeanTheme.well : BeanTheme.accent, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(trimmedNote.isEmpty)
            .accessibilityLabel(Text("Add note"))
        }
        .padding(.leading, 20)
        .padding(.trailing, 6)
        .frame(minHeight: 56)
        .glassEffect(.regular, in: .capsule)
        .padding(.horizontal, BeanTheme.pageMargin)
        .padding(.vertical, 8)
    }

    private func submitNote() {
        let text = trimmedNote
        guard !text.isEmpty else { return }
        hapticCount += 1
        controller.addNote(text: text, library: library)
        if let note = controller.savedNotes.last {
            notePlaces[note.id] = controller.transcriptLines.count
        }
        draftNote = ""
    }

    private func stopRecording() async {
        await device.stopRecording()
        // 没停下来（命令失败）就留在这页
        guard !device.isRecording else { return }
        await controller.stop(device: device)
        dismiss()
    }
}
