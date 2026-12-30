// SPDX-License-Identifier: Apache-2.0

import SwiftUI

/// 转写上方的「干净 / 原文」切换：改的就是设置里的「去掉语气词」（复制、导出、笔记也跟着它）
struct TranscriptStylePicker: View {
    @Bindable var settings: Settings

    #if os(macOS)
    var body: some View {
        Picker("Transcript text", selection: $settings.cleanTranscripts) {
            Text("Clean").tag(true)
            Text("Original").tag(false)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .help("Clean hides filler words, stutters and repeats. Original is the text as recognised.")
    }
    #else
    /// iPhone 上是一个「干净版 ▾」菜单
    var body: some View {
        Menu {
            Picker("Transcript text", selection: $settings.cleanTranscripts) {
                Text("Clean version").tag(true)
                Text("Original").tag(false)
            }
        } label: {
            HStack(spacing: 4) {
                Text(settings.cleanTranscripts ? "Clean version" : "Original")
                    .font(BeanTheme.note.weight(.medium))
                    .foregroundStyle(BeanTheme.ink)
                Image(systemName: "chevron.down")
                    .font(BeanTheme.footnote)
                    .foregroundStyle(BeanTheme.inkTertiary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityHint(Text("Clean hides filler words, stutters and repeats. Original is the text as recognised."))
    }
    #endif
}
