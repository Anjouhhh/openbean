// SPDX-License-Identifier: Apache-2.0

import OpenBeanVoice
import SwiftUI

/// 「认出我的声音」（Mac 放在心力模式设置里，iPhone 放在「说话人和我的声音」一页）：开关、一句话说明声纹只在本机、状态、「忘掉我的声音」
struct MyVoiceSection: View {
    @Bindable var speakers: SpeakerIdentity
    var wifiOnly = false
    @State private var confirmForget = false

    #if os(macOS)
    private let explanation: LocalizedStringKey = "Marks the sentences you said in transcripts. Your voiceprint is computed and kept on this Mac and never leaves it."
    #else
    private let explanation: LocalizedStringKey = "Marks the sentences you said in transcripts. Your voiceprint is computed and kept on this iPhone and never leaves it."
    #endif

    #if os(macOS)
    var body: some View {
        Section {
            Toggle(isOn: $speakers.diarizeEnabled) {
                Text("Separate speakers")
                Text("Labels each turn as Speaker 1, Speaker 2, and so on. Click any label in a transcript to rename it.")
            }
            Toggle(isOn: $speakers.enabled) {
                Text("Recognise my voice")
                Text(explanation)
            }
            if speakers.enabled || speakers.diarizeEnabled { statusRow }
            if speakers.voiceprint != nil {
                forgetButton
            }
        } header: {
            Text("Speakers")
        }
    }

    private var forgetButton: some View {
        Button("Forget my voice", role: .destructive) { confirmForget = true }
            .confirmationDialog("Forget your voice?", isPresented: $confirmForget) {
                Button("Forget my voice", role: .destructive) { speakers.forget() }
            } message: {
                forgetMessage
            }
    }
    #else
    var body: some View {
        BeanSettingsGroup(title: "Speakers", footer: explanation) {
            BeanSettingsToggleRow(title: "Separate speakers", isOn: $speakers.diarizeEnabled)
            BeanHairline()
            BeanSettingsToggleRow(title: "Recognise my voice", isOn: $speakers.enabled)
            if showsStatus {
                BeanHairline()
                statusRow
                    .font(BeanTheme.body)
                    .foregroundStyle(BeanTheme.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 12)
            }
            if speakers.voiceprint != nil {
                BeanHairline()
                forgetButton
            }
        }
    }

    private var showsStatus: Bool {
        guard speakers.enabled || speakers.diarizeEnabled else { return false }
        if case .off = speakers.status { return (speakers.backfillProgress?.total ?? 0) > 0 }
        return true
    }

    private var forgetButton: some View {
        Button {
            confirmForget = true
        } label: {
            Text("Forget my voice")
                .font(BeanTheme.body)
                .foregroundStyle(BeanTheme.signalText)
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .confirmationDialog("Forget your voice?", isPresented: $confirmForget, titleVisibility: .visible) {
            Button("Forget my voice", role: .destructive) { speakers.forget() }
        } message: {
            forgetMessage
        }
    }
    #endif

    private var forgetMessage: Text {
        Text("Deletes the voiceprint and the marks on every sentence, and turns this off. It can learn your voice again later.")
    }

    #if os(macOS)
    private let learningHint: LocalizedStringKey = "It needs long Heart mode recordings from two different days, with the Heart bean clipped on."
    private let small: Font = .caption
    private let warning: Color = .orange
    #else
    private let learningHint: LocalizedStringKey = "It needs long all-day recordings from two different days, with the recorder clipped on."
    private let small: Font = .footnote
    private let warning = BeanTheme.ink
    #endif

    @ViewBuilder private var statusRow: some View {
        VStack(alignment: .leading, spacing: 3) {
            switch speakers.status {
            case .off:
                EmptyView()
            case .needsModel, .downloadingModel, .modelFailed:
                Text("Bundled voice model is missing from this build.")
                    .font(small).foregroundStyle(warning)
            case let .learning(candidates, days):
                Text("Learning your voice")
                Text(learningHint)
                    .font(small).foregroundStyle(.secondary)
                if candidates > 0 {
                    Text("So far: \(candidates) recordings from \(days) days.").font(small).foregroundStyle(.secondary)
                }
            case let .ready(since, recordings):
                Text("Ready since \(since.formatted(date: .abbreviated, time: .omitted)), learned from \(recordings) recordings")
                Text("In transcripts, \(Text(WearerMark.symbol)) marks a sentence that sounds like you.")
                    .font(small).foregroundStyle(.secondary)
            }
            if let p = speakers.backfillProgress, p.total > 0 {
                Text("Checking earlier recordings… \(p.done) of \(p.total)").font(small).foregroundStyle(.secondary)
            }
        }
    }
}

/// 转写里标「这句是我说的」：句子前一个小圆点，颜色淡，不抢文字
enum WearerMark {
    static var symbol: AttributedString {
        var a = AttributedString("●")
        a.foregroundColor = Color.accentColor.opacity(0.6)
        a.font = .system(size: 7)
        a.baselineOffset = 2
        return a
    }

    /// 放在句子前面（带一个窄空格）
    static var prefix: AttributedString {
        symbol + AttributedString("\u{2009}")
    }
}
