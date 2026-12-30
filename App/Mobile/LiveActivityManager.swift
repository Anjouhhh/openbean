// SPDX-License-Identifier: Apache-2.0

import ActivityKit
import Foundation
import Observation
import OpenBeanLibrary

/// Manages the ActivityKit Live Activity / Dynamic Island for recording and syncing.
@MainActor
final class LiveActivityManager {
    static let shared = LiveActivityManager()

    private weak var model: MobileModel?
    private var current: Activity<BeanActivityAttributes>?
    private var observing = false

    func attach(_ model: MobileModel) {
        self.model = model
        guard !observing else { return }
        observing = true
        observe()
        update()
    }

    private func observe() {
        guard let m = model else { return }
        withObservationTracking {
            _ = m.device.isRecording
            _ = m.device.recordingStartedAt
            _ = m.library.syncRunning
            _ = m.library.sync
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.update()
                self.observe()
            }
        }
    }

    /// 演示数据默认不开实时活动；启动参数 -liveActivity YES 打开（配合 -demoState recording 或 syncing）
    static var demoRequested: Bool { Flavor.isDemo && UserDefaults.standard.bool(forKey: "liveActivity") }

    private func update() {
        guard !Flavor.isDemo || Self.demoRequested else { return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled, let m = model else { return }

        guard let next = desiredState(for: m) else {
            endCurrent()
            return
        }

        // 同步十分钟没有新进度，锁屏上说明一下；录音本来就可能很久不变
        let stale: Date? = next.phase == .recording ? nil : Date().addingTimeInterval(600)
        let content = ActivityContent(state: next, staleDate: stale)
        if let active = current {
            Task { await active.update(content) }
        } else {
            do {
                current = try Activity.request(
                    attributes: BeanActivityAttributes(beanName: m.device.deviceName),
                    content: content,
                    pushType: nil
                )
            } catch {
                Log.write("Live Activity 启动失败：\(error)")
            }
        }
    }

    private func endCurrent() {
        guard let active = current else { return }
        current = nil
        Task { await active.end(nil, dismissalPolicy: .immediate) }
    }

    private func desiredState(for m: MobileModel) -> BeanActivityAttributes.ContentState? {
        if m.device.isReady && m.device.isRecording {
            return .init(
                phase: .recording,
                startedAt: m.device.recordingStartedAt ?? Date(),
                detail: String(localized: "Recording in progress"),
                wave: todayWave(m)
            )
        }
        if case let .downloading(_, done, total, fraction, _) = m.library.sync {
            return .init(
                phase: .syncing,
                startedAt: Date(),
                progress: fraction,
                detail: String(localized: "Syncing \(done + 1) of \(total)"),
                pendingCount: max(0, total - done),
                remaining: m.library.syncSecondsLeft.map { String(localized: "about \(BeanFormat.duration($0))") }
            )
        }
        return nil
    }

    /// 今天的说话波形（和今天页同一套 15 分钟一格的算法）
    private func todayWave(_ m: MobileModel) -> [BeanActivityAttributes.WaveBar] {
        let boundary = m.library.dayBoundary
        let day = boundary.day(of: Date())
        let inputs = DayContent.speechInputs(library: m.library, device: m.device, day: day)
        return DaySpeech.wave(for: inputs, on: day, boundary: boundary).slots.map { slot in
            let tone: BeanActivityAttributes.WaveBar.Tone
            switch slot.state {
            case .recording: tone = .recording
            case .speech: tone = .speech
            case .onRecorder, .quiet: tone = .quiet
            case .future: tone = .ahead
            }
            return BeanActivityAttributes.WaveBar(level: Int((slot.level * 100).rounded()), tone: tone, marked: slot.hasMark)
        }
    }
}
