// SPDX-License-Identifier: Apache-2.0

import OpenBeanKit
import OpenBeanLibrary
import Observation
import SwiftUI

// MARK: - 导航

enum MainSection: String, CaseIterable, Identifiable, Hashable {
    case heart, library, dictation, recorder, settings
    var id: String { rawValue }
    /// 侧栏仅保留三个纯净的核心空间：Today（⌘1）、Memories（⌘2）、Microphone（⌘3）。
    /// 硬件详情通过底部卡片弹窗打开（⌘4），设置通过原生 Settings 窗口打开（⌘,）。
    static let pages: [MainSection] = [.heart, .library, .dictation]
    /// 链接里的名字兼容旧版本
    init?(link: String) {
        if link == "overview" || link == "today" { self = .heart; return }
        if link == "memories" { self = .library; return }
        if link == "microphone" || link == "mic" { self = .dictation; return }
        self.init(rawValue: link)
    }
    func title(heart: Bool) -> LocalizedStringKey {
        switch self {
        case .heart: return "Today"
        case .library: return "Memories"
        case .dictation: return "Microphone"
        case .recorder: return "Bean"
        case .settings: return "Settings"
        }
    }
    var icon: String {
        switch self {
        case .heart: return "sun.max"
        case .library: return "waveform"
        case .dictation: return "waveform.and.mic"
        case .recorder: return "mic"
        case .settings: return "gearshape"
        }
    }
    var hasModuleSettings: Bool { false }
}

/// 原生 Settings 窗口的 5 个清晰分页
enum SettingsTab: String, CaseIterable, Identifiable, Hashable {
    case general
    case microphone
    case intelligence
    case syncPrivacy
    case assistants

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .general: return "General"
        case .microphone: return "Microphone"
        case .intelligence: return "Intelligence"
        case .syncPrivacy: return "Sync & Privacy"
        case .assistants: return "Assistants"
        }
    }

    var icon: String {
        switch self {
        case .general: return "gearshape"
        case .microphone: return "mic"
        case .intelligence: return "sparkles"
        case .syncPrivacy: return "arrow.triangle.2.circlepath"
        case .assistants: return "terminal"
        }
    }
}

@MainActor @Observable
final class Navigator {
    var section: MainSection = .heart
    /// Today 看的是哪一天（那个日历日的 0 点）；nil = 今天
    var day: Date?
    /// 保留兼容性（旧预览/脚本）
    var showingSettings: Set<MainSection> = []
    /// Settings 窗口当前分页
    var settingsTab: SettingsTab = .general
    /// 设置要翻到的那一组（ScrollViewReader id）
    var settingsAnchor: String?
    /// 刚从别处跳过来的录音：那一行亮一下
    var flash: UInt32?
    /// Today 右侧滑出式检视器当前查看的录音
    var inspectedRecordingId: UInt32?
    var inspectedSeekTime: Double?
    /// 本周回顾弹窗
    var showingWeeklyReview = false
    /// 全局 ⌘K 命令面板
    var showingCommandPalette = false

    func goHome(_ mode: ModeDefaults) {
        section = .heart
        showingSettings.remove(.heart)
        day = nil
    }

    func inspect(_ id: UInt32, seek: Double? = nil) {
        inspectedSeekTime = seek
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            inspectedRecordingId = id
        }
    }

    func closeInspector() {
        withAnimation(.easeOut(duration: 0.18)) {
            inspectedRecordingId = nil
            inspectedSeekTime = nil
        }
    }

    /// 打开某处的设置（映射至统一 Settings 窗口的分页或硬件弹窗）
    func open(_ route: SettingsRoute) {
        switch route {
        case .heart:
            settingsTab = .intelligence
            settingsAnchor = nil
        case let .voiceTyping(cleanUp):
            if cleanUp {
                settingsTab = .intelligence
                settingsAnchor = SettingsAnchor.cleanUp
            } else {
                settingsTab = .microphone
                settingsAnchor = nil
            }
        case .recorder:
            section = .recorder
            settingsAnchor = SettingsAnchor.recorderSync
        case let .general(group):
            switch group {
            case .top, .about:
                settingsTab = .general
            case .library:
                settingsTab = .intelligence
            case .agents:
                settingsTab = .assistants
            }
            settingsAnchor = group == .top ? nil : group.rawValue
        }
    }

    func showsSettings(_ s: MainSection) -> Bool { showingSettings.contains(s) }

    func toggleSettings(_ s: MainSection) {
        if showingSettings.contains(s) { showingSettings.remove(s) } else { showingSettings.insert(s) }
    }

    func show(recording id: UInt32, in library: LibraryStore) {
        if let r = library.recordings.first(where: { $0.id == id }), !library.includes(r, in: library.filter) { library.filter = .all }
        library.selection = id
        section = .library
        flash = id
        Task {
            try? await Task.sleep(for: .milliseconds(220))
            withAnimation(.easeOut(duration: 0.6)) { if self.flash == id { self.flash = nil } }
        }
    }
}

/// 设置页里可以直接翻到的几组（ScrollViewReader 的 id）
enum SettingsAnchor {
    static let cleanUp = "cleanUp"
    static let recorderSync = "recorderSync"
}

// MARK: - 主窗口：侧栏导航 + 页面（同级页面原地淡入淡出，不横向推入）

struct MainView: View {
    let model: AppModel
    @State private var columns = NavigationSplitViewVisibility.all
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        @Bindable var nav = model.nav
        ZStack {
            NavigationSplitView(columnVisibility: $columns) {
                NavSidebar(model: model, section: $nav.section)
                    .navigationSplitViewColumnWidth(min: 208, ideal: 224, max: 270)
            } detail: {
                page(nav.section)
                    .id(nav.section)
                    .transition(.opacity)
                    .overlay(alignment: .bottom) {
                        GlobalMiniPlayerBar(model: model)
                    }
                    .animation(.spring(response: 0.28, dampingFraction: 0.86), value: model.player.activeRecording?.id)
                    .toolbar {
                        ToolbarItem(placement: .primaryAction) {
                            Button {
                                withAnimation(.easeOut(duration: 0.14)) {
                                    model.nav.showingCommandPalette.toggle()
                                }
                            } label: {
                                Label("Search", systemImage: "magnifyingglass")
                            }
                            .help("Search & Commands (⌘K)")
                        }
                        ToolbarItem(placement: .primaryAction) {
                            SyncToolbarButton(device: model.device, library: model.library)
                        }
                    }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: nav.section)

            if nav.showingCommandPalette {
                CommandPaletteView(model: model) {
                    withAnimation(.easeOut(duration: 0.12)) {
                        nav.showingCommandPalette = false
                    }
                }
                .transition(.opacity)
                .zIndex(50)
            }
        }
        .animation(.easeOut(duration: 0.14), value: nav.showingCommandPalette)
        .tint(MacBeanTheme.accent)
        .frame(minWidth: 960, minHeight: 620)
        .background { shortcuts }
        .sheet(isPresented: $nav.showingWeeklyReview) {
            WeeklyReviewSheet(model: model)
        }
        .task { await model.library.refreshDeviceList(quiet: true) }
        .onAppear { NSApp.activate() }
    }

    @ViewBuilder private func page(_ s: MainSection) -> some View {
        switch s {
        case .heart: HeartPage(model: model)
        case .library: LibraryPage(model: model)
        case .dictation: DictationPage(model: model)
        case .recorder:
            DeviceView(device: model.device, dictation: model.dictation, library: model.library, settings: model.settings, liveListen: model.liveListen)
                .navigationTitle("Bean")
        case .settings: SettingsWindowView(model: model)
        }
    }

    /// ⌃⌘S 收起/展开侧栏（⌘1–⌘4、⌘,、⌘T 等已在原生菜单栏 OpenBeanCommands 中声明）
    private var shortcuts: some View {
        Button("") {
            withAnimation { columns = columns == .detailOnly ? .all : .detailOnly }
        }
        .keyboardShortcut("s", modifiers: [.command, .control])
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }
}

/// 侧栏里的一项：一个页面，或「录音」下面的一个筛选
enum SidebarTag: Hashable {
    case page(MainSection)
    case filter(LibraryStore.Filter)
}

struct NavSidebar: View {
    let model: AppModel
    @Binding var section: MainSection

    private var library: LibraryStore { model.library }
    private var pendingCount: Int { library.count(.onRecorder) }
    private var micLive: Bool {
        model.virtualMic.phase == .live || model.dictation.phase == .listening || model.dictation.phase == .starting
    }

    private var selection: Binding<MainSection?> {
        Binding(
            get: { section == .recorder || section == .settings ? nil : section },
            set: { s in if let s { section = s } }
        )
    }

    var body: some View {
        List(selection: selection) {
            ForEach(MainSection.pages) { s in
                HStack(spacing: 8) {
                    Label(s.title(heart: true), systemImage: s.icon)
                    Spacer(minLength: 0)
                    if s == .library && pendingCount > 0 {
                        Text("\(pendingCount)")
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(MacBeanTheme.accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(MacBeanTheme.accent.opacity(0.12)))
                    } else if s == .dictation && micLive {
                        Circle()
                            .fill(model.virtualMic.phase == .live ? MacBeanTheme.sage : MacBeanTheme.accent)
                            .frame(width: 7, height: 7)
                    }
                }
                .tag(s)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                MacHairline()
                    .padding(.horizontal, 12)
                HStack(spacing: 6) {
                    DeviceFooter(device: model.device, library: model.library, selected: section == .recorder) {
                        section = .recorder
                    }
                    SettingsIconButton {
                        model.openSettings(.general(.top))
                    }
                }
                .padding(.horizontal, 10)
            }
            .padding(.top, 6)
            .padding(.bottom, 10)
        }
        .task(id: library.recordings.count) {
            library.notes.preload(library.recordings.filter { $0.transcribed && !$0.isDictation }.map(\.id))
        }
    }
}

/// Quiet gear button tucked beside the Bean hardware card in the sidebar footer.
struct SettingsIconButton: View {
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "gearshape")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(hover ? MacBeanTheme.ink : MacBeanTheme.inkSecondary)
                .frame(width: 34, height: 44)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(hover ? MacBeanTheme.well : MacBeanTheme.surface.opacity(0.85))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(MacBeanTheme.hairline.opacity(0.8), lineWidth: 0.5)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help("Settings (⌘,)")
        .accessibilityLabel(Text("Settings"))
    }
}

/// 侧栏底部的「设置」：通用设置（各模块自己的设置在各自的页面里）。
/// 不放进上面的列表：它和模块不是一类，固定在底部、设备状态的上面，样子仿照侧栏的一行
struct SettingsSidebarRow: View {
    let selected: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Label("Settings", systemImage: "gearshape")
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(selected ? Color.primary.opacity(0.1) : hover ? Color.primary.opacity(0.05) : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .padding(.horizontal, 10)
        .help("Settings (⌘,)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// 侧栏底部：展示真实 D3200 迷你缩略图 + 连接状态/电量。点它切换右侧主视图到「录音豆」。
struct DeviceFooter: View {
    let device: DeviceController
    let library: LibraryStore
    var selected: Bool = false
    let open: () -> Void
    @State private var hover = false
    private var heart: Bool { library.settings.mode.callsDeviceHeartBean }

    var body: some View {
        let mode = MacBeanHardwareGlyph.mode(device: device, library: library)
        let finish = MacBeanFinish(color: device.info?.deviceColor)
        Button(action: open) {
            HStack(spacing: 8) {
                MacBeanHardwareGlyph(mode: mode, size: 28, finish: finish)
                VStack(alignment: .leading, spacing: 1) {
                    Text(device.deviceName)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(selected ? MacBeanTheme.accent : MacBeanTheme.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Text(DeviceFooter.status(device, library))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(mode == .recording ? MacBeanTheme.signal : mode == .attention ? MacBeanTheme.ochre : MacBeanTheme.inkSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(selected ? MacBeanTheme.accent : MacBeanTheme.inkTertiary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(selected ? MacBeanTheme.accent.opacity(0.14) : (hover ? MacBeanTheme.well : MacBeanTheme.surface.opacity(0.85)))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(selected ? MacBeanTheme.accent.opacity(0.45) : MacBeanTheme.hairline.opacity(0.8), lineWidth: selected ? 0.8 : 0.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help("Open Bean Hardware (⌘4)")
        .accessibilityLabel(Text("\(device.deviceName), \(DeviceFooter.status(device, library))"))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    static func status(_ device: DeviceController, _ library: LibraryStore) -> String {
        if device.bindingRequired { return String(localized: "Binding key needed") }
        if device.isRecording || device.info?.recording == true {
            let b = device.battery.map { " · \($0)%" } ?? ""
            return String(localized: "Recording") + b
        }
        switch device.state {
        case .ready:
            let b = device.battery.map { "\($0)%" } ?? ""
            switch device.activity {
            case .dictating: return String(localized: "Listening") + (b.isEmpty ? "" : " · \(b)")
            case .virtualMic: return String(localized: "Mac Mic Live") + (b.isEmpty ? "" : " · \(b)")
            case .syncing:
                if case let .downloading(_, done, total, _, _) = library.sync {
                    return String(localized: "Syncing \(done + 1) of \(total)")
                }
                return String(localized: "Syncing") + (b.isEmpty ? "" : " · \(b)")
            case .idle:
                if device.isInCase == true {
                    return b.isEmpty ? String(localized: "In case") : String(localized: "In case · \(b)")
                }
                return b.isEmpty ? String(localized: "Connected") : String(localized: "Connected · \(b)")
            }
        case .connecting: return String(localized: "Connecting…")
        case .idle, .searching: return String(localized: "Searching…")
        case .failed: return String(localized: "Not connected")
        }
    }
}

/// 同步进度的说明（录音豆页的一节）。空闲时什么都不画：同步按钮只在工具栏里
struct SyncStatus: View {
    let device: DeviceController
    let library: LibraryStore

    var body: some View {
        switch library.sync {
        case let .downloading(_, done, total, f, _):
            VStack(alignment: .leading, spacing: 3) {
                ProgressView(value: f).controlSize(.small)
                if let left = library.syncSecondsLeft {
                    Text("Downloading \(done + 1) of \(total) — about \(Self.phrase(left)) left").font(.caption2).foregroundStyle(.secondary)
                } else {
                    Text("Downloading \(done + 1) of \(total)…").font(.caption2).foregroundStyle(.secondary)
                }
                WifiSuggestion(device: device, library: library)
            }
        case let .wifi(msg):
            Text(msg).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
        case .listing:
            HStack(spacing: 6) { ProgressView().controlSize(.mini); Text("Checking the recorder…").font(.caption2).foregroundStyle(.secondary) }
        case .paused:
            Text("Sync paused for dictation").font(.caption2).foregroundStyle(.secondary)
        case let .failed(e):
            Text("Sync failed: \(e)").font(.caption2).foregroundStyle(.red).lineLimit(2)
        case .idle:
            EmptyView()
        }
    }

    /// 时长的说法：不到 1 分钟 / 12 分钟 / 1 小时 35 分钟
    static func phrase(_ seconds: Double) -> String {
        switch SyncEstimate.display(seconds) {
        case .underMinute: return String(localized: "less than a minute")
        case let .minutes(m): return String(localized: "\(m) min")
        case let .hours(h, m): return m == 0 ? String(localized: "\(h) h") : String(localized: "\(h) h \(m) min")
        }
    }
}

/// 工具栏里的同步按钮：整个主窗口唯一的同步入口。
/// 空闲时是「同步 N 条新录音」（没有新的就只是图标）；下载中是进度环加「第 2 / 5 条 · 约 12 分钟」，点开看详情；
/// 没连上时变灰，悬停说明原因；失败时变成「重试」。
struct SyncToolbarButton: View {
    let device: DeviceController
    let library: LibraryStore
    @State private var showDetail = false

    private var pending: Int { library.recordings.filter { $0.onDevice && !$0.downloaded && !$0.isDictation }.count }
    private var heart: Bool { library.settings.mode.callsDeviceHeartBean }

    var body: some View {
        switch library.sync {
        case let .downloading(_, done, total, f, _):
            Button { showDetail.toggle() } label: {
                HStack(spacing: 6) {
                    ProgressView(value: f).progressViewStyle(.circular).controlSize(.small)
                    Text(progressLine(done: done, total: total)).monospacedDigit()
                }
            }
            .help(Text("Syncing recordings from your bean"))
            .accessibilityLabel(Text("Syncing: \(progressLine(done: done, total: total))"))
            .popover(isPresented: $showDetail, arrowEdge: .bottom) {
                SyncStatus(device: device, library: library)
                    .frame(width: 260).padding(14)
            }
        case .listing:
            Label { Text("Checking…") } icon: { ProgressView().controlSize(.small) }
                .labelStyle(.titleAndIcon)
                .help("Checking the recorder…")
        case let .wifi(msg):
            Label(msg, systemImage: "wifi").labelStyle(.titleAndIcon).lineLimit(1).frame(maxWidth: 220)
        case .paused:
            Label("Sync paused", systemImage: "pause.circle")
                .labelStyle(.titleAndIcon)
                .help("Sync paused for dictation")
        case let .failed(e):
            Button { Task { await library.syncAll() } } label: {
                Label("Retry sync", systemImage: "exclamationmark.arrow.triangle.2.circlepath")
                    .labelStyle(.titleAndIcon)
            }
            .disabled(!device.isReady || device.activity != .idle)
            .help(String(localized: "Sync failed: \(e)"))
        case .idle:
            Button { Task { await library.syncAll() } } label: {
                if pending > 0 {
                    Label("Sync \(pending) new", systemImage: "arrow.triangle.2.circlepath").labelStyle(.titleAndIcon)
                } else {
                    Label("Sync", systemImage: "arrow.triangle.2.circlepath")
                }
            }
            .disabled(!device.isReady || device.activity != .idle)
            .help(idleHelp)
        }
    }

    /// 「第 2 / 5 条 · 约 12 分钟」
    private func progressLine(done: Int, total: Int) -> String {
        let n = String(localized: "\(done + 1) of \(total)")
        guard let left = library.syncSecondsLeft else { return n }
        return n + " · " + SyncStatus.phrase(left)
    }

    private var idleHelp: String {
        if !device.isReady {
            if pending > 0 {
                return String(localized: "\(pending) new recordings are waiting on your bean. Sync them once it connects.")
            }
            return String(localized: "Your bean isn’t connected")
        }
        if device.activity == .dictating {
            return String(localized: "Voice typing is using your bean")
        }
        if device.activity == .virtualMic {
            return String(localized: "OpenBean Microphone is streaming")
        }
        if let s = library.pendingSyncSeconds { return String(localized: "About \(SyncStatus.phrase(s)) over Bluetooth") }
        return String(localized: "Quietly synced · Click to check your bean")
    }
}

// MARK: - 录音库：列表 + 详情

struct LibraryPage: View {
    let model: AppModel
    @State private var query = ""
    @SceneStorage("libraryListHidden") private var listHidden = false

    var body: some View {
        let library = model.library
        Group {
            // 一条录音都没有：整页一个空状态（不再左边「没有录音」、右边「选择一条录音」）
            if library.recordings.allSatisfy(\.isDictation) {
                emptyLibrary
            } else {
                columns
            }
        }
        .searchable(text: $query, placement: .toolbar, prompt: "Search titles and transcripts")
        #if DEMO || DEBUG
        .onChange(of: DemoState.shared.query, initial: true) { _, q in query = q }
        #endif
        .navigationTitle("Memories")
        .onAppear {
            if library.selection == nil { library.selection = library.visible.first?.id }
        }
        .onChange(of: library.filter) {
            if let id = library.selection, library.visible.contains(where: { $0.id == id }) { return }
            library.selection = library.visible.first?.id
        }
    }

    private var emptyLibrary: some View {
        let device = model.device
        return ContentUnavailableView {
            Label("No memories yet", systemImage: "waveform")
        } description: {
            Text(device.isReady
                 ? "Press your bean to start recording. Everything syncs and appears here automatically."
                 : "Take your bean out of its case to connect. Recordings appear here automatically after syncing.")
        }
    }

    private var columns: some View {
        let library = model.library
        return HSplitView {
            if !listHidden {
                RecordingList(library: library, nav: model.nav,
                              selection: Binding(get: { library.selection }, set: { library.selection = $0 }),
                              query: $query)
                    .frame(minWidth: 260, idealWidth: 320, maxWidth: 480)
            }
            Group {
                if let id = library.selection, let r = library.recordings.first(where: { $0.id == id }) {
                    RecordingDetail(recording: r, library: library, device: model.device, globalPlayer: model.player).id(id)
                } else if library.visible.isEmpty {
                    Color.clear
                } else {
                    LibraryHome(device: model.device, settings: model.settings)
                }
            }
            .frame(minWidth: 440, maxWidth: .infinity, maxHeight: .infinity)
            .layoutPriority(1)
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button { withAnimation { listHidden.toggle() } } label: {
                    Label(listHidden ? "Show list" : "Hide list", systemImage: "list.bullet.rectangle")
                }
                .help(listHidden ? "Show list" : "Hide list")
                .keyboardShortcut("l", modifiers: [.command, .option])
            }
        }
    }
}

// MARK: - 语音输入记录

struct DictationHistoryView: View {
    let log: DictationLog
    let settings: Settings
    let library: LibraryStore
    /// 打开这一页的设置（语音输入设置）
    var openSettings: () -> Void = {}
    @State private var confirmClear = false
    /// 清理以前留在录音豆上的语音输入文件：确认框里列的条目，和删完的结果
    @State private var leftover: [Recording] = []
    @State private var confirmLeftover = false
    @State private var leftoverResult: String?

    private var currentWeekEntries: [DictationEntry] {
        var cal = Calendar.current
        cal.firstWeekday = 2
        return log.entries(in: cal.dateInterval(of: .weekOfYear, for: Date()))
    }

    var body: some View {
        List {
            // 原来概览里的「语音输入」统计：本周几次、多少字
            if !log.entries.isEmpty {
                let week = currentWeekEntries
                Text("This week: \(week.count) times · \(week.reduce(0) { $0 + $1.characters }) characters")
                    .font(.callout).foregroundStyle(.secondary).monospacedDigit()
            }
            if !settings.keepHistory {
                HStack {
                    Label("History is off. New voice typing isn't kept here.", systemImage: "info.circle")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Voice typing settings…", action: openSettings).buttonStyle(.link)
                }
            }
            ForEach(sections, id: \.title) { section in
                Section(section.title) {
                    ForEach(section.items) { e in
                        DictationRow(entry: e)
                            .contextMenu {
                                Button("Copy") { copy(e.text) }
                                Divider()
                                Button("Delete This Entry", role: .destructive) { log.delete(e.id) }
                            }
                    }
                }
            }
        }
        .listStyle(.inset)
        .overlay {
            if log.entries.isEmpty {
                ContentUnavailableView {
                    Label("No voice typing yet", systemImage: "keyboard")
                } description: {
                    if settings.mode.callsDeviceHeartBean {
                        Text("Press the Heart bean's button and speak. What you say is kept here, on this Mac.")
                    } else {
                        Text("Press the recorder's button and speak. What you say is kept here, on this Mac.")
                    }
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    // 以前留在录音豆上的语音输入文件（原来在录音库的「语音输入片段」筛选里）
                    Button("Delete voice-typing files from recorder…") {
                        Task {
                            // 先读一遍设备列表，确认框里的条数和时长用最新的
                            await library.refreshDeviceList()
                            leftover = library.leftoverDictationFiles
                            confirmLeftover = !leftover.isEmpty
                        }
                    }
                    .disabled(library.leftoverDictationFiles.isEmpty || !library.recorderIdle)
                    Divider()
                    Button("Clear history…", role: .destructive) { confirmClear = true }
                        .disabled(log.entries.isEmpty)
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
                .help("More")
            }
        }
        .confirmationDialog(leftoverTitle, isPresented: $confirmLeftover) {
            Button("Delete from recorder", role: .destructive) {
                let ids = leftover.map(\.id)
                Task {
                    let r = await library.deleteLeftoverDictation(ids)
                    leftoverResult = String(localized: "Deleted \(r.deleted), failed \(r.failed).")
                }
            }
        } message: {
            Text("These files were never downloaded to this Mac. Some may have been continued by later voice typing, so they can be longer than one dictation. This cannot be undone.")
        }
        .alert("Voice-typing files", isPresented: Binding(
            get: { leftoverResult != nil }, set: { if !$0 { leftoverResult = nil } }
        )) {
            Button("OK") { leftoverResult = nil }
        } message: {
            Text(leftoverResult ?? "")
        }
        .confirmationDialog("Clear all voice typing history?", isPresented: $confirmClear) {
            Button("Clear history", role: .destructive) { log.clear() }
        } message: {
            Text("This removes the text kept on this Mac. It does not change anything you already typed.")
        }
    }

    private var leftoverTitle: String {
        let total = leftover.reduce(0) { $0 + $1.duration }
        return String(localized: "Delete \(leftover.count) voice-typing files (\(LibraryStore.clock(total)) in total) from the recorder?")
    }

    /// 按天分组，和「今天」页同一个分天函数（一天从凌晨 4 点算）：凌晨 1 点的语音输入算前一天
    private var sections: [(title: String, items: [DictationEntry])] {
        let b = DayBoundary(startHour: settings.dayStartHour)
        let today = b.day(of: Date()), yesterday = b.day(today, offsetBy: -1)
        var order: [String] = []
        var groups: [String: [DictationEntry]] = [:]
        for e in log.entries {
            let day = b.day(of: e.date)
            let key: String
            if day == today { key = String(localized: "Today") }
            else if day == yesterday { key = String(localized: "Yesterday") }
            else { key = day.formatted(date: .abbreviated, time: .omitted) }
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(e)
        }
        return order.map { ($0, groups[$0]!) }
    }

    private func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }
}

private struct DictationRow: View {
    let entry: DictationEntry
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(entry.date.formatted(date: .omitted, time: .shortened))
                    .monospacedDigit()
                    .foregroundStyle(MacBeanTheme.inkSecondary)
                if let app = entry.app {
                    Text("→ \(app)")
                        .foregroundStyle(MacBeanTheme.accent)
                }
                if entry.viaClipboard {
                    Image(systemName: "doc.on.clipboard")
                        .foregroundStyle(MacBeanTheme.inkTertiary)
                        .help("Copied to the clipboard")
                }
                Spacer()
                Text("\(entry.characters) characters · \(LibraryStore.clock(entry.duration))")
                    .monospacedDigit()
                    .foregroundStyle(MacBeanTheme.inkTertiary)
            }
            .font(.caption)
            Text(entry.text)
                .foregroundStyle(MacBeanTheme.ink)
                .lineLimit(4)
                .textSelection(.enabled)
        }
        .padding(.vertical, 5)
    }
}
