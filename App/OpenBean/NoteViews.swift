// SPDX-License-Identifier: Apache-2.0

import AppKit
import OpenBeanLibrary
import OpenBeanVoice
import SwiftUI

// MARK: - 界面

/// 详情页标题下面的摘要：Things 3 纸面卡片 + 纯无衬线导语 + 圆角方框待办
struct SummaryCard: View {
    let recording: Recording
    let notes: NoteService

    var body: some View {
        let progress = notes.summarizing[recording.id]
        let s = notes.summary(recording.id)
        let error = notes.errors[recording.id]
        if progress != nil || s != nil || error != nil {
            MacPaperCard(padding: 18) {
                VStack(alignment: .leading, spacing: 14) {
                    if let progress {
                        HStack(spacing: 10) {
                            if progress > 0 {
                                ProgressView(value: progress).frame(width: 120).tint(MacBeanTheme.accent)
                                Text("Summarising…").foregroundStyle(MacBeanTheme.inkSecondary)
                            } else {
                                ProgressView().controlSize(.small).tint(MacBeanTheme.accent)
                                Text("Waiting for other summaries to finish…").foregroundStyle(MacBeanTheme.inkSecondary)
                            }
                        }
                    }
                    if let s {
                        Text(s.summary)
                            .font(MacBeanTheme.bodyLead)
                            .foregroundStyle(MacBeanTheme.ink)
                            .lineSpacing(4)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                        if !s.actionItems.isEmpty {
                            MacHairline()
                            VStack(alignment: .leading, spacing: 8) {
                                MacSectionKicker(title: "Action items")
                                ForEach(Array(s.actionItems.enumerated()), id: \.offset) { _, t in
                                    TodoRow(text: t, done: Binding(get: { notes.isDone(recording.id, t) },
                                                                   set: { notes.setDone(recording.id, t, $0) }))
                                }
                            }
                        }
                        if !s.keyPoints.isEmpty {
                            MacHairline()
                            VStack(alignment: .leading, spacing: 6) {
                                MacSectionKicker(title: "Key points")
                                ForEach(Array(s.keyPoints.enumerated()), id: \.offset) { _, t in
                                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                                        Circle()
                                            .fill(MacBeanTheme.accent)
                                            .frame(width: 5, height: 5)
                                            .offset(y: -2)
                                        Text(t)
                                            .font(.callout)
                                            .foregroundStyle(MacBeanTheme.ink)
                                            .textSelection(.enabled)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }
                        }
                    }
                    if let error {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(MacBeanTheme.ochre)
                            .font(.callout)
                    }
                }
            }
        }
    }
}

/// 详情页里的现场速记卡片（带时间戳跳转和新增输入框）
struct FieldNotesCard: View {
    let recording: Recording
    let library: LibraryStore
    let seek: (Double) -> Void
    @State private var draft = ""
    @State private var showComposer = false

    var body: some View {
        let notes = library.fieldNotes(recording.id)
        if !notes.isEmpty || showComposer {
            MacPaperCard(padding: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        MacSectionKicker(title: "Field notes", trailing: notes.isEmpty ? nil : "\(notes.count)")
                        Button(showComposer ? "Cancel" : "Add note") {
                            withAnimation(.easeOut(duration: 0.15)) { showComposer.toggle() }
                        }
                        .buttonStyle(.link)
                        .font(.caption)
                    }
                    ForEach(notes) { n in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Button { seek(n.offsetSeconds) } label: {
                                Text(LibraryStore.clock(n.offsetSeconds))
                                    .font(.caption.monospacedDigit().weight(.medium))
                                    .foregroundStyle(MacBeanTheme.accent)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(MacBeanTheme.accent.opacity(0.10)))
                            }
                            .buttonStyle(.plain)
                            Text(n.text)
                                .font(.callout)
                                .foregroundStyle(MacBeanTheme.ink)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 4)
                            Button {
                                library.deleteFieldNote(recording.id, noteId: n.id)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption2)
                                    .foregroundStyle(MacBeanTheme.inkTertiary)
                            }
                            .buttonStyle(.plain)
                            .help("Delete note")
                        }
                    }
                    if showComposer {
                        HStack(spacing: 8) {
                            TextField("Write a field note…", text: $draft)
                                .textFieldStyle(.roundedBorder)
                                .onSubmit { addNote() }
                            Button("Add") { addNote() }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                }
            }
        } else {
            HStack {
                Spacer()
                Button {
                    withAnimation(.easeOut(duration: 0.15)) { showComposer = true }
                } label: {
                    Label("Add field note", systemImage: "note.text.badge.plus")
                        .font(.caption)
                        .foregroundStyle(MacBeanTheme.inkTertiary)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func addNote() {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        library.addFieldNote(recording.id, offset: 0, text: trimmed)
        draft = ""
        showComposer = false
    }
}

/// 一条能勾选的待办（Things 3 圆角方框复选框，详情页和「今天」共用）。
struct TodoRow: View {
    let text: String
    @Binding var done: Bool
    var source: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            MacCheckBox(isOn: $done)
                .alignmentGuide(.firstTextBaseline) { d in d[.bottom] - 2 }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(text)
                    .font(.callout)
                    .strikethrough(done)
                    .foregroundStyle(done ? MacBeanTheme.inkSecondary : MacBeanTheme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if let source {
                    Text(verbatim: source)
                        .font(.caption)
                        .foregroundStyle(MacBeanTheme.inkTertiary)
                        .lineLimit(1)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(.spring(response: 0.24, dampingFraction: 0.68)) {
                    done.toggle()
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(text))
        .accessibilityValue(Text(done ? "Done" : "Not done"))
    }
}

/// 详情页工具栏的「摘要」按钮（摘要进行中显示进度；未配置 AI 时就地弹出轻量配置卡片）
struct SummariseButton: View {
    let recording: Recording
    let notes: NoteService
    @State private var showingSetup = false

    var body: some View {
        if let p = notes.summarizing[recording.id] {
            if p > 0 {
                ProgressView(value: p) { Text("Summarising…") }.frame(width: 140)
            } else {
                Text("Queued…").foregroundStyle(.secondary).help("Waiting for other summaries to finish…")
            }
        } else {
            let again = notes.summary(recording.id) != nil
            Button {
                if notes.backend == nil {
                    showingSetup = true
                } else {
                    notes.summarize(recording.id)
                }
            } label: {
                Label(again ? "Summarise again" : "Summarise", systemImage: "sparkles")
            }
            .help(again ? "Summarise again" : "Summarise")
            .disabled(!notes.canSummarize(recording))
            .sheet(isPresented: $showingSetup) {
                QuickAISetupSheet(settings: AppModel.shared.settings,
                                  onConfigured: { notes.summarize(recording.id) },
                                  onCopyForAI: nil)
            }
        }
    }
}

/// 零配置场景下的就地 AI 连接引导：当用户点击「摘要 / AI 成稿 / 每日回顾」而尚未连接任何 AI 引擎时弹出，
/// 配置完成后立刻继续刚才的动作，不打断心流。
struct QuickAISetupSheet: View {
    @Bindable var settings: Settings
    let onConfigured: () -> Void
    var onCopyForAI: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var discovered: [DiscoveredLocalModel] = []
    @State private var scanning = false
    @State private var selectedPresetID: String = CloudPreset.deepseek.id
    @State private var apiKeyDraft = ""
    @State private var modelDraft = CloudPreset.deepseek.models.first ?? ""
    @State private var endpointDraft = ""
    @State private var testing = false
    @State private var errorMessage: String?

    private var appleAvailable: Bool { OnDeviceLLM.availability.isAvailable }
    private var selectedPreset: CloudPreset { CloudPreset.with(id: selectedPresetID) ?? .deepseek }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Connect an AI engine").font(.title3.weight(.semibold))
                    Text("Choose how OpenBean summarizes and polishes transcripts. You can change this anytime in Settings.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .macPointerCursor()
            }

            if appleAvailable {
                Button {
                    settings.llmChoiceStored = LLMChoice.onDevice.rawValue
                    dismiss()
                    onConfigured()
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "apple.intelligence")
                            .font(.title2)
                            .foregroundStyle(MacBeanTheme.accent)
                            .frame(width: 34)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Use Apple Intelligence (On-device)")
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(MacBeanTheme.ink)
                            Text("Private, free, and instant. No API key needed.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "arrow.right.circle.fill")
                            .foregroundStyle(MacBeanTheme.accent)
                            .font(.title3)
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(MacBeanTheme.accent.opacity(0.08)))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(MacBeanTheme.accent.opacity(0.28), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .macPointerCursor()
            }

            if scanning || !discovered.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(scanning ? String(localized: "Scanning local models…")
                         : String(localized: "Detected on this Mac"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    if !discovered.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(discovered) { item in
                                    Button {
                                        settings.llmChoiceStored = LLMChoice.service.rawValue
                                        settings.cloudProvider = CloudPreset.custom.id
                                        settings.polishEndpoint = item.endpoint
                                        settings.polishModel = item.model
                                        dismiss()
                                        onConfigured()
                                    } label: {
                                        Label("\(item.serverLabel) · \(item.model)", systemImage: "desktopcomputer")
                                            .font(.caption.weight(.medium))
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 7)
                                            .background(Capsule().fill(MacBeanTheme.well))
                                    }
                                    .buttonStyle(.plain)
                                    .macPointerCursor()
                                }
                            }
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("Or use a cloud API")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Picker("Provider", selection: $selectedPresetID) {
                    ForEach(CloudPreset.all) { preset in
                        Text(preset.isCustom ? String(localized: "Custom endpoint") : preset.name).tag(preset.id)
                    }
                }
                .onChange(of: selectedPresetID) { _, newID in
                    errorMessage = nil
                    if let p = CloudPreset.with(id: newID) {
                        modelDraft = p.models.first ?? ""
                        if !p.isCustom { endpointDraft = p.endpoint }
                    }
                }

                if selectedPreset.isCustom {
                    TextField("Service address", text: $endpointDraft, prompt: Text("https://…/v1"))
                        .textFieldStyle(.roundedBorder)
                }
                SecureField("API key", text: $apiKeyDraft,
                            prompt: Text(selectedPreset.isCustom ? "Only needed for cloud services" : "Paste your API key"))
                    .textFieldStyle(.roundedBorder)
                TextField("Model", text: $modelDraft, prompt: Text(selectedPreset.models.first ?? "model-name"))
                    .textFieldStyle(.roundedBorder)

                if let errorMessage {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(MacBeanTheme.ochre)
                }

                HStack {
                    if let onCopyForAI {
                        Button("Skip — copy for my AI") {
                            dismiss()
                            onCopyForAI()
                        }
                        .buttonStyle(.link)
                        .font(.callout)
                    }
                    Spacer()
                    Button {
                        Task { await connectCloud() }
                    } label: {
                        if testing {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("Connect & continue")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(testing || (selectedPreset.isCustom && endpointDraft.trimmingCharacters(in: .whitespaces).isEmpty)
                              || (!selectedPreset.isCustom && apiKeyDraft.trimmingCharacters(in: .whitespaces).isEmpty))
                }
                .padding(.top, 4)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(MacBeanTheme.surface))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(MacBeanTheme.hairline, lineWidth: 1))
        }
        .padding(22)
        .frame(width: 480)
        .task {
            scanning = true
            discovered = await LocalLLMScanner.scan()
            scanning = false
            endpointDraft = selectedPreset.endpoint
        }
    }

    private func connectCloud() async {
        errorMessage = nil
        let ep = (selectedPreset.isCustom ? endpointDraft : selectedPreset.endpoint).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: ep), url.scheme != nil, url.host != nil else {
            errorMessage = String(localized: "Invalid server address.")
            return
        }
        let chosenModel = modelDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        var svc = LLMService(endpoint: url, apiKey: apiKeyDraft, model: chosenModel.isEmpty ? "local" : chosenModel)
        if !selectedPreset.isCustom { svc.dialect = selectedPreset.dialect }
        testing = true
        let problem = await LLMConnectionTest.run(svc, onPhone: false)
        testing = false
        if let problem {
            errorMessage = llmProblemText(problem)
            return
        }
        settings.llmChoiceStored = LLMChoice.service.rawValue
        settings.cloudProvider = selectedPreset.id
        settings.polishEndpoint = ep
        settings.polishModel = chosenModel.isEmpty ? "local" : chosenModel
        settings.polishAPIKey = apiKeyDraft
        dismiss()
        onConfigured()
    }
}

/// 「保存笔记」：没选文件夹先选；笔记被改过时问替换还是另存
struct SaveNoteModifier: ViewModifier {
    let recording: Recording
    let notes: NoteService
    @Binding var request: Bool
    @State private var edited: URL?

    func body(content: Content) -> some View {
        content
            .onChange(of: request) { _, now in
                guard now else { return }
                request = false
                save(.ask)
            }
            .confirmationDialog("This note was edited after OpenBean wrote it.", isPresented: Binding(
                get: { edited != nil }, set: { if !$0 { edited = nil } })) {
                Button("Replace with a new version", role: .destructive) { save(.replace) }
                Button("Save as a new note") { save(.newFile) }
            } message: {
                Text(edited?.lastPathComponent ?? "")
            }
    }

    private func save(_ mode: NoteService.WriteMode) {
        edited = nil
        if notes.notesFolder == nil, !notes.chooseFolder() { return }
        switch notes.writeNote(recording.id, mode: mode) {
        case let .written(url): NSWorkspace.shared.activateFileViewerSelecting([url])
        case let .edited(url): edited = url
        case let .skipped(why): if !why.isEmpty { NSSound.beep(); Log.write("没写笔记 \(recording.id)：\(why)") }
        }
    }
}

/// 设置页里的「摘要」「每日日记」「笔记」几组
struct NoteSettingsSections: View {
    @Bindable var settings: Settings
    let notes: NoteService

    private var cloudHost: String? {
        guard let u = URL(string: settings.polishEndpoint), !LLMService.isLocal(u) else { return nil }
        return u.host
    }

    var body: some View {
        Section {
            Toggle(isOn: $settings.summarizeRecordings) {
                Text("Summarise recordings after transcription")
                Text("Title, summary, key points and action items, written by the LLM service set up in Voice typing → Clean-up. Skipped when the service is not running.")
            }
            if settings.summarizeRecordings, let cloudHost {
                Label {
                    Text("Transcripts are sent to \(cloudHost) for summaries.")
                } icon: {
                    Image(systemName: "icloud").foregroundStyle(.orange)
                }
                .font(.callout)
            }
        } header: {
            Text("Summaries")
        }

        Section {
            // 每日日记现在是心力模式的一部分（0.5 以前是这里的一个开关）
            LabeledContent {
                Button(DeviceWord.pick(settings.mode.heartMode, "Heart mode settings…", "Go to Heart mode")) { AppModel.shared.nav.open(.heart) }
            } label: {
                Text(settings.mode.writesDiary ? "Heart mode is on: a diary is written for each day"
                                               : "A diary for each day is part of Heart mode")
                Text("Diary folder, day start and what happens after sync are set in Heart mode.")
            }
        } header: {
            Text("Daily diary")
        }

        Section {
            Toggle(isOn: $settings.notesEnabled) {
                Text("Save a note for each recording to a folder")
                if settings.mode.heartMode {
                    Text("In Heart mode only the diary is written, unless “Also write a note for each recording” is on in Heart mode.")
                } else {
                    Text("One Markdown file per recording with the summary and the transcript, for example in an Obsidian vault. Audio stays in the library.")
                }
            }
            LabeledContent("Notes folder") {
                HStack(spacing: 8) {
                    Text(settings.notesFolder.isEmpty ? String(localized: "Not chosen") : (settings.notesFolder as NSString).abbreviatingWithTildeInPath)
                        .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    Button("Choose…") { notes.chooseFolder() }
                    Button("Show in Finder") { if let d = notes.notesFolder { NSWorkspace.shared.open(d) } }
                        .disabled(notes.notesFolder == nil)
                }
            }
            HStack(spacing: 16) {
                Button("Edit note template…") {
                    AppPaths.ensureNoteTemplate()
                    NSWorkspace.shared.open(AppPaths.noteTemplate)
                }
                .buttonStyle(.link)
                Spacer()
                if let b = notes.backfill {
                    if b.total == 0 {
                        Text("All transcribed recordings have notes").foregroundStyle(.secondary)
                    } else if b.done < b.total {
                        ProgressView(value: Double(b.done), total: Double(b.total)).frame(width: 100)
                        Text("\(b.done) of \(b.total)").monospacedDigit().foregroundStyle(.secondary)
                    } else {
                        Text("\(b.total) notes saved").foregroundStyle(.secondary)
                    }
                } else {
                    Button("Save notes for existing recordings") { notes.backfillNotes() }
                        .disabled(notes.notesFolder == nil)
                }
            }
        } header: {
            Text("Notes")
        } footer: {
            Text("Notes are named date-title.md. A note you have edited is never overwritten: OpenBean writes a new one next to it.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
