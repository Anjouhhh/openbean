// SPDX-License-Identifier: Apache-2.0

import OpenBeanLibrary
import SwiftUI
import UIKit
import UserNotifications

// MARK: - 设置各页共用的页面框架和行

/// 一页设置：画布底色、系统的返回键、页面里的大标题、一列内容
struct BeanPage<Content: View>: View {
    private let title: LocalizedStringKey
    private let largeTitle: Bool
    private let content: () -> Content

    /// `largeTitle: false` 用 27 号的页面标题（长句子的标题）
    init(_ title: LocalizedStringKey, largeTitle: Bool = true, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.largeTitle = largeTitle
        self.content = content
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                heading
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, BeanTheme.pageMargin)
            .padding(.bottom, 32)
        }
        .background(BeanTheme.canvas.ignoresSafeArea())
        .tint(BeanTheme.accent)
        // 标题只给返回菜单和旁白用，导航栏里不再写一遍
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(removing: .title)
    }

    @ViewBuilder private var heading: some View {
        if largeTitle {
            Text(title)
                .font(BeanTheme.title)
                .foregroundStyle(BeanTheme.ink)
                .accessibilityAddTraits(.isHeader)
        } else {
            Text(title)
                .beanPageTitleStyle()
                .accessibilityAddTraits(.isHeader)
        }
    }
}

/// 点开是一组选项的设置行
struct BeanMenuRow<Value: Hashable>: View {
    let title: LocalizedStringKey
    @Binding var selection: Value
    let options: [Value]
    let label: (Value) -> String
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Menu {
            Picker(title, selection: $selection) {
                ForEach(options, id: \.self) { option in
                    Text(verbatim: label(option)).tag(option)
                }
            }
        } label: {
            BeanSettingsRow(title, value: label(selection))
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.45)
    }
}

/// 「手机上的音频」：心力模式的本机音频保留多久。只对心力模式同步进来的录音生效，关着时一直保留
struct KeepAudioRow: View {
    let library: LibraryStore

    var body: some View {
        BeanMenuRow(
            title: "Audio on this iPhone",
            selection: Binding(
                get: { library.settings.mode.audioRetention },
                set: { retention in
                    library.settings.heartAudioRetention = retention
                    Log.write("心力模式：本机音频保留改为 \(retention.rawValue)")
                    library.applyAudioRetention()
                }),
            options: [AudioRetention.afterTranscription, .sevenDays, .forever],
            label: { KeepAudioRow.label($0) })
            .disabled(!library.settings.heartMode)
    }

    static func label(_ retention: AudioRetention) -> String {
        switch retention {
        case .afterTranscription: return String(localized: "Delete after transcription")
        case .sevenDays: return String(localized: "7 days")
        case .forever: return String(localized: "Keep")
        }
    }
}

/// 「一天从几点开始」
struct DayStartRow: View {
    let settings: Settings

    var body: some View {
        BeanMenuRow(
            title: "A day starts at",
            selection: Binding(get: { settings.dayStartHour }, set: { settings.dayStartHour = $0 }),
            options: Array(0...8),
            label: { String(format: "%02d:00", $0) })
    }
}

/// 「同步后从录音豆删除」：默认关
struct DeleteAfterSyncRow: View {
    let settings: Settings

    var body: some View {
        BeanSettingsToggleRow(
            title: "Delete from the recorder after syncing",
            subtitle: "Only once the copy on this iPhone is checked complete. It can't be recovered.",
            isOn: Binding(get: { settings.heartDeleteFromRecorder }, set: { settings.heartDeleteFromRecorder = $0 }))
            .disabled(!settings.heartMode)
    }
}

/// 带小标题和一句说明的输入框
struct BeanFieldSection<Field: View>: View {
    private let title: LocalizedStringKey
    private let note: String?
    private let field: () -> Field

    init(_ title: LocalizedStringKey, note: String? = nil, @ViewBuilder field: @escaping () -> Field) {
        self.title = title
        self.note = note
        self.field = field
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(BeanTheme.rowTitle)
                .foregroundStyle(BeanTheme.ink)
                .accessibilityAddTraits(.isHeader)
            field()
                .font(BeanTheme.body)
                .foregroundStyle(BeanTheme.ink)
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .frame(minHeight: 52)
                .background(BeanTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            if let note {
                Text(verbatim: note)
                    .font(BeanTheme.footnote)
                    .foregroundStyle(BeanTheme.inkTertiary)
            }
        }
        .padding(.top, 20)
    }
}

/// 通知权限的一行：没开时给出去处；已经允许时默认什么都不占
struct NotificationPermissionRow: View {
    var showsGranted = false
    @State private var status: UNAuthorizationStatus?
    @Environment(\.scenePhase) private var phase

    var body: some View {
        VStack(spacing: 0) {
            switch status {
            case .denied?:
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                } label: {
                    BeanSettingsRow("Notifications are off", subtitle: "Open the Settings app to allow them",
                                    titleColor: BeanTheme.accent)
                }
                .buttonStyle(.plain)
                if !showsGranted { BeanHairline() }
            case .notDetermined?:
                Button {
                    Notifier.requestPermission()
                    Task {
                        try? await Task.sleep(for: .seconds(1))
                        await read()
                    }
                } label: {
                    BeanSettingsRow("Allow notifications", subtitle: "When today's record is updated or a sync needs you.",
                                    showsChevron: false, titleColor: BeanTheme.accent)
                }
                .buttonStyle(.plain)
                if !showsGranted { BeanHairline() }
            default:
                if showsGranted {
                    BeanSettingsRow("Notifications", subtitle: "When today's record is updated or a sync needs you.",
                                    value: String(localized: "On"), showsChevron: false)
                }
            }
        }
        .task(id: phase) { await read() }
    }

    private func read() async {
        if Flavor.isDemo { status = .authorized; return } // 演示数据不问系统
        status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }
}
