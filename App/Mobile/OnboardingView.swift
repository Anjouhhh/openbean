// SPDX-License-Identifier: Apache-2.0

import OpenBeanKit
import OpenBeanLibrary
import OpenBeanVoice
import SwiftUI

/// 第一次打开的引导：承诺 → 录音豆的三个动作 → 连接（可以跳过）→ 录音整理到哪一步。
/// 页面上说的话只讲应用真的做的事，改文案前对一下代码和 Privacy/README.md
struct OnboardingView: View {
    let model: MobileModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var step: Int
    @State private var deleteFromRecorder: Bool
    @State private var retention: AudioRetention
    @State private var useAppleOnDevice: Bool
    @State private var availability: OnDeviceAvailability
    @State private var showBinding = false
    @State private var confirmRecorderDelete = false
    @State private var hapticStep = 0

    private static let totalSteps = 4

    init(model: MobileModel, initialStep: Int = 0) {
        self.model = model
        // 演示启动参数：-onboardingStep 0…3；-onboardingState noModel 看端侧模型不可用的样子
        var first = initialStep
        var avail = OnDeviceLLM.availability
        var useModel = avail.isAvailable && model.settings.llmChoice != .none
        if Flavor.isDemo {
            let defaults = UserDefaults.standard
            if defaults.object(forKey: "onboardingStep") != nil { first = defaults.integer(forKey: "onboardingStep") }
            avail = defaults.string(forKey: "onboardingState") == "noModel" ? .deviceNotEligible : .available
            useModel = avail.isAvailable
        }
        _step = State(initialValue: min(max(first, 0), Self.totalSteps - 1))
        _deleteFromRecorder = State(initialValue: model.settings.mode.deletesFromRecorderAfterSync)
        _retention = State(initialValue: model.settings.mode.audioRetention)
        _availability = State(initialValue: avail)
        _useAppleOnDevice = State(initialValue: useModel)
    }

    private var finish: BeanFinish { BeanFinish(color: model.device.info?.deviceColor) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                TabView(selection: $step) {
                    page { welcomePage(height: $0) }.tag(0)
                    page { _ in momentsPage }.tag(1)
                    page { connectPage(height: $0) }.tag(2)
                    page { _ in processingPage }.tag(3)
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                footer
            }
            .background(BeanTheme.canvas.ignoresSafeArea())
            .toolbar { toolbarItems }
            .navigationBarTitleDisplayMode(.inline)
            .sensoryFeedback(.selection, trigger: hapticStep)
            .sheet(isPresented: $showBinding) { bindingSheet }
            .confirmationDialog(
                "Delete from the recorder after syncing?",
                isPresented: $confirmRecorderDelete,
                titleVisibility: .visible
            ) {
                Button("Turn on automatic deletion", role: .destructive) {
                    complete(connectNow: true)
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Recordings synced in all-day journal will be permanently deleted from the recorder once the copy on this iPhone is checked complete and transcribed. This can't be undone.")
            }
            .task { applyDemoState() }
        }
        .interactiveDismissDisabled()
    }

    @ToolbarContentBuilder private var toolbarItems: some ToolbarContent {
        if step > 0 {
            ToolbarItem(placement: .topBarLeading) {
                Button { move(to: step - 1) } label: {
                    Image(systemName: "chevron.left")
                        .foregroundStyle(BeanTheme.ink)
                }
                .accessibilityLabel("Back")
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button { complete(connectNow: false, applyDeleteChoice: false) } label: {
                Text("Skip")
                    .font(BeanTheme.body.weight(.medium))
                    .foregroundStyle(BeanTheme.inkSecondary)
            }
        }
        .sharedBackgroundVisibility(.hidden)
    }

    private var bindingSheet: some View {
        NavigationStack {
            RecorderBindingView(model: model)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { showBinding = false }
                    }
                }
        }
    }

    private func page<C: View>(@ViewBuilder _ content: @escaping (CGFloat) -> C) -> some View {
        GeometryReader { geo in
            ScrollView {
                content(geo.size.height)
                    .frame(maxWidth: .infinity, minHeight: geo.size.height, alignment: .top)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
        }
    }

    private func move(to next: Int) {
        hapticStep += 1
        if reduceMotion {
            step = next
        } else {
            withAnimation(.snappy) { step = next }
        }
    }

    // MARK: - 底部

    private var footer: some View {
        VStack(spacing: 0) {
            OnboardingDots(step: step, total: Self.totalSteps)
                .padding(.bottom, 16)
            footerButtons
        }
        .padding(.horizontal, BeanTheme.pageMargin)
        .padding(.top, 8)
        .padding(.bottom, 8)
    }

    @ViewBuilder private var footerButtons: some View {
        switch step {
        case 0:
            Button("Get started") { move(to: 1) }
                .buttonStyle(.beanPrimary)
            // 用启动参数跑演示时也显示（截图要和设计一致），点了只是关掉引导
            if !Flavor.isDemo || Flavor.launchedWithDemoArg {
                OnboardingTextButton("Explore with sample data") {
                    DemoSessionHost.shared.setDemoMode(true)
                    dismiss()
                }
            }
        case 1:
            Button("Continue") { move(to: 2) }
                .buttonStyle(.beanPrimary)
        case 2:
            connectButtons
        default:
            Button("Start using OpenBean") {
                hapticStep += 1
                if needsDeleteConfirmation {
                    confirmRecorderDelete = true
                } else {
                    complete(connectNow: true)
                }
            }
            .buttonStyle(.beanPrimary)
        }
    }

    // MARK: - 1. 承诺

    private static let heroBars: [SpeechWave.Bar] = {
        let levels: [Double] = [0, 0, 0.2, 0, 0.5, 0.8, 0.6, 0.3, 0, 0, 0.4, 0.9, 0.7, 0.5, 0.2, 0, 0, 0.3, 0.6, 1,
                                0.8, 0.5, 0.7, 0.3, 0, 0, 0.4, 0.7, 0.5, 0, 0.2, 0.6, 0.9, 0.6, 0.3, 0, 0, 0.4, 0.2, 0]
        // 左半是已经说过的（墨色），右半是这一天还没到的
        return levels.enumerated().map { i, level in
            SpeechWave.Bar(level: level, tone: level > 0 && i < 20 ? .ink : .quiet)
        }
    }()

    private func welcomePage(height: CGFloat) -> some View {
        let art = min(340, max(180, height - 270))
        return VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 8)
            ZStack {
                SpeechWave(bars: Self.heroBars, barHeight: art * 0.44, barWidth: 5,
                           reserveMarkTrack: false, accessibilitySummary: "")
                BeanDeviceThumb(finish: finish, size: art, darkBacking: .glow)
            }
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)
            Spacer(minLength: 24)
            VStack(alignment: .leading, spacing: 14) {
                Text("What you said today,\nall here by tonight")
                    .font(BeanTheme.title)
                    .foregroundStyle(BeanTheme.ink)
                    .accessibilityAddTraits(.isHeader)
                lead(availability.isAvailable
                     ? "Clip on the recorder and go about your day. Daily notes and to-dos write themselves, all on this iPhone."
                     : "Clip on the recorder and go about your day. Recordings are turned into text on this iPhone.")
            }
            .padding(.horizontal, BeanTheme.pageMargin)
            .padding(.bottom, 16)
        }
    }

    private func lead(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(BeanTheme.body)
            .foregroundStyle(BeanTheme.inkSecondary)
            .lineSpacing(5)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func pageHeading(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(BeanTheme.pageTitle)
            .foregroundStyle(BeanTheme.ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: - 2. 三个动作

    private var momentsPage: some View {
        VStack(alignment: .leading, spacing: 6) {
            pageHeading("Three moves, and your phone stays in your pocket")
                .padding(.bottom, 14)
            moment(docked: false, title: "1. Take it out and clip it to your collar",
                   detail: "It stays connected to this iPhone in the background.")
            moment(docked: false, title: "2. Press once to start recording",
                   detail: "Press again to stop. When you hear something important, double-tap the top to mark it.")
            moment(docked: true, title: "3. Put it back in the case",
                   detail: availability.isAvailable
                       ? "Recordings come over by Bluetooth, then the transcript, daily notes and to-dos write themselves."
                       : "Recordings come over by Bluetooth, then they're turned into text by themselves.")
        }
        .padding(.horizontal, BeanTheme.pageMargin)
        .padding(.top, 8)
    }

    private func moment(docked: Bool, title: LocalizedStringKey, detail: LocalizedStringKey) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(spacing: 16))
        return layout {
            BeanDeviceThumb(finish: finish, docked: docked, size: 76)
                .frame(width: 92, height: 92)
                .background(BeanTheme.surface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(BeanTheme.rowTitle)
                    .foregroundStyle(BeanTheme.ink)
                Text(detail)
                    .font(BeanTheme.note)
                    .foregroundStyle(BeanTheme.inkSecondary)
                    .lineSpacing(3)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 14)
        .accessibilityElement(children: .combine)
    }

    // MARK: - 3. 连接

    private enum Pairing {
        case idle
        case searching
        case connected
        case needsKey
        case problem(ConnectionProblem)
        case failed(String)
    }

    private var pairing: Pairing {
        let device = model.device
        if device.isReady { return device.bindingRequired ? .needsKey : .connected }
        if let problem = device.problem { return .problem(problem) }
        switch device.state {
        case .idle: return .idle
        case .searching, .connecting: return .searching
        case .ready: return .connected
        case let .failed(why): return .failed(why)
        }
    }

    private func connectPage(height: CGFloat) -> some View {
        let ring = min(300, max(180, height - 230))
        let connected: Bool
        let searching: Bool
        switch pairing {
        case .connected, .needsKey: connected = true; searching = false
        case .searching: connected = false; searching = true
        default: connected = false; searching = false
        }
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                pageHeading("Put the recorder next to your iPhone")
                lead("Take it out of the charging case. It's found within seconds.")
            }
            .padding(.top, 8)
            ZStack {
                PairingRing(connected: connected, searching: searching)
                BeanDeviceThumb(finish: finish, size: ring * 0.7)
            }
            .frame(width: ring, height: ring)
            .frame(maxWidth: .infinity)
            .padding(.top, 18)
            pairingStatus
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
                .padding(.top, 24)
                .padding(.bottom, 8)
        }
        .padding(.horizontal, BeanTheme.pageMargin)
    }

    @ViewBuilder private var pairingStatus: some View {
        switch pairing {
        case .idle:
            EmptyView()
        case .searching:
            statusText(model.device.state == .connecting ? String(localized: "Connecting…")
                                                         : String(localized: "Looking for your recorder…"),
                       detail: nil)
        case .connected:
            connectedStatus
        case .needsKey:
            statusText(String(localized: "Binding key needed"),
                       detail: String(localized: "This recorder firmware requires a binding key before recordings can sync."))
        case let .problem(problem):
            VStack(spacing: 10) {
                statusText(problem.title, detail: problem.advice)
                if let settings = problem.settings {
                    Button {
                        openURL(settings.url)
                    } label: {
                        Text(verbatim: settings.label)
                    }
                    .buttonStyle(.beanQuiet(compact: true))
                }
            }
        case let .failed(why):
            statusText(why, detail: nil)
        }
    }

    private var connectedStatus: some View {
        let device = model.device
        let shown = device.deviceName == DeviceController.cleanDisplayName(nil) ? "soundcore Work" : device.deviceName
        let battery = device.battery ?? device.info?.micBattery
        let caseBattery = device.caseBattery ?? device.info?.caseBattery
        return VStack(spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark")
                    .font(BeanTheme.rowTitle)
                    .foregroundStyle(BeanTheme.accent)
                    .accessibilityHidden(true)
                Text("Connected to \(shown)")
                    .font(BeanTheme.rowTitle)
                    .foregroundStyle(BeanTheme.ink)
            }
            if let battery {
                Text(verbatim: caseBattery.map { String(localized: "Battery \(battery)%, case \($0)%") }
                     ?? String(localized: "Battery \(battery)%"))
                    .font(BeanTheme.note.monospacedDigit())
                    .foregroundStyle(BeanTheme.inkSecondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func statusText(_ title: String, detail: String?) -> some View {
        VStack(spacing: 4) {
            Text(verbatim: title)
                .font(BeanTheme.rowTitle)
                .foregroundStyle(BeanTheme.ink)
            if let detail {
                Text(verbatim: detail)
                    .font(BeanTheme.note)
                    .foregroundStyle(BeanTheme.inkSecondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var connectButtons: some View {
        switch pairing {
        case .connected, .searching:
            Button("Continue") { move(to: 3) }
                .buttonStyle(.beanPrimary)
                .disabled(!model.device.isReady)
        case .idle:
            Button("Find my recorder") { findRecorder() }
                .buttonStyle(.beanPrimary)
        case .problem, .failed:
            Button("Try again") { findRecorder() }
                .buttonStyle(.beanPrimary)
        case .needsKey:
            Button("Set up") { showBinding = true }
                .buttonStyle(.beanPrimary)
        }
        if case .needsKey = pairing {
            OnboardingTextButton("Later") { move(to: 3) }
        } else {
            OnboardingTextButton("I don't have it with me") { move(to: 3) }
        }
    }

    private func findRecorder() {
        hapticStep += 1
        model.connect()
    }

    // MARK: - 4. 整理到哪一步

    private var processingPage: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                pageHeading("How far should recordings be taken?")
                lead("Both happen on this iPhone, without the network.")
            }
            .padding(.top, 8)
            VStack(spacing: 10) {
                choice(title: "Write daily notes and to-dos",
                       detail: availability.isAvailable
                           ? String(localized: "Apple's on-device model writes summaries, daily notes and to-dos.")
                           : OnDeviceText.unavailable(availability),
                       selected: availability.isAvailable && useAppleOnDevice) { useAppleOnDevice = true }
                    .disabled(!availability.isAvailable)
                choice(title: "Text only",
                       detail: String(localized: "Transcribed offline after sync, with no summaries."),
                       selected: !(availability.isAvailable && useAppleOnDevice)) { useAppleOnDevice = false }
            }
            .padding(.top, 20)
            BeanSettingsToggleRow(title: "Clear the recorder after syncing",
                                  subtitle: "Only after the copy on this iPhone is checked complete",
                                  isOn: $deleteFromRecorder)
                .padding(.top, 16)
            if deleteFromRecorder {
                Text("Synced recordings are permanently deleted from the recorder once checked and transcribed on this iPhone. This can't be undone.")
                    .font(BeanTheme.footnote)
                    .foregroundStyle(BeanTheme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 12)
            }
            BeanHairline()
            ownAINote
                .padding(.top, 16)
            Text("Keep Bluetooth on and don't swipe OpenBean away in the app switcher, so it can sync in the background.")
                .font(BeanTheme.footnote)
                .foregroundStyle(BeanTheme.inkTertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 14)
                .padding(.bottom, 8)
        }
        .padding(.horizontal, BeanTheme.pageMargin)
        .onAppear { if !Flavor.isDemo { availability = OnDeviceLLM.availability } }
    }

    private func choice(title: LocalizedStringKey, detail: String, selected: Bool,
                        action: @escaping () -> Void) -> some View {
        Button {
            hapticStep += 1
            action()
        } label: {
            HStack(alignment: .top, spacing: 14) {
                Circle()
                    .strokeBorder(selected ? BeanTheme.accent : BeanTheme.inkTertiary, lineWidth: selected ? 7 : 1.6)
                    .frame(width: 22, height: 22)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(BeanTheme.rowTitle)
                        .foregroundStyle(BeanTheme.ink)
                    Text(verbatim: detail)
                        .font(BeanTheme.note)
                        .foregroundStyle(BeanTheme.inkSecondary)
                        .lineSpacing(3)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(16)
            .background(BeanTheme.surface, in: RoundedRectangle(cornerRadius: BeanTheme.cardRadius, style: .continuous))
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: BeanTheme.cardRadius, style: .continuous)
                        .strokeBorder(BeanTheme.accent, lineWidth: 2)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var ownAINote: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "paperplane")
                .font(BeanTheme.note)
                .foregroundStyle(BeanTheme.outboundInk)
                .frame(width: 34, height: 34)
                .background(BeanTheme.outbound, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)
            Text("To use your own AI, send from inside a recording later. You see everything before it's sent.")
                .font(BeanTheme.note)
                .foregroundStyle(BeanTheme.inkSecondary)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - 完成

    private var needsDeleteConfirmation: Bool {
        deleteFromRecorder && !model.settings.mode.deletesFromRecorderAfterSync
    }

    private func complete(connectNow: Bool, applyDeleteChoice: Bool = true) {
        let s = model.settings
        let committedDelete = applyDeleteChoice ? deleteFromRecorder : s.mode.deletesFromRecorderAfterSync
        s.heartMode = true
        s.heartIntroSeen = true
        s.autoSync = true
        s.autoTranscribe = true
        s.heartDeleteFromRecorder = committedDelete
        s.heartAudioRetention = retention
        s.localASRModel = .senseVoice
        s.llmChoiceStored = (availability.isAvailable && useAppleOnDevice) ? LLMChoice.onDevice.rawValue : LLMChoice.none.rawValue
        s.onboardingDone = true
        Flavor.defaults.set(true, forKey: MobileModel.firstSyncAskedKey)
        Log.write("24/7 引导完成（本机转写，端侧AI=\(s.llmChoiceStored)，删设备=\(committedDelete)，保留=\(retention.rawValue)）")
        Notifier.requestPermission()
        if connectNow {
            model.connect()
        }
        dismiss()
    }

    // MARK: - 演示启动参数

    /// -onboardingState ready|binding|searching|notFound|bluetoothOff|noPermission
    private func applyDemoState() {
        guard Flavor.isDemo, let raw = UserDefaults.standard.string(forKey: "onboardingState") else { return }
        let device = model.device
        let info = DemoData.info(battery: 78, charging: false, caseBattery: 92, recording: false)
        switch raw {
        case "ready": device.demoApply(state: .ready, info: info, activity: .idle)
        case "binding": device.demoApply(state: .ready, info: info, activity: .idle, bindingRequired: true)
        case "searching": device.demoApply(state: .searching, info: nil, activity: .idle)
        case "notFound": device.demoApply(state: .searching, info: nil, activity: .idle, problem: .notFound)
        case "bluetoothOff": device.demoApply(state: .searching, info: nil, activity: .idle, problem: .bluetoothOff)
        case "noPermission": device.demoApply(state: .searching, info: nil, activity: .idle, problem: .noPermission)
        default: break
        }
    }
}

/// 引导底部的进度点
struct OnboardingDots: View {
    let step: Int
    let total: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<total, id: \.self) { i in
                Capsule()
                    .fill(i == step ? BeanTheme.ink : BeanTheme.quiet)
                    .frame(width: i == step ? 22 : 6, height: 6)
            }
        }
        .animation(reduceMotion ? nil : .snappy, value: step)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(step + 1) of \(total)")
    }
}

/// 主按钮下面的次要动作，只有文字
struct OnboardingTextButton: View {
    let title: LocalizedStringKey
    let action: () -> Void

    init(_ title: LocalizedStringKey, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(BeanTheme.body.weight(.medium))
                .foregroundStyle(BeanTheme.ink)
                .frame(maxWidth: .infinity, minHeight: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, 4)
    }
}

/// 连接页的圆环：连上是强调色；在找的时候慢慢明暗（开了减弱动态效果就不动）
private struct PairingRing: View {
    let connected: Bool
    let searching: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let ring = Circle()
            .strokeBorder(connected ? BeanTheme.accent : BeanTheme.quiet, lineWidth: 3)
        if searching && !reduceMotion {
            PhaseAnimator([1.0, 0.35]) { strength in
                ring.opacity(strength)
            } animation: { _ in
                .easeInOut(duration: 0.9)
            }
        } else {
            ring
        }
    }
}
