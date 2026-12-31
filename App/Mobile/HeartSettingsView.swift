// SPDX-License-Identifier: Apache-2.0

import OpenBeanKit
import OpenBeanLibrary
import OpenBeanVoice
import SwiftUI

// MARK: - 全天记录（心力模式）设置：「今天」页和设置里都能进
//
// 总开关、一天从几点开始、同步后从录音豆删除、本机音频留多久、端侧模型状态、说话人、后台和通知。
// 和 Mac 一样的设置项（存在同一组键里）；Mac 专属的（日记文件夹、每条录音写笔记、允许 Agent 读转写）这里没有。
// 打开开关：没走过引导就先走引导，看完最后一步才开。

struct HeartSettingsView: View {
    let model: MobileModel
    @State private var showIntro = false
    @State private var status: LLMService.Status?
    @State private var checking = false

    var body: some View {
        BeanPage("All-day journal") {
            VStack(alignment: .leading, spacing: 26) {
                switchGroup
                Group {
                    dayGroup
                    syncGroup
                    audioGroup
                }
                .disabled(!model.settings.heartMode)
                modelGroup
                backgroundGroup
            }
            .padding(.top, 20)
        }
        .sheet(isPresented: $showIntro) { HeartIntroSheet(model: model, step: 0) }
        .task(id: model.settings.llmChoiceStored) { await check() }
    }

    private var switchGroup: some View {
        BeanSettingsGroup(footer: "Wear your recorder all day. When it goes back in its case, OpenBean syncs the day, splits it into conversations and writes today's journal and to-dos.") {
            BeanSettingsToggleRow(title: "All-day journal", isOn: Binding(
                get: { model.settings.heartMode },
                set: { on in
                    if on { showIntro = true } else { model.settings.heartMode = false }
                }))
        }
    }

    private var dayGroup: some View {
        BeanSettingsGroup(title: "Each day",
                          footer: "Recordings before this hour count toward the previous day, in Today and in the diary.") {
            DayStartRow(settings: model.settings)
        }
    }

    private var syncGroup: some View {
        BeanSettingsGroup(title: "Sync",
                          footer: "Deleted recordings can't be recovered. A recording is only deleted when the copy on this iPhone is complete and checked against the recorder.") {
            BeanSettingsRow("Syncs when the recorder goes back in its case",
                            subtitle: "Always on in all-day journal, over Bluetooth, also in the background.",
                            showsChevron: false)
            BeanHairline()
            DeleteAfterSyncRow(settings: model.settings)
        }
    }

    private var audioGroup: some View {
        BeanSettingsGroup(title: "Audio",
                          footer: "Transcripts, summaries and the diary are kept. Applies to recordings synced while all-day journal is on.") {
            KeepAudioRow(library: model.library)
        }
    }

    private var modelGroup: some View {
        BeanSettingsGroup(title: "On-device AI",
                          footer: "Recordings are still synced over Bluetooth and transcribed offline without it; the diary and conversation summaries run when Apple Intelligence is enabled.") {
            serviceRow
            BeanHairline()
            NavigationLink { ModelChoiceView(model: model) } label: {
                BeanSettingsRow("Summaries and journal")
            }
            .buttonStyle(.plain)
            BeanHairline()
            NavigationLink { VoiceSettingsView(model: model) } label: {
                BeanSettingsRow("Speakers and my voice")
            }
            .buttonStyle(.plain)
        }
    }

    private var backgroundGroup: some View {
        BeanSettingsGroup(title: "Background",
                          footer: "Keep Bluetooth on. If you swipe OpenBean away in the app switcher, iOS stops waking it in the background until you open it again. Transcribing and the diary run when iOS allows it, or when you open OpenBean.") {
            NotificationPermissionRow(showsGranted: true)
        }
    }

    // MARK: 端侧模型

    private var serviceRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            if checking {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Checking Apple Intelligence…")
                        .foregroundStyle(BeanTheme.inkSecondary)
                }
            } else if let status {
                Text(status == .ok ? "Apple on-device model ready" : "Apple Intelligence unavailable")
                    .foregroundStyle(BeanTheme.ink)
            }
            Text(verbatim: model.settings.llmDisclosure.sentence)
                .font(BeanTheme.footnote)
                .foregroundStyle(BeanTheme.inkTertiary)
            if !checking, let status, status != .ok {
                Button("Check again") { Task { await check() } }
                    .font(BeanTheme.note.weight(.semibold))
                    .frame(minHeight: 44)
            }
        }
        .font(BeanTheme.body)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 12)
    }

    private func check() async {
        if Flavor.isDemo { status = .ok; return } // 演示数据不连任何服务
        guard let s = model.library.notes.backend else { status = nil; return }
        checking = true
        status = await s.check()
        checking = false
    }
}
