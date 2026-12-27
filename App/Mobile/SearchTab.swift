// SPDX-License-Identifier: Apache-2.0

import OpenBeanLibrary
import OpenBeanVoice
import SwiftUI

/// Dedicated iOS 27 `Tab(role: .search)` — instant recall across every recording,
/// summary, transcript sentence, marked moment, and person you've met.
struct SearchTab: View {
    let model: MobileModel
    @State private var query = ""
    @State private var quickFilter: StatusFilter? = nil
    @State private var path = NavigationPath()

    private var library: LibraryStore { model.library }
    private var heart: Bool { model.settings.mode.callsDeviceHeartBean }
    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isSearching: Bool { !trimmed.isEmpty || quickFilter != nil }

    private var results: [(recording: Recording, hit: SearchHit?)] {
        library.recordings.compactMap { r in
            guard library.includes(r, in: .all) else { return nil }
            if let f = quickFilter, !library.includes(r, status: f) { return nil }
            if !trimmed.isEmpty {
                guard let hit = library.search(r, trimmed) else { return nil }
                return (r, hit)
            }
            return (r, nil)
        }
    }

    /// Unique people names collected from recent diaries for one-tap recall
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

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if !isSearching {
                        discoveryView
                    } else if results.isEmpty {
                        emptySearchCard
                    } else {
                        resultsView
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 10)
                .padding(.bottom, 36)
            }
            .background(BeanTheme.canvas.ignoresSafeArea())
            .scrollEdgeEffectStyle(.soft, for: .all)
            .navigationTitle("Search")
            .searchable(text: $query, prompt: Text("Search words, people, moments…"))
            .navigationDestination(for: LibraryRoute.self) { route in
                switch route {
                case let .recording(id): RecordingDetail(library: library, id: id, query: trimmed)
                case .storage: StorageView(library: library)
                case .words: WordListView()
                }
            }
            .task { library.notes.preload(library.recordings.map(\.id)) }
        }
    }

    // MARK: - Discovery (Empty Search State)

    private var discoveryView: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 10) {
                SectionKicker(title: "Quick recall")
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    recallTile(icon: "flag.fill", color: BeanTheme.ochre, title: "Marked moments",
                               count: library.recordings.filter { library.includes($0, status: .marked) }.count) {
                        quickFilter = .marked
                    }
                    recallTile(icon: "checklist", color: BeanTheme.signal, title: "Open to-dos",
                               count: library.recordings.filter { library.includes($0, status: .todos) }.count) {
                        quickFilter = .todos
                    }
                    recallTile(icon: "sparkles", color: BeanTheme.slate, title: "Summarised",
                               count: library.recordings.filter { library.includes($0, status: .summarized) }.count) {
                        quickFilter = .summarized
                    }
                    recallTile(icon: "arrow.up.circle", color: BeanTheme.teal, title: "Upload queue",
                               count: library.recordings.filter { library.includes($0, status: .uploadPending) }.count) {
                        quickFilter = .uploadPending
                    }
                }
            }

            if !recentPeople.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionKicker(title: "People you talked with")
                    EditorialCard(padding: 16) {
                        FlowLayout(spacing: 8) {
                            ForEach(recentPeople, id: \.self) { person in
                                Button {
                                    query = person
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: "person.fill")
                                            .font(.caption2)
                                            .foregroundStyle(BeanTheme.inkTertiary)
                                        Text(verbatim: person)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(BeanTheme.ink)
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(BeanTheme.well, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }

            let marked = library.recordings.filter { !$0.isDictation && $0.downloaded && !library.marks($0.id).isEmpty }.prefix(4)
            if !marked.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionKicker(title: "Recently marked")
                    VStack(spacing: 10) {
                        ForEach(Array(marked)) { r in
                            NavigationLink(value: LibraryRoute.recording(r.id)) {
                                EditorialCard(padding: 15) {
                                    HStack(spacing: 12) {
                                        Image(systemName: "flag.fill")
                                            .foregroundStyle(BeanTheme.ochre)
                                            .frame(width: 24)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(library.listTitle(r))
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(BeanTheme.ink)
                                                .lineLimit(1)
                                            Text("\(r.start.formatted(date: .abbreviated, time: .shortened)) · \(library.marks(r.id).count) marks")
                                                .font(.caption)
                                                .foregroundStyle(BeanTheme.inkSecondary)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(BeanTheme.inkTertiary)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private func recallTile(icon: String, color: Color, title: LocalizedStringKey, count: Int, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            EditorialCard(padding: 15) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Image(systemName: icon)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(color)
                        Spacer()
                        Text("\(count)")
                            .font(.subheadline.monospacedDigit().weight(.semibold))
                            .foregroundStyle(BeanTheme.inkSecondary)
                    }
                    Text(title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(BeanTheme.ink)
                        .lineLimit(1)
                }
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - Search Results

    private var resultsView: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let f = quickFilter {
                HStack {
                    HStack(spacing: 6) {
                        Image(systemName: f.icon).imageScale(.small)
                        Text(f.label(heart: heart))
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(BeanTheme.canvas)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(BeanTheme.ink, in: Capsule())

                    Button("Clear") { quickFilter = nil }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BeanTheme.signal)
                    Spacer()
                    Text("\(results.count) results")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(BeanTheme.inkSecondary)
                }
            } else {
                SectionKicker(title: "Matches", trailing: "\(results.count)")
            }

            VStack(spacing: 12) {
                ForEach(results, id: \.recording.id) { entry in
                    NavigationLink(value: LibraryRoute.recording(entry.recording.id)) {
                        EditorialCard(padding: 16) {
                            RecordingRow(library: library, recording: entry.recording, hit: entry.hit, query: trimmed, heart: heart)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var emptySearchCard: some View {
        EditorialCard(padding: 24) {
            VStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.title)
                    .foregroundStyle(BeanTheme.inkTertiary)
                Text("No matching memories")
                    .font(BeanTheme.editorialHeading)
                    .foregroundStyle(BeanTheme.ink)
                Text("Try a different word, person's name, or clear the active filter.")
                    .font(.subheadline)
                    .foregroundStyle(BeanTheme.inkSecondary)
                    .multilineTextAlignment(.center)
                if quickFilter != nil {
                    Button("Clear filter") { quickFilter = nil }
                        .buttonStyle(.glass)
                        .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }
}
