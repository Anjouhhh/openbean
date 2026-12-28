// SPDX-License-Identifier: Apache-2.0

import OpenBeanKit
import OpenBeanLibrary
import SwiftUI

// MARK: - 一天的内容（只读：现有的录音、缓存里的摘要和待办勾选状态、语音输入记录）

enum TodayBlock: Identifiable {
    case recording(Recording)
    case conversation(Recording, Conversation)

    var id: String {
        switch self {
        case let .recording(r): return "r\(r.id)"
        case let .conversation(r, c): return "c\(r.id)#\(c.index)"
        }
    }

    var start: Date {
        switch self {
        case let .recording(r): return r.start
        case let .conversation(_, c): return c.wallStart
        }
    }
}

@MainActor
struct DayDigest {
    let day: Date
    let recordings: [Recording]
    let blocks: [TodayBlock]
    let dictation: [DictationEntry]

    init(day: Date, boundary: DayBoundary, library: LibraryStore, log: DictationLog) {
        self.day = day
        let interval = boundary.interval(of: day)
        var recs: [Recording] = [], blocks: [TodayBlock] = []
        for r in library.recordings where !r.isDictation && r.start < interval.end && r.start >= interval.start.addingTimeInterval(-86_400) {
            let convs = r.transcribed ? library.conversations.conversations(r.id) : []
            if convs.count > 1 || convs.first?.summary?.title.isEmpty == false {
                let mine = convs.filter { boundary.day(of: $0.wallStart) == day }
                if !mine.isEmpty { recs.append(r); blocks += mine.map { .conversation(r, $0) } }
            } else if boundary.day(of: r.start) == day {
                recs.append(r)
                blocks.append(.recording(r))
            }
        }
        recordings = recs.sorted { $0.start < $1.start }
        self.blocks = blocks.sorted { $0.start < $1.start }
        dictation = log.entries.filter { boundary.day(of: $0.date) == day }.sorted { $0.date < $1.date }
    }

    var untranscribed: [Recording] { recordings.filter { $0.downloaded && !$0.transcribed } }

    static func previousDay(before day: Date, boundary: DayBoundary, library: LibraryStore) -> Date? {
        library.recordings.lazy.filter { !$0.isDictation }.map { boundary.day(of: $0.start) }.filter { $0 < day }.max()
    }
}

// MARK: - 「今天」主视图（Scheme 2 × Things 3 纯无衬线）

struct TodayView: View {
    let model: AppModel
    @State private var showPicker = false
    @State private var dictationExpanded = false
    @State private var showLiveListen = false
    @State private var copiedToday = false

    private var library: LibraryStore { model.library }
    private var boundary: DayBoundary { DayBoundary(startHour: model.settings.dayStartHour) }

    var body: some View {
        let today = boundary.day(of: Date())
        let day = model.nav.day.map { min($0, today) } ?? today
        let digest = DayDigest(day: day, boundary: boundary, library: library, log: model.log)
        let firstRun = library.recordings.allSatisfy(\.isDictation) && model.log.entries.isEmpty
        let inspectedRec = model.nav.inspectedRecordingId.flatMap { id in
            library.recordings.first(where: { $0.id == id })
        }

        HStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header(day: day, today: today, digest: digest, hasContent: !digest.recordings.isEmpty || !digest.dictation.isEmpty)

                    TodayWeekRibbon(
                        selectedDay: day,
                        today: today,
                        boundary: boundary,
                        library: library
                    ) { picked in
                        go(picked, today: today)
                    }

                    if day == today {
                        HeartSyncStrip(progress: library.progress) { model.openSettings(.voiceTyping(cleanUp: true)) }
                        TodayDeviceLine(device: model.device, library: library) {
                            model.nav.section = .recorder
                        } openLiveListen: {
                            showLiveListen = true
                        }
                    }

                    if firstRun {
                        GettingStarted(model: model)
                    } else if digest.recordings.isEmpty {
                        emptyDay(day: day, today: today)
                    } else {
                        attention(digest)
                        TodayMarkedMomentsStrip(recordings: digest.recordings, library: library) { rid, offset in
                            let spans = library.transcript(rid).map { ($0.start, $0.end) }
                            let start = MarkPlacement.playbackStart(for: offset, spans: spans)
                            model.nav.inspect(rid, seek: start)
                        }
                        TodayDiarySection(model: model, day: day, digest: digest)
                        todos(digest)
                        timeline(digest)
                    }

                    if !digest.dictation.isEmpty {
                        dictationRow(digest.dictation)
                    }
                }
                .frame(maxWidth: 740, alignment: .leading)
                .padding(.horizontal, 36)
                .padding(.vertical, 26)
                .padding(.bottom, model.player.isActive ? 76 : 16)
                .frame(maxWidth: .infinity)
            }
            .background(MacBeanTheme.canvas)
            .scrollEdgeEffectStyle(.soft, for: .top)

            if let rec = inspectedRec {
                MacHairline().frame(width: 0.5).frame(maxHeight: .infinity)
                    .background(MacBeanTheme.hairline)
                TodayInspectorView(
                    model: model,
                    recording: rec,
                    initialSeek: model.nav.inspectedSeekTime
                ) {
                    model.nav.closeInspector()
                }
                .id(rec.id)
                .frame(width: 390)
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.86), value: model.nav.inspectedRecordingId)
        .navigationTitle(day.formatted(.dateTime.year().month(.wide)))
        .toolbar { toolbar(day: day, today: today) }
        .sheet(isPresented: $showLiveListen) {
            MacLiveListenSheet(model: model)
        }
        .task(id: digest.recordings.map(\.id)) {
            library.notes.preload(digest.recordings.filter(\.transcribed).map(\.id))
        }
    }

    // MARK: 标题与翻天

    private func title(day: Date, today: Date) -> String {
        if day == today { return String(localized: "Today") }
        if day == boundary.day(today, offsetBy: -1) { return String(localized: "Yesterday") }
        return day.formatted(.dateTime.month().day().weekday(.wide))
    }

    private func header(day: Date, today: Date, digest: DayDigest, hasContent: Bool) -> some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: day.formatted(.dateTime.year().month().day().weekday(.wide)) + " · "
                     + String(localized: "starts at \(startLabel)"))
                    .font(.callout)
                    .foregroundStyle(MacBeanTheme.inkSecondary)
                Text(title(day: day, today: today))
                    .font(MacBeanTheme.pageTitle)
                    .foregroundStyle(MacBeanTheme.ink)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer()
            HStack(spacing: 8) {
                if hasContent {
                    Button {
                        let md = ContextExporter.exportDay(day: day, digest: digest, library: library)
                        ContextExporter.copy(md)
                        withAnimation { copiedToday = true }
                        Task {
                            try? await Task.sleep(for: .seconds(1.8))
                            withAnimation { copiedToday = false }
                        }
                    } label: {
                        Label(copiedToday ? "Copied" : "Copy for AI", systemImage: copiedToday ? "checkmark" : "doc.on.doc")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .tint(copiedToday ? MacBeanTheme.sage : MacBeanTheme.accent)
                    .controlSize(.small)
                    .help("Copy today’s summary, to-dos, and transcripts as Markdown")
                }

                Button {
                    model.nav.showingWeeklyReview = true
                } label: {
                    Label("This Week", systemImage: "calendar.badge.clock")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Open 7-day summary & open to-dos")
            }
        }
    }

    private var startLabel: String {
        Calendar.current.date(bySettingHour: boundary.startHour, minute: 0, second: 0, of: Date())!
            .formatted(date: .omitted, time: .shortened)
    }

    @ToolbarContentBuilder private func toolbar(day: Date, today: Date) -> some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button { go(boundary.day(day, offsetBy: -1), today: today) } label: {
                Label("Previous day", systemImage: "chevron.left")
            }
            .help("Previous day (⌘←)")
            .keyboardShortcut(.leftArrow, modifiers: .command)
            Button { go(boundary.day(day, offsetBy: 1), today: today) } label: {
                Label("Next day", systemImage: "chevron.right")
            }
            .help("Next day (⌘→)")
            .keyboardShortcut(.rightArrow, modifiers: .command)
            .disabled(day >= today)
        }
        ToolbarItemGroup(placement: .navigation) {
            Button("Today") { model.nav.day = nil }
                .disabled(day == today)
                .keyboardShortcut("t", modifiers: .command)
                .help("Go to today (⌘T)")
            Button { showPicker = true } label: {
                Label("Choose a day", systemImage: "calendar")
            }
            .help("Choose a day")
            .popover(isPresented: $showPicker, arrowEdge: .bottom) {
                DatePicker("Day", selection: Binding(get: { day }, set: { go(Calendar.current.startOfDay(for: $0), today: today); showPicker = false }),
                           in: ...Date(), displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .labelsHidden()
                    .padding(12)
            }
        }
    }

    private func go(_ day: Date, today: Date) {
        model.nav.day = day >= today ? nil : day
    }

    // MARK: 内容区块

    @ViewBuilder private func attention(_ d: DayDigest) -> some View {
        let n = d.untranscribed.count
        if n > 0 {
            TodayCallout(icon: "text.bubble", tint: MacBeanTheme.ochre) {
                Text("\(n) recordings from this day aren't transcribed yet")
                    .font(.callout)
                    .foregroundStyle(MacBeanTheme.ink)
            } action: {
                Button("Show") { model.nav.section = .library; library.filter = .untranscribed }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
    }

    @ViewBuilder private func todos(_ d: DayDigest) -> some View {
        let items = TodayTodos.items(d, library: library)
        let mine = library.speakers.showsMarks ? items.filter(\.mine) : []
        if mine.isEmpty {
            todoGroup("To-dos", items)
        } else {
            VStack(alignment: .leading, spacing: 14) {
                todoGroup("My to-dos", mine)
                todoGroup("Other people's to-dos", items.filter { !$0.mine })
            }
        }
    }

    @ViewBuilder private func todoGroup(_ title: LocalizedStringKey, _ items: [TodayTodos.Item]) -> some View {
        if !items.isEmpty {
            let done = items.filter { library.notes.isDone($0.recording.id, $0.text) }.count
            VStack(alignment: .leading, spacing: 8) {
                MacSectionKicker(title: title, trailing: "\(done)/\(items.count)")
                    .padding(.horizontal, 4)
                MacPaperCard(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(Array(items.enumerated()), id: \.offset) { idx, it in
                            let r = it.recording, t = it.text
                            TodoRow(
                                text: t,
                                done: Binding(
                                    get: { library.notes.isDone(r.id, t) },
                                    set: { library.notes.setDone(r.id, t, $0) }
                                ),
                                source: it.source
                            )
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            if idx < items.count - 1 {
                                MacHairline(leading: 42)
                            }
                        }
                    }
                }
            }
        }
    }

    private func timeline(_ d: DayDigest) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            MacSectionKicker(title: "Timeline", trailing: summaryLine(d))
                .padding(.horizontal, 4)
            MacPaperCard(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(d.blocks.enumerated()), id: \.element.id) { idx, b in
                        switch b {
                        case let .recording(r):
                            TodayRecordingBlock(recording: r, library: library) {
                                model.nav.inspect(r.id)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                        case let .conversation(r, c):
                            TodayConversationBlock(recording: r, conversation: c) {
                                model.nav.inspect(r.id, seek: c.start)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                        }
                        if idx < d.blocks.count - 1 {
                            MacHairline(leading: 98)
                        }
                    }
                }
            }
        }
    }

    private func summaryLine(_ d: DayDigest) -> String {
        let secs = d.recordings.reduce(0) { $0 + $1.duration }
        let units: Set<Duration.UnitsFormatStyle.Unit> = secs >= 3600 ? [.hours, .minutes] : [.minutes]
        return String(localized: "\(d.recordings.count) recordings · \(Duration.seconds(secs).formatted(.units(allowed: units, width: .wide)))")
    }

    private func dictationRow(_ entries: [DictationEntry]) -> some View {
        let chars = entries.reduce(0) { $0 + $1.characters }
        return MacPaperCard(padding: 14) {
            DisclosureGroup(isExpanded: $dictationExpanded) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(entries) { e in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(e.date.formatted(date: .omitted, time: .shortened))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(MacBeanTheme.inkTertiary)
                                .frame(width: 58, alignment: .trailing)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(e.text)
                                    .font(.callout)
                                    .foregroundStyle(MacBeanTheme.ink)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                                if let app = e.app {
                                    Text("→ \(app)")
                                        .font(.caption)
                                        .foregroundStyle(MacBeanTheme.inkTertiary)
                                }
                            }
                        }
                    }
                }
                .padding(.top, 10)
            } label: {
                Label {
                    Text("Voice typing \(entries.count) times · \(chars) characters")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(MacBeanTheme.inkSecondary)
                } icon: {
                    Image(systemName: "keyboard")
                        .foregroundStyle(MacBeanTheme.accent)
                }
            }
        }
    }

    // MARK: 空日期

    private func emptyDay(day: Date, today: Date) -> some View {
        let recent = day == today
            ? Array(library.recordings.filter { !$0.isDictation }.prefix(3))
            : []

        return VStack(alignment: .leading, spacing: 18) {
            MacPaperCard(padding: 24) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(day == today ? "Quiet day so far" : "No memories on this day")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(MacBeanTheme.ink)
                    Text("Press your bean to start capturing. Everything syncs here automatically.")
                        .font(.callout)
                        .foregroundStyle(MacBeanTheme.inkSecondary)

                    HStack(spacing: 10) {
                        Button {
                            model.nav.section = .dictation
                        } label: {
                            Label("Open Microphone", systemImage: "waveform.and.mic")
                                .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button {
                            model.nav.section = .library
                        } label: {
                            Label("Browse Memories", systemImage: "waveform")
                                .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Spacer()

                        if let prev = DayDigest.previousDay(before: day, boundary: boundary, library: library) {
                            Button {
                                model.nav.day = prev
                            } label: {
                                Label {
                                    Text("Previous day: \(prev.formatted(.dateTime.month().day().weekday(.abbreviated)))")
                                } icon: {
                                    Image(systemName: "chevron.left")
                                }
                                .font(.caption)
                            }
                            .buttonStyle(.link)
                        }
                    }
                    .padding(.top, 2)
                }
            }

            if !recent.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    MacSectionKicker(title: "Recent memories")
                        .padding(.horizontal, 4)
                    MacPaperCard(padding: 0) {
                        VStack(spacing: 0) {
                            ForEach(Array(recent.enumerated()), id: \.element.id) { idx, r in
                                Button {
                                    model.nav.inspect(r.id)
                                } label: {
                                    HStack(spacing: 12) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(r.displayTitle)
                                                .font(.callout.weight(.medium))
                                                .foregroundStyle(MacBeanTheme.ink)
                                                .lineLimit(1)
                                            if let snippet = library.notes.cachedSummary(r.id)?.summary ?? library.snippet(r.id),
                                               !snippet.isEmpty {
                                                Text(snippet)
                                                    .font(.caption)
                                                    .foregroundStyle(MacBeanTheme.inkSecondary)
                                                    .lineLimit(1)
                                            }
                                        }
                                        Spacer(minLength: 8)
                                        VStack(alignment: .trailing, spacing: 2) {
                                            Text(RelativeDate.name(r.start))
                                                .font(.caption2)
                                                .foregroundStyle(MacBeanTheme.inkTertiary)
                                            Text(LibraryStore.clock(r.duration))
                                                .font(.caption2.monospacedDigit())
                                                .foregroundStyle(MacBeanTheme.inkTertiary)
                                        }
                                        Image(systemName: "chevron.right")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(MacBeanTheme.inkTertiary)
                                    }
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 12)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                if idx < recent.count - 1 {
                                    MacHairline(leading: 16)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - 7 天无边框横向日期带（纯数字日期，对齐卡片宽度）

struct TodayWeekRibbon: View {
    let selectedDay: Date
    let today: Date
    let boundary: DayBoundary
    let library: LibraryStore
    let select: (Date) -> Void
    @State private var hoveredDay: Date?

    private var days: [Date] {
        let weekday = boundary.calendar.component(.weekday, from: selectedDay) // 1=Sun, 2=Mon...7=Sat
        let offsetFromMonday = (weekday + 5) % 7
        let monday = boundary.day(selectedDay, offsetBy: -offsetFromMonday)
        return (0..<7).map { boundary.day(monday, offsetBy: $0) }
    }

    private func hasRecordings(_ day: Date) -> Bool {
        let interval = boundary.interval(of: day)
        return library.recordings.contains { !$0.isDictation && $0.start >= interval.start && $0.start < interval.end }
    }

    var body: some View {
        MacPaperCard(padding: 8, radius: 14) {
            HStack(spacing: 4) {
                ForEach(days, id: \.self) { d in
                    let isSelected = d == selectedDay
                    let isToday = d == today
                    let isFuture = d > today
                    let active = !isFuture && hasRecordings(d)
                    let isHovered = !isFuture && hoveredDay == d
                    let dayNumber = Calendar.current.component(.day, from: d)

                    Button {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                            select(d)
                        }
                    } label: {
                        VStack(spacing: 5) {
                            Text(d.formatted(.dateTime.weekday(.narrow)))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(
                                    isFuture ? MacBeanTheme.inkTertiary.opacity(0.45)
                                    : (isSelected ? MacBeanTheme.accent : MacBeanTheme.inkTertiary)
                                )

                            Text(verbatim: "\(dayNumber)")
                                .font(.system(size: 14, weight: isSelected || isToday ? .semibold : .regular).monospacedDigit())
                                .fixedSize()
                                .foregroundStyle(
                                    isFuture ? MacBeanTheme.inkTertiary.opacity(0.45)
                                    : (isSelected ? .white : (isToday ? MacBeanTheme.accent : MacBeanTheme.ink))
                                )
                                .frame(width: 34, height: 34)
                                .background {
                                    if isSelected {
                                        Circle().fill(MacBeanTheme.accent)
                                    } else if isToday {
                                        Circle().strokeBorder(MacBeanTheme.accent.opacity(0.45), lineWidth: 1.2)
                                    } else if isHovered {
                                        Circle().fill(MacBeanTheme.well)
                                    }
                                }

                            Circle()
                                .fill(active ? (isSelected ? MacBeanTheme.accent : MacBeanTheme.accent.opacity(0.55)) : Color.clear)
                                .frame(width: 4, height: 4)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isFuture)
                    .onHover { hovering in
                        guard !isFuture else { return }
                        hoveredDay = hovering ? d : (hoveredDay == d ? nil : hoveredDay)
                    }
                }
            }
        }
    }
}

// MARK: - 双击标记时刻横向条（琥珀金）

struct TodayMarkedMomentsStrip: View {
    let recordings: [Recording]
    let library: LibraryStore
    let open: (UInt32, Double) -> Void

    private struct Moment: Identifiable {
        let id: String
        let recordingId: UInt32
        let offset: Double
        let title: String
    }

    private var moments: [Moment] {
        var list: [Moment] = []
        for r in recordings {
            let marks = library.marks(r.id)
            for (i, m) in marks.enumerated() {
                list.append(Moment(id: "\(r.id)-\(i)", recordingId: r.id, offset: m, title: r.displayTitle))
            }
        }
        return list
    }

    var body: some View {
        let items = moments
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                MacSectionKicker(title: "Marked moments", trailing: "\(items.count)")
                    .padding(.horizontal, 4)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(items) { m in
                            Button { open(m.recordingId, m.offset) } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "flag.fill")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(MacBeanTheme.ochre)
                                    Text(LibraryStore.clock(m.offset))
                                        .font(.caption.monospacedDigit().weight(.semibold))
                                        .foregroundStyle(MacBeanTheme.ink)
                                    Text(m.title)
                                        .font(.caption)
                                        .foregroundStyle(MacBeanTheme.inkSecondary)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 11)
                                .padding(.vertical, 7)
                                .background(
                                    Capsule()
                                        .fill(MacBeanTheme.surface)
                                )
                                .overlay(
                                    Capsule()
                                        .strokeBorder(MacBeanTheme.ochre.opacity(0.35), lineWidth: 0.7)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 1)
                }
            }
        }
    }
}

// MARK: - 一条录音一块

struct TodayRecordingBlock: View {
    let recording: Recording
    let library: LibraryStore
    let open: () -> Void
    @State private var hover = false

    var body: some View {
        let s = library.notes.cachedSummary(recording.id)
        let openCount = library.notes.openTodos(recording.id).count
        let markCount = library.marks(recording.id).count
        let uploadStatus = library.uploads.status(for: recording.id)

        Button(action: self.open) {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(recording.start.formatted(date: .omitted, time: .shortened))
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(MacBeanTheme.ink)
                    Text(LibraryStore.clock(recording.duration))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(MacBeanTheme.inkTertiary)
                    if let until = endsNextDay {
                        Text(until)
                            .font(.caption2)
                            .foregroundStyle(MacBeanTheme.inkTertiary)
                            .multilineTextAlignment(.trailing)
                    }
                }
                .frame(width: 68, alignment: .trailing)

                VStack(alignment: .leading, spacing: 4) {
                    Text(recording.title?.isEmpty == false ? recording.title! : String(localized: "Untitled recording"))
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(MacBeanTheme.ink)
                        .multilineTextAlignment(.leading)

                    if let lead = s?.summary {
                        Text(lead)
                            .font(.callout)
                            .foregroundStyle(MacBeanTheme.inkSecondary)
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text(status)
                            .font(.callout)
                            .foregroundStyle(library.transcribing[recording.id] != nil ? MacBeanTheme.accent : MacBeanTheme.inkSecondary)
                            .lineLimit(2)
                    }

                    if openCount > 0 || markCount > 0 || uploadStatus != nil {
                        HStack(spacing: 10) {
                            if openCount > 0 {
                                Label("\(openCount) open to-dos", systemImage: "checklist")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(MacBeanTheme.accent)
                            }
                            if markCount > 0 {
                                Label("\(markCount)", systemImage: "flag.fill")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(MacBeanTheme.ochre)
                            }
                            if let st = uploadStatus {
                                uploadBadge(st)
                            }
                        }
                        .padding(.top, 2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .background(hover ? MacBeanTheme.well.opacity(0.45) : Color.clear)
        .help("Open in Library")
        .accessibilityHint(Text("Open in Library"))
    }

    @ViewBuilder
    private func uploadBadge(_ st: UploadTaskStatus) -> some View {
        switch st {
        case .pending, .uploading:
            Image(systemName: "icloud.and.arrow.up").font(.caption).foregroundStyle(MacBeanTheme.accent)
        case .uploaded:
            Image(systemName: "checkmark.icloud").font(.caption).foregroundStyle(MacBeanTheme.teal)
        case .failed:
            Image(systemName: "exclamationmark.icloud").font(.caption).foregroundStyle(MacBeanTheme.signal)
        }
    }

    private var endsNextDay: String? {
        let end = recording.start.addingTimeInterval(recording.duration)
        guard !Calendar.current.isDate(end, inSameDayAs: recording.start) else { return nil }
        return String(localized: "until \(end.formatted(date: .omitted, time: .shortened)) next day")
    }

    private var status: String {
        if let p = library.transcribing[recording.id] { return String(localized: "Transcribing \(Int(p * 100))%") }
        if !recording.downloaded { return String(localized: "Still on the bean. It's transcribed after syncing.") }
        if !recording.transcribed { return String(localized: "Not transcribed") }
        return library.snippet(recording.id) ?? String(localized: "No speech")
    }
}

// MARK: - 设备状态一行（仅在需要关注时出现）

struct TodayDeviceLine: View {
    let device: DeviceController
    let library: LibraryStore
    let openRecorder: () -> Void
    var openLiveListen: () -> Void = {}

    private var pending: [Recording] { library.recordings.filter { $0.onDevice && !$0.downloaded && !$0.isDictation } }

    var body: some View {
        if device.isRecording || device.info?.recording == true {
            MacPaperCard(tint: MacBeanTheme.signal, padding: 14) {
                HStack(spacing: 12) {
                    MacBeanHardwareGlyph(mode: .recording, size: 36, finish: MacBeanFinish(color: device.info?.deviceColor))
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 8) {
                            Text("Recording in progress")
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(MacBeanTheme.ink)
                            if let since = device.recordingStartedAt {
                                TimelineView(.periodic(from: since, by: 1)) { ctx in
                                    Text(LibraryStore.clock(max(0, ctx.date.timeIntervalSince(since))))
                                        .font(.caption.monospacedDigit().weight(.semibold))
                                        .foregroundStyle(MacBeanTheme.signal)
                                }
                            }
                        }
                        Text("Press the bean button or Stop when you're finished.")
                            .font(.caption)
                            .foregroundStyle(MacBeanTheme.inkSecondary)
                    }
                    Spacer()
                    Button("Live captions", action: openLiveListen)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    Button("Stop") {
                        Task { await device.stopRecording(); await device.refreshInfo() }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(MacBeanTheme.signal)
                    .controlSize(.small)
                }
            }
        } else if device.bindingRequired {
            TodayCallout(icon: "key.fill", tint: MacBeanTheme.ochre) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Binding key required")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(MacBeanTheme.ink)
                    Text("This firmware needs a binding key before OpenBean can sync recordings.")
                        .font(.caption)
                        .foregroundStyle(MacBeanTheme.inkSecondary)
                }
            } action: {
                Button("Set up binding key", action: openRecorder)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        } else if case let .downloading(_, done, total, f, _) = library.sync {
            TodayCallout(icon: "arrow.triangle.2.circlepath", tint: MacBeanTheme.accent) {
                VStack(alignment: .leading, spacing: 6) {
                    if let left = library.syncSecondsLeft {
                        Text("Syncing \(done + 1) of \(total) — about \(SyncStatus.phrase(left)) left")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(MacBeanTheme.ink)
                    } else {
                        Text("Syncing \(done + 1) of \(total)")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(MacBeanTheme.ink)
                    }
                    ProgressView(value: f).controlSize(.small).tint(MacBeanTheme.accent)
                    WifiSuggestion(device: device, library: library)
                }
            } action: { EmptyView() }
        } else if !device.isReady {
            let p = device.problem
            TodayCallout(icon: p?.symbol ?? "antenna.radiowaves.left.and.right.slash", tint: MacBeanTheme.ochre) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(p?.title ?? String(localized: "The bean isn't connected"))
                        .font(.callout.weight(.medium))
                        .foregroundStyle(MacBeanTheme.ink)
                    Text(p?.advice ?? String(localized: "Take the bean out of its case to connect."))
                        .font(.caption)
                        .foregroundStyle(MacBeanTheme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if !pending.isEmpty {
                        Text("\(pending.count) new recordings are waiting on the bean.")
                            .font(.caption)
                            .foregroundStyle(MacBeanTheme.inkSecondary)
                    }
                }
            } action: {
                Button("Details", action: openRecorder)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        } else if !pending.isEmpty {
            TodayCallout(icon: "arrow.down.circle.fill", tint: MacBeanTheme.accent) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(pending.count) new recordings on the bean")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(MacBeanTheme.ink)
                    if let s = library.pendingSyncSeconds {
                        Text("About \(SyncStatus.phrase(s)) over Bluetooth.")
                            .font(.caption)
                            .foregroundStyle(MacBeanTheme.inkSecondary)
                    }
                    WifiSuggestion(device: device, library: library)
                }
            } action: {
                Button("Sync") { Task { await library.syncAll() } }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(device.activity != .idle)
            }
        } else if let b = device.battery, b <= 20 {
            TodayCallout(icon: "battery.25percent", tint: MacBeanTheme.signal) {
                Text("\(device.deviceName) battery is low (\(b)%). Put it back in its case to charge.")
                    .font(.callout)
                    .foregroundStyle(MacBeanTheme.ink)
            } action: {
                Button("Details", action: openRecorder)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        } else {
            EmptyView()
        }
    }
}

struct TodayCallout<Content: View, Action: View>: View {
    let icon: String
    let tint: Color
    @ViewBuilder var content: Content
    @ViewBuilder var action: Action

    var body: some View {
        MacPaperCard(tint: tint, padding: 14) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(tint)
                    .frame(width: 24)
                content.frame(maxWidth: .infinity, alignment: .leading)
                action
            }
        }
        .accessibilityElement(children: .contain)
    }
}

// MARK: - 首次使用入门

struct GettingStarted: View {
    let model: AppModel

    var body: some View {
        MacPaperCard(padding: 20) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 14) {
                    MacBeanHardwareGlyph(mode: model.device.isReady ? .wearing : .searching, size: 48)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Getting started")
                            .font(.headline)
                            .foregroundStyle(MacBeanTheme.ink)
                        Text("Three quick steps to start your all-day personal record.")
                            .font(.caption)
                            .foregroundStyle(MacBeanTheme.inkSecondary)
                    }
                }
                MacHairline()
                step(done: model.device.isReady, number: 1, title: "Connect your bean",
                     detail: "Take it out of its case. OpenBean finds it over Bluetooth.")
                step(done: !model.log.entries.isEmpty, number: 2, title: "Try voice typing",
                     detail: "Press the bean's button, speak, then press it again. Text lands at your cursor.")
                step(done: !model.library.recordings.allSatisfy(\.isDictation), number: 3, title: "Sync your first recording",
                     detail: "Put the bean back in its case to sync and transcribe automatically.")
            }
        }
    }

    private func step(done: Bool, number: Int, title: LocalizedStringKey, detail: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: done ? "checkmark.circle.fill" : "\(number).circle")
                .foregroundStyle(done ? MacBeanTheme.sage : MacBeanTheme.accent)
                .font(.system(size: 18))
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.semibold)).foregroundStyle(MacBeanTheme.ink)
                Text(detail).font(.caption).foregroundStyle(MacBeanTheme.inkSecondary)
            }
        }
    }
}
