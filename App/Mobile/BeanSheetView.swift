// SPDX-License-Identifier: Apache-2.0

import OpenBeanKit
import OpenBeanLibrary
import SwiftUI
import UIKit

/// 录音豆面板：照片、现在的状态、开始和停止、录音豆和充电盒的电量、录音豆存储、
/// 等待同步的录音，以及查找、绑定密钥、硬件详情和忘记设备
struct BeanSheetView: View {
    let model: MobileModel
    var isPresentedAsSheet = true
    @Environment(\.dismiss) private var dismiss
    @State private var path: [Page] = []
    @State private var showFindBean = false
    @State private var confirmForget = false
    @State private var hapticCount = 0

    private enum Page: Hashable { case binding, hardware, onRecorder }

    private var device: DeviceController { model.device }
    private var library: LibraryStore { model.library }
    private var started: Bool { Flavor.defaults.bool(forKey: MobileModel.connectKey) || Flavor.isDemo }
    private var pending: [Recording] { library.pendingDownloads() }
    private var onRecorder: [Recording] { library.recordings.filter { $0.onDevice && !$0.isDictation } }

    private var isActivelySyncing: Bool {
        if library.syncRunning { return true }
        switch library.sync {
        case .downloading, .listing: return true
        default: return false
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: 0) {
                    header
                    content
                        .padding(.horizontal, BeanTheme.pageMargin)
                }
                .padding(.bottom, 32)
            }
            .background(BeanTheme.canvas.ignoresSafeArea())
            .tint(BeanTheme.accent)
            .navigationTitle("Recorder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(removing: .title)
            .toolbar {
                if isPresentedAsSheet {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { dismiss() } label: { Image(systemName: "xmark") }
                            .accessibilityLabel(Text("Close"))
                    }
                }
            }
            .navigationDestination(for: Page.self) { page in
                switch page {
                case .binding: RecorderBindingView(model: model)
                case .hardware: BeanHardwareView(device: device)
                case .onRecorder: OnRecorderView(library: library)
                }
            }
            .sheet(isPresented: $showFindBean) {
                FindBeanView(model: model)
                    .presentationDragIndicator(.visible)
            }
            .refreshable { await device.refreshInfo() }
            .sensoryFeedback(.impact(weight: .medium), trigger: hapticCount)
        }
        .presentationDragIndicator(.visible)
    }

    // MARK: 照片和状态

    private var header: some View {
        VStack(spacing: 4) {
            BeanSheetArtwork(finish: BeanFinish(color: device.info?.deviceColor),
                             docked: device.isReady && !device.isRecording && (device.isInCase == true || isActivelySyncing),
                             dimmed: !device.isReady)
            VStack(spacing: 6) {
                Text(headline)
                    .beanPageTitleStyle()
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                if device.isReady && device.isRecording {
                    recordingTimer
                }
                if let subheadline {
                    Text(verbatim: subheadline)
                        .font(BeanTheme.note)
                        .foregroundStyle(BeanTheme.inkSecondary)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, BeanTheme.pageMargin)
        }
        // 照片和右上角的关闭键在同一行
        .padding(.top, isPresentedAsSheet ? -28 : 0)
    }

    private var recordingTimer: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let elapsed = max(0, ctx.date.timeIntervalSince(device.recordingStartedAt ?? ctx.date))
            Text(verbatim: BeanFormat.playbackClock(elapsed))
                .font(.title2.monospacedDigit().weight(.semibold))
                .foregroundStyle(BeanTheme.signalText)
        }
    }

    private var headline: LocalizedStringKey {
        if !started || device.state == .idle { return "Ready to pair" }
        if !device.isReady {
            return device.state == .connecting ? "Connecting…" : "Looking for your recorder…"
        }
        if device.isRecording { return "Recording now" }
        if isActivelySyncing { return "Syncing from the case" }
        if device.isInCase == true { return "Resting in the charging case" }
        return "On you, ready to record"
    }

    private var subheadline: String? {
        if !started || device.state == .idle {
            return String(localized: "Take the recorder out of the case and keep it nearby.")
        }
        if !device.isReady {
            return String(localized: "Take it out of the case or press the case button to wake Bluetooth.")
        }
        if device.isRecording {
            return String(localized: "Double-tap the top of the recorder to mark a key moment.")
        }
        if isActivelySyncing {
            return String(localized: "Audio is transferring safely and will be transcribed automatically.")
        }
        if device.isInCase == true {
            return pending.isEmpty
                ? String(localized: "Everything is synced. Pick it up whenever your day starts.")
                : String(localized: "\(pending.count) recordings are ready to sync.")
        }
        return nil
    }

    // MARK: 正文

    private var content: some View {
        VStack(spacing: 0) {
            actions
                .padding(.top, 16)
            warnings
            if let info = device.info {
                gauges(info)
                    .padding(.top, 14)
            }
            card
                .padding(.top, 14)
            if started, !Flavor.isDemo {
                forgetButton
                    .padding(.top, 12)
            }
        }
    }

    @ViewBuilder private var actions: some View {
        if !started || device.state == .idle {
            Button("Connect your recorder") {
                hapticCount += 1
                model.connect()
            }
            .buttonStyle(.beanPrimary)
        } else if device.isReady && device.isRecording {
            VStack(spacing: 10) {
                Button {
                    hapticCount += 1
                    Task { await device.stopRecording() }
                } label: {
                    Label("Stop recording", systemImage: "stop.fill")
                }
                .buttonStyle(.beanRecord)

                Button {
                    if isPresentedAsSheet { dismiss() }
                    MobileRouter.shared.showLiveListen = true
                } label: {
                    Label("Live captions & field notes", systemImage: "captions.bubble")
                }
                .buttonStyle(.beanQuiet)
            }
        } else if device.isReady && !isActivelySyncing && device.isInCase != true {
            Button("Start recording") {
                hapticCount += 1
                Task { await device.startRecording() }
            }
            .buttonStyle(.beanRecord)
        }
    }

    @ViewBuilder private var warnings: some View {
        if device.bindingRequired {
            BeanWarningCard(title: String(localized: "Binding key needed"),
                            message: String(localized: "This recorder firmware requires a binding key before recordings can sync."),
                            symbol: "key.fill",
                            actionTitle: String(localized: "Set up")) { path.append(.binding) }
                .padding(.top, 14)
        }
        if case .failed = device.state {
            failureCard
                .padding(.top, 14)
        }
        if let info = device.info, let free = lowStorageFree(info) {
            BeanWarningCard(title: String(localized: "Recorder storage is nearly full"),
                            message: String(localized: "Only \(free)% is free. Sync, then delete recordings you no longer need."),
                            symbol: "externaldrive.badge.exclamationmark")
                .padding(.top, 14)
        }
    }

    private var failureCard: some View {
        let problem = device.problem ?? .other
        let settings = problem.settings
        return BeanWarningCard(title: problem.title, message: problem.advice, symbol: problem.symbol,
                               actionTitle: settings?.label) {
            if let url = settings?.url { UIApplication.shared.open(url) }
        }
    }

    /// 剩余空间不到 15% 时给出剩余百分比
    private func lowStorageFree(_ info: DeviceInfo) -> Int? {
        guard info.totalKB > 0 else { return nil }
        let ratio = Double(info.freeKB) / Double(info.totalKB)
        return ratio < 0.15 ? Int(ratio * 100) : nil
    }

    // MARK: 电量和存储

    private func gauges(_ info: DeviceInfo) -> some View {
        VStack(spacing: 0) {
            recorderGauge(info)
            caseGauge(info)
            storageGauge(info)
        }
    }

    private func recorderGauge(_ info: DeviceInfo) -> BeanGauge {
        let level = device.battery ?? info.micBattery
        let charging = device.isInCase ?? info.micCharging
        let hours = BatteryHealthPolicy.estimatedRecordingHours(batteryPercent: level)
        let note: String? = charging
            ? String(localized: "Charging")
            : hours.map { String(localized: "About \(String(format: "%.1f", $0)) hr of recording") }
        return BeanGauge(title: "Recorder", note: note, level: level)
    }

    private func caseGauge(_ info: DeviceInfo) -> BeanGauge {
        let level = device.caseBattery ?? info.caseBattery
        let charging = (device.isInCase ?? info.micCharging) && (device.caseCharging ?? info.caseCharging)
        let note: String? = charging
            ? String(localized: "Charging")
            : level.map { String(localized: "About \(Int(round(Double($0) / 100.0 * 24))) hr in reserve") }
        return BeanGauge(title: "Charging case", note: note, level: level)
    }

    private func storageGauge(_ info: DeviceInfo) -> BeanGauge {
        let used = Double(Int(info.totalKB) - Int(info.freeKB))
        let total = Double(max(info.totalKB, 1))
        return BeanGauge(title: "Recorder storage",
                         note: String(localized: "\(bytes(total)) total"),
                         value: bytes(used),
                         fraction: min(max(used / total, 0), 1))
    }

    private func bytes(_ kb: Double) -> String {
        StorageView.size(Int64(kb * 1024))
    }

    // MARK: 同步和工具

    private var card: some View {
        BeanSettingsGroup {
            BeanSyncRow(library: library, pendingCount: pending.count, busy: isActivelySyncing,
                        ready: device.isReady) {
                hapticCount += 1
                Task { await library.syncAll() }
            }
            BeanHairline()
            Button { showFindBean = true } label: {
                BeanSettingsRow("Find my recorder")
            }
            .buttonStyle(.plain)
            BeanHairline()
            link(.onRecorder, BeanSettingsRow("On the recorder", value: "\(onRecorder.count)"))
            BeanHairline()
            link(.binding, BeanSettingsRow("Binding key", value: bindingSummary))
            if let info = device.info {
                BeanHairline()
                link(.hardware, BeanSettingsRow("Appearance, lights and firmware",
                                                value: BeanHardwareView.finishName(info.deviceColor)))
            }
        }
    }

    private var bindingSummary: String? {
        if device.bindingRequired { return String(localized: "Required") }
        // 截图用：按启动参数打开的演示当作装好了
        let installed = Flavor.launchedWithDemoArg || BindingCredentials.exists()
        return installed ? String(localized: "Installed") : nil
    }

    private func link(_ page: Page, _ row: BeanSettingsRow) -> some View {
        NavigationLink(value: page) { row }
            .buttonStyle(.plain)
    }

    private var forgetButton: some View {
        Button {
            confirmForget = true
        } label: {
            Text("Forget this recorder")
                .font(BeanTheme.body.weight(.medium))
                .foregroundStyle(BeanTheme.signalText)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .confirmationDialog("Forget this recorder?", isPresented: $confirmForget, titleVisibility: .visible) {
            Button("Forget", role: .destructive) { device.forget() }
        } message: {
            Text("OpenBean scans for a recorder again next time it connects. Keep it out of its case and near this iPhone.")
        }
    }
}
