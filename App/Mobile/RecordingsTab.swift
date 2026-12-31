// SPDX-License-Identifier: Apache-2.0

import OpenBeanLibrary
import OpenBeanVoice
import SwiftUI

/// 记忆：按天分组的时间行，常用筛选做成一行胶囊；还在录音豆上的录音按天收进一张卡片。
/// 多选删除、静音短片段、存储空间和词表都在这里
struct RecordingsTab: View {
    let library: LibraryStore
    @State private var status = StatusFilter.all
    @State private var path = NavigationPath()
    @State private var selecting = false
    @State private var selection = Set<UInt32>()
    @State private var confirmDelete = false
    @State private var confirmDeleteSilent = false
    @State private var showSilentClips = false
    @State private var openedDays = Set<Date>()
    @State private var routed = false
    /// 只有演示启动参数 -library open:N:词 会填：让详情定位到这个词
    @State private var demoQuery = ""
    @State private var filterHaptic = 0
    @Bindable private var router = MobileRouter.shared
    @Namespace private var zoomNamespace
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var heart: Bool { library.settings.mode.callsDeviceHeartBean }

    private var filtered: [Recording] {
        library.recordings.filter { library.includes($0, in: .all) && library.includes($0, status: status) }
    }

    var body: some View {
        let all = filtered
        let silent = status == .all ? all.filter { library.isAccidentalBlank($0) } : []
        let silentIDs = Set(silent.map(\.id))
        let visible = showSilentClips ? all : all.filter { !silentIDs.contains($0.id) }
        NavigationStack(path: $path) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    header(all)
                    if visible.isEmpty && silent.isEmpty {
                        emptyState
                    } else {
                        daySections(visible)
                        if !silent.isEmpty {
                            silentClipsFooter(silent)
                        }
                    }
                }
                .padding(.horizontal, BeanTheme.pageMargin)
                .padding(.bottom, 36)
            }
            .background(BeanTheme.canvas.ignoresSafeArea())
            .scrollEdgeEffectStyle(.soft, for: .all)
            .refreshable { await refresh() }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar(visible.map(\.id)) }
            .navigationDestination(for: LibraryRoute.self) { route in
                destination(route)
            }
            .confirmationDialog(deleteTitle, isPresented: $confirmDelete, titleVisibility: .visible) {
                Button(deleteButton, role: .destructive) { deleteSelected() }
            } message: {
                Text(DeleteText.message(library.recordings.filter { selection.contains($0.id) }, heart: heart))
            }
            .confirmationDialog(
                String(localized: "Delete \(silent.count) silent clips from this iPhone?"),
                isPresented: $confirmDeleteSilent,
                titleVisibility: .visible
            ) {
                Button(String(localized: "Delete silent clips"), role: .destructive) { delete(silentIDs) }
            } message: {
                Text("Short empty recordings with no transcript or marks will be removed from this iPhone.")
            }
            .sensoryFeedback(.selection, trigger: filterHaptic)
            .onChange(of: confirmDelete) { _, shown in
                if !shown, !selecting { selection = [] }
            }
            .task {
                library.notes.preload(library.recordings.map(\.id))
                demoRoute()
                openRouted(router.openRecordingId)
            }
            .onChange(of: router.openRecordingId) { _, id in
                openRouted(id)
            }
        }
    }

    @ViewBuilder
    private func destination(_ route: LibraryRoute) -> some View {
        switch route {
        case let .recording(id):
            if Probe.value("probeGuard") == "plain" {
                RecordingDetail(library: library, id: id, query: demoQuery)
            } else {
            RecordingDetail(library: library, id: id, query: demoQuery)
                .navigationTransition(.zoom(sourceID: id, in: zoomNamespace))
            }
        case .storage: StorageView(library: library)
        case .words: WordListView()
        }
    }

    private func openRouted(_ id: UInt32?) {
        guard let id else { return }
        router.openRecordingId = nil
        path.append(LibraryRoute.recording(id))
    }

    // MARK: - 页头

    private func header(_ all: [Recording]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: totalText(all))
                .font(BeanTheme.note.monospacedDigit())
                .foregroundStyle(BeanTheme.inkSecondary)
            filterChips
        }
        .padding(.top, 4)
    }

    private func totalText(_ all: [Recording]) -> String {
        let duration = BeanFormat.duration(all.reduce(0.0) { $0 + $1.duration })
        if all.isEmpty { return String(localized: "No recordings yet") }
        if all.count == 1 { return String(localized: "1 recording, \(duration) in total") }
        return String(localized: "\(all.count) recordings, \(duration) in total")
    }

    private var filterChips: some View {
        let shown = StatusFilter.chips + (StatusFilter.menu.contains(status) ? [status] : [])
        return ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(shown) { f in
                    BeanFilterChip(f.label, isSelected: status == f) { choose(f) }
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    private func animate(_ animation: Animation = .default, _ changes: () -> Void) {
        if reduceMotion { changes() } else { withAnimation(animation, changes) }
    }

    private func choose(_ f: StatusFilter) {
        filterHaptic += 1
        animate(.snappy) { status = f }
    }

    // MARK: - 按天分组

    private func daySections(_ items: [Recording]) -> some View {
        let sections = library.daySections(items)
        return ForEach(sections, id: \.day) { section in
            daySection(section.day, items: section.items)
                .padding(.top, section.day == sections.first?.day ? 22 : 18)
        }
    }

    private func daySection(_ day: Date, items: [Recording]) -> some View {
        // 多选和「在录音豆上」筛选时每一条都直接列出来
        let inline = selecting || status == .onRecorder
        let waiting = inline ? [] : items.filter { !$0.downloaded }
        let rows = inline ? items : items.filter(\.downloaded)
        return VStack(alignment: .leading, spacing: 0) {
            dayHeader(day, count: items.count, duration: items.reduce(0.0) { $0 + $1.duration })
            if !waiting.isEmpty {
                waitingCard(waiting, day: day)
                    .padding(.top, 10)
                if openedDays.contains(day) {
                    rowList(waiting)
                    if !rows.isEmpty { BeanHairline(leading: hairlineInset) }
                }
            }
            rowList(rows)
        }
    }

    private func dayHeader(_ day: Date, count: Int, duration: Double) -> some View {
        let heading = library.dayHeading(day)
        let total = BeanFormat.duration(duration)
        let summary = count == 1 ? String(localized: "1 recording, \(total) in total")
            : String(localized: "\(count) recordings, \(total) in total")
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: heading.title)
                    .font(BeanTheme.section)
                    .foregroundStyle(BeanTheme.ink)
                Text(verbatim: heading.detail)
                    .font(BeanTheme.note)
                    .foregroundStyle(BeanTheme.inkSecondary)
            }
            if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
            SpeechWave(bars: MiniWaves.day(day, library: library), barHeight: 16, barWidth: 2,
                       reserveMarkTrack: false, accessibilitySummary: summary)
                .frame(width: 120)
        }
        .frame(minHeight: 32)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var hairlineInset: CGFloat {
        if typeSize.isAccessibilitySize { return 0 }
        return BeanTheme.timeColumnWidth + (selecting ? 34 : 0)
    }

    private func rowList(_ items: [Recording]) -> some View {
        ForEach(items) { r in
            rowItem(r)
            if r.id != items.last?.id { BeanHairline(leading: hairlineInset) }
        }
    }

    @ViewBuilder
    private func rowItem(_ r: Recording) -> some View {
        if selecting {
            let checked = selection.contains(r.id)
            Button {
                if checked { selection.remove(r.id) } else { selection.insert(r.id) }
            } label: {
                HStack(alignment: .top, spacing: 12) {
                    MemoryCheckbox(checked: checked)
                        .padding(.top, 14)
                    MemoryRow(library: library, recording: r)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(checked ? .isSelected : [])
        } else {
            NavigationLink(value: LibraryRoute.recording(r.id)) {
                MemoryRow(library: library, recording: r)
                    .contentShape(Rectangle())
                    .matchedTransitionSource(id: r.id, in: zoomNamespace)
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button("Delete from this iPhone", systemImage: "trash", role: .destructive) {
                    selection = [r.id]
                    confirmDelete = true
                }
            }
        }
    }

    // MARK: - 还在录音豆上

    private func waitingCard(_ items: [Recording], day: Date) -> some View {
        let opened = openedDays.contains(day)
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Button {
                animate(.snappy) {
                    if opened { openedDays.remove(day) } else { openedDays.insert(day) }
                }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("\(items.count) still on the recorder")
                            .font(BeanTheme.note.weight(.semibold).monospacedDigit())
                            .foregroundStyle(BeanTheme.ink)
                        Image(systemName: opened ? "chevron.up" : "chevron.down")
                            .font(BeanTheme.footnote)
                            .foregroundStyle(BeanTheme.inkTertiary)
                    }
                    Text(verbatim: syncNote)
                        .font(BeanTheme.footnote.monospacedDigit())
                        .foregroundStyle(BeanTheme.inkTertiary)
                        .multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(opened ? Text("Hides the recordings") : Text("Shows the recordings"))
            syncButton(items.map(\.id))
        }
        .padding(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 8))
        .background(BeanTheme.well, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    /// 卡片第二行：按现在的同步状态说下一步会发生什么
    private var syncNote: String {
        switch library.sync {
        case let .downloading(_, done, total, _, _):
            return String(localized: "Syncing \(done + 1) of \(total)")
        case let .failed(why):
            return why
        default:
            break
        }
        if library.syncRunning { return String(localized: "Syncing…") }
        if !MobileModel.shared.device.isReady { return String(localized: "Connect the recorder to sync them") }
        if !library.settings.mode.autoSync { return String(localized: "Automatic sync is off") }
        return String(localized: "Put it back in the case to sync automatically")
    }

    @ViewBuilder
    private func syncButton(_ ids: [UInt32]) -> some View {
        if library.syncRunning {
            ProgressView()
                .frame(width: 44, height: 44)
        } else {
            Button {
                if MobileModel.shared.device.isReady {
                    Task { await library.syncAll(ids: ids) }
                } else {
                    MobileModel.shared.connect()
                }
            } label: {
                Text(verbatim: syncButtonTitle)
                    .font(BeanTheme.note.weight(.semibold))
                    .foregroundStyle(BeanTheme.ink)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .background(BeanTheme.raised, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    private var syncButtonTitle: String {
        if !MobileModel.shared.device.isReady { return String(localized: "Connect") }
        if case .failed = library.sync { return String(localized: "Try again") }
        return String(localized: "Sync now")
    }

    // MARK: - 工具栏

    @ToolbarContentBuilder
    private func toolbar(_ ids: [UInt32]) -> some ToolbarContent {
        if selecting {
            ToolbarItem(placement: .topBarLeading) {
                Button(selection.count == ids.count && !ids.isEmpty ? "Deselect all" : "Select all") {
                    selection = selection.count == ids.count ? [] : Set(ids)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Delete (\(selection.count))", role: .destructive) { confirmDelete = true }
                    .foregroundStyle(BeanTheme.signalText)
                    .disabled(selection.isEmpty)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { animate { selecting = false; selection = [] } }
            }
        } else {
            ToolbarItem(placement: .topBarLeading) {
                Text("Memories")
                    .font(BeanTheme.title)
                    .foregroundStyle(BeanTheme.ink)
                    .fixedSize()
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                    .accessibilityAddTraits(.isHeader)
            }
            .sharedBackgroundVisibility(.hidden)
            ToolbarItem(placement: .topBarTrailing) {
                moreMenu(empty: ids.isEmpty)
            }
        }
    }

    private func moreMenu(empty: Bool) -> some View {
        Menu {
            Button("Select", systemImage: "checkmark.circle") { animate { selecting = true } }
                .disabled(empty)
            Section {
                ForEach(StatusFilter.menu) { f in
                    Toggle(isOn: Binding(get: { status == f }, set: { choose($0 ? f : .all) })) {
                        Label(f.label, systemImage: f.icon)
                    }
                }
            }
            Section {
                NavigationLink(value: LibraryRoute.storage) { Label("Storage", systemImage: "internaldrive") }
                NavigationLink(value: LibraryRoute.words) { Label("Personal word list", systemImage: "character.book.closed") }
                Button("Open recorder details", systemImage: "circle.circle") { router.showBeanSheet = true }
            }
        } label: {
            Label("More", systemImage: "ellipsis")
        }
    }

    // MARK: - 静音短片段和空状态

    private func silentClipsFooter(_ items: [Recording]) -> some View {
        HStack(spacing: 12) {
            BeanFilterChip(verbatim: showSilentClips
                           ? String(localized: "Hide \(items.count) silent clips")
                           : String(localized: "\(items.count) silent clips hidden")) {
                animate(.snappy) { showSilentClips.toggle() }
            }
            Spacer(minLength: 0)
            Button(role: .destructive) {
                confirmDeleteSilent = true
            } label: {
                Text("Delete all")
                    .font(BeanTheme.note.weight(.semibold))
                    .foregroundStyle(BeanTheme.signalText)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.top, 16)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: status == .all ? "waveform" : status.icon)
                .font(.title)
                .foregroundStyle(BeanTheme.inkTertiary)
                .accessibilityHidden(true)
            Text(status == .all ? "No recordings yet" : "Nothing matches this filter")
                .font(BeanTheme.section)
                .foregroundStyle(BeanTheme.ink)
            Text(status == .all
                 ? "Recordings synced from your recorder appear here."
                 : "Try switching back to All recordings.")
                .font(BeanTheme.note)
                .foregroundStyle(BeanTheme.inkSecondary)
                .multilineTextAlignment(.center)
            if status != .all {
                Button("Show all recordings") { choose(.all) }
                    .buttonStyle(.beanQuiet(compact: true))
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 72)
    }

    // MARK: - 删除和刷新

    private var deleteTitle: String {
        selection.count == 1 ? String(localized: "Delete this recording from this iPhone?")
                             : String(localized: "Delete \(selection.count) recordings from this iPhone?")
    }

    private var deleteButton: String {
        selection.count == 1 ? String(localized: "Delete") : String(localized: "Delete \(selection.count)")
    }

    private func delete(_ ids: Set<UInt32>) {
        Playback.shared.forget(ids)
        for id in ids { library.deleteLocal(id) }
        showSilentClips = false
    }

    private func deleteSelected() {
        delete(selection)
        selection = []
        animate { selecting = false }
    }

    private func refresh() async {
        library.notes.preload(library.recordings.map(\.id))
        if !Flavor.isFake { await library.refreshDeviceList() }
    }

    // MARK: - 演示启动参数

    private func demoRoute() {
        guard Flavor.isFake, !routed else { return }
        routed = true
        DemoLibrary.prepare(library)
        guard let route = UserDefaults.standard.string(forKey: "library") else { return }
        let all = library.recordings.filter { library.includes($0, in: .all) }
        switch route {
        case "select", "delete":
            selecting = true
            selection = Set(all.filter(\.downloaded).prefix(3).map(\.id))
            if route == "delete" { confirmDelete = true }
        case "storage": path.append(LibraryRoute.storage)
        case "words": path.append(LibraryRoute.words)
        // 查询词由 SearchTab 自己读同一个启动参数
        case let s where s.hasPrefix("search:"): router.tab = .search
        case let s where s.hasPrefix("filter:"): status = StatusFilter(rawValue: String(s.dropFirst(7))) ?? .all
        case let s where s.hasPrefix("title:"):
            if let r = all.first(where: { library.listTitle($0).hasPrefix(s.dropFirst(6)) }) { path.append(LibraryRoute.recording(r.id)) }
        case let s where s.hasPrefix("open:"):
            let rest = s.dropFirst(5).split(separator: ":")
            if let n = rest.first.flatMap({ Int($0) }), n < all.count {
                if rest.count > 1 { demoQuery = String(rest[1]) }
                path.append(LibraryRoute.recording(all[n].id))
            }
        default: break
        }
    }
}

enum LibraryRoute: Hashable {
    case recording(UInt32)
    case storage
    case words
}

enum DeleteText {
    static func message(_ rs: [Recording], heart: Bool) -> String {
        var lines: [String] = []
        let onDevice = rs.filter { $0.onDevice && $0.downloaded }.count
        let noAudio = rs.filter(\.audioRemoved).count
        if rs.count == 1, let r = rs.first {
            if r.audioRemoved {
                lines.append(String(localized: "Its audio was already removed under all-day journal audio retention; this deletes the transcript, summary and to-dos left on this iPhone."))
            } else {
                lines.append(String(localized: "This deletes the audio, transcript, summary and to-dos on this iPhone."))
            }
        } else {
            lines.append(String(localized: "This deletes their audio, transcripts, summaries and to-dos on this iPhone."))
            if noAudio > 0 { lines.append(String(localized: "\(noAudio) of them only have a transcript left: their audio was removed under all-day journal audio retention.")) }
        }
        if onDevice > 0 {
            lines.append(String(localized: "Recordings still on the recorder stay there and download again on the next sync."))
        }
        lines.append(String(localized: "This cannot be undone."))
        return lines.joined(separator: " ")
    }
}
