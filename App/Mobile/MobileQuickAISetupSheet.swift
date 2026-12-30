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
            Form {
                if availability.isAvailable {
                    Section {
                        Button {
                            settings.llmChoiceStored = LLMChoice.onDevice.rawValue
                            dismiss()
                            onConfigured()
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "apple.intelligence")
                                    .font(.title2)
                                    .foregroundStyle(BeanTheme.accent)
                                    .frame(width: 32)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Use Apple Intelligence (On-device)")
                                        .font(.callout.weight(.semibold))
                                        .foregroundStyle(BeanTheme.ink)
                                    Text("Private, free, and instant. Works offline on this iPhone.")
                                        .font(.caption)
                                        .foregroundStyle(BeanTheme.inkSecondary)
                                }
                                Spacer()
                                Image(systemName: "arrow.right.circle.fill")
                                    .font(.title3)
                                    .foregroundStyle(BeanTheme.accent)
                            }
                            .padding(.vertical, 4)
                        }
                        .buttonStyle(.plain)
                    } footer: {
                        Text("Summaries and polished drafts are generated on this iPhone. Nothing leaves this device automatically.")
                    }
                } else {
                    Section {
                        Label(OnDeviceText.unavailable(availability), systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                        if availability.userCanFix {
                            Button("Open the Settings app") {
                                if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                            }
                        }
                    } header: {
                        Text("On-device model unavailable")
                    } footer: {
                        Text("Recording, Bluetooth sync, and offline transcription work without Apple Intelligence. You can also open a transcribed recording and choose Organize with My AI to review and explicitly send text to your selected service.")
                    }
                }

                if let onCopyForAI {
                    Section {
                        Button {
                            dismiss()
                            onCopyForAI()
                        } label: {
                            Label("Copy transcript for AI", systemImage: "doc.on.doc")
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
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
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
    }
}

/// 说话人标签胶囊（iOS）：点击触发重命名弹窗
struct MobileSpeakerChip: View {
    let recordingID: UInt32
    let speaker: Int
    let library: LibraryStore
    let onTap: () -> Void

    private var tint: Color {
        switch speaker {
        case 0: return BeanTheme.accent
        case 1: return BeanTheme.sage
        case 2: return BeanTheme.ochre
        default: return BeanTheme.slate
        }
    }

    var body: some View {
        let label = library.speakerLabel(recordingID, speaker: speaker)
        Button(action: onTap) {
            HStack(spacing: 5) {
                Circle().fill(tint).frame(width: 6, height: 6)
                Text(label)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tint)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Capsule().fill(tint.opacity(0.12)))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Double-tap to rename this speaker")
    }
}
