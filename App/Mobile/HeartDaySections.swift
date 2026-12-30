// SPDX-License-Identifier: Apache-2.0

import OpenBeanKit
import OpenBeanLibrary
import OpenBeanVoice
import SwiftUI
import UIKit

// MARK: - What One Day Holds

enum DayEntryID: Hashable {
    case conversation(ConversationKey)
    /// A recording on this iPhone with no conversations: not transcribed yet, or silent but marked.
    case recording(UInt32)
    case onRecorder
}

/// One row of the day's timeline.
struct DayEntry: Identifiable {
    enum Kind {
        case conversation(DayItem)
        case recording(Recording)
        case onRecorder([Recording])
    }

    let id: DayEntryID
    let kind: Kind
    let start: Date
    /// Wall-clock time the row covers, used to find the row nearest to a point on the wave.
    let spans: [DateInterval]

    @MainActor
    func title(_ library: LibraryStore) -> String {
        switch kind {
        case let .conversation(item):
            return ConversationRow.title(item.conversation, library: library, recording: item.recording)
        case let .recording(r):
            return r.transcribed ? r.displayTitle : String(localized: "Not transcribed yet")
        case let .onRecorder(rs):
            return String(localized: "\(rs.count) still on the recorder")
        }
    }

    var seconds: Double {
        spans.reduce(0) { $0 + $1.duration }
    }

    func distance(to date: Date) -> TimeInterval {
        spans.map { max($0.start.timeIntervalSince(date), date.timeIntervalSince($0.end), 0) }.min() ?? .infinity
    }
}

/// A double-tap mark, shown under the conversation it belongs to.
struct DayMark: Identifiable {
    let id: String
    let recording: Recording
    let offset: Double
    let quote: String?
}

struct DayContent {
    var entries: [DayEntry] = []
    var conversations: [DayItem] = []
    var untranscribed: [Recording] = []
    var onRecorder: [Recording] = []
    var marks: [DayEntryID: [DayMark]] = [:]

    /// Recordings and conversations that are on this iPhone.
    var recorded: [DayEntry] { entries.filter { $0.id != .onRecorder } }
    var markCount: Int { marks.values.reduce(0) { $0 + $1.count } }

    @MainActor
    static func load(library: LibraryStore, device: DeviceController, day: Date) -> DayContent {
        let boundary = library.dayBoundary
        let onDay = library.recordings.filter { !$0.isDictation && boundary.day(of: $0.start) == day }
        let liveID = device.isRecording ? device.activeRecordingFileId : nil

        var content = DayContent()
        content.conversations = HeartDayView.conversations(library, day: day)
        content.untranscribed = onDay.filter { $0.downloaded && !$0.transcribed }
        content.onRecorder = onDay
            .filter { $0.onDevice && !$0.downloaded && $0.durationMs > 0 && $0.id != liveID }
            .sorted { $0.start < $1.start }

        var entries: [DayEntry] = content.conversations.map { item in
            let c = item.conversation
            return DayEntry(id: .conversation(item.key), kind: .conversation(item), start: c.wallStart,
                            spans: [DateInterval(start: c.wallStart, duration: c.duration)])
        }
        let loose = onDay.filter { r in
            r.downloaded && (!r.transcribed
                             || (library.conversations.conversations(r.id).isEmpty && !library.marks(r.id).isEmpty))
        }
        entries += loose.map { r in
            DayEntry(id: .recording(r.id), kind: .recording(r), start: r.start,
                     spans: [DateInterval(start: r.start, duration: max(r.duration, 0))])
        }
        if let first = content.onRecorder.first {
            let spans = content.onRecorder.map { DateInterval(start: $0.start, duration: max($0.duration, 0)) }
            entries.append(DayEntry(id: .onRecorder, kind: .onRecorder(content.onRecorder), start: first.start, spans: spans))
        }
        content.entries = entries.sorted { $0.start < $1.start }
        content.marks = dayMarks(library, content: content, loose: loose)
        return content
    }

    @MainActor
    private static func dayMarks(_ library: LibraryStore, content: DayContent, loose: [Recording]) -> [DayEntryID: [DayMark]] {
        let visible = Set(content.entries.map(\.id))
        var seen = Set<UInt32>()
        var out: [DayEntryID: [DayMark]] = [:]
        for r in content.conversations.map(\.recording) + loose where seen.insert(r.id).inserted {
            let offsets = library.marks(r.id)
            guard !offsets.isEmpty else { continue }
            let segments = library.transcript(r.id)
            let spans = segments.map { (start: $0.start, end: $0.end) }
            let shown = library.readingLines(r.id)
            let parts = library.conversations.conversations(r.id)
            for (n, offset) in offsets.enumerated() {
                let line = MarkPlacement.line(for: offset, spans: spans)
                let owner = parts.first { c in line.map { c.lines.contains($0) } ?? false }
                    ?? parts.last { $0.start <= offset }
                    ?? parts.first
                let id: DayEntryID
                if let owner {
                    id = .conversation(ConversationKey(recording: r.id, index: owner.index))
                } else {
                    id = .recording(r.id)
                }
                // A long recording can cross into another day; its marks show there.
                guard visible.contains(id) else { continue }
                var quote: String?
                if let line {
                    if line < shown.count, !shown[line].isEmpty {
                        quote = shown[line]
                    } else if line < segments.count {
                        quote = segments[line].text
                    }
                }
                out[id, default: []].append(DayMark(id: "\(r.id)-\(n)", recording: r, offset: offset, quote: quote))
            }
        }
        return out
    }

    /// The day's recordings as the pure wave and glyph arithmetic wants them.
    @MainActor
    static func speechInputs(library: LibraryStore, device: DeviceController, day: Date) -> [DaySpeech.RecordingInput] {
        let interval = library.dayBoundary.interval(of: day)
        let earliest = interval.start.addingTimeInterval(-86_400)
        let liveStart = device.isReady && device.isRecording ? device.recordingStartedAt : nil
        var out: [DaySpeech.RecordingInput] = []
        for r in library.recordings where !r.isDictation && r.start < interval.end && r.start >= earliest {
            if liveStart != nil, r.id == device.activeRecordingFileId { continue }
            let state: DaySpeech.RecordingState
            var spans: [DaySpeech.Span] = []
            if r.transcribed {
                state = .transcribed
                spans = library.transcript(r.id).map { DaySpeech.Span(start: $0.start, end: $0.end) }
            } else if r.downloaded {
                state = .untranscribed
            } else if r.onDevice {
                state = .onRecorder
            } else {
                continue
            }
            out.append(DaySpeech.RecordingInput(start: r.start, duration: r.duration, speechSpans: spans,
                                                marks: r.downloaded ? library.marks(r.id) : [], state: state))
        }
        if let liveStart {
            out.append(DaySpeech.RecordingInput(start: liveStart, duration: 0, state: .recording))
        }
        return out
    }
}

// MARK: - Sync Run (Sync → Transcribe → Split → Diary)

struct HeartSyncSection: View {
    let model: MobileModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var progress: SyncProgress { model.library.progress }
    private var library: LibraryStore { model.library }

    var body: some View {
        if let run = progress.run, !progress.dismissed {
            VStack(alignment: .leading, spacing: 12) {
                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.85)) { progress.expanded.toggle() }
                } label: {
                    collapsed(run)
                }
                .buttonStyle(.plain)

                if progress.expanded {
                    BeanHairline()
                    VStack(spacing: 12) {
                        ForEach(MobileSyncSteps.rows(run), id: \.step) { row in
                            StepRow(row: row, detail: detail(row, run))
                        }
                        if run.progress(.diary).note == .llmUnreachable {
                            Label("Apple Intelligence isn't available right now, so the diary was skipped.",
                                  systemImage: "exclamationmark.triangle")
                                .font(BeanTheme.footnote)
                                .foregroundStyle(BeanTheme.ink)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(.bottom, 8)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .background(BeanTheme.well, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    private func collapsed(_ run: SyncRun) -> some View {
        let failed = run.steps.contains { $0.state == .failed }
        return HStack(spacing: 10) {
            if run.isFinished {
                Image(systemName: failed ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(BeanTheme.ink)
                finishedSummary(run)
            } else {
                ProgressView().controlSize(.small)
                if let cur = MobileSyncSteps.current(run) {
                    lines(Self.title(cur.step), Self.status(cur))
                }
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.down")
                .font(BeanTheme.footnote.weight(.semibold))
                .foregroundStyle(BeanTheme.inkTertiary)
                .rotationEffect(.degrees(progress.expanded ? 180 : 0))
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    /// The shared one-line summary, set as a heading and a list instead of dotted facts.
    private func finishedSummary(_ run: SyncRun) -> some View {
        let parts = SyncRunText.collapsed(run).components(separatedBy: " · ")
        let rest = Array(parts.dropFirst())
        return lines(parts.first ?? "", rest.formatted(.list(type: .and, width: .narrow)))
    }

    private func lines(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: title)
                .font(BeanTheme.note.weight(.semibold).monospacedDigit())
                .foregroundStyle(BeanTheme.ink)
            if !detail.isEmpty {
                Text(verbatim: detail)
                    .font(BeanTheme.footnote.monospacedDigit())
                    .foregroundStyle(BeanTheme.inkSecondary)
            }
        }
        .multilineTextAlignment(.leading)
    }

    private func detail(_ row: MobileSyncRow, _ run: SyncRun) -> String? {
        switch row.step {
        case .sync:
            if case let .downloading(_, done, total, f, kbps) = library.sync {
                var parts = [String(localized: "Downloading \(done + 1) of \(total)"),
                             String(format: "%d%%", Int(f * 100)),
                             String(format: "%.1f KB/s", kbps)]
                if let left = library.syncSecondsLeft {
                    parts.append(String(localized: "about \(BeanFormat.duration(left)) left"))
                }
                return parts.formatted(.list(type: .and, width: .narrow))
            }
            if run.progress(.cleanUp).note == .deviceBusy { return SyncRunText.status(run.progress(.cleanUp)) }
            return SyncRunText.cleanUpSummary(run)
        case .transcribe:
            if let p = library.transcribing.values.first { return String(localized: "Transcribing \(Int(p * 100))%") }
            if row.progress.state == .running, !library.syncRunning {
                return String(localized: "Runs in the background when iOS allows it, or when you open OpenBean.")
            }
            return nil
        case .segment:
            return row.progress.state == .done ? String(localized: "Split by pauses, on this iPhone") : nil
        case .diary:
            return nil
        }
    }

    static func status(_ row: MobileSyncRow) -> String {
        if row.step == .segment, row.progress.state == .done { return String(localized: "\(row.progress.done) split") }
        return SyncRunText.status(row.progress)
    }

    static func title(_ s: MobileSyncStep) -> String {
        switch s {
        case .sync: return String(localized: "Sync")
        case .transcribe: return String(localized: "Transcribe")
        case .segment: return String(localized: "Split into conversations")
        case .diary: return String(localized: "Write diary")
        }
    }
}

private struct StepRow: View {
    let row: MobileSyncRow
    let detail: String?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            icon.frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: HeartSyncSection.title(row.step))
                        .font(BeanTheme.note.weight(.medium))
                        .foregroundStyle(BeanTheme.ink)
                    Spacer()
                    Text(verbatim: HeartSyncSection.status(row))
                        .font(BeanTheme.footnote.monospacedDigit())
                        .foregroundStyle(row.progress.state == .failed ? BeanTheme.ink : BeanTheme.inkSecondary)
                        .multilineTextAlignment(.trailing)
                }
                if let detail {
                    Text(verbatim: detail)
                        .font(BeanTheme.footnote.monospacedDigit())
                        .foregroundStyle(BeanTheme.inkSecondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var icon: some View {
        switch row.progress.state {
        case .waiting: Image(systemName: "circle.dashed").foregroundStyle(BeanTheme.inkTertiary)
        case .running:
            if row.progress.note == .deviceBusy { Image(systemName: "pause.circle").foregroundStyle(BeanTheme.inkSecondary) }
            else { ProgressView().controlSize(.small) }
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(BeanTheme.ink)
        case .skipped:
            Image(systemName: "minus.circle")
                .foregroundStyle(row.progress.note == .llmUnreachable ? BeanTheme.ink : BeanTheme.inkTertiary)
        case .failed: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(BeanTheme.ink)
        }
    }
}

// MARK: - Waiting For Transcription

struct DayTranscribeCard: View {
    let library: LibraryStore
    let waiting: [Recording]
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let progress = library.transcribing.values.first
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
        VStack(alignment: .leading, spacing: 10) {
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    if !waiting.isEmpty {
                        Text("\(waiting.count) recordings waiting to transcribe")
                            .font(BeanTheme.note.weight(.semibold))
                            .foregroundStyle(BeanTheme.ink)
                    }
                    if let progress {
                        Text("Transcribing \(Int(progress * 100))%")
                            .font(BeanTheme.footnote.monospacedDigit())
                            .foregroundStyle(BeanTheme.inkSecondary)
                    } else {
                        Text("Tap to turn speech into searchable notes and today's journal.")
                            .font(BeanTheme.footnote)
                            .foregroundStyle(BeanTheme.inkSecondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if progress == nil, !waiting.isEmpty {
                    Button("Transcribe") { transcribe() }
                        .buttonStyle(.beanPrimary(compact: true))
                }
            }
            if let progress {
                ProgressView(value: min(max(progress, 0), 1))
                    .tint(BeanTheme.accent)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(BeanTheme.well, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func transcribe() {
        let ordered = waiting.sorted { $0.start < $1.start }
        Task { for r in ordered { await library.transcribe(r.id) } }
    }
}

// MARK: - Journal and To-dos

struct DiarySections: View {
    let model: MobileModel
    let day: Date
    let file: DayFile?
    let conversations: [DayItem]
    @Binding var todos: DayTodoState
    @State private var todoHaptic = 0
    @State private var showingAISetup = false
    @State private var copiedDayForAI = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var diaryService: DiaryService { model.library.notes.diary }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            journal
            todoSections(todoItems)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .sensoryFeedback(.selection, trigger: todoHaptic)
        .sheet(isPresented: $showingAISetup) {
            MobileQuickAISetupSheet(
                settings: model.settings,
                onConfigured: { diaryService.requestDay(day) },
                onCopyForAI: { copyDayMarkdownForAI() }
            )
        }
    }

    // MARK: Journal

    @ViewBuilder private var journal: some View {
        let writing = diaryService.working.contains(diaryService.key(day))
        if let d = file?.diary {
            if let overview = d.overview, !overview.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(overview)
                        .beanJournalStyle()
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    if writing { busy("Updating the journal…") }
                }
                .padding(.top, 30)
            }
        } else if model.settings.mode.writesDiary {
            if writing {
                busy("Writing the diary for this day…")
                    .padding(.top, 26)
            } else if file?.status == .brief {
                Text("Too little was said on this day for a full journal; your captured moments are listed below.")
                    .font(BeanTheme.note)
                    .foregroundStyle(BeanTheme.inkSecondary)
                    .padding(.top, 26)
            } else if let p = diaryService.problem(day) {
                problem(p)
                    .padding(.top, 26)
            } else if !conversations.isEmpty {
                unwritten
                    .padding(.top, 26)
            }
        }
    }

    private func busy(_ text: LocalizedStringKey) -> some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text(text)
                .font(BeanTheme.note)
                .foregroundStyle(BeanTheme.inkSecondary)
        }
    }

    private func problem(_ p: DiaryService.DayProblem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(Self.problemText(p), systemImage: "exclamationmark.triangle")
                .font(BeanTheme.note)
                .foregroundStyle(BeanTheme.ink)
            Button(p.kind == .unreachable ? "Write the diary for this day" : "Try again now") { write() }
                .buttonStyle(.beanPrimary(compact: true))
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BeanTheme.well, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var unwritten: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("No diary written yet for this day.")
                .font(BeanTheme.note)
                .foregroundStyle(BeanTheme.inkSecondary)
            if copiedDayForAI {
                Label("Copied for AI", systemImage: "checkmark")
                    .font(BeanTheme.footnote)
                    .foregroundStyle(BeanTheme.inkSecondary)
            }
            Button("Write diary") { write() }
                .buttonStyle(.beanQuiet(compact: true))
        }
    }

    private func write() {
        if model.library.notes.backend == nil {
            showingAISetup = true
        } else {
            diaryService.requestDay(day)
        }
    }

    private func copyDayMarkdownForAI() {
        var sections: [String] = ["# \(day.formatted(date: .complete, time: .omitted))"]
        var seen = Set<UInt32>()
        for item in conversations where seen.insert(item.recording.id).inserted {
            sections.append(model.library.markdown(item.recording.id))
        }
        UIPasteboard.general.string = sections.joined(separator: "\n\n---\n\n")
        copiedDayForAI = true
    }

    static func problemText(_ p: DiaryService.DayProblem) -> String {
        let why = p.reason == "truncated" ? String(localized: "the model's reply was cut off")
            : p.reason == "refused" ? String(localized: "the model declined to summarise this text")
            : String(localized: "the model's reply couldn't be used")
        switch p.kind {
        case .unreachable:
            return String(localized: "The diary wasn't written: Apple Intelligence isn't available on this iPhone right now.")
        case let .retrying(at):
            return String(localized: "The diary wasn't written: \(why). Trying again automatically after \(at.formatted(date: .omitted, time: .shortened)).")
        case .gaveUp:
            return String(localized: "The diary wasn't written: \(why), \(p.failures) times. OpenBean won't try again on its own until this day's recordings change.")
        }
    }

    // MARK: To-dos

    private var todoItems: [DiaryItem] {
        if let d = file?.diary { return d.todos }
        return model.settings.mode.writesDiary ? Self.segmentTodos(conversations) : []
    }

    @ViewBuilder private func todoSections(_ items: [DiaryItem]) -> some View {
        let mine = model.library.speakers.showsMarks ? items.filter { $0.mine == true } : []
        if mine.isEmpty {
            todoSection(items, title: "To-dos", all: items)
        } else {
            todoSection(mine, title: "My to-dos", all: items)
            todoSection(items.filter { $0.mine != true }, title: "Other people's to-dos", all: items)
        }
    }

    @ViewBuilder private func todoSection(_ items: [DiaryItem], title: LocalizedStringKey, all: [DiaryItem]) -> some View {
        if !items.isEmpty {
            let current = all.map(\.text)
            let left = items.filter { !todos.isDone($0.text) }.count
            let note = left == 0 ? String(localized: "All done") : String(localized: "\(left) left")
            VStack(alignment: .leading, spacing: 0) {
                BeanSectionHeader(title, trailing: note)
                    .padding(.bottom, 8)
                ForEach(Array(items.enumerated()), id: \.offset) { n, item in
                    if n > 0 { BeanHairline(leading: 36) }
                    todoRow(item, current: current)
                }
            }
            .padding(.top, 26)
        }
    }

    private func todoRow(_ item: DiaryItem, current: [String]) -> some View {
        let done = todos.isDone(item.text)
        return Button {
            todoHaptic += 1
            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.78)) {
                todos = todos.setting(item.text, done: !done, current: current)
            }
            TodoFile.write(todos, diaryService.key(day))
        } label: {
            HStack(alignment: .top, spacing: 14) {
                checkbox(done)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.text)
                        .font(BeanTheme.body)
                        .strikethrough(done)
                        .foregroundStyle(done ? BeanTheme.inkTertiary : BeanTheme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    if let source = source(of: item) {
                        Text(verbatim: source)
                            .font(BeanTheme.footnote)
                            .foregroundStyle(BeanTheme.inkTertiary)
                    }
                }
                Spacer(minLength: 0)
            }
            .multilineTextAlignment(.leading)
            .padding(.vertical, 11)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(done ? [.isSelected] : [])
    }

    private func checkbox(_ done: Bool) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(done ? BeanTheme.accent : Color.clear)
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(done ? BeanTheme.accent : BeanTheme.inkTertiary, lineWidth: 1.6)
            if done {
                Image(systemName: "checkmark")
                    .font(.system(size: 12, weight: .heavy))
                    .foregroundStyle(BeanTheme.onAccent)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .frame(width: 22, height: 22)
        .accessibilityHidden(true)
    }

    /// Who the to-do belongs to and which conversation it came from.
    private func source(of item: DiaryItem) -> String? {
        var owner = item.owner.flatMap { $0.isEmpty ? nil : $0 }
        if owner == nil, item.mine == true { owner = String(localized: "Me") }
        let keys = item.refs.map { ConversationKey(recording: $0.recording, index: $0.index) }
        guard let found = conversations.first(where: { keys.contains($0.key) }) else { return owner }
        let time = BeanFormat.clockTime(found.conversation.wallStart, calendar: model.library.dayBoundary.calendar)
        let title = ConversationRow.title(found.conversation, library: model.library, recording: found.recording)
        if let owner { return String(localized: "\(owner), from \(time) \(title)") }
        return String(localized: "From \(time) \(title)")
    }

    static func segmentTodos(_ items: [DayItem]) -> [DiaryItem] {
        var seen = Set<String>()
        return items.flatMap { item in
            let s = item.conversation.summary
            return (s?.todos ?? []).enumerated().filter { seen.insert($0.element).inserted }.map {
                DiaryItem(text: $0.element, refs: [ConversationRef(recording: item.key.recording, index: item.key.index)],
                          mine: s?.isMine($0.offset))
            }
        }
    }
}

// MARK: - Through the Day

/// One timeline: every conversation with its decisions, key points and marks under it.
struct DayTimeline: View {
    let library: LibraryStore
    let content: DayContent
    let diary: Diary?
    let zoomNamespace: Namespace.ID
    /// Row the wave has just scrolled to.
    let flashed: DayEntryID?
    /// Whether recordings on the recorder arrive without being asked.
    let autoSyncs: Bool

    @ScaledMetric(relativeTo: .subheadline) private var timeColumn: CGFloat = 54
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private struct Placed {
        var under: [ConversationKey: [DiaryItem]] = [:]
        var rest: [DiaryItem] = []
    }

    private var lineInset: CGFloat { dynamicTypeSize.isAccessibilitySize ? 0 : timeColumn }

    var body: some View {
        let decisions = place(diary?.decisions ?? [])
        let points = place(diary?.highlights ?? [])
        VStack(alignment: .leading, spacing: 0) {
            BeanSectionHeader("Through the day")
                .padding(.bottom, 8)

            ForEach(Array(content.entries.enumerated()), id: \.element.id) { n, entry in
                if n > 0 { BeanHairline(leading: lineInset) }
                row(entry, decisions: decisions, points: points)
                    .id(entry.id)
            }

            // Conclusions whose recording is no longer on this iPhone
            if !decisions.rest.isEmpty || !points.rest.isEmpty {
                if !content.entries.isEmpty { BeanHairline(leading: lineInset) }
                BeanTimeRow(time: "", columnWidth: timeColumn) {
                    VStack(alignment: .leading, spacing: 0) {
                        notes("Decision", decisions.rest)
                        notes("Key point", points.rest)
                    }
                }
                .padding(.vertical, 10)
            }
        }
    }

    private func place(_ items: [DiaryItem]) -> Placed {
        let shown = Set(content.conversations.map(\.key))
        var out = Placed()
        for item in items {
            let keys = item.refs.map { ConversationKey(recording: $0.recording, index: $0.index) }
            if let key = keys.first(where: { shown.contains($0) }) {
                out.under[key, default: []].append(item)
            } else {
                out.rest.append(item)
            }
        }
        return out
    }

    private func row(_ entry: DayEntry, decisions: Placed, points: Placed) -> some View {
        let marks = content.marks[entry.id] ?? []
        return BeanTimeRow(time: time(entry), columnWidth: timeColumn) {
            VStack(alignment: .leading, spacing: 0) {
                switch entry.kind {
                case let .conversation(item):
                    conversation(item, decisions: decisions.under[item.key] ?? [], points: points.under[item.key] ?? [])
                case let .recording(r):
                    recording(r, title: entry.title(library))
                case let .onRecorder(rs):
                    onRecorder(rs, title: entry.title(library))
                }
                ForEach(marks) { markRow($0) }
            }
        }
        .padding(.top, 16)
        .padding(.bottom, marks.isEmpty ? 18 : 8)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(BeanTheme.accentSoft)
                .padding(.horizontal, -10)
                .padding(.vertical, 4)
                .opacity(flashed == entry.id ? 1 : 0)
        }
    }

    private func time(_ entry: DayEntry) -> String {
        let clock = BeanFormat.clockTime(entry.start, calendar: library.dayBoundary.calendar)
        if case let .conversation(item) = entry.kind, item.conversation.wallApprox { return "~" + clock }
        return clock
    }

    private func conversation(_ item: DayItem, decisions: [DiaryItem], points: [DiaryItem]) -> some View {
        NavigationLink(value: item.key) {
            VStack(alignment: .leading, spacing: 0) {
                ConversationRow(library: library, recording: item.recording, conversation: item.conversation)
                notes("Decision", decisions)
                notes("Key point", points)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .matchedTransitionSource(id: item.key, in: zoomNamespace)
        }
        .buttonStyle(.plain)
    }

    private func recording(_ r: Recording, title: String) -> some View {
        Button {
            openRecording(r.id)
        } label: {
            DayRowTitle(title: title, duration: BeanFormat.duration(r.duration), color: BeanTheme.inkSecondary)
                .frame(minHeight: 44, alignment: .top)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func onRecorder(_ rs: [Recording], title: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: title)
                .font(BeanTheme.rowTitle)
                .foregroundStyle(BeanTheme.inkSecondary)
            Text(verbatim: onRecorderDetail(rs))
                .font(BeanTheme.note)
                .foregroundStyle(BeanTheme.inkSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func onRecorderDetail(_ rs: [Recording]) -> String {
        let what: String
        if rs.count > 3 {
            let total = BeanFormat.duration(rs.reduce(0) { $0 + $1.duration })
            what = String(localized: "\(total) in all")
        } else {
            let calendar = library.dayBoundary.calendar
            what = rs.map { r -> String in
                let length = BeanFormat.duration(r.duration)
                let time = BeanFormat.clockTime(r.start, calendar: calendar)
                return String(localized: "\(length) at \(time)")
            }
            .formatted(.list(type: .and))
        }
        return autoSyncs
            ? String(localized: "\(what). They sync once the recorder is in its case.")
            : String(localized: "\(what), not synced yet.")
    }

    @ViewBuilder private func notes(_ label: LocalizedStringKey, _ items: [DiaryItem]) -> some View {
        ForEach(Array(items.enumerated()), id: \.offset) { _, item in
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(label)
                    .font(BeanTheme.footnote.weight(.semibold))
                    .foregroundStyle(BeanTheme.inkSecondary)
                    .fixedSize()
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.text)
                        .font(BeanTheme.note.weight(.medium))
                        .foregroundStyle(BeanTheme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    if library.speakers.showsMarks, let mine = item.mine {
                        Text(mine ? "said by you" : "said by others")
                            .font(BeanTheme.footnote)
                            .foregroundStyle(BeanTheme.inkTertiary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .multilineTextAlignment(.leading)
            .padding(.top, 8)
        }
    }

    private func markRow(_ mark: DayMark) -> some View {
        let quote = mark.quote ?? String(localized: "Double-tap mark")
        return Button {
            play(mark)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "flag.fill")
                    .font(BeanTheme.note)
                    .foregroundStyle(BeanTheme.mark)
                    .frame(width: 26, alignment: .leading)
                Text(verbatim: quote)
                    .font(BeanTheme.note)
                    .foregroundStyle(BeanTheme.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "play.fill")
                    .font(BeanTheme.footnote)
                    .foregroundStyle(BeanTheme.inkTertiary)
            }
            .multilineTextAlignment(.leading)
            .padding(.vertical, 8)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Double-tap mark")
        .accessibilityValue(quote)
        .accessibilityHint("Plays from here")
    }

    private func play(_ mark: DayMark) {
        guard Playback.hasAudio(mark.recording) else {
            openRecording(mark.recording.id)
            return
        }
        let spans = library.transcript(mark.recording.id).map { (start: $0.start, end: $0.end) }
        let start = MarkPlacement.playbackStart(for: mark.offset, spans: spans)
        Playback.shared.open(mark.recording, library: library)
        Playback.shared.play(from: start)
    }

    private func openRecording(_ id: UInt32) {
        MobileRouter.shared.openRecordingId = id
        MobileRouter.shared.tab = .recordings
    }
}

/// Row title with its length on the right; stacked at accessibility text sizes.
struct DayRowTitle: View {
    let title: String
    let duration: String
    var color: Color = BeanTheme.ink
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        layout {
            Text(verbatim: title)
                .font(BeanTheme.rowTitle)
                .foregroundStyle(color)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: duration)
                .font(BeanTheme.footnote.monospacedDigit())
                .foregroundStyle(BeanTheme.inkTertiary)
                .fixedSize()
        }
    }
}

// MARK: - People Mentioned

struct DayPeople: View {
    let people: [DiaryName]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            BeanSectionHeader("People mentioned")
            FlowLayout(spacing: 8) {
                ForEach(Array(people.enumerated()), id: \.offset) { _, person in
                    BeanFilterChip(verbatim: person.name)
                }
            }
        }
    }
}

// MARK: - Day Todo State Persistence

enum TodoFile {
    static func url(_ key: String) -> URL {
        DayFile.folder(library: AppPaths.library, date: key).appendingPathComponent(DayTodoState.fileName)
    }

    static func read(_ key: String) -> DayTodoState {
        guard let d = try? Data(contentsOf: url(key)), let s = try? JSONDecoder().decode(DayTodoState.self, from: d) else { return DayTodoState() }
        return s
    }

    static func write(_ s: DayTodoState, _ key: String) {
        let u = url(key)
        do {
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(s).write(to: u, options: .atomic)
        } catch {
            Log.write("存待办勾选失败 \(key)：\(error)")
        }
    }
}
