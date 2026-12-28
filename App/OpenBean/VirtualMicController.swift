// SPDX-License-Identifier: Apache-2.0

import Foundation
import Observation
import OpenBeanKit
import OpenBeanLibrary

/// Orchestrates the built-in macOS virtual microphone (`OpenBean Microphone`).
///
/// Streams the recorder's encrypted BLE live audio (48 kHz Opus) through `OpusDecoder`
/// and `VirtualMicAudioBridge` into the hidden `OpenBean Mic Bridge` CoreAudio device.
/// Cooperates with `DeviceController.Activity` so background sync yields cleanly and
/// built-in Voice Typing takes precedence without ever fighting over the single BLE link.
@MainActor @Observable
final class VirtualMicController {
    enum Phase: Equatable {
        case off
        case starting
        case live
        case stopping
    }

    private(set) var phase: Phase = .off
    private(set) var driverStatus: VirtualMicDriverInstaller.Status = VirtualMicDriverInstaller.currentStatus()
    private(set) var clientListening = false
    private(set) var level: Float = 0
    private(set) var liveSince: Date?
    /// True when piggybacking on an already-running recording (never stops or deletes it).
    private(set) var listeningIn = false
    private(set) var lastError: String?
    private(set) var installing = false

    private let device: DeviceController
    private let library: LibraryStore
    private let settings: Settings
    private let bridge = VirtualMicAudioBridge()
    private let decodeQueue = DispatchQueue(label: "openbean.virtualmic.decode", qos: .userInteractive)
    private let decoder: OpusDecoder?

    // Active session state
    private var stream: RealtimeStream?
    private var currentFileId: UInt32 = 0
    private var appStartedAt: Date?
    private var recordingBeforeStart: Bool?
    private var notifiedNewIds: Set<UInt32> = []
    private var lastFrameAt: Date?
    private var autoStarted = false
    private var watchdogTask: Task<Void, Never>?
    private var meterTask: Task<Void, Never>?
    private var idleStopTask: Task<Void, Never>?

    var isActive: Bool { phase == .starting || phase == .live }

    init(device: DeviceController, library: LibraryStore, settings: Settings) {
        self.device = device
        self.library = library
        self.settings = settings
        self.decoder = try? OpusDecoder()
    }

    func startMonitoring() {
        refreshDriverStatus()
        bridge.onDevicesChanged = { [weak self] in
            Task { @MainActor in self?.handleDevicesChanged() }
        }
        bridge.onClientRunningChanged = { [weak self] running in
            Task { @MainActor in self?.handleClientRunningChanged(running) }
        }
        bridge.startMonitoring()
        clientListening = bridge.isInputClientRunning()
    }

    func refreshDriverStatus() {
        driverStatus = VirtualMicDriverInstaller.currentStatus()
    }

    // MARK: - Driver Installation

    func installDriver() async {
        guard !installing else { return }
        installing = true
        lastError = nil
        defer { installing = false }
        do {
            Log.write("虚拟麦克风驱动：开始安装 \(VirtualMicDriverInstaller.bundledURL.path)")
            try await VirtualMicDriverInstaller.install()
            refreshDriverStatus()
            bridge.startMonitoring()
            clientListening = bridge.isInputClientRunning()
            Log.write("虚拟麦克风驱动安装完成：\(driverStatus)")
        } catch {
            lastError = error.localizedDescription
            Log.write("虚拟麦克风驱动安装失败：\(error.localizedDescription)")
        }
    }

    func uninstallDriver() async {
        guard !installing else { return }
        if isActive { await stop() }
        installing = true
        lastError = nil
        defer { installing = false }
        do {
            try await VirtualMicDriverInstaller.uninstall()
            refreshDriverStatus()
            clientListening = false
            Log.write("虚拟麦克风驱动已卸载")
        } catch {
            lastError = error.localizedDescription
            Log.write("虚拟麦克风驱动卸载失败：\(error.localizedDescription)")
        }
    }

    // MARK: - CoreAudio Events

    private func handleDevicesChanged() {
        let wasReady = driverStatus.isReady
        refreshDriverStatus()
        clientListening = bridge.isInputClientRunning()
        if wasReady && !driverStatus.isReady && isActive {
            Log.write("虚拟麦克风驱动暂时不可用，停止推流")
            Task { await stop() }
        }
    }

    private func handleClientRunningChanged(_ running: Bool) {
        clientListening = running
        idleStopTask?.cancel()
        idleStopTask = nil

        if running {
            if settings.virtualMicAutoStart,
               phase == .off,
               driverStatus.isReady,
               device.isReady,
               !device.relinking,
               AppModel.shared.dictation.phase == .idle {
                Log.write("检测到其他 App 正在使用 OpenBean Microphone，自动开启推流")
                Task { await start(manual: false) }
            }
        } else if autoStarted, phase == .live {
            // Grace period so brief pauses between voice input triggers don't thrash BLE
            idleStopTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard let self, !Task.isCancelled, !self.clientListening, self.autoStarted, self.phase == .live else { return }
                Log.write("已无 App 使用 OpenBean Microphone，自动停止推流")
                await self.stop()
            }
        }
    }

    // MARK: - Recorder Events

    func handle(_ event: DeviceEvent) {
        switch event {
        case let .recordingStarted(id):
            if phase == .starting || phase == .live {
                notifiedNewIds.insert(id)
                if phase == .starting && currentFileId == 0 {
                    currentFileId = id
                }
                return
            }
            // If physical bean button is mapped to an external Mac voice shortcut (Doubao, WeType, etc.),
            // start streaming OpenBean Microphone and fire the configured shortcut automatically.
            if settings.beanButtonAction == .macShortcut,
               AppModel.shared.dictation.phase == .idle,
               !AppModel.shared.dictation.ignoreNextStart {
                Log.write("物理按键触发 Mac 语音快捷键模式：\(settings.externalVoiceShortcut.label)")
                Task { @MainActor in
                    if self.driverStatus.isReady && !self.isActive {
                        await self.start(manual: false)
                    }
                    ShortcutTrigger.fire(self.settings.externalVoiceShortcut)
                }
            }
        case .recordingStopped:
            if settings.beanButtonAction == .macShortcut, phase == .live {
                Log.write("物理按键结束 Mac 语音快捷键模式")
                ShortcutTrigger.fire(settings.externalVoiceShortcut)
                Task { await stop() }
            } else if phase == .live {
                Log.write("虚拟麦克风：录音豆已停止录音，收尾当前会话")
                Task { await stop() }
            }
        case let .charging(recorder, _):
            if recorder, phase == .live {
                Log.write("虚拟麦克风：录音豆已放回充电仓，停止推流")
                Task { await stop() }
            }
        default:
            break
        }
    }

    // MARK: - Public Controls

    func toggle() async {
        if isActive {
            await stop()
        } else {
            await start(manual: true)
        }
    }

    func start(manual: Bool) async {
        guard phase == .off else { return }
        refreshDriverStatus()
        guard driverStatus.isReady else {
            lastError = String(localized: "Install OpenBean Microphone driver first in Hardware settings.")
            return
        }
        guard device.isReady, let session = device.session else {
            lastError = String(localized: "Connect your recorder first.")
            return
        }
        guard decoder != nil else {
            lastError = String(localized: "System Opus decoder is unavailable.")
            return
        }
        guard await device.claimVirtualMic() else {
            lastError = String(localized: "Voice typing is currently using the recorder.")
            return
        }

        lastError = nil
        phase = .starting
        autoStarted = !manual
        notifiedNewIds.removeAll()
        currentFileId = 0
        lastFrameAt = nil
        appStartedAt = nil
        recordingBeforeStart = device.isRecording || device.info?.recording == true
        listeningIn = (recordingBeforeStart == true)

        do {
            try bridge.start()
        } catch {
            lastError = error.localizedDescription
            phase = .off
            autoStarted = false
            device.releaseVirtualMic()
            return
        }

        let fileId: UInt32
        if listeningIn {
            // Already recording: piggyback without sending start/stop/delete
            if let activeId = device.activeRecordingFileId, activeId != 0 {
                fileId = activeId
            } else {
                fileId = (try? await session.listFiles().first?.id) ?? 0
            }
        } else {
            appStartedAt = Date()
            AppModel.shared.dictation.ignoreNextStart = true
            do {
                try await session.startRecording()
            } catch {
                AppModel.shared.dictation.ignoreNextStart = false
                bridge.stop()
                lastError = error.localizedDescription
                phase = .off
                autoStarted = false
                device.releaseVirtualMic()
                return
            }
            // Wait briefly for 1A/06 fileCreated notification, otherwise fall back to newest file
            let deadline = Date().addingTimeInterval(0.6)
            while currentFileId == 0, Date() < deadline {
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            if currentFileId != 0 {
                fileId = currentFileId
            } else if let latest = try? await session.listFiles().first?.id {
                fileId = latest
            } else {
                fileId = 0
            }
        }

        guard fileId != 0 else {
            bridge.stop()
            lastError = String(localized: "Couldn't locate an active recording stream on the recorder.")
            phase = .off
            autoStarted = false
            if !listeningIn {
                _ = try? await session.pauseRecording()
                _ = try? await session.stopRecording(fileDoneTimeout: 2.0)
            }
            device.releaseVirtualMic()
            return
        }

        currentFileId = fileId
        do {
            try openLiveStream(session: session, fileId: fileId)
        } catch {
            bridge.stop()
            lastError = error.localizedDescription
            phase = .off
            autoStarted = false
            if !listeningIn {
                _ = try? await session.pauseRecording()
                _ = try? await session.stopRecording(fileDoneTimeout: 2.0)
            }
            device.releaseVirtualMic()
            return
        }

        phase = .live
        liveSince = Date()
        startMetering()
        startWatchdog()
        Log.write("虚拟麦克风已开启：fileId=\(fileId)，旁听=\(listeningIn)，自动触发=\(!manual)")
    }

    func stop() async {
        guard phase == .live || phase == .starting else { return }
        idleStopTask?.cancel()
        idleStopTask = nil
        watchdogTask?.cancel()
        watchdogTask = nil
        meterTask?.cancel()
        meterTask = nil

        let wasListeningIn = listeningIn
        let fileId = currentFileId
        let startAt = appStartedAt
        let recBefore = recordingBeforeStart
        let provenNew = notifiedNewIds.contains(fileId)
        let session = device.session

        phase = .stopping
        bridge.drain()

        // Allow late BLE frames to arrive and buffered audio to finish playing (prevents clipped tail syllables)
        try? await Task.sleep(nanoseconds: 380_000_000)
        let drainDeadline = Date().addingTimeInterval(1.2)
        while bridge.bufferedMs > 1, Date() < drainDeadline {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        try? await Task.sleep(nanoseconds: 100_000_000)

        let stats = bridge.snapshot()
        _ = stream?.stop()
        stream = nil
        bridge.stop()
        level = 0
        liveSince = nil
        lastFrameAt = nil
        autoStarted = false

        if wasListeningIn {
            // Relink quietly so the recorder stops sending 1A/07 without disturbing the ongoing recording
            _ = await device.relinkToStopStream()
        } else if let session {
            _ = try? await session.pauseRecording()
            _ = try? await session.stopRecording(fileDoneTimeout: 2.5)
        }

        currentFileId = 0
        appStartedAt = nil
        recordingBeforeStart = nil
        listeningIn = false
        phase = .off
        device.releaseVirtualMic()

        Log.write("虚拟麦克风已停止：\(stats.summary(extremes: stats.session))")

        // Optionally clean up temporary recording created strictly by OpenBean for mic streaming
        if !wasListeningIn, settings.virtualMicAutoDelete, provenNew, let startAt {
            let evidence = DictationDeletePolicy.Evidence(
                fileId: fileId,
                startedByApp: true,
                recordingBeforeStart: recBefore,
                notifiedNew: [fileId],
                startedAt: startAt
            )
            await library.deleteDictationFile(evidence)
        }
        library.resumeIfNeeded()
    }

    // MARK: - Stream & Watchdog

    private func openLiveStream(session: D3200Session, fileId: UInt32) throws {
        _ = stream?.stop()
        stream = nil
        guard let dec = decoder else { throw LinkError.missing("Opus decoder") }
        let gain = Float(settings.virtualMicGain)
        let bridgeRef = bridge

        stream = try session.startRealtime(fileId: fileId) { [weak self] seq, frame in
            guard let self else { return }
            self.decodeQueue.async {
                guard let pcm = try? dec.decode(frame) else { return }
                bridgeRef.pushPCM(pcm, gain: gain, sequence: seq)
            }
            DispatchQueue.main.async {
                self.lastFrameAt = Date()
            }
        }
    }

    private func startMetering() {
        meterTask?.cancel()
        meterTask = Task { @MainActor [weak self] in
            while let self, !Task.isCancelled, self.phase == .live {
                self.level = self.bridge.rmsLevel * 1.4
                try? await Task.sleep(nanoseconds: 66_000_000) // ~15 Hz
            }
        }
    }

    private func startWatchdog() {
        watchdogTask?.cancel()
        watchdogTask = Task { @MainActor [weak self] in
            while let self, !Task.isCancelled, self.phase == .live {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard !Task.isCancelled, self.phase == .live else { break }
                guard let session = self.device.session else {
                    Log.write("虚拟麦克风看门狗：连接已断开，停止推流")
                    await self.stop()
                    break
                }
                if !self.bridge.isRunning {
                    Log.write("虚拟麦克风看门狗：音频桥已停止，尝试重启")
                    try? self.bridge.start()
                }
                let silenceSecs = self.lastFrameAt.map { Date().timeIntervalSince($0) } ?? (self.liveSince.map { Date().timeIntervalSince($0) } ?? 0)
                if silenceSecs > 4.0 {
                    if let info = try? await session.deviceInfo() {
                        if info.recording == true {
                            let newest = (try? await session.listFiles().first?.id) ?? self.currentFileId
                            if newest != 0 {
                                Log.write("虚拟麦克风看门狗：设备仍在录音，重新拉起实时流 fileId=\(newest)")
                                self.currentFileId = newest
                                try? self.openLiveStream(session: session, fileId: newest)
                            }
                        } else {
                            Log.write("虚拟麦克风看门狗：设备已停止录音，结束推流")
                            await self.stop()
                            break
                        }
                    } else {
                        Log.write("虚拟麦克风看门狗：探活超时，结束推流")
                        await self.stop()
                        break
                    }
                }
            }
        }
    }
}
