// SPDX-License-Identifier: Apache-2.0

import OpenBeanLibrary
import OpenBeanVoice
import SwiftUI

// MARK: - 心力模式引导（手机上分页）
//
// 是什么 → 文字去了哪（转写在本机；自动整理只用 Apple 端侧模型）→ 每次同步之后（从录音豆删除、本机音频留多久）
// → 打开（在后台怎么工作；这一步请求通知权限）。和第一次打开的引导同一套样子。
// 心力模式只有在最后一步点「打开心力模式」才开；「以后再说」不开，心力模式页关着时可以再打开引导。

struct HeartIntroSheet: View {
    let model: MobileModel
    @State private var step: Int
    @State private var deleteFromRecorder: Bool
    @State private var retention: AudioRetention
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    static let steps = 4

    init(model: MobileModel, step: Int = 0) {
        self.model = model
        let p = model.settings.heartIntroPrefill
        _step = State(initialValue: min(max(step, 0), Self.steps - 1))
        _deleteFromRecorder = State(initialValue: p.deleteFromRecorder)
        _retention = State(initialValue: p.audioRetention)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                TabView(selection: $step) {
                    page { what }.tag(0)
                    page { privacy }.tag(1)
                    page { choices }.tag(2)
                    page { turnOn }.tag(3)
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                footer
            }
            .background(BeanTheme.canvas.ignoresSafeArea())
            .toolbar { toolbarItems }
            .navigationBarTitleDisplayMode(.inline)
        }
        .interactiveDismissDisabled()
    }

    @ToolbarContentBuilder private var toolbarItems: some ToolbarContent {
        if step > 0 {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    if reduceMotion { step -= 1 } else { withAnimation(.snappy) { step -= 1 } }
                } label: {
                    Image(systemName: "chevron.left")
                        .foregroundStyle(BeanTheme.ink)
                }
                .accessibilityLabel("Back")
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button { later() } label: {
                Text("Later")
                    .font(BeanTheme.body.weight(.medium))
                    .foregroundStyle(BeanTheme.inkSecondary)
            }
        }
        .sharedBackgroundVisibility(.hidden)
    }

    private func page<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        ScrollView {
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, BeanTheme.pageMargin)
                .padding(.top, 8)
                .padding(.bottom, 16)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private var footer: some View {
        VStack(spacing: 16) {
            OnboardingDots(step: step, total: Self.steps)
            if step < Self.steps - 1 {
                Button("Continue") {
                    if reduceMotion { step += 1 } else { withAnimation(.snappy) { step += 1 } }
                }
                .buttonStyle(.beanPrimary)
            } else {
                Button("Turn on all-day journal") { turnOnNow() }
                    .buttonStyle(.beanPrimary)
            }
        }
        .padding(.horizontal, BeanTheme.pageMargin)
        .padding(.vertical, 8)
    }

    // MARK: 各页

    private func header(_ title: LocalizedStringKey, _ text: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(BeanTheme.pageTitle)
                .foregroundStyle(BeanTheme.ink)
                .accessibilityAddTraits(.isHeader)
            Text(text)
                .font(BeanTheme.body)
                .foregroundStyle(BeanTheme.inkSecondary)
                .lineSpacing(5)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var what: some View {
        let summaries = OnDeviceLLM.availability.isAvailable
        return VStack(alignment: .leading, spacing: 20) {
            BeanDeviceThumb(finish: BeanFinish(color: model.device.info?.deviceColor), size: 150)
                .frame(maxWidth: .infinity)
            header("Meet all-day journal",
                   "Wear the recorder through the day. Put it back in its case and OpenBean takes care of the rest, even with your iPhone in your pocket.")
            VStack(spacing: 0) {
                IntroRow("arrow.triangle.2.circlepath", "Syncs over Bluetooth by itself when the recorder is back in its case.")
                BeanHairline()
                IntroRow("text.bubble", "Transcribes on this iPhone and splits the day into conversations.")
                if summaries {
                    BeanHairline()
                    IntroRow("book.closed", "Apple's on-device model writes today's notes and to-dos.")
                }
                BeanHairline()
                IntroRow("trash", "Can delete synced recordings from the recorder once the copy here is checked. This stays off unless you turn it on.")
            }
        }
    }

    private var privacy: some View {
        VStack(alignment: .leading, spacing: 20) {
            header("Where your words go",
                   "Automatic sync, transcription, and on-device summaries stay on this iPhone.")
            VStack(spacing: 0) {
                IntroRow("iphone", "Speech is transcribed on this iPhone, offline, using bundled models.")
                BeanHairline()
                IntroRow("lock.shield", verbatim: model.settings.llmDisclosure.sentence)
                BeanHairline()
                IntroRow("waveform", "OpenBean never uploads your audio.")
            }
        }
    }

    private var choices: some View {
        VStack(alignment: .leading, spacing: 20) {
            header("After each sync", "You can change these later in Settings.")
            BeanSettingsGroup(footer: "Deleted recordings can't be recovered.") {
                BeanSettingsToggleRow(title: "Delete from the recorder after syncing",
                                      subtitle: "Only once the copy on this iPhone is checked complete. It can't be recovered.",
                                      isOn: $deleteFromRecorder)
            }
            BeanSettingsGroup(footer: "Transcripts, summaries and the diary are always kept.") {
                BeanMenuRow(title: "Audio on this iPhone", selection: $retention,
                            options: [AudioRetention.afterTranscription, .sevenDays, .forever],
                            label: KeepAudioRow.label)
            }
        }
    }

    private var turnOn: some View {
        VStack(alignment: .leading, spacing: 20) {
            header("Ready to turn on all-day journal", "Here's what happens from now on.")
            VStack(spacing: 0) {
                IntroRow("arrow.triangle.2.circlepath", "Syncs automatically when the recorder goes back in its case")
                BeanHairline()
                if deleteFromRecorder {
                    IntroRow("trash",
                             "Synced recordings are permanently deleted from the recorder once checked and transcribed on this iPhone. This can't be undone.",
                             tint: BeanTheme.signalText)
                } else {
                    IntroRow("tray.full", "Recordings stay on the recorder")
                }
                BeanHairline()
                IntroRow("waveform", verbatim: retentionReviewText,
                         tint: retention == .forever ? BeanTheme.inkSecondary : BeanTheme.signalText)
                BeanHairline()
                IntroRow("iphone.radiowaves.left.and.right",
                         "Works in the background. Keep Bluetooth on, and don't swipe OpenBean away in the app switcher — iOS then stops waking it until you open it again.")
                BeanHairline()
                IntroRow("bell", "A notification when today's record is updated or something needs you (iOS asks once).")
            }
        }
    }

    private var retentionReviewText: String {
        switch retention {
        case .afterTranscription:
            return String(localized: "Local audio is removed from this iPhone once transcribed. Transcripts and summaries stay. This can't be undone.")
        case .sevenDays:
            return String(localized: "Local audio is removed from this iPhone after 7 days. Transcripts and summaries stay. This can't be undone.")
        case .forever:
            return SyncRunText.retention(.forever)
        }
    }

    // MARK: 动作

    private func later() {
        model.settings.heartIntroSeen = true
        Log.write("心力模式引导：以后再说（第 \(step + 1) 步）")
        dismiss()
    }

    private func turnOnNow() {
        let s = model.settings
        s.heartDeleteFromRecorder = deleteFromRecorder
        s.heartAudioRetention = retention
        s.heartIntroSeen = true
        s.heartMode = true
        Log.write("心力模式引导：打开心力模式（同步后从设备删除=\(deleteFromRecorder)，本机音频=\(retention.rawValue)）")
        Notifier.requestPermission()
        MobileRouter.shared.open(.today)
        dismiss()
    }
}

/// 引导里的一条说明：图标列固定宽度
private struct IntroRow: View {
    private let icon: String
    private let text: Text
    private let tint: Color

    init(_ icon: String, _ text: LocalizedStringKey, tint: Color = BeanTheme.inkSecondary) {
        self.icon = icon
        self.text = Text(text)
        self.tint = tint
    }

    init(_ icon: String, verbatim text: String, tint: Color = BeanTheme.inkSecondary) {
        self.icon = icon
        self.text = Text(verbatim: text)
        self.tint = tint
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Image(systemName: icon)
                .foregroundStyle(tint)
                .frame(width: 26)
                .accessibilityHidden(true)
            text
                .font(BeanTheme.note)
                .foregroundStyle(BeanTheme.ink)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 13)
    }
}
