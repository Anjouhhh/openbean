// SPDX-License-Identifier: Apache-2.0

import ActivityKit
import Foundation
import Observation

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

    private func update() {
        guard !Flavor.isDemo else { return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled, let m = model else { return }

        guard let next = desiredState(for: m) else {
            endCurrent()
            return
        }

        let content = ActivityContent(state: next, staleDate: nil)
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
                progress: 0,
                detail: String(localized: "Double-tap the bean to mark a key moment.")
            )
        }
        if case let .downloading(_, done, total, fraction, kbps) = m.library.sync {
            return .init(
                phase: .syncing,
                startedAt: Date(),
                progress: fraction,
                detail: String(format: "%d / %d · %.0f KB/s", done + 1, total, kbps),
                pendingCount: max(0, total - done)
            )
        }
        return nil
    }
}
