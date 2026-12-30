// SPDX-License-Identifier: Apache-2.0

import OpenBeanKit
import OpenBeanLibrary
import OpenBeanVoice
import SwiftUI

/// Zero-context, hardware-first onboarding crafted around the 24/7 physical loop:
/// 1) Calm promise with sculpted Bean & Case illustration
/// 2) Interactive 3-gesture physical walkthrough (Take out & wear → Press once to record → Drop in case)
/// 3) Direct Bluetooth pairing (with zero-friction skip)
/// 4) Local-first processing status & Apple on-device summary choice
struct OnboardingView: View {
    let model: MobileModel
    @Environment(\.dismiss) private var dismiss
    @State private var step = 0
    @State private var activeGesture = 0
    @State private var deleteFromRecorder: Bool
    @State private var retention: AudioRetention
    @State private var useAppleOnDevice: Bool
    @State private var availability = OnDeviceLLM.availability
    @State private var hapticStep = 0

    private static let totalSteps = 4

    init(model: MobileModel, initialStep: Int = 0) {
        self.model = model
        _step = State(initialValue: min(max(initialStep, 0), Self.totalSteps - 1))
        _deleteFromRecorder = State(initialValue: model.settings.heartDeleteFromRecorder)
        _retention = State(initialValue: model.settings.heartAudioRetention)
        let avail = OnDeviceLLM.availability
        _availability = State(initialValue: avail)
        _useAppleOnDevice = State(initialValue: avail.isAvailable && model.settings.llmChoice != .none)
    }

    private var stageForCurrentStep: BeanPhysicalStage.Stage {
        switch step {
        case 0: return .hero
        case 1:
            switch activeGesture {
            case 0: return .wear
            case 1: return .record
            default: return .dock
            }
        case 2:
            return model.device.isReady ? .wear : .hero
        default:
            return .dock
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                TabView(selection: $step) {
                    page { welcomePage }.tag(0)
                    page { gesturesPage }.tag(1)
                    page { connectPage }.tag(2)
                    page { processingPage }.tag(3)
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
            }
            .background(BeanTheme.canvas.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) { footerBar }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if step > 0 {
                        Button {
                            hapticStep += 1
                            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { step -= 1 }
                        } label: {
                            Image(systemName: "chevron.left")
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Skip") { finish(connectNow: false) }
                        .font(.subheadline)
                        .foregroundStyle(BeanTheme.inkSecondary)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .sensoryFeedback(.selection, trigger: hapticStep)
        }
        .interactiveDismissDisabled()
    }

    private func page<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        ScrollView {
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.top, 8)
                .padding(.bottom, 120)
        }
        .scrollIndicators(.hidden)
    }

    private var footerBar: some View {
        VStack(spacing: 14) {
            // Minimalist step progress dots
            HStack(spacing: 8) {
                ForEach(0..<Self.totalSteps, id: \.self) { i in
                    Capsule()
                        .fill(i == step ? BeanTheme.accent : BeanTheme.hairline)
                        .frame(width: i == step ? 22 : 7, height: 7)
                        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: step)
                }
            }

            if step < Self.totalSteps - 1 {
                Button {
                    hapticStep += 1
                    withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) { step += 1 }
                } label: {
                    Text(step == 0 ? "Get started" : "Continue")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.glassProminent)
                .tint(BeanTheme.accent)

                if step == 0, !Flavor.isDemo {
                    Button {
                        DemoSessionHost.shared.setDemoMode(true)
                        dismiss()
                    } label: {
                        Text("Explore with sample data")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(BeanTheme.accent)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 2)
                }
            } else {
                Button {
                    hapticStep += 1
                    finish(connectNow: true)
                } label: {
                    Text("Begin capturing your day")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.glassProminent)
                .tint(BeanTheme.accent)
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 12)
        .padding(.bottom, 14)
        .background(
            LinearGradient(
                colors: [BeanTheme.canvas.opacity(0), BeanTheme.canvas.opacity(0.92), BeanTheme.canvas],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        )
    }

    // MARK: - Step 0: Pure Promise

    private var welcomePage: some View {
        VStack(spacing: 26) {
            BeanPhysicalStage(stage: .hero)
                .padding(.top, 20)

            VStack(spacing: 12) {
                Text("OPENBEAN")
                    .font(BeanTheme.sectionKicker)
                    .tracking(2.4)
                    .foregroundStyle(BeanTheme.accent)

                Text("Your quiet second memory.")
                    .font(.system(size: 32, weight: .bold))
                    .tracking(-0.4)
                    .foregroundStyle(BeanTheme.ink)
                    .multilineTextAlignment(.center)

                Text("Clip on your recorder and live your day. Press once when something matters — drop it back in the case and your diary, moments, and to-dos write themselves.")
                    .font(.body)
                    .foregroundStyle(BeanTheme.inkSecondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)
                    .padding(.horizontal, 6)
            }

            // Quiet trust strip
            HStack(spacing: 18) {
                trustPill(icon: "lock.shield", text: "Private by default")
                trustPill(icon: "moon.stars", text: "Works in pocket")
            }
            .padding(.top, 6)
        }
    }

    private func trustPill(icon: String, text: LocalizedStringKey) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.caption).foregroundStyle(BeanTheme.inkSecondary)
            Text(text).font(.caption.weight(.medium)).foregroundStyle(BeanTheme.inkSecondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(BeanTheme.well, in: Capsule())
    }

    // MARK: - Step 1: Interactive 3-Gesture Physical Story

    private var gesturesPage: some View {
        VStack(alignment: .leading, spacing: 20) {
            BeanPhysicalStage(stage: stageForCurrentStep)
                .frame(maxWidth: .infinity)

            VStack(alignment: .leading, spacing: 6) {
                Text("Three effortless gestures")
                    .font(.system(.title, weight: .bold))
                    .foregroundStyle(BeanTheme.ink)
                Text("Tap each step to see how your recorder works with OpenBean — no phone needed.")
                    .font(.subheadline)
                    .foregroundStyle(BeanTheme.inkSecondary)
            }

            VStack(spacing: 10) {
                gestureCard(
                    index: 0,
                    kicker: "STEP 1",
                    title: "Take it out & clip it on",
                    detail: "Lift the bean from its case. OpenBean stays quietly connected in the background all day.",
                    tint: BeanTheme.sage
                )
                gestureCard(
                    index: 1,
                    kicker: "STEP 2",
                    title: "Press once to record",
                    detail: "Capture a meeting, idea, or conversation with one press. Double-tap the top to mark a key moment.",
                    tint: BeanTheme.signal
                )
                gestureCard(
                    index: 2,
                    kicker: "STEP 3",
                    title: "Drop it back in the case",
                    detail: "As soon as it rests in the case, recordings sync over Bluetooth, transcribe offline on iPhone, and turn into today's diary.",
                    tint: BeanTheme.slate
                )
            }
        }
    }

    private func gestureCard(index: Int, kicker: String, title: LocalizedStringKey, detail: LocalizedStringKey, tint: Color) -> some View {
        let selected = activeGesture == index
        return Button {
            hapticStep += 1
            withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) {
                activeGesture = index
            }
        } label: {
            HStack(alignment: .top, spacing: 14) {
                Circle()
                    .fill(selected ? tint : BeanTheme.well)
                    .frame(width: 10, height: 10)
                    .padding(.top, 6)
                VStack(alignment: .leading, spacing: 3) {
                    Text(kicker)
                        .font(.caption2.weight(.semibold))
                        .tracking(0.8)
                        .foregroundStyle(selected ? tint : BeanTheme.inkTertiary)
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(BeanTheme.ink)
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(BeanTheme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(selected ? BeanTheme.surface : BeanTheme.well.opacity(0.55))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(selected ? tint.opacity(0.45) : Color.clear, lineWidth: 1.2)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Step 2: Connect Bean

    private var connectPage: some View {
        let device = model.device
        return VStack(spacing: 22) {
            BeanPhysicalStage(stage: device.isReady ? .wear : .hero)

            VStack(spacing: 8) {
                Text(device.isReady ? "Your bean is connected" : "Pair your recorder")
                    .font(.system(.title, weight: .bold))
                    .foregroundStyle(BeanTheme.ink)
                Text("Take your bean out of its charging case and hold it near this iPhone. OpenBean connects directly over Bluetooth.")
                    .font(.subheadline)
                    .foregroundStyle(BeanTheme.inkSecondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
            }

            EditorialCard(tint: device.isReady ? BeanTheme.sage : nil, padding: 18) {
                VStack(spacing: 14) {
                    HStack(spacing: 12) {
                        BeanHardwareGlyph(mode: device.isReady ? .wearing : (device.state == .searching ? .searching : .disconnected), size: 36)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(device.deviceName).font(.headline).foregroundStyle(BeanTheme.ink)
                            Text(connectStatusText).font(.subheadline).foregroundStyle(BeanTheme.inkSecondary)
                        }
                        Spacer()
                        if device.isReady {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.title2)
                                .foregroundStyle(BeanTheme.sage)
                        } else if device.state == .searching || device.state == .connecting {
                            ProgressView()
                        }
                    }

                    if let info = device.info {
                        Divider()
                        HStack(spacing: 16) {
                            Label("\(device.battery ?? info.micBattery ?? 0)%", systemImage: "battery.75percent")
                            if let cb = device.caseBattery ?? info.caseBattery {
                                Label("Case \(cb)%", systemImage: "case")
                            }
                            if !info.firmware.isEmpty {
                                Label("FW \(info.firmware)", systemImage: "cpu")
                            }
                        }
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(BeanTheme.inkSecondary)
                    }

                    if !device.isReady {
                        Button {
                            hapticStep += 1
                            model.connect()
                        } label: {
                            Label("Find my recorder", systemImage: "dot.radiowaves.left.and.right")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(.glass)
                    }
                }
            }

            Text("Don't have it on you right now? Tap Continue — you can connect anytime from the top of Today.")
                .font(.caption)
                .foregroundStyle(BeanTheme.inkTertiary)
                .multilineTextAlignment(.center)
        }
    }

    private var connectStatusText: String {
        switch model.device.state {
        case .idle: return String(localized: "Tap below to find it over Bluetooth")
        case .searching: return String(localized: "Searching nearby…")
        case .connecting: return String(localized: "Connecting…")
        case .ready: return String(localized: "Connected and ready")
        case let .failed(why): return why
        }
    }

    // MARK: - Step 3: Local Processing & Apple Intelligence

    private var processingPage: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Local by default")
                    .font(.system(.title, weight: .bold))
                    .foregroundStyle(BeanTheme.ink)
                Text("Automatic sync, offline transcription, and on-device summaries stay on this iPhone. Nothing is sent anywhere unless you explicitly choose to send a transcript.")
                    .font(.subheadline)
                    .foregroundStyle(BeanTheme.inkSecondary)
                    .lineSpacing(3)
            }
            .padding(.top, 12)

            EditorialCard(padding: 16) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "waveform.and.mic")
                        .font(.title3)
                        .foregroundStyle(BeanTheme.sage)
                        .frame(width: 28)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Offline speech recognition ready")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(BeanTheme.ink)
                        Text("Bundled SenseVoice and speaker models run completely offline on this iPhone.")
                            .font(.caption)
                            .foregroundStyle(BeanTheme.inkSecondary)
                    }
                }
            }

            VStack(spacing: 12) {
                if availability.isAvailable {
                    choiceCard(
                        selected: useAppleOnDevice,
                        icon: "apple.intelligence",
                        badge: String(localized: "Recommended"),
                        title: "Apple on-device summaries",
                        detail: "Writes summaries, conversation titles, and today's diary privately on this iPhone."
                    ) {
                        hapticStep += 1
                        useAppleOnDevice = true
                    }

                    choiceCard(
                        selected: !useAppleOnDevice,
                        icon: "doc.text",
                        badge: nil,
                        title: "Transcripts only",
                        detail: "Sync and transcribe locally without automatic summaries or daily diary."
                    ) {
                        hapticStep += 1
                        useAppleOnDevice = false
                    }
                } else {
                    EditorialCard(tint: BeanTheme.ochre, padding: 16) {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: "apple.intelligence")
                                .font(.title3)
                                .foregroundStyle(BeanTheme.ochre)
                                .frame(width: 28)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("On-device summaries unavailable")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(BeanTheme.ink)
                                Text(OnDeviceText.unavailable(availability))
                                    .font(.caption)
                                    .foregroundStyle(BeanTheme.inkSecondary)
                            }
                        }
                    }
                }
            }

            EditorialCard(padding: 16) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "paperplane")
                        .font(.title3)
                        .foregroundStyle(BeanTheme.accent)
                        .frame(width: 28)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Optional manual AI")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(BeanTheme.ink)
                        Text("Automatic tasks stay local. To use your own HTTPS AI service, open a transcribed recording, choose Organize with My AI, review the text, and explicitly confirm sending. Audio is never sent.")
                            .font(.caption)
                            .foregroundStyle(BeanTheme.inkSecondary)
                    }
                }
            }

            EditorialCard(padding: 16) {
                Toggle(isOn: $deleteFromRecorder) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Auto-clear bean after sync").font(.subheadline.weight(.semibold)).foregroundStyle(BeanTheme.ink)
                        Text("Frees storage on the recorder once safely synced and processed.")
                            .font(.caption).foregroundStyle(BeanTheme.inkSecondary)
                    }
                }
                .tint(BeanTheme.accent)
            }

            Label("Keep Bluetooth on and leave OpenBean open in the app switcher so iOS can wake it whenever the bean returns to its case.",
                  systemImage: "bell.badge")
                .font(.caption)
                .foregroundStyle(BeanTheme.inkSecondary)
                .padding(.horizontal, 4)
        }
        .onAppear { availability = OnDeviceLLM.availability }
    }

    private func choiceCard(selected: Bool, icon: String, badge: String?, title: LocalizedStringKey,
                            detail: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundStyle(selected ? BeanTheme.accent : BeanTheme.inkSecondary)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(title).font(.headline).foregroundStyle(BeanTheme.ink)
                        if let badge {
                            Text(badge)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(BeanTheme.accent)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(BeanTheme.accent.opacity(0.12), in: Capsule())
                        }
                    }
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(BeanTheme.inkSecondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 4)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selected ? BeanTheme.accent : BeanTheme.hairline)
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(selected ? BeanTheme.surface : BeanTheme.well.opacity(0.55))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(selected ? BeanTheme.accent : BeanTheme.hairline, lineWidth: selected ? 1.5 : 0.75)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Finish

    private func finish(connectNow: Bool) {
        let s = model.settings
        s.heartMode = true
        s.heartIntroSeen = true
        s.autoSync = true
        s.autoTranscribe = true
        s.heartDeleteFromRecorder = deleteFromRecorder
        s.heartAudioRetention = retention
        s.localASRModel = .senseVoice
        s.llmChoiceStored = (availability.isAvailable && useAppleOnDevice) ? LLMChoice.onDevice.rawValue : LLMChoice.none.rawValue
        s.onboardingDone = true
        Flavor.defaults.set(true, forKey: MobileModel.firstSyncAskedKey)
        Log.write("24/7 引导完成（本机转写，端侧AI=\(s.llmChoiceStored)，删设备=\(deleteFromRecorder)，保留=\(retention.rawValue)）")
        Notifier.requestPermission()
        if connectNow {
            model.connect()
        }
        dismiss()
    }
}
