// SPDX-License-Identifier: Apache-2.0

import OpenBeanLibrary
import SwiftUI

/// Spotlight-inspired ⌘K Command Palette for jumping to recordings, transcripts, dates, and quick actions.
struct CommandPaletteView: View {
    let model: AppModel
    let close: () -> Void

    @State private var query = ""
    @State private var selectedIndex = 0
    @FocusState private var searchFocused: Bool
    @Environment(\.colorScheme) private var colorScheme

    private enum Item: Identifiable {
        case action(ActionItem)
        case recording(Recording, snippet: String?)

        var id: String {
            switch self {
            case let .action(a): return "a-\(a.id)"
            case let .recording(r, _): return "r-\(r.id)"
            }
        }
    }

    private struct ActionItem: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let icon: String
        let tint: Color
        let keywords: String
        let shortcut: String?
        let run: () -> Void
    }

    private var allActions: [ActionItem] {
        let isRecording = model.device.isRecording || model.device.info?.recording == true
        let micLive = model.virtualMic.phase == .live
        let dictating = model.dictation.phase != .idle
        let boundary = DayBoundary(startHour: model.settings.dayStartHour)
        let today = boundary.day(of: Date())
        let yesterday = boundary.day(today, offsetBy: -1)

        var list: [ActionItem] = [
            ActionItem(
                id: "record",
                title: isRecording ? String(localized: "Stop Recording") : String(localized: "Start Recording"),
                subtitle: model.device.isReady ? model.device.deviceName : String(localized: "Connect your bean first"),
                icon: isRecording ? "stop.circle.fill" : "record.circle",
                tint: MacBeanTheme.signal,
                keywords: "record start stop 录音 开始 停止",
                shortcut: "⌥⌘R"
            ) {
                guard model.device.isReady else { return }
                Task {
                    if isRecording {
                        await model.device.stopRecording()
                        await model.device.refreshInfo()
                    } else {
                        model.dictation.ignoreNextStart = true
                        await model.device.startRecording()
                        await model.device.refreshInfo()
                    }
                }
            },
            ActionItem(
                id: "mic",
                title: micLive ? String(localized: "Stop OpenBean Microphone") : String(localized: "Start OpenBean Microphone"),
                subtitle: String(localized: "System virtual microphone for Mac voice apps"),
                icon: "waveform.and.mic",
                tint: micLive ? MacBeanTheme.signal : MacBeanTheme.sage,
                keywords: "microphone virtual mic doubao wetype 麦克风 豆包 微信输入法",
                shortcut: nil
            ) {
                Task { await model.virtualMic.toggle() }
            },
            ActionItem(
                id: "dictate",
                title: dictating ? String(localized: "Stop Voice Typing") : String(localized: "Start Voice Typing"),
                subtitle: String(localized: "On-device offline dictation"),
                icon: "mic.fill",
                tint: MacBeanTheme.accent,
                keywords: "voice typing dictate 语音输入 听写",
                shortcut: model.settings.hotkeyLabel.isEmpty ? nil : model.settings.hotkeyLabel
            ) {
                Task { await model.dictation.toggle() }
            },
            ActionItem(
                id: "sync",
                title: String(localized: "Sync Recordings"),
                subtitle: String(localized: "Check your bean for new recordings"),
                icon: "arrow.triangle.2.circlepath",
                tint: MacBeanTheme.accent,
                keywords: "sync download 同步 下载",
                shortcut: "⇧⌘R"
            ) {
                guard model.device.isReady, model.device.activity == .idle else { return }
                Task { await model.library.syncAll() }
            },
            ActionItem(
                id: "copy-today",
                title: String(localized: "Copy Today for AI"),
                subtitle: String(localized: "Structured summary, to-dos, and transcripts"),
                icon: "doc.on.doc",
                tint: MacBeanTheme.accent,
                keywords: "copy ai claude chatgpt markdown 复制 上下文",
                shortcut: nil
            ) {
                let digest = DayDigest(day: today, boundary: boundary, library: model.library, log: model.log)
                ContextExporter.copy(ContextExporter.exportDay(day: today, digest: digest, library: model.library))
            },
            ActionItem(
                id: "weekly",
                title: String(localized: "Weekly Review"),
                subtitle: String(localized: "Summaries and open to-dos from the past 7 days"),
                icon: "calendar.badge.clock",
                tint: MacBeanTheme.accent,
                keywords: "week review summary 周报 回顾 本周",
                shortcut: nil
            ) {
                model.nav.section = .heart
                model.nav.showingWeeklyReview = true
            },
            ActionItem(
                id: "go-today",
                title: String(localized: "Go to Today"),
                subtitle: String(localized: "Today’s summary and timeline"),
                icon: "sun.max",
                tint: MacBeanTheme.accent,
                keywords: "today 今天",
                shortcut: "⌘1"
            ) {
                model.nav.day = nil
                model.nav.section = .heart
            },
            ActionItem(
                id: "go-yesterday",
                title: String(localized: "Go to Yesterday"),
                subtitle: yesterday.formatted(.dateTime.month().day().weekday(.wide)),
                icon: "clock.arrow.circlepath",
                tint: MacBeanTheme.slate,
                keywords: "yesterday 昨天",
                shortcut: nil
            ) {
                model.nav.day = yesterday
                model.nav.section = .heart
            },
            ActionItem(
                id: "go-memories",
                title: String(localized: "Go to Memories"),
                subtitle: String(localized: "All recordings and transcripts"),
                icon: "waveform",
                tint: MacBeanTheme.accent,
                keywords: "memories library recordings 记忆 录音",
                shortcut: "⌘2"
            ) {
                model.nav.section = .library
            },
            ActionItem(
                id: "go-mic",
                title: String(localized: "Go to Microphone"),
                subtitle: String(localized: "Virtual mic and voice typing history"),
                icon: "waveform.and.mic",
                tint: MacBeanTheme.accent,
                keywords: "microphone studio voice typing 麦克风",
                shortcut: "⌘3"
            ) {
                model.nav.section = .dictation
            },
            ActionItem(
                id: "hardware",
                title: String(localized: "Open Bean Hardware"),
                subtitle: String(localized: "Battery, storage, diagnostics, and find my bean"),
                icon: "slider.horizontal.3",
                tint: MacBeanTheme.slate,
                keywords: "bean hardware battery find 硬件 电量 查找",
                shortcut: "⌘4"
            ) {
                model.nav.showingHardwareSheet = true
            },
            ActionItem(
                id: "settings",
                title: String(localized: "Open Settings…"),
                subtitle: String(localized: "General, Microphone, Intelligence, Sync & Privacy"),
                icon: "gearshape",
                tint: MacBeanTheme.inkSecondary,
                keywords: "settings preferences 设置 偏好",
                shortcut: "⌘,"
            ) {
                model.openSettings(.general(.top))
            },
        ]

        if model.player.isActive {
            list.insert(
                ActionItem(
                    id: "toggle-play",
                    title: model.player.player.playing ? String(localized: "Pause Playback") : String(localized: "Resume Playback"),
                    subtitle: model.player.activeRecording?.displayTitle ?? "",
                    icon: model.player.player.playing ? "pause.fill" : "play.fill",
                    tint: MacBeanTheme.accent,
                    keywords: "play pause audio 播放 暂停",
                    shortcut: "⌥ Space"
                ) {
                    model.player.toggle()
                },
                at: 0
            )
        }
        return list
    }

    private var matchedActions: [ActionItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return Array(allActions.prefix(8)) }
        return allActions.filter {
            $0.title.lowercased().contains(q)
            || $0.subtitle.lowercased().contains(q)
            || $0.keywords.lowercased().contains(q)
        }
    }

    private var matchedRecordings: [(Recording, String?)] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidates = model.library.recordings.filter { !$0.isDictation }
        let matched = q.isEmpty
            ? Array(candidates.prefix(5))
            : Array(candidates.filter { model.library.matches($0, query: q) }.prefix(8))
        return matched.map { r in
            let snippet = model.library.notes.cachedSummary(r.id)?.summary ?? model.library.snippet(r.id)
            return (r, snippet)
        }
    }

    private var items: [Item] {
        matchedActions.map { .action($0) } + matchedRecordings.map { .recording($0.0, snippet: $0.1) }
    }

    var body: some View {
        ZStack {
            Color.black.opacity(colorScheme == .dark ? 0.42 : 0.18)
                .ignoresSafeArea()
                .onTapGesture { close() }

            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(MacBeanTheme.inkSecondary)

                    TextField("Search recordings, transcripts, or commands…", text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 16))
                        .foregroundStyle(MacBeanTheme.ink)
                        .focused($searchFocused)
                        .onSubmit { executeSelected() }

                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(MacBeanTheme.inkTertiary)
                        }
                        .buttonStyle(.plain)
                    }

                    Text("esc")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(MacBeanTheme.inkTertiary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 4).fill(MacBeanTheme.well))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)

                MacHairline()

                ScrollViewReader { proxy in
                    ScrollView {
                        resultsList
                    }
                    .frame(maxHeight: 380)
                    .onChange(of: selectedIndex) { _, i in
                        proxy.scrollTo(i)
                    }
                }
            }
            .frame(width: 580)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(MacBeanTheme.surface.opacity(colorScheme == .dark ? 0.96 : 0.98))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(MacBeanTheme.hairline, lineWidth: 0.75)
            )
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.45 : 0.16), radius: 32, y: 12)
            .padding(.bottom, 60)
            .onExitCommand { close() }
            .onKeyPress(.downArrow) {
                if !items.isEmpty { selectedIndex = min(selectedIndex + 1, items.count - 1) }
                return .handled
            }
            .onKeyPress(.upArrow) {
                if !items.isEmpty { selectedIndex = max(selectedIndex - 1, 0) }
                return .handled
            }
        }
        .onChange(of: query) { _, _ in selectedIndex = 0 }
        .onAppear { searchFocused = true }
    }

    @ViewBuilder
    private var resultsList: some View {
        let actions = matchedActions
        let recs = matchedRecordings
        VStack(alignment: .leading, spacing: 4) {
            if !actions.isEmpty {
                sectionHeader("Quick actions")
                ForEach(actions.indices, id: \.self) { idx in
                    let action = actions[idx]
                    actionRow(action, selected: selectedIndex == idx)
                        .id(idx)
                        .onTapGesture {
                            close()
                            action.run()
                        }
                }
            }

            if !recs.isEmpty {
                sectionHeader(query.trimmingCharacters(in: .whitespaces).isEmpty ? "Recent memories" : "Memories")
                    .padding(.top, actions.isEmpty ? 0 : 8)
                ForEach(recs.indices, id: \.self) { rIdx in
                    let pair = recs[rIdx]
                    let globalIdx = actions.count + rIdx
                    recordingRow(pair.0, snippet: pair.1, selected: selectedIndex == globalIdx)
                        .id(globalIdx)
                        .onTapGesture {
                            close()
                            model.nav.show(recording: pair.0.id, in: model.library)
                        }
                }
            }

            if actions.isEmpty && recs.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.title3)
                        .foregroundStyle(MacBeanTheme.inkTertiary)
                    Text("No matching results")
                        .font(.callout)
                        .foregroundStyle(MacBeanTheme.inkSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 36)
            }
        }
        .padding(10)
    }

    private func sectionHeader(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(MacBeanTheme.sectionKicker)
            .tracking(0.7)
            .textCase(.uppercase)
            .foregroundStyle(MacBeanTheme.inkTertiary)
            .padding(.horizontal, 10)
            .padding(.top, 4)
            .padding(.bottom, 2)
    }

    private func actionRow(_ a: ActionItem, selected: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: a.icon)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(selected ? .white : a.tint)
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(selected ? Color.white.opacity(0.2) : a.tint.opacity(0.12))
                )

            VStack(alignment: .leading, spacing: 1) {
                Text(a.title)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(selected ? .white : MacBeanTheme.ink)
                Text(a.subtitle)
                    .font(.caption)
                    .foregroundStyle(selected ? .white.opacity(0.8) : MacBeanTheme.inkSecondary)
                    .lineLimit(1)
            }
            Spacer()
            if let shortcut = a.shortcut {
                Text(verbatim: shortcut)
                    .font(.caption2.monospaced())
                    .foregroundStyle(selected ? .white.opacity(0.85) : MacBeanTheme.inkTertiary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        RoundedRectangle(cornerRadius: 4)
                            .fill(selected ? Color.white.opacity(0.18) : MacBeanTheme.well)
                    )
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(selected ? MacBeanTheme.accent : Color.clear)
        )
        .contentShape(Rectangle())
    }

    private func recordingRow(_ r: Recording, snippet: String?, selected: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "waveform")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(selected ? .white : MacBeanTheme.accent)
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(selected ? Color.white.opacity(0.2) : MacBeanTheme.well)
                )

            VStack(alignment: .leading, spacing: 1) {
                Text(r.displayTitle)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(selected ? .white : MacBeanTheme.ink)
                    .lineLimit(1)
                if let snippet, !snippet.isEmpty {
                    Text(snippet)
                        .font(.caption)
                        .foregroundStyle(selected ? .white.opacity(0.8) : MacBeanTheme.inkSecondary)
                        .lineLimit(1)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 1) {
                Text(RelativeDate.name(r.start))
                    .font(.caption2)
                    .foregroundStyle(selected ? .white.opacity(0.85) : MacBeanTheme.inkTertiary)
                Text(LibraryStore.clock(r.duration))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(selected ? .white.opacity(0.75) : MacBeanTheme.inkTertiary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(selected ? MacBeanTheme.accent : Color.clear)
        )
        .contentShape(Rectangle())
    }

    private func executeSelected() {
        let all = items
        guard all.indices.contains(selectedIndex) else { return }
        let item = all[selectedIndex]
        close()
        switch item {
        case let .action(a):
            a.run()
        case let .recording(r, _):
            model.nav.show(recording: r.id, in: model.library)
        }
    }
}
