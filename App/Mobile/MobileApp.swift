// SPDX-License-Identifier: Apache-2.0

import OpenBeanKit
import OpenBeanLibrary
import OpenBeanVoice
import SwiftUI

/// iOS 版的总装：和 Mac 版的 AppModel 一样把共用的存储接起来（App/Shared），只是没有语音输入、HUD、快捷键、MCP、自动更新。
/// 演示数据：启动参数 -demo 或环境变量 OPENBEAN_DEMO=1（见 Flavor），不碰蓝牙、不调用大模型
@MainActor
final class MobileModel {
    static var shared = MobileModel()
    /// 演示数据要在建任何存储之前准备好（属性按声明顺序初始化）
    private let demoPrepared: Void = Flavor.isFake ? DemoData.prepare() : ()
    let settings = Settings()
    let device = DeviceController()
    let models = ModelStore()
    lazy var library = LibraryStore(device: device, settings: settings)
    lazy var autoSync = AutoSync(device: device, library: library, settings: settings)
    /// 词表变了就重新应用到已有的转写（iOS 版还没有编辑词表的界面，词表文件在 App 的 Application Support 里）
    lazy var glossaryBackfill = GlossaryBackfill(library: library)
    let background = BackgroundSync()

    /// 用户点过「连接」之后，每次启动都自动连（第一次启动不连：连就会弹蓝牙权限）
    static let connectKey = "connectAtLaunch"
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        Log.write("iOS 版启动 \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] ?? "?") (\(Bundle.main.infoDictionary?["CFBundleVersion"] ?? "?"))\(Flavor.isDemo ? " 演示数据" : "")")
        if Flavor.isDemo {
            models.demoSet(.ready)
            applyDemoScenario()
            if LiveActivityManager.demoRequested { LiveActivityManager.shared.attach(self) }
            return
        }
        sanitizeLegacyPreferences()
        models.check()
        if !settings.onboardingDone {
            MobileRouter.shared.showOnboarding = true
        }
        if UserDefaults.standard.bool(forKey: "selftestSummarize") {
            Task { await ModelSelfTest.run() }
            return
        }
        if let file = UserDefaults.standard.string(forKey: "selftestTranscribe") {
            Task { await selfTestTranscribe(file) }
            return
        }
        device.onEvent = { [weak self] e in
            guard let self else { return }
            // 第一次同步还没问过时，放回充电盒也不自己开始同步
            if case .charging = e, !settings.heartMode, !Flavor.defaults.bool(forKey: Self.firstSyncAskedKey) { return }
            autoSync.handle(e)
        }
        library.onListRefreshed = { [weak self] in self?.listRefreshed() }
        device.onConnected = { [weak self] in Task { await self?.library.refreshDeviceList() } }
        if Flavor.defaults.bool(forKey: Self.connectKey) { device.start() }
        glossaryBackfill.start()
        // 「认出我的声音」：补算还没判定过的录音（开着才做）
        library.speakers.models = models
        library.speakers.start()
        // 已转写的录音补算对话段；开着心力模式时今天和昨天的日记补一遍（没变就不调用大模型）
        library.conversations.backfill()
        library.notes.diary.catchUp()
        // 后台同步：后台下完的录音交给后台处理任务转写、写日记，结果发通知（BackgroundSync.swift）
        background.attach(self)
        LiveActivityManager.shared.attach(self)
        // 内置语音模型缺失时或 App 在后台时先不转写
        let inBackground = library.deferTranscription
        library.deferTranscription = { [weak self] in
            guard let self else { return false }
            return self.models.state != .ready || inBackground()
        }
        models.onReady = { [weak self] in Task { await self?.transcribeBacklog() } }
        // 模型已经就绪、上次留下没转写的：启动时补上
        if models.state == .ready { Task { [weak self] in await self?.transcribeBacklog() } }
        // 心力模式录音的本机音频保留期：启动时和之后每小时看一遍（同步、转写完也会看）
        Task { [weak self] in
            while !Task.isCancelled {
                self?.library.applyAudioRetention()
                try? await Task.sleep(for: .seconds(3600))
            }
        }
    }

    /// Clear legacy automatic cloud and non-bundled ASR preferences on startup.
    private func sanitizeLegacyPreferences() {
        if settings.localASRModel != .senseVoice { settings.localASRModel = .senseVoice }
        if !settings.polishEndpoint.isEmpty { settings.polishEndpoint = "" }
        if !settings.polishAPIKey.isEmpty { settings.polishAPIKey = "" }
        if !settings.cloudProvider.isEmpty { settings.cloudProvider = "" }
        if settings.cloudConfirmed { settings.cloudConfirmed = false }
        if settings.llmChoiceStored == LLMChoice.service.rawValue { settings.llmChoiceStored = "" }
    }

    /// 自检：启动参数 -selftestTranscribe <文件名>（相对 App 的 Documents），离线转写这个文件，
    /// 结果和耗时写进日志。不连蓝牙，不动录音库。模拟器、真机上验证转写链路用
    private func selfTestTranscribe(_ name: String) async {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url = name.hasPrefix("/") ? URL(fileURLWithPath: name) : docs.appendingPathComponent(name)
        Log.write("自检：转写 \(url.lastPathComponent)，模型 \(models.state)")
        guard models.state == .ready else { return }
        let modelsDir = AppPaths.models
        let t0 = Date()
        let result = await Task.detached(priority: .userInitiated) {
            Result { try FileTranscriber.transcribe(url: url, models: modelsDir, glossary: GlossaryCorrector(terms: []), progress: { _ in }) }
        }.value
        let secs = Date().timeIntervalSince(t0)
        switch result {
        case let .success(segs):
            let audio = segs.last?.end ?? 0
            Log.write(String(format: "自检：转写完成 %d 句，音频约 %.1f 秒，用了 %.2f 秒：", segs.count, audio, secs)
                      + segs.map(\.text).joined(separator: " / "))
        case let .failure(e):
            Log.write("自检：转写失败（\(String(format: "%.2f", secs)) 秒）：\(e)")
        }
    }

    /// 演示场景：启动参数 -demoState wearing|recording|inCase|syncing|disconnected|connecting|playing|authRequired|onboarding|beanSheet|whiteHealth|liveListen|findBean，
    /// 设置页 -settingsScreen privacy|model|speech|journal|words|voice|aiService|storage|binding|about|licences|root
    private func applyDemoScenario() {
        let scenario = UserDefaults.standard.string(forKey: "demoState") ?? "wearing"
        switch scenario {
        case "recording":
            device.demoApply(state: .ready, info: DemoData.info(battery: 78, charging: false, caseBattery: 92, recording: true),
                             activity: .idle, recordingAge: 868)
        case "inCase":
            device.demoApply(state: .ready, info: DemoData.info(battery: 84, charging: true, caseBattery: 90, caseCharging: false, recording: false),
                             activity: .idle)
        case "syncing":
            device.demoApply(state: .ready, info: DemoData.info(battery: 65, charging: true, caseBattery: 88, recording: false),
                             activity: .syncing)
            library.demoSet(sync: .downloading(id: 0, done: 0, total: 2, fraction: 0.46, kbps: 38.4), secondsLeft: 3 * 60)
        case "disconnected":
            device.demoApply(state: .idle, info: nil, activity: .idle)
        case "connecting":
            device.demoApply(state: .connecting, info: nil, activity: .idle)
        case "playing":
            device.demoApply(state: .ready, info: DemoData.info(battery: 78, charging: false, caseBattery: 92, recording: false),
                             activity: .idle)
            if let r = library.recordings.first(where: { $0.downloaded && !$0.isDictation }) {
                Playback.shared.open(r, library: library)
                Playback.shared.seek(min(312, max(0, r.duration * 0.15)))
            }
        case "authRequired":
            device.demoApply(state: .ready, info: DemoData.info(battery: 74, charging: false, caseBattery: 82, recording: false),
                             activity: .idle, bindingRequired: true)
        case "onboarding":
            device.demoApply(state: .idle, info: nil, activity: .idle)
            MobileRouter.shared.showOnboarding = true
        case "beanSheet":
            device.demoApply(state: .ready, info: DemoData.info(battery: 78, charging: false, caseBattery: 92, recording: false),
                             activity: .idle)
            MobileRouter.shared.showBeanSheet = true
        case "whiteHealth":
            device.demoApply(state: .ready, info: DemoData.info(battery: 64, charging: false, caseBattery: 88, recording: false,
                                                                color: 1, autoPowerOff: true, autoPowerOffLevel: 1,
                                                                pickupLED: false, caseLED: true),
                             activity: .idle)
            MobileRouter.shared.showBeanSheet = true
        case "liveListen":
            device.demoApply(state: .ready, info: DemoData.info(battery: 78, charging: false, caseBattery: 92, recording: true),
                             activity: .idle, recordingAge: 870)
            MobileRouter.shared.showLiveListen = true
        case "findBean":
            device.demoApply(state: .ready, info: DemoData.info(battery: 72, charging: false, caseBattery: 85, recording: false),
                             activity: .idle)
            MobileRouter.shared.showFindBean = true
        default:
            device.demoApply(state: .ready, info: DemoData.info(battery: 72, charging: false, caseBattery: 85, recording: false),
                             activity: .idle)
        }
        // Keep demo launch arguments -tab recorder / -tab settings / -settingsScreen working smoothly
        if let rawTab = UserDefaults.standard.string(forKey: "tab") {
            if rawTab == "recorder" { MobileRouter.shared.showBeanSheet = true }
            if rawTab == "settings" { MobileRouter.shared.showSettingsSheet = true }
        }
        if UserDefaults.standard.string(forKey: "settingsScreen") != nil {
            MobileRouter.shared.showSettingsSheet = true
        }
    }

    /// 录音豆页的「连接」：开始连接循环（之后每次启动自动连）
    func connect() {
        Flavor.defaults.set(true, forKey: Self.connectKey)
        guard !Flavor.isDemo else {
            device.demoApply(state: .ready, info: DemoData.info(battery: 76, charging: false, caseBattery: 88, recording: false), activity: .idle)
            return
        }
        device.start()
    }

    // MARK: 积下的转写

    /// 模型到位后：把已经下到本机、还没转写的录音一条一条转写（短的先来）
    private func transcribeBacklog() async {
        guard settings.autoTranscribe else { return }
        let fm = FileManager.default
        let ids = library.recordings
            .filter { $0.downloaded && !$0.transcribed && fm.fileExists(atPath: library.audioURL($0.id).path) }
            .sorted { $0.durationMs < $1.durationMs }.map(\.id)
        guard !ids.isEmpty else { return }
        Log.write("语音模型已就绪，补转写 \(ids.count) 条")
        for id in ids where library.recordings.first(where: { $0.id == id })?.transcribed == false {
            await library.transcribe(id)
        }
    }

    // MARK: 第一次同步先问

    /// 第一次读到录音豆上有没下载的录音：先问，不自己开始（可能是几小时的量）。问过之后照常自动同步
    static let firstSyncAskedKey = "firstSyncAsked"

    private func listRefreshed() {
        if !Flavor.defaults.bool(forKey: Self.firstSyncAskedKey), !settings.heartMode {
            let pending = library.pendingDownloads()
            guard !pending.isEmpty else { return }
            if MobileRouter.shared.firstSync == nil {
                let seconds = pending.reduce(0.0) { $0 + Double($1.durationMs) / 1000 }
                let offer = FirstSyncOffer(count: pending.count, audioSeconds: seconds,
                                           bluetoothSeconds: library.pendingSyncSeconds ?? 0)
                Log.write("第一次同步：录音豆上有 \(pending.count) 条、\(Int(seconds)) 秒，先问用户"
                          + "（预计蓝牙 \(Int(offer.bluetoothSeconds)) 秒）")
                MobileRouter.shared.firstSync = offer
            }
            return
        }
        autoSync.listRefreshed()
    }

    /// 用户对「第一次同步」的回答。同步：以后照常自动同步；先不：关掉自动同步（设置里能再打开，录音豆页能手动同步）。
    func answerFirstSync(syncNow: Bool) {
        Flavor.defaults.set(true, forKey: Self.firstSyncAskedKey)
        MobileRouter.shared.firstSync = nil
        Log.write("第一次同步：用户选了\(syncNow ? "现在同步" : "先不同步，自动同步关掉")")
        guard !Flavor.isDemo else { return }
        if syncNow { autoSync.listRefreshed() } else { settings.autoSync = false }
    }
}

/// 第一次连上时录音豆上积着的录音（问用户要不要全部同步）
struct FirstSyncOffer: Equatable {
    let count: Int
    let audioSeconds: Double
    /// 经蓝牙传完大约要多久
    let bluetoothSeconds: Double
    var audioText: String { Duration.seconds(audioSeconds).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)) }
    var bluetoothText: String { DeviceTab.minutes(bluetoothSeconds) }
}

@MainActor @Observable
final class DemoSessionHost {
    static let shared = DemoSessionHost()
    var epoch = 0

    func setDemoMode(_ enabled: Bool) {
        guard !Flavor.launchedWithDemoArg else { return }
        guard UserDefaults.standard.bool(forKey: Flavor.demoModeKey) != enabled else { return }
        MobileModel.shared.device.pauseReconnect()
        UserDefaults.standard.set(enabled, forKey: Flavor.demoModeKey)
        let next = MobileModel()
        MobileModel.shared = next
        next.start()
        MobileRouter.shared.showOnboarding = false
        MobileRouter.shared.tab = .heart
        epoch += 1
    }
}

@main
struct OpenBeanMobileApp: App {
    @Environment(\.scenePhase) private var phase
    @UIApplicationDelegateAdaptor(MobileAppDelegate.self) private var delegate
    @State private var host = DemoSessionHost.shared

    var body: some Scene {
        WindowGroup {
            let model = MobileModel.shared
            RootView(model: model)
                .id(host.epoch)
                .onAppear { model.start() }
        }
        .onChange(of: phase) { _, p in MobileModel.shared.background.phaseChanged(p, model: MobileModel.shared) }
    }
}

struct RootView: View {
    let model: MobileModel
    @Bindable private var router = MobileRouter.shared
    @State private var accessorySuppression = BottomAccessorySuppression()

    /// 截图用：启动参数 -tab heart|recordings|search
    static var initialTab: MobileTab {
        UserDefaults.standard.string(forKey: "tab").flatMap(MobileTab.init(rawValue:)) ?? .heart
    }

    var body: some View {
        TabView(selection: $router.tab) {
            Tab("Today", systemImage: "sun.horizon.fill", value: MobileTab.heart) {
                HeartTab(model: model)
                    .environment(\.mobileTab, .heart)
            }
            Tab("Memories", systemImage: "waveform", value: MobileTab.recordings) {
                RecordingsTab(library: model.library)
                    .environment(\.mobileTab, .recordings)
            }
            Tab(value: MobileTab.search, role: .search) {
                SearchTab(model: model)
                    .environment(\.mobileTab, .search)
            }
        }
        .environment(accessorySuppression)
        .tabBarMinimizeBehavior(.onScrollDown)
        .modifier(LiveBottomAccessoryModifier(model: model, suppression: accessorySuppression))
        .tint(BeanTheme.accent)
        .sheet(isPresented: $router.showBeanSheet) {
            BeanSheetView(model: model, isPresentedAsSheet: true)
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $router.showBindingSheet) {
            NavigationStack {
                RecorderBindingView(model: model)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { router.showBindingSheet = false }
                        }
                    }
            }
        }
        .sheet(isPresented: $router.showSettingsSheet) {
            MobileSettingsTab(model: model, isPresentedAsSheet: true)
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $router.showLiveListen) {
            LiveListenView(model: model)
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $router.showFindBean) {
            FindBeanView(model: model)
                .presentationDragIndicator(.visible)
        }
        .fullScreenCover(isPresented: $router.showOnboarding) {
            OnboardingView(model: model)
        }
        .alert("Sync the recordings on your recorder?", isPresented: Binding(get: { router.firstSync != nil }, set: { _ in }),
               presenting: router.firstSync) { _ in
            Button("Sync now") { model.answerFirstSync(syncNow: true) }
            Button("Not now", role: .cancel) { model.answerFirstSync(syncNow: false) }
        } message: { offer in
            Text("There are \(offer.count) recordings (\(offer.audioText)) on it. Over Bluetooth this takes about \(offer.bluetoothText) and continues in the background. If you choose Not now, automatic sync is turned off; you can turn it on in Settings or sync from the recorder page.")
        }
    }
}

enum MobileTab: String, Hashable {
    case heart, recordings, search
}

/// Tracks active detail views with a local player per tab using per-instance UUID tokens,
/// avoiding single-Bool race conditions during overlapping navigation transitions or tab switches.
@MainActor @Observable
final class BottomAccessorySuppression {
    private var tokensByTab: [MobileTab: Set<UUID>] = [:]

    func setSuppressed(_ suppressed: Bool, token: UUID, in tab: MobileTab?) {
        guard let tab else { return }
        if suppressed {
            guard tokensByTab[tab]?.contains(token) != true else { return }
            tokensByTab[tab, default: []].insert(token)
        } else {
            guard tokensByTab[tab]?.contains(token) == true else { return }
            tokensByTab[tab]?.remove(token)
            if tokensByTab[tab]?.isEmpty == true {
                tokensByTab.removeValue(forKey: tab)
            }
        }
    }

    func isSuppressed(in tab: MobileTab) -> Bool {
        !(tokensByTab[tab]?.isEmpty ?? true)
    }
}

private struct MobileTabKey: EnvironmentKey {
    static let defaultValue: MobileTab? = nil
}

extension EnvironmentValues {
    var mobileTab: MobileTab? {
        get { self[MobileTabKey.self] }
        set { self[MobileTabKey.self] = newValue }
    }
}

private struct BottomAccessorySuppressionModifier: ViewModifier {
    let active: Bool
    @Environment(BottomAccessorySuppression.self) private var suppression: BottomAccessorySuppression?
    @Environment(\.mobileTab) private var tab
    @State private var token = UUID()
    @State private var isVisible = false

    func body(content: Content) -> some View {
        content
            .onAppear {
                isVisible = true
                suppression?.setSuppressed(active, token: token, in: tab)
            }
            .onChange(of: active) { _, now in
                if isVisible {
                    suppression?.setSuppressed(now, token: token, in: tab)
                }
            }
            .onDisappear {
                isVisible = false
                suppression?.setSuppressed(false, token: token, in: tab)
            }
    }
}

extension View {
    func suppressBottomAccessory(_ active: Bool) -> some View {
        modifier(BottomAccessorySuppressionModifier(active: active))
    }
}

private struct LiveBottomAccessoryModifier: ViewModifier {
    let model: MobileModel
    let suppression: BottomAccessorySuppression
    private var router: MobileRouter { MobileRouter.shared }

    private var isEnabled: Bool {
        if !suppression.isSuppressed(in: router.tab) { return true }
        return BottomAccessoryBar.hasUrgentState(device: model.device, library: model.library)
    }

    func body(content: Content) -> some View {
        if #available(iOS 26.1, *) {
            content.tabViewBottomAccessory(isEnabled: isEnabled) {
                BottomAccessoryBar(model: model)
            }
        } else {
            // iOS 26.0 lacks `tabViewBottomAccessory(isEnabled:content:)`. Keep the modifier
            // permanently attached so toggling visibility never changes TabView structural
            // identity or resets NavigationStack state; omit duplicate content inside it.
            content.tabViewBottomAccessory {
                if isEnabled {
                    BottomAccessoryBar(model: model)
                }
            }
        }
    }
}
