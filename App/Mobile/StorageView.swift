// SPDX-License-Identifier: Apache-2.0

import OpenBeanLibrary
import SwiftUI

/// 存储空间：本机音频、转写和摘要、语音模型各占多少；按心力模式的音频保留规则清理（共用的 applyAudioRetention）
struct StorageView: View {
    let library: LibraryStore
    @State private var usage: StorageUsage?
    @State private var cleaned: Int?
    @State private var confirmClean = false

    private var settings: Settings { library.settings }

    var body: some View {
        BeanPage("Storage") {
            if let u = usage {
                usageSummary(u)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
            }
            cleanup
        }
        .task(id: settings.heartAudioRetention) { await measure() }
        .onChange(of: settings.heartAudioRetention) { _, _ in cleaned = nil }
        .refreshable { await measure() }
        .confirmationDialog("Remove audio now?", isPresented: $confirmClean, titleVisibility: .visible) {
            Button("Remove audio of \(usage?.removable ?? 0) recordings", role: .destructive) { clean() }
        } message: {
            Text("Their transcripts and summaries stay on this iPhone. This cannot be undone.")
        }
    }

    @ViewBuilder private func usageSummary(_ u: StorageUsage) -> some View {
        Text("\(Self.size(u.total)) used in total")
            .font(BeanTheme.note.monospacedDigit())
            .foregroundStyle(BeanTheme.inkSecondary)
            .padding(.top, 4)
        UsageBar(usage: u)
            .padding(.top, 20)
            .padding(.bottom, 10)
        row(BeanTheme.ink, "Audio", detail: String(localized: "\(u.audioCount) recordings"), bytes: u.audio)
        BeanHairline()
        row(BeanTheme.accent, "Transcripts and summaries", detail: String(localized: "\(u.textCount) recordings"), bytes: u.text)
        BeanHairline()
        row(BeanTheme.quiet, "Speech models",
            detail: u.models > 0 ? String(localized: "Built into the app, can't be removed") : String(localized: "Missing"),
            bytes: u.models)
    }

    private func row(_ color: Color, _ title: LocalizedStringKey, detail: String, bytes: Int64) -> some View {
        HStack(spacing: 14) {
            Circle()
                .fill(color)
                .frame(width: 10, height: 10)
                .accessibilityHidden(true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    rowLabels(title, detail)
                    Spacer(minLength: 8)
                    rowSize(bytes)
                }
                VStack(alignment: .leading, spacing: 2) {
                    rowLabels(title, detail)
                    rowSize(bytes)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.vertical, 8)
        .frame(minHeight: 60)
        .accessibilityElement(children: .combine)
    }

    private func rowLabels(_ title: LocalizedStringKey, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(BeanTheme.body)
                .foregroundStyle(BeanTheme.ink)
            Text(verbatim: detail)
                .font(BeanTheme.footnote.monospacedDigit())
                .foregroundStyle(BeanTheme.inkTertiary)
        }
    }

    private func rowSize(_ bytes: Int64) -> some View {
        Text(verbatim: Self.size(bytes))
            .font(BeanTheme.body.weight(.medium).monospacedDigit())
            .foregroundStyle(BeanTheme.ink)
    }

    private var cleanup: some View {
        VStack(alignment: .leading, spacing: 0) {
            BeanSectionHeader("Clean up audio")
                .padding(.top, 28)
            Text(verbatim: ruleText)
                .font(BeanTheme.note)
                .foregroundStyle(BeanTheme.inkSecondary)
                .padding(.top, 8)
                .padding(.bottom, 14)
            BeanSettingsGroup {
                KeepAudioRow(library: library)
                BeanHairline()
                BeanSettingsRow("Can be cleaned up now", value: removableText, showsChevron: false)
            }
            Button("Clean up now") { confirmClean = true }
                .buttonStyle(.beanQuiet)
                .disabled((usage?.removable ?? 0) == 0)
                .padding(.top, 14)
            if let n = cleaned {
                Text(n == 0 ? String(localized: "Nothing was removed.") : String(localized: "Removed the audio of \(n) recordings."))
                    .font(BeanTheme.footnote)
                    .foregroundStyle(BeanTheme.inkSecondary)
                    .padding(.top, 8)
            }
            notes
        }
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let u = usage, u.transcriptOnly > 0 {
                Text("\(u.transcriptOnly) recordings only have a transcript left: their audio was removed by this rule.")
            }
            Text("Only transcribed recordings synced in all-day journal lose their audio; transcripts, summaries and marks stay. OpenBean also applies the rule on its own every hour.")
        }
        .font(BeanTheme.footnote)
        .foregroundStyle(BeanTheme.inkTertiary)
        .padding(.top, 14)
    }

    private var ruleText: String {
        switch settings.mode.audioRetention {
        case .afterTranscription:
            return String(localized: "The rule now is to delete audio after transcription. Transcribed recordings keep only their text.")
        case .sevenDays:
            return String(localized: "The rule now is to keep audio for 7 days. After that, transcribed recordings keep only their text.")
        case .forever:
            return String(localized: "The rule now is to keep everything. If you change it to 7 days, transcribed recordings will keep only their text after that.")
        }
    }

    private var removableText: String {
        guard let u = usage, u.removable > 0 else { return String(localized: "Nothing") }
        return String(localized: "\(u.removable) recordings, \(Self.size(u.removableBytes))")
    }

    private func clean() {
        let before = library.recordings.filter(\.audioRemoved).count
        library.applyAudioRetention()
        cleaned = library.recordings.filter(\.audioRemoved).count - before
        Task { await measure() }
    }

    private func measure() async {
        let rs = library.recordings.filter { !$0.isDictation }
        let mode = settings.mode
        let now = Date()
        // 现在能删的：和 applyAudioRetention 同一条规则（等着从设备删的那几条它会先留着，这里不细分）
        let removable = Set(rs.filter { r in
            r.downloaded && !r.audioRemoved && r.transcribed
                && AudioRetentionPolicy.check(source: r.recordingSource, retention: mode.audioRetention, audioExists: true,
                                              transcriptLines: library.transcript(r.id).count, syncedAt: r.syncedAt ?? r.start,
                                              now: now, awaitingRecorderDelete: false) == nil
        }.map(\.id))
        let transcriptOnly = rs.filter(\.audioRemoved).count
        let textCount = rs.filter(\.transcribed).count
        let fake = Flavor.isFake
        var measured = await Task.detached(priority: .userInitiated) {
            StorageUsage.measure(library: AppPaths.library, models: AppPaths.models, removable: removable,
                                 transcriptOnly: transcriptOnly, fakeModels: fake)
        }.value
        measured.textCount = textCount
        usage = measured
    }

    static func size(_ b: Int64) -> String { ByteCountFormatter.string(fromByteCount: b, countStyle: .file) }
}

struct StorageUsage: Sendable {
    var audio: Int64 = 0
    var audioCount = 0
    var text: Int64 = 0
    /// 有转写的录音条数（不由 `measure` 算，录音库里才知道）
    var textCount = 0
    var models: Int64 = 0
    var removable = 0
    var removableBytes: Int64 = 0
    var transcriptOnly = 0
    var total: Int64 { audio + text + models }

    /// 录音文件夹里 audio.ogg 和没下完的 download.part 算音频，其余（转写、摘要、对话段、日记、波形）算文字
    static func measure(library: URL, models: URL, removable: Set<UInt32>, transcriptOnly: Int, fakeModels: Bool) -> StorageUsage {
        var u = StorageUsage()
        u.transcriptOnly = transcriptOnly
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.fileSizeKey, .isRegularFileKey]
        if let e = fm.enumerator(at: library, includingPropertiesForKeys: keys) {
            var withAudio = Set<String>()
            for case let url as URL in e {
                guard let v = try? url.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
                let n = Int64(v.fileSize ?? 0)
                let name = url.lastPathComponent
                if name == "audio.ogg" || name == "download.part" {
                    u.audio += n
                    let folder = url.deletingLastPathComponent().lastPathComponent
                    if name == "audio.ogg" { withAudio.insert(folder) }
                    if let id = UInt32(folder), removable.contains(id), name == "audio.ogg" {
                        u.removable += 1
                        u.removableBytes += n
                    }
                } else {
                    u.text += n
                }
            }
            u.audioCount = withAudio.count
        }
        u.models = size(of: models)
        // 演示数据没有模型文件时按内置模型（SenseVoice + VAD + CAM++）总大小摆出来
        if fakeModels, u.models == 0 { u.models = 268_474_753 }
        return u
    }

    static func size(of dir: URL) -> Int64 {
        guard let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var n: Int64 = 0
        for case let url as URL in e { n += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
        return n
    }
}

/// 一条横条：音频、文字、模型各占多少
struct UsageBar: View {
    let usage: StorageUsage

    var body: some View {
        GeometryReader { g in
            let total = max(Double(usage.total), 1)
            let room = max(g.size.width - 4, 0)
            HStack(spacing: 2) {
                Rectangle().fill(BeanTheme.ink).frame(width: room * Double(usage.audio) / total)
                Rectangle().fill(BeanTheme.accent)
                    .frame(width: max(room * Double(usage.text) / total, usage.text > 0 ? 4 : 0))
                Rectangle().fill(BeanTheme.quiet).frame(width: room * Double(usage.models) / total)
                Spacer(minLength: 0)
            }
        }
        .frame(height: 14)
        .background(BeanTheme.well)
        .clipShape(.capsule)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Total \(StorageView.size(usage.total))"))
    }
}
