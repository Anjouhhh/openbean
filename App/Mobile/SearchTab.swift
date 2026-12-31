// SPDX-License-Identifier: Apache-2.0

import OpenBeanLibrary
import OpenBeanVoice
import SwiftUI

/// 搜索标签：没输入时给几个现成的入口（标记、待办、摘要、人、最近的标记）；
/// 输入后按录音列出命中的那一句、它的时间和在录音里的位置
struct SearchTab: View {
    let model: MobileModel
    @State private var query = ""
    @State private var quickFilter: StatusFilter? = nil
    @State private var path = NavigationPath()
    @State private var routed = false
    @FocusState private var fieldFocused: Bool

    init(model: MobileModel) {
        self.model = model
    }

    private var library: LibraryStore { model.library }
    private var heart: Bool { model.settings.mode.callsDeviceHeartBean }
    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isSearching: Bool { !trimmed.isEmpty || quickFilter != nil }

    private var candidates: [Recording] {
        library.recordings.filter { library.includes($0, in: .all) }
    }

    private var results: [SearchResult] {
        candidates.compactMap { r in
            if let f = quickFilter, !library.includes(r, status: f) { return nil }
            if trimmed.isEmpty { return SearchResult(recording: r, hit: nil) }
            guard let hit = library.search(r, trimmed) else { return nil }
            return SearchResult(recording: r, hit: hit)
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    searchField
                    if let f = quickFilter {
                        BeanFilterChip(f.label, isSelected: true) { quickFilter = nil }
                            .accessibilityHint("Clear filter")
                            .padding(.top, 8)
                    }
                    if isSearching {
                        resultList
                    } else {
                        suggestions
                    }
                }
                .padding(.horizontal, BeanTheme.pageMargin)
                .padding(.top, 10)
                .padding(.bottom, 36)
            }
            .background(BeanTheme.canvas.ignoresSafeArea())
            .scrollEdgeEffectStyle(.soft, for: .all)
            .scrollDismissesKeyboard(.interactively)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Text("Search")
                        .font(BeanTheme.title)
                        .foregroundStyle(BeanTheme.ink)
                        .fixedSize()
                        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                        .accessibilityAddTraits(.isHeader)
                }
                .sharedBackgroundVisibility(.hidden)
            }
            .navigationDestination(for: LibraryRoute.self) { route in
                switch route {
                case let .recording(id): RecordingDetail(library: library, id: id, query: trimmed)
                case .storage: StorageView(library: library)
                case .words: WordListView()
                }
            }
            .task {
                library.notes.preload(library.recordings.map(\.id))
                demoRoute()
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(BeanTheme.inkTertiary)
                .accessibilityHidden(true)
            TextField("Search words, people, titles", text: $query,
                      prompt: Text("Search words, people, titles").foregroundStyle(BeanTheme.inkTertiary))
                .font(BeanTheme.body)
                .foregroundStyle(BeanTheme.ink)
                .focused($fieldFocused)
                .submitLabel(.search)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark")
                        .foregroundStyle(BeanTheme.inkTertiary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear")
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, query.isEmpty ? 16 : 4)
        .frame(minHeight: 48)
        .background(BeanTheme.well, in: Capsule())
        .contentShape(Capsule())
        .onTapGesture { fieldFocused = true }
    }

    // MARK: - 没输入时

    private var suggestions: some View {
        VStack(alignment: .leading, spacing: 0) {
            shortcuts
                .padding(.top, 16)
            people
            recentMarks
        }
    }

    private var shortcuts: some View {
        let all = candidates
        let marks = all.reduce(0) { $0 + ($1.downloaded ? library.marks($1.id).count : 0) }
        let todos = all.reduce(0) { $0 + library.notes.openTodos($1.id).count }
        let summaries = all.filter { library.includes($0, status: .summarized) }.count
        let waiting = all.filter { !$0.downloaded }.count
        return VStack(spacing: 0) {
            shortcut("flag.fill", tint: BeanTheme.mark, title: "Moments you marked", count: marks, filter: .marked)
            BeanHairline()
            shortcut("square", title: "Open to-dos", count: todos, filter: .todos)
            BeanHairline()
            shortcut("doc.text", title: "Recordings with a summary", count: summaries, filter: .summarized)
            if waiting > 0 {
                BeanHairline()
                shortcut("arrow.down.circle", title: "On recorder", count: waiting, filter: .onRecorder)
            }
        }
    }

    private func shortcut(_ icon: String, tint: Color = BeanTheme.inkSecondary, title: LocalizedStringKey,
                          count: Int, filter: StatusFilter) -> some View {
        Button {
            fieldFocused = false
            quickFilter = filter
        } label: {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .foregroundStyle(tint)
                    .frame(width: 22)
                    .accessibilityHidden(true)
                Text(title)
                    .font(BeanTheme.body)
                    .foregroundStyle(BeanTheme.ink)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Text(verbatim: "\(count)")
                    .font(BeanTheme.body.monospacedDigit())
                    .foregroundStyle(BeanTheme.inkSecondary)
                Image(systemName: "chevron.right")
                    .font(BeanTheme.footnote.weight(.semibold))
                    .foregroundStyle(BeanTheme.inkTertiary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 54)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// 最近两周日记里提到的人
    private var recentPeople: [String] {
        var seen = Set<String>()
        var out: [String] = []
        let b = library.dayBoundary
        let today = b.day(of: Date())
        for offset in 0..<14 {
            let d = b.day(today, offsetBy: -offset)
            if let diary = library.notes.diary.day(d)?.diary {
                for p in diary.people where seen.insert(p.name).inserted {
                    out.append(p.name)
                    if out.count >= 12 { return out }
                }
            }
        }
        return out
    }

    @ViewBuilder private var people: some View {
        let names = recentPeople
        if !names.isEmpty {
            BeanSectionHeader("Recently mentioned")
                .padding(.top, 26)
            FlowLayout(spacing: 8) {
                ForEach(names, id: \.self) { name in
                    BeanFilterChip(verbatim: name) {
                        fieldFocused = false
                        query = name
                    }
                }
            }
            .padding(.top, 8)
        }
    }

    @ViewBuilder private var recentMarks: some View {
        let marked = Array(candidates.filter { $0.downloaded && !library.marks($0.id).isEmpty }.prefix(4))
        if !marked.isEmpty {
            BeanSectionHeader("Recent marks")
                .padding(.top, 30)
                .padding(.bottom, 4)
            ForEach(marked) { r in
                NavigationLink(value: LibraryRoute.recording(r.id)) {
                    markRow(r)
                }
                .buttonStyle(.plain)
                if r.id != marked.last?.id { BeanHairline(leading: 62) }
            }
        }
    }

    private func markRow(_ r: Recording) -> some View {
        let mark = library.marks(r.id).first ?? 0
        let clock = BeanFormat.playbackClock(mark)
        let title = library.listTitle(r)
        return BeanTimeRow(time: library.shortDay(r.start), columnWidth: 62) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: sentence(in: r, at: mark) ?? title)
                    .font(BeanTheme.body)
                    .foregroundStyle(BeanTheme.ink)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                Text("\(title), \(clock)")
                    .font(BeanTheme.footnote.monospacedDigit())
                    .foregroundStyle(BeanTheme.inkTertiary)
            }
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    /// 某个时间点上正在说的那一句（读的时候显示的版本）
    private func sentence(in r: Recording, at time: Double) -> String? {
        guard r.transcribed else { return nil }
        let segments = library.transcript(r.id)
        guard !segments.isEmpty else { return nil }
        let shown = library.readingLines(r.id)
        let i = segments.lastIndex { $0.start <= time } ?? 0
        let text = shown[i].isEmpty ? segments[i].text : shown[i]
        return text.isEmpty ? nil : text
    }

    // MARK: - 结果

    @ViewBuilder private var resultList: some View {
        let found = results
        if found.isEmpty {
            emptyState
        } else {
            Text(verbatim: countText(found))
                .font(BeanTheme.note.monospacedDigit())
                .foregroundStyle(BeanTheme.inkSecondary)
                .padding(.top, 16)
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(found) { result in
                    NavigationLink(value: LibraryRoute.recording(result.recording.id)) {
                        resultRow(result)
                    }
                    .buttonStyle(.plain)
                    .task { await library.loadPeaks(result.recording.id) }
                    if result.id != found.last?.id { BeanHairline() }
                }
            }
        }
    }

    private func countText(_ found: [SearchResult]) -> String {
        let recordings = found.count
        guard !trimmed.isEmpty else {
            return recordings == 1 ? String(localized: "1 recording") : String(localized: "\(recordings) recordings")
        }
        let places = found.reduce(0) { $0 + ($1.hit?.count ?? 0) }
        if recordings == 1 {
            return places == 1 ? String(localized: "1 match in 1 recording")
                               : String(localized: "\(places) matches in 1 recording")
        }
        return String(localized: "\(places) matches in \(recordings) recordings")
    }

    private func resultRow(_ result: SearchResult) -> some View {
        let r = result.recording
        let places = result.hit?.count ?? 0
        let date = "\(library.shortDay(r.start, numeric: false)) \(BeanFormat.clockTime(r.start))"
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(Highlight.text(library.listTitle(r), trimmed))
                    .font(BeanTheme.rowTitle)
                    .foregroundStyle(BeanTheme.ink)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if places > 0 {
                    Text(verbatim: places == 1 ? String(localized: "1 match") : String(localized: "\(places) matches"))
                        .font(BeanTheme.footnote.monospacedDigit())
                        .foregroundStyle(BeanTheme.inkTertiary)
                }
            }
            Text(verbatim: date)
                .font(BeanTheme.footnote.monospacedDigit())
                .foregroundStyle(BeanTheme.inkTertiary)
            resultWave(result)
            resultLine(result)
                .padding(.top, 4)
        }
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    /// 命中位置的小声波。按「标记过的时刻」看时改为在标记处点黄点
    @ViewBuilder private func resultWave(_ result: SearchResult) -> some View {
        let r = result.recording
        let times = result.hit?.times ?? []
        if !times.isEmpty {
            let spoken = times.map { BeanFormat.playbackClock($0) }.formatted(.list(type: .and))
            SpeechWave(bars: MiniWaves.recording(r, library: library, hits: times), barHeight: 22, barWidth: 3,
                       reserveMarkTrack: false, accessibilitySummary: String(localized: "Matches at \(spoken)"))
        } else if trimmed.isEmpty, quickFilter == .marked {
            let marks = library.marks(r.id)
            let dotted = MiniWaves.recording(r, library: library, hits: marks).map { bar in
                SpeechWave.Bar(level: bar.level, tone: .quiet, marked: bar.tone == .accent)
            }
            let spoken = marks.map { BeanFormat.playbackClock($0) }.formatted(.list(type: .and))
            SpeechWave(bars: dotted, barHeight: 22, barWidth: 3,
                       accessibilitySummary: String(localized: "Marks at \(spoken)"))
        }
    }

    @ViewBuilder private func resultLine(_ result: SearchResult) -> some View {
        let r = result.recording
        if let text = result.hit?.text {
            line(quoted(text, time: result.hit?.start))
        } else if trimmed.isEmpty, quickFilter == .marked, let mark = library.marks(r.id).first,
                  let text = sentence(in: r, at: mark) {
            line(quoted(text, time: mark))
        } else if trimmed.isEmpty, quickFilter == .todos, let todo = library.notes.openTodos(r.id).first {
            line(AttributedString(todo))
        } else if let text = library.notes.cachedSummary(r.id)?.summary ?? library.snippet(r.id), !text.isEmpty {
            line(Highlight.text(Highlight.excerpt(text, around: trimmed), trimmed))
        }
    }

    private func line(_ text: AttributedString) -> some View {
        Text(text)
            .font(BeanTheme.note)
            .foregroundStyle(BeanTheme.ink)
            .lineSpacing(3)
            .lineLimit(3)
            .multilineTextAlignment(.leading)
    }

    private func quoted(_ text: String, time: Double?) -> AttributedString {
        var out = AttributedString("“")
        out += Highlight.text(Highlight.excerpt(text, around: trimmed), trimmed)
        out += AttributedString("”")
        if let time {
            // 不换行空格：时间跟着句尾换行。它单独落到下一行时，小一号的行高会让整行被截成「…」
            var stamp = AttributedString("\u{A0}\u{A0}" + BeanFormat.playbackClock(time))
            stamp.font = BeanTheme.footnote.monospacedDigit()
            stamp.foregroundColor = BeanTheme.inkTertiary
            out += stamp
        }
        return out
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.title)
                .foregroundStyle(BeanTheme.inkTertiary)
                .accessibilityHidden(true)
            Text("No matching memories")
                .font(BeanTheme.section)
                .foregroundStyle(BeanTheme.ink)
            Text("Try a different word, person's name, or clear the active filter.")
                .font(BeanTheme.note)
                .foregroundStyle(BeanTheme.inkSecondary)
                .multilineTextAlignment(.center)
            if quickFilter != nil {
                Button("Clear filter") { quickFilter = nil }
                    .buttonStyle(.beanQuiet(compact: true))
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 72)
    }

    // MARK: - 演示启动参数

    /// -search <词>、-searchFilter marked|todos|summarized|onRecorder，以及旧的 -library search:<词>
    private func demoRoute() {
        guard Flavor.isDemo, !routed else { return }
        routed = true
        let defaults = UserDefaults.standard
        if let q = defaults.string(forKey: "search") {
            query = q
        } else if let route = defaults.string(forKey: "library"), route.hasPrefix("search:") {
            query = String(route.dropFirst(7))
        }
        if let raw = defaults.string(forKey: "searchFilter") {
            quickFilter = StatusFilter(rawValue: raw)
        }
    }
}

private struct SearchResult: Identifiable {
    let recording: Recording
    let hit: SearchHit?
    var id: UInt32 { recording.id }
}
