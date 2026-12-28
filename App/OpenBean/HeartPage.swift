// SPDX-License-Identifier: Apache-2.0

import OpenBeanLibrary
import SwiftUI

// MARK: - Today（侧栏第一项）

struct HeartPage: View {
    let model: AppModel

    var body: some View {
        TodayView(model: model)
            .onChange(of: model.settings.heartMode) { _, now in
                Log.write(now ? "打开全天候日记模式" : "关闭全天候日记模式")
                if now {
                    model.nav.day = nil
                    model.library.notes.diary.catchUp()
                }
            }
    }
}

/// 兼容旧预览与空状态调用
struct HeartOffView: View {
    let setUp: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("All-day summary is off", systemImage: "sun.max")
        } description: {
            Text("Wear your bean all day, put it back in its case, and everything is sorted into today’s record automatically.")
        } actions: {
            Button("Turn on daily summary…", action: setUp)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
        }
    }
}

/// 兼容旧引用
struct HeartOnBadge: View {
    var body: some View {
        Label("Daily summary on", systemImage: "sparkles")
            .font(.caption.weight(.medium))
            .foregroundStyle(MacBeanTheme.accent)
            .padding(.horizontal, 8).padding(.vertical, 2)
            .background(Capsule().fill(MacBeanTheme.accent.opacity(0.12)))
    }
}

/// 兼容旧引用（模块设置已统一整合进原生 Settings 窗口）
struct ModuleSettingsToggle: View {
    let nav: Navigator
    let section: MainSection
    let help: Text

    var body: some View {
        Button {
            AppModel.shared.openSettings(section == .dictation ? .voiceTyping(cleanUp: false) : .heart)
        } label: {
            Label("Settings", systemImage: "gearshape")
        }
        .help(help)
    }
}

// MARK: - Microphone Studio（侧栏第三项：虚拟麦克风 + 物理按键 + 语音输入）

struct DictationPage: View {
    let model: AppModel

    var body: some View {
        MicrophoneStudioView(model: model)
    }
}

// MARK: - 设置锚点滚动辅助

struct ScrollToSettingsAnchor: ViewModifier {
    let nav: Navigator
    let proxy: ScrollViewProxy

    func body(content: Content) -> some View {
        content.onChange(of: nav.settingsAnchor, initial: true) { _, anchor in
            guard let anchor else { return }
            DispatchQueue.main.async {
                withAnimation { proxy.scrollTo(anchor, anchor: .top) }
                nav.settingsAnchor = nil
            }
        }
    }
}
