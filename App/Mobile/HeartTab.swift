// SPDX-License-Identifier: Apache-2.0

import OpenBeanKit
import OpenBeanLibrary
import OpenBeanVoice
import SwiftUI

// MARK: - Today Tab

struct HeartTab: View {
    let model: MobileModel
    @State private var path = NavigationPath()
    @State private var showIntro = false
    @State private var introStep = 0
    @State private var demoApplied = false
    @Namespace private var zoomNamespace

    private var settings: Settings { model.settings }

    var body: some View {
        NavigationStack(path: $path) {
            HeartDayView(model: model, path: $path, zoomNamespace: zoomNamespace)
                .navigationDestination(for: ConversationKey.self) { key in
                    ConversationDetailView(library: model.library, key: key)
                        .navigationTransition(.zoom(sourceID: key, in: zoomNamespace))
                }
                .navigationDestination(for: HeartRoute.self) { r in
                    switch r {
                    case .settings: HeartSettingsView(model: model)
                    }
                }
        }
        .sheet(isPresented: $showIntro) {
            HeartIntroSheet(model: model, step: introStep)
        }
        .onChange(of: settings.heartMode) { _, now in
            Log.write(now ? "打开心力模式" : "关闭心力模式")
            if now { model.library.notes.diary.catchUp() } else { path = NavigationPath() }
        }
        .onAppear { applyDemoArguments() }
    }

    private func applyDemoArguments() {
        guard Flavor.isDemo, !demoApplied else { return }
        demoApplied = true
        let d = UserDefaults.standard
        if d.bool(forKey: "heartOff") { settings.heartMode = false }
        if d.object(forKey: "heartIntro") != nil {
            introStep = d.integer(forKey: "heartIntro")
            showIntro = true
        }
        if let s = d.string(forKey: "heartSync") {
            DemoHeartRun.apply(s, to: model.library.progress)
        }
        switch d.string(forKey: "heartOpen") {
        case "settings": path.append(HeartRoute.settings)
        case "segment":
            if let k = HeartDayView.conversations(model.library, day: model.library.dayBoundary.day(of: Date())).dropFirst().first?.key {
                path.append(k)
            }
        default: break
        }
    }
}

enum HeartRoute: Hashable { case settings }

struct ConversationKey: Hashable {
    var recording: UInt32
    var index: Int
}

struct DayItem: Identifiable {
    var key: ConversationKey
    var recording: Recording
    var conversation: Conversation
    var id: ConversationKey { key }
}

// MARK: - Day View

/// Places on the page that the demo arguments can scroll to.
private enum DayAnchor: Hashable { case timeline, people }

/// Where the wave is on screen, so a swipe that starts on it does not change the day.
/// Deliberately not observable: it moves with every scroll.
final class FrameBox {
    var frame = CGRect.zero
}

struct HeartDayView: View {
    let model: MobileModel
    @Binding var path: NavigationPath
    let zoomNamespace: Namespace.ID

    @State private var picked: Date?
    @State private var todos = DayTodoState()
    @State private var showDatePicker = false
    @State private var dayHaptic = 0
    @State private var flashed: DayEntryID?
    @State private var flashTask: Task<Void, Never>?
    @State private var waveArea = FrameBox()
    @State private var demoScrolled = false
    @Bindable private var router = MobileRouter.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var library: LibraryStore { model.library }
    private var settings: Settings { model.settings }
    private var device: DeviceController { model.device }
    private var boundary: DayBoundary { library.dayBoundary }
    private var today: Date { boundary.day(of: Date()) }
    private var day: Date { picked.map { min($0, today) } ?? today }
    private var isToday: Bool { day >= today }
    /// Demo only: today as it looks before anything has been recorded.
    private var showsEmptyDemo: Bool { Flavor.isDemo && UserDefaults.standard.bool(forKey: "heartEmpty") }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                page(proxy)
                    .padding(.horizontal, BeanTheme.pageMargin)
                    .padding(.bottom, 32)
            }
            .onAppear { applyDemoArguments(proxy) }
        }
        .background(BeanTheme.canvas.ignoresSafeArea())
        .scrollEdgeEffectStyle(.soft, for: .all)
        .navigationTitle(title)
        .toolbarTitleDisplayMode(.inlineLarge)
        .toolbar { toolbar }
        .simultaneousGesture(swipe)
        .refreshable { await model.device.refreshInfo() }
        .sensoryFeedback(.selection, trigger: dayHaptic)
        .task(id: library.notes.diary.key(day)) { todos = TodoFile.read(library.notes.diary.key(day)) }
        .onChange(of: router.todayRequests) { _, _ in picked = nil; path = NavigationPath() }
        .sheet(isPresented: $showDatePicker) { datePicker }
    }

    // MARK: Page

    @ViewBuilder private func page(_ proxy: ScrollViewProxy) -> some View {
        let empty = showsEmptyDemo && isToday
        let content = empty ? DayContent() : DayContent.load(library: library, device: device, day: day)
        let file = empty ? nil : library.notes.diary.day(day)
        let recordingNow = !empty && isToday && device.isReady && device.isRecording

        VStack(alignment: .leading, spacing: 0) {
            if Flavor.isInAppDemo {
                sampleBanner.padding(.bottom, 12)
            }
            dateLine
            DayWeekStrip(model: model, day: day, today: today, hidesToday: showsEmptyDemo) { pick($0) }
                .padding(.top, 14)
                .padding(.horizontal, -6)
            DayWaveSection(model: model, day: day, isToday: isToday, content: content, hidesRecordings: empty,
                           waveArea: waveArea) { scroll(to: $0, with: proxy) }
                .id(day)
                .padding(.top, 16)

            if !empty {
                activity(content)
            }

            if content.entries.isEmpty, file?.diary == nil, !recordingNow {
                emptyDay
                    .padding(.top, 18)
            } else {
                written(content, file: file)
            }
        }
    }

    /// Syncing and transcription, when there is any.
    @ViewBuilder private func activity(_ content: DayContent) -> some View {
        if isToday, library.progress.run != nil, !library.progress.dismissed {
            HeartSyncSection(model: model)
                .padding(.top, 16)
        }
        if !content.untranscribed.isEmpty || (isToday && !library.transcribing.isEmpty) {
            DayTranscribeCard(library: library, waiting: content.untranscribed)
                .padding(.top, 16)
        }
    }

    @ViewBuilder private func written(_ content: DayContent, file: DayFile?) -> some View {
        DiarySections(model: model, day: day, file: file, conversations: content.conversations, todos: $todos)

        let concluded = !(file?.diary?.decisions.isEmpty ?? true) || !(file?.diary?.highlights.isEmpty ?? true)
        if !content.entries.isEmpty || concluded {
            DayTimeline(library: library, content: content, diary: file?.diary, zoomNamespace: zoomNamespace,
                        flashed: flashed, autoSyncs: settings.mode.autoSync)
                .id(DayAnchor.timeline)
                .padding(.top, 34)
        }

        if let people = file?.diary?.people, !people.isEmpty {
            DayPeople(people: people)
                .id(DayAnchor.people)
                .padding(.top, 22)
        }
    }

    // MARK: Header

    private var sampleBanner: some View {
        HStack(spacing: 10) {
            Text("Sample preview with made-up recordings and recorder status")
                .font(BeanTheme.footnote)
                .foregroundStyle(BeanTheme.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                DemoSessionHost.shared.setDemoMode(false)
            } label: {
                Text("Exit")
                    .font(BeanTheme.note.weight(.semibold))
                    .foregroundStyle(BeanTheme.accent)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 2)
        .background(BeanTheme.well, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var dateLine: some View {
        HStack(spacing: 12) {
            Text(verbatim: dateText)
                .font(BeanTheme.note)
                .foregroundStyle(BeanTheme.inkSecondary)
            Spacer(minLength: 8)
            if !isToday {
                Button {
                    pick(today)
                } label: {
                    Text("Back to Today")
                        .font(BeanTheme.note.weight(.semibold))
                        .foregroundStyle(BeanTheme.accent)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// Older days already have the month and day as the page title.
    private var dateText: String {
        if day < boundary.day(today, offsetBy: -1) { return day.formatted(.dateTime.weekday(.wide)) }
        return day.formatted(.dateTime.month().day().weekday(.wide))
    }

    private var title: String {
        if isToday { return String(localized: "Today") }
        if day == boundary.day(today, offsetBy: -1) { return String(localized: "Yesterday") }
        return day.formatted(.dateTime.month().day())
    }

    // MARK: Empty Day

    private var emptyDay: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(isToday ? "Press the recorder once to start" : "A quiet day")
                .beanPageTitleStyle()
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(isToday ? "No need to pick up your phone. Come back here tonight." : "No recordings were captured on this day.")
                .font(BeanTheme.body)
                .foregroundStyle(BeanTheme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)

            if isToday {
                recorderSteps
                    .padding(.top, 4)
            }

            if let previous = previousDayWithRecordings {
                previousButton(previous)
                    .padding(.top, isToday ? 6 : 22)
            }
        }
    }

    private var recorderSteps: some View {
        VStack(alignment: .leading, spacing: 0) {
            step("mic", "Press once", "Starts recording; press again to stop")
            step("flag", "Double-tap the top", "Marks what was just said")
            step("arrow.triangle.2.circlepath", "Back in the case",
                 settings.mode.writesDiary ? "Syncs, transcribes, and writes your journal and to-dos"
                     : "Then sync and transcribe on this iPhone")
        }
    }

    private func step(_ icon: String, _ title: LocalizedStringKey, _ detail: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(BeanTheme.ink)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(BeanTheme.rowTitle)
                    .foregroundStyle(BeanTheme.ink)
                Text(detail)
                    .font(BeanTheme.note)
                    .foregroundStyle(BeanTheme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 11)
        .accessibilityElement(children: .combine)
    }

    private func previousButton(_ previous: Date) -> some View {
        Button {
            pick(previous)
        } label: {
            if isToday, previous == boundary.day(today, offsetBy: -1) {
                Text("See yesterday")
            } else {
                Text("Jump to \(previous.formatted(.dateTime.month().day().weekday(.wide)))")
            }
        }
        .buttonStyle(.beanQuiet(compact: true))
    }

    // MARK: Toolbar and Date Picker

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button { showDatePicker = true } label: {
                Image(systemName: "calendar")
            }
            .accessibilityLabel("Jump to day")

            Button { router.showSettingsSheet = true } label: {
                Image(systemName: "slider.horizontal.3")
            }
            .accessibilityLabel("Settings")
        }
    }

    private var datePicker: some View {
        NavigationStack {
            DatePicker("Jump to day", selection: Binding(get: { day }, set: { d in
                let chosen = boundary.day(of: d)
                picked = chosen >= today ? nil : chosen
                showDatePicker = false
            }), in: ...today, displayedComponents: .date)
            .datePickerStyle(.graphical)
            .tint(BeanTheme.accent)
            .padding()
            .navigationTitle("Jump to day")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Today") { picked = nil; showDatePicker = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showDatePicker = false }
                }
            }
        }
        .presentationDetents([.medium])
    }

    // MARK: Moving Around

    private func pick(_ d: Date) {
        dayHaptic += 1
        withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.85)) {
            picked = d >= today ? nil : d
        }
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 30, coordinateSpace: .global).onEnded { v in
            guard !waveArea.frame.contains(v.startLocation) else { return }
            let dx = v.translation.width, dy = v.translation.height
            guard abs(dx) > 80, abs(dx) > abs(dy) * 2 else { return }
            if dx > 0 { pick(boundary.day(day, offsetBy: -1)) } else if !isToday { pick(boundary.day(day, offsetBy: 1)) }
        }
    }

    /// Brings the row picked on the wave into view and highlights it for a moment.
    private func scroll(to id: DayEntryID, with proxy: ScrollViewProxy) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) {
            proxy.scrollTo(id, anchor: .center)
            flashed = id
        }
        flashTask?.cancel()
        flashTask = Task {
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) { flashed = nil }
        }
    }

    private func applyDemoArguments(_ proxy: ScrollViewProxy) {
        guard Flavor.isDemo else { return }
        let d = UserDefaults.standard
        let back = d.integer(forKey: "heartDaysBack")
        if picked == nil, back > 0 { picked = boundary.day(today, offsetBy: -back) }
        let section = d.string(forKey: "heartOpen")
        guard !demoScrolled, section == "timeline" || section == "people" else { return }
        demoScrolled = true
        Task {
            try? await Task.sleep(for: .milliseconds(600))
            proxy.scrollTo(section == "people" ? DayAnchor.people : DayAnchor.timeline, anchor: .top)
        }
    }

    // MARK: Data

    static func conversations(_ library: LibraryStore, day: Date) -> [DayItem] {
        _ = library.conversations.revision
        let b = library.dayBoundary
        let interval = b.interval(of: day)
        var out: [DayItem] = []
        for r in library.recordings where r.transcribed && !r.isDictation && r.start < interval.end
            && r.start >= interval.start.addingTimeInterval(-86_400) {
            for c in library.conversations.conversations(r.id) where b.day(of: c.wallStart) == day {
                out.append(DayItem(key: ConversationKey(recording: r.id, index: c.index), recording: r, conversation: c))
            }
        }
        return out.sorted { $0.conversation.wallStart < $1.conversation.wallStart }
    }

    private var previousDayWithRecordings: Date? {
        library.recordings.lazy.filter { !$0.isDictation }.map { boundary.day(of: $0.start) }.filter { $0 < day }.max()
    }
}

// MARK: - Week Strip

/// Monday-first week: each day shows when in the day something was said.
struct DayWeekStrip: View {
    let model: MobileModel
    let day: Date
    let today: Date
    /// Demo only: draw today without any recording.
    let hidesToday: Bool
    let onPick: (Date) -> Void
    @Environment(\.colorScheme) private var colorScheme

    private var library: LibraryStore { model.library }
    private var boundary: DayBoundary { library.dayBoundary }

    var body: some View {
        var recorded = Set(library.recordings.filter { !$0.isDictation }.map { boundary.day(of: $0.start) })
        if model.device.isReady, model.device.isRecording { recorded.insert(today) }
        if hidesToday { recorded.remove(today) }
        let sinceMonday = (boundary.calendar.component(.weekday, from: day) + 5) % 7
        let monday = boundary.day(day, offsetBy: -sinceMonday)

        return HStack(spacing: 5) {
            ForEach(0..<7, id: \.self) { n in
                cell(boundary.day(monday, offsetBy: n), recorded: recorded)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    @ViewBuilder private func cell(_ d: Date, recorded: Set<Date>) -> some View {
        if d > today {
            face(d, levels: DaySpeech.GlyphLevels())
                .accessibilityHidden(true)
        } else {
            let hasRecordings = recorded.contains(d)
            Button {
                onPick(d)
            } label: {
                face(d, levels: hasRecordings ? levels(d) : DaySpeech.GlyphLevels())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(d.formatted(.dateTime.month().day().weekday(.wide)))
            .accessibilityValue(hasRecordings ? Text("Has recordings") : Text("No recordings"))
            .accessibilityAddTraits(d == day ? .isSelected : [])
        }
    }

    private func levels(_ d: Date) -> DaySpeech.GlyphLevels {
        let inputs = DayContent.speechInputs(library: library, device: model.device, day: d)
        return DaySpeech.glyphLevels(for: inputs, on: d, boundary: boundary)
    }

    private func face(_ d: Date, levels: DaySpeech.GlyphLevels) -> some View {
        let selected = d == day
        let future = d > today
        let number: Color = selected ? BeanTheme.accent : (future ? BeanTheme.quiet : BeanTheme.ink)
        return VStack(spacing: 6) {
            Text(verbatim: d.formatted(.dateTime.weekday(.narrow)))
                .font(BeanTheme.footnote)
                .foregroundStyle(future ? BeanTheme.quiet : BeanTheme.inkTertiary)
            DayGlyph(levels: levels, color: selected ? BeanTheme.accent : BeanTheme.inkSecondary)
            Text(verbatim: "\(boundary.calendar.component(.day, from: d))")
                .font(BeanTheme.note.monospacedDigit().weight(selected || d == today ? .semibold : .medium))
                .foregroundStyle(number)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background {
            if selected {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(BeanTheme.surface)
                    .shadow(color: Color(red: 15 / 255, green: 22 / 255, blue: 38 / 255).opacity(colorScheme == .dark ? 0 : 0.06),
                            radius: 6, y: 2)
            }
        }
        .contentShape(Rectangle())
    }
}

// MARK: - Day Wave

/// The day as a wave. Dragging picks the nearest row; lifting the finger scrolls to it.
struct DayWaveSection: View {
    let model: MobileModel
    let day: Date
    let isToday: Bool
    let content: DayContent
    /// Demo only: draw the wave as if nothing had been recorded.
    let hidesRecordings: Bool
    let waveArea: FrameBox
    let onOpen: (DayEntryID) -> Void

    /// Kept here so that scrubbing redraws only the wave, not the whole page.
    @State private var picked: DayEntryID?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            section(now: context.date)
        }
        .sensoryFeedback(.selection, trigger: picked)
    }

    private func section(now: Date) -> some View {
        let inputs = hidesRecordings ? [] : DayContent.speechInputs(library: model.library, device: model.device, day: day)
        let wave = DaySpeech.wave(for: inputs, on: day, boundary: model.library.dayBoundary, now: now)
        let entry = picked.flatMap { id in content.entries.first { $0.id == id } }
        let scrubber: ((Double, Bool) -> Void)? = content.entries.isEmpty ? nil : { fraction, ended in
            scrub(wave.date(atFraction: fraction), ended: ended)
        }
        let adjuster: ((AccessibilityAdjustmentDirection) -> Void)? = content.entries.isEmpty ? nil : { adjust($0) }

        return VStack(alignment: .leading, spacing: 0) {
            SpeechWave(
                wave: wave,
                highlightedSlots: entry.flatMap { slots(of: $0, in: wave) },
                accessibilitySummary: String(localized: "Speech through the day"),
                accessibilityValueText: spoken(entry),
                onScrub: scrubber,
                onAccessibilityAdjust: adjuster
            )
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .global)
            } action: { frame in
                waveArea.frame = frame
            }
            HourAxis(labels: wave.hourLabels)
                .padding(.top, 8)
            caption(entry)
                .padding(.top, 10)
        }
    }

    private func slots(of entry: DayEntry, in wave: DaySpeech.Wave) -> ClosedRange<Int>? {
        guard let first = entry.spans.map(\.start).min(), let last = entry.spans.map(\.end).max() else { return nil }
        return wave.slotRange(from: first, to: last)
    }

    private func scrub(_ date: Date, ended: Bool) {
        guard let nearest = content.entries.min(by: { $0.distance(to: date) < $1.distance(to: date) }) else { return }
        if ended {
            picked = nil
            onOpen(nearest.id)
        } else {
            picked = nearest.id
        }
    }

    private func adjust(_ direction: AccessibilityAdjustmentDirection) {
        let ids = content.entries.map(\.id)
        guard !ids.isEmpty else { return }
        let at = picked.flatMap { ids.firstIndex(of: $0) }
        let next: Int
        switch direction {
        case .increment: next = at.map { min($0 + 1, ids.count - 1) } ?? 0
        case .decrement: next = at.map { max($0 - 1, 0) } ?? ids.count - 1
        @unknown default: return
        }
        picked = ids[next]
        onOpen(ids[next])
    }

    // MARK: Line Under the Wave

    private var isRecordingNow: Bool {
        !hidesRecordings && isToday && model.device.isReady && model.device.isRecording
    }

    private func name(of entry: DayEntry) -> String {
        let time = BeanFormat.clockTime(entry.start, calendar: model.library.dayBoundary.calendar)
        return "\(time) \(entry.title(model.library))"
    }

    private var recordedSummary: String? {
        let recorded = content.recorded
        guard !recorded.isEmpty else { return nil }
        let total = BeanFormat.duration(recorded.reduce(0) { $0 + $1.seconds })
        return String(localized: "\(recorded.count) recorded, \(total) in all")
    }

    private var waitingSummary: String? {
        content.onRecorder.isEmpty ? nil : String(localized: "\(content.onRecorder.count) more on the recorder")
    }

    @ViewBuilder private func caption(_ entry: DayEntry?) -> some View {
        if let entry {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                leading(name(of: entry))
                    .lineLimit(1)
                Spacer(minLength: 8)
                trailing(BeanFormat.duration(entry.seconds))
                    .fixedSize()
            }
        } else if isRecordingNow {
            pair(String(localized: "Recording #\(content.recorded.count + 1)"),
                 String(localized: "Double-tap the top of the recorder to mark"))
        } else if recordedSummary != nil || waitingSummary != nil {
            pair(recordedSummary, waitingSummary)
        }
    }

    private func pair(_ left: String?, _ right: String?) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                if let left { leading(left) }
                Spacer(minLength: 8)
                if let right { trailing(right) }
            }
            VStack(alignment: .leading, spacing: 2) {
                if let left { leading(left) }
                if let right { trailing(right) }
            }
        }
    }

    private func leading(_ text: String) -> some View {
        Text(verbatim: text)
            .font(BeanTheme.note.weight(.medium).monospacedDigit())
            .foregroundStyle(BeanTheme.ink)
    }

    private func trailing(_ text: String) -> some View {
        Text(verbatim: text)
            .font(BeanTheme.note.monospacedDigit())
            .foregroundStyle(BeanTheme.inkSecondary)
    }

    /// The wave reads as one sentence.
    private func spoken(_ entry: DayEntry?) -> String {
        if let entry {
            return [name(of: entry), BeanFormat.duration(entry.seconds)].formatted(.list(type: .and))
        }
        var parts: [String] = []
        if isRecordingNow {
            parts.append(String(localized: "Recording #\(content.recorded.count + 1)"))
        }
        parts += [recordedSummary, waitingSummary].compactMap { $0 }
        if content.markCount > 0 {
            parts.append(String(localized: "\(content.markCount) double-tap marks"))
        }
        if parts.isEmpty { return String(localized: "No recordings") }
        return parts.formatted(.list(type: .and))
    }
}

/// Hour numbers placed at their position along the wave.
private struct HourAxis: View {
    let labels: [DaySpeech.HourLabel]

    var body: some View {
        FractionLayout(fractions: labels.map(\.fraction)) {
            ForEach(labels, id: \.self) { label in
                Text(verbatim: label.text)
                    .font(BeanTheme.footnote.monospacedDigit())
                    .foregroundStyle(BeanTheme.inkTertiary)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityHidden(true)
    }
}

/// Centres each subview on its fraction of the width, keeping the ends inside.
private struct FractionLayout: Layout {
    let fractions: [Double]

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let height = subviews.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0
        return CGSize(width: proposal.replacingUnspecifiedDimensions().width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, fraction) in zip(subviews, fractions) {
            let width = subview.sizeThatFits(.unspecified).width
            let x = bounds.minX + CGFloat(fraction) * bounds.width - width / 2
            subview.place(at: CGPoint(x: min(max(x, bounds.minX), bounds.maxX - width), y: bounds.minY),
                          proposal: .unspecified)
        }
    }
}

// MARK: - Conversation Timeline Row Content

struct ConversationRow: View {
    let library: LibraryStore
    let recording: Recording
    let conversation: Conversation

    var body: some View {
        let s = conversation.summary
        VStack(alignment: .leading, spacing: 4) {
            DayRowTitle(title: Self.title(conversation, library: library, recording: recording),
                        duration: BeanFormat.duration(conversation.duration))

            if let lead = s?.summary, !lead.isEmpty {
                Text(lead)
                    .font(BeanTheme.note)
                    .foregroundStyle(BeanTheme.inkSecondary)
                    .lineSpacing(3)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            } else if conversation.kind == "fragment" {
                Text("A quick note")
                    .font(BeanTheme.note)
                    .foregroundStyle(BeanTheme.inkTertiary)
            }
        }
    }

    static func title(_ c: Conversation, library: LibraryStore, recording r: Recording) -> String {
        if let t = c.summary?.title, !t.isEmpty { return t }
        let shown = library.readingLines(r.id)
        if let i = c.spokenLines.first(where: { $0 < shown.count && !shown[$0].isEmpty }) { return shown[i] }
        return String(localized: "Conversation")
    }
}

// MARK: - Demo Sync Run

enum DemoHeartRun {
    @MainActor static func apply(_ name: String, to p: SyncProgress) {
        var r = SyncRun(ids: [1, 2, 3], options: SyncRun.Options(), now: Date().addingTimeInterval(-900))
        for id: UInt32 in [1, 2, 3] { r.recordDownloaded(id) }
        r.downloadEnded()
        switch name {
        case "running":
            r.recordTranscribed(1, ok: true); r.recordTranscribed(2, ok: true)
            r.recordDiary(1, .written)
        default:
            for id: UInt32 in [1, 2, 3] { r.recordTranscribed(id, ok: true); r.recordDiary(id, .written) }
            r.recordCleanUp(1, .deleted); r.recordCleanUp(2, .deleted); r.recordCleanUp(3, .deleted)
            _ = r.markFinishedIfSettled(now: Date().addingTimeInterval(-600))
        }
        p.demoSet(r, expanded: name == "expanded")
    }
}
