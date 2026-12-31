// SPDX-License-Identifier: Apache-2.0

import OpenBeanVoice
import SwiftUI
import UIKit

/// 就地端侧 AI 引导：当用户点击「摘要 / AI 成稿 / 写日记」而端侧模型未启用或不可用时弹出。
/// 仅提供 Apple 端侧模型启用或状态提示，以及「复制转写文本」选项，不提供自动云端连接配置。
struct MobileQuickAISetupSheet: View {
    @Bindable var settings: Settings
    let onConfigured: () -> Void
    var onCopyForAI: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var availability = OnDeviceLLM.availability
    @Environment(\.scenePhase) private var phase

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if availability.isAvailable {
                        available
                    } else {
                        unavailable
                    }
                    if let onCopyForAI {
                        Button("Copy transcript for AI") {
                            dismiss()
                            onCopyForAI()
                        }
                        .buttonStyle(.beanQuiet)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, BeanTheme.pageMargin)
                .padding(.vertical, 8)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(BeanTheme.canvas.ignoresSafeArea())
            .tint(BeanTheme.accent)
            .navigationTitle("On-device AI")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onAppear { availability = OnDeviceLLM.availability }
            .onChange(of: phase) { _, p in if p == .active { availability = OnDeviceLLM.availability } }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    @ViewBuilder private var available: some View {
        Button("Use Apple Intelligence (On-device)") {
            settings.llmChoiceStored = LLMChoice.onDevice.rawValue
            dismiss()
            onConfigured()
        }
        .buttonStyle(.beanPrimary)
        note("Private, free, and instant. Works offline on this iPhone.")
        note("Summaries and polished drafts are generated on this iPhone. Nothing leaves this device automatically.")
    }

    @ViewBuilder private var unavailable: some View {
        BeanSectionHeader("On-device model unavailable")
        DetailNotice(systemImage: "exclamationmark.triangle", text: OnDeviceText.unavailable(availability)) {
            if availability.userCanFix {
                Button("Open the Settings app") {
                    if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                }
                .buttonStyle(.beanPrimary(compact: true))
            }
        }
        note("Recording, Bluetooth sync, and offline transcription work without Apple Intelligence. You can also open a transcribed recording and use the My AI tab to review and explicitly send text to your selected service.")
    }

    private func note(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(BeanTheme.footnote)
            .foregroundStyle(BeanTheme.inkSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
