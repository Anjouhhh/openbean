// SPDX-License-Identifier: Apache-2.0

import OpenBeanKit
import OpenBeanLibrary
import OpenBeanVoice
import SwiftUI

// MARK: - 一段对话：标题和时间，摘要 / 全文两段，底部是播放器；点一句从那里播放
//
// 播放用自己的 PlayerModel（按帧定位），离开就停。本机音频按心力模式的保留期删掉以后只剩转写，播放器换成一句说明。

struct ConversationDetailView: View {
    private typealias Segment = RecordingDetail.Segment

    let library: LibraryStore
    let key: ConversationKey
    @State private var player = PlayerModel()
    @State private var loaded = false
    /// 演示数据的音频是占位文件，读不出来：只摆出「在播」的样子
    @State private var fake = false
    @State private var picked: RecordingDetail.Segment?
    @State private var editingSpeaker: Int?
    @State private var speakerDraft = ""
    @ScaledMetric(relativeTo: .subheadline) private var timeColumn: CGFloat = 54
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var recording: Recording? { library.recordings.first { $0.id == key.recording } }
    private var conversation: Conversation? {
        _ = library.conversations.revision
        return library.conversations.conversations(key.recording).first { $0.index == key.index }
    }
    private var hasLocalPlayer: Bool {
        guard let r = recording, conversation != nil else { return false }
        return hasAudio(r)
    }

    var body: some View {
        Group {
            if let r = recording, let c = conversation {
                content(r, c)
            } else {
                ContentUnavailableView("This conversation is no longer here", systemImage: "text.bubble")
            }
        }
        .suppressBottomAccessory(hasLocalPlayer)
    }

    private func content(_ r: Recording, _ c: Conversation) -> some View {
        let selected = picked ?? initialSegment(c)
        let title = ConversationRow.title(c, library: library, recording: r)
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    DetailHeader(title: title,
                                 facts: DetailHeader.facts(from: c.wallStart, to: c.wallEnd, approximate: c.wallApprox))
                    BeanSegmentedControl(
                        selection: Binding(get: { selected }, set: { picked = $0 }),
                        options: [Segment.summary, .transcript],
                        title: { $0 == .summary ? String(localized: "Summary") : String(localized: "Transcript") }
                    )
                    .padding(.top, 16)
                    if selected == .summary {
                        summary(c)
                    } else {
                        transcript(r, c)
                    }
                }
                .padding(.horizontal, BeanTheme.pageMargin)
                .padding(.top, 6)
                .padding(.bottom, 24)
            }
            .background(BeanTheme.canvas.ignoresSafeArea())
            .tint(BeanTheme.accent)
            .scrollEdgeEffectStyle(.soft, for: .all)
            .safeAreaInset(edge: .bottom) { playerBar(r, c, inTranscript: selected == .transcript) }
            .onChange(of: currentLine(r, c)) { _, i in
                guard let i, player.playing, selected == .transcript else { return }
                if reduceMotion {
                    proxy.scrollTo(i, anchor: .center)
                } else {
                    withAnimation { proxy.scrollTo(i, anchor: .center) }
                }
            }
        }
        .navigationTitle(Text(verbatim: title))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(removing: .title)
        .toolbar(.hidden, for: .tabBar)
        .onDisappear { player.stop() }
        .onAppear {
            // 演示数据截图：-heartPlay YES 摆出「正在播第二句」
            if Flavor.isDemo, UserDefaults.standard.bool(forKey: "heartPlay") {
                let lines = library.transcript(r.id), range = c.lines.clamped(to: 0..<lines.count)
                if range.count > 1 { play(from: lines[range.lowerBound + 1].start + 0.1, r) }
            }
        }
        .task(id: r.id) { await library.loadPeaks(r.id) }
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
                if let sp = editingSpeaker {
                    library.setSpeakerName(r.id, speaker: sp, name: speakerDraft)
                }
                editingSpeaker = nil
            }
        }
    }

    private func initialSegment(_ c: Conversation) -> RecordingDetail.Segment {
        if Flavor.isDemo, UserDefaults.standard.bool(forKey: "heartPlay") { return .transcript }
        if Flavor.isDemo, let s = UserDefaults.standard.string(forKey: "detailSegment")
            .flatMap(RecordingDetail.Segment.init(rawValue:)), s != .ai {
            return s
        }
        return (c.summary?.summary.isEmpty ?? true) ? .transcript : .summary
    }

    // MARK: 摘要

    private func summary(_ c: Conversation) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let s = c.summary {
                if !s.summary.isEmpty {
                    Text(verbatim: s.summary)
                        .beanJournalStyle(size: 18, lineSpacing: 8)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !s.decisions.isEmpty {
                    header("Decided", top: 22)
                    ForEach(Array(s.decisions.enumerated()), id: \.offset) { _, d in DetailBulletRow(text: d, strong: true) }
                }
                if !s.keyPoints.isEmpty {
                    header("Key points", top: 24)
                    ForEach(Array(s.keyPoints.enumerated()), id: \.offset) { i, p in
                        DetailBulletRow(text: p, note: saidBy(s, keyPoint: i))
                    }
                }
                if !s.todos.isEmpty {
                    // 「认出我的声音」标出了我的待办：我的在前，别人的另起一节（没有就不显示）
                    if library.speakers.showsMarks, !s.myTodos.isEmpty {
                        todos("My to-dos", s.myTodos)
                        if !s.otherTodos.isEmpty { todos("Other people's to-dos", s.otherTodos) }
                    } else {
                        todos("To-dos", s.todos)
                    }
                }
            } else {
                Text("No summary for this conversation yet.")
                    .font(BeanTheme.note)
                    .foregroundStyle(BeanTheme.inkSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 20)
    }

    /// 「认出我的声音」核过是谁说的：轻轻标一下
    private func saidBy(_ s: ConversationSummary, keyPoint i: Int) -> LocalizedStringKey? {
        guard library.speakers.showsMarks, let by = s.speaker(ofKeyPoint: i), by != .unknown else { return nil }
        return by == .me ? "said by you" : "said by others"
    }

    private func header(_ title: LocalizedStringKey, top: CGFloat) -> some View {
        BeanSectionHeader(title)
            .padding(.top, top)
            .padding(.bottom, 8)
    }

    private func todos(_ title: LocalizedStringKey, _ items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            header(title, top: 24)
            ForEach(Array(items.enumerated()), id: \.offset) { _, t in DetailBulletRow(text: t) }
        }
    }

    // MARK: 全文

    @ViewBuilder
    private func transcript(_ r: Recording, _ c: Conversation) -> some View {
        let lines = library.transcript(r.id)
        // 每句显示的文字（干净版或原文，跟着设置）；下标和 lines 一一对应
        let shown = library.readingLines(r.id)
        let range = c.lines.clamped(to: 0..<lines.count)
        let typed = Set(c.voiceTyping)
        if range.isEmpty {
            Text("No transcript for this conversation.")
                .font(BeanTheme.note)
                .foregroundStyle(BeanTheme.inkSecondary)
                .padding(.top, 20)
        } else {
            TranscriptStylePicker(settings: library.settings)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .padding(.top, 12)
            // 干净版里空了的句子（整句是语气词）不显示
            let visible = range.filter { $0 < shown.count && !shown[$0].isEmpty }
            let hasSpeakers = visible.contains { lines[$0].speaker != nil }
            let marked = MarkPlacement.byLine(c.marks, spans: lines.map { (start: $0.start, end: $0.end) })
            ForEach(visible, id: \.self) { i in
                line(i, r, lines: lines, shown: shown[i], typed: typed.contains(i), mark: marked[i]?.first,
                     showName: showsName(i, visible: visible, lines: lines), hasSpeakers: hasSpeakers)
            }
            if !typed.isEmpty {
                Text("Greyed lines were voice typing and are left out of summaries.")
                    .font(BeanTheme.footnote)
                    .foregroundStyle(BeanTheme.inkTertiary)
                    .padding(.top, 12)
            }
        }
    }

    private func showsName(_ i: Int, visible: [Int], lines: [TranscriptSegment]) -> Bool {
        guard let speaker = lines[i].speaker else { return false }
        let previous = visible.last { $0 < i }.flatMap { lines[$0].speaker }
        return speaker != previous
    }

    private func line(_ i: Int, _ r: Recording, lines: [TranscriptSegment], shown: String, typed: Bool,
                      mark: Double?, showName: Bool, hasSpeakers: Bool) -> some View {
        let segment = lines[i]
        let playing = isPlaying(segment)
        var text = AttributedString(shown)
        if playing { text.backgroundColor = BeanTheme.accentSoft }
        if library.speakers.showsMarks, !hasSpeakers, segment.isWearer == true { text = WearerMark.prefix + text }
        var onMark: (() -> Void)?
        if let mark, hasAudio(r) {
            onMark = {
                play(from: MarkPlacement.playbackStart(for: mark, spans: lines.map { (start: $0.start, end: $0.end) }), r)
            }
        }
        return BeanTimeRow(
            time: BeanFormat.clockTime(r.start.addingTimeInterval(segment.start)),
            timeColor: playing ? BeanTheme.accent : BeanTheme.inkTertiary,
            timeWeight: playing ? .semibold : .medium,
            marked: mark != nil,
            columnWidth: timeColumn,
            onMark: onMark
        ) {
            VStack(alignment: .leading, spacing: 2) {
                if showName, let speaker = segment.speaker {
                    SpeakerNameButton(recordingID: r.id, speaker: speaker, library: library) {
                        speakerDraft = library.speakerNames(r.id)[speaker] ?? ""
                        editingSpeaker = speaker
                    }
                }
                Button { play(from: segment.start, r) } label: {
                    Text(text)
                        .font(BeanTheme.body)
                        .lineSpacing(6)
                        .foregroundStyle(typed ? BeanTheme.inkTertiary : BeanTheme.ink)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(hasAudio(r) ? Text("Plays from here") : Text(verbatim: ""))
            }
        }
        .padding(.vertical, 10)
        .id(i)
    }

    // MARK: 播放

    private func hasAudio(_ r: Recording) -> Bool {
        if Flavor.isDemo { return true }
        return !r.audioRemoved && FileManager.default.fileExists(atPath: library.audioURL(r.id).path)
    }

    private func load(_ r: Recording) {
        guard !loaded else { return }
        loaded = true
        if FileManager.default.fileExists(atPath: library.audioURL(r.id).path) {
            player.load(library.audioURL(r.id))
        }
        if Flavor.isDemo, player.duration == 0 {
            player.demoDuration(r.duration)
            fake = true
        }
    }

    private func play(from t: Double, _ r: Recording) {
        guard hasAudio(r) else { return }
        load(r)
        if fake {
            player.demoPlaying(at: t)
        } else {
            player.play(from: t)
        }
    }

    private func seek(to t: Double, _ r: Recording) {
        guard hasAudio(r) else { return }
        load(r)
        if !fake {
            player.seek(t)
        } else if player.playing {
            player.demoPlaying(at: t)
        } else {
            player.time = t
        }
    }

    private func toggle(_ r: Recording, _ c: Conversation) {
        if player.playing { player.pause() }
        else if player.time >= c.start && player.time < c.end { play(from: player.time, r) }
        else { play(from: c.start, r) }
    }

    private func isPlaying(_ line: TranscriptSegment) -> Bool {
        player.playing && player.time >= line.start && player.time < max(line.end, line.start + 0.5)
    }

    private func currentLine(_ r: Recording, _ c: Conversation) -> Int? {
        guard player.playing else { return nil }
        let lines = library.transcript(r.id)
        return c.lines.clamped(to: 0..<lines.count).first { lines[$0].start <= player.time && player.time < lines[$0].end }
    }

    /// 整条录音的波形里这一段对话的部分
    private func peaks(_ r: Recording, _ c: Conversation) -> [Float] {
        guard let all = library.peaks(r.id), !all.isEmpty, r.duration > 0 else { return [] }
        let from = min(max(Int(c.start / r.duration * Double(all.count)), 0), all.count - 1)
        let to = min(max(Int(c.end / r.duration * Double(all.count)), from + 1), all.count)
        return Array(all[from..<to])
    }

    @ViewBuilder
    private func playerBar(_ r: Recording, _ c: Conversation, inTranscript: Bool) -> some View {
        if hasAudio(r) {
            PlayerCard(
                controls: PlayerControls(
                    time: min(max(player.time - c.start, 0), c.duration),
                    duration: c.duration,
                    playing: player.playing,
                    rate: player.rate,
                    toggle: { toggle(r, c) },
                    seek: { seek(to: c.start + $0, r) },
                    skip: { seek(to: min(max((player.time < c.start ? c.start : player.time) + $0, c.start), c.end), r) },
                    setRate: { player.rate = $0 }
                ),
                peaks: peaks(r, c),
                marks: c.marks.map { $0 - c.start },
                expanded: inTranscript || player.playing
            )
        } else {
            DetailNotice(
                systemImage: "waveform.slash",
                text: r.audioRemoved
                    ? String(localized: "The audio was removed from this iPhone as set in all-day journal. The transcript is kept.")
                    : String(localized: "The audio isn't on this iPhone.")
            )
            .padding(.horizontal, BeanTheme.pageMargin)
            .padding(.bottom, 6)
        }
    }
}
