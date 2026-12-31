// SPDX-License-Identifier: Apache-2.0

import AppIntents
import Foundation

struct StartBeanRecordingIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Recording"
    static let description = IntentDescription("Starts recording on your connected OpenBean recorder.")
    static let openAppWhenRun = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let model = await MainActor.run { MobileModel.shared }
        await model.device.startRecording()
        return .result(dialog: "Recording started on your recorder.")
    }
}

struct StopBeanRecordingIntent: AppIntent {
    static let title: LocalizedStringResource = "Stop Recording"
    static let description = IntentDescription("Stops and saves the current recording on your recorder.")
    static let openAppWhenRun = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let model = await MainActor.run { MobileModel.shared }
        await model.device.stopRecording()
        return .result(dialog: "Recording stopped and saved.")
    }
}

struct ToggleBeanRecordingIntent: AppIntent {
    static let title: LocalizedStringResource = "Toggle Recording"
    static let description = IntentDescription("Starts recording if idle, or stops and saves if currently recording.")
    static let openAppWhenRun = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let model = await MainActor.run { MobileModel.shared }
        let wasRecording = await MainActor.run { model.device.isRecording }
        if wasRecording {
            await model.device.stopRecording()
            return .result(dialog: "Recording stopped.")
        } else {
            await model.device.startRecording()
            return .result(dialog: "Recording started.")
        }
    }
}

struct SyncBeanNowIntent: AppIntent {
    static let title: LocalizedStringResource = "Sync Recordings"
    static let description = IntentDescription("Syncs pending recordings from your recorder to your device.")
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let model = await MainActor.run { MobileModel.shared }
        await model.library.syncAll()
        return .result(dialog: "Syncing recordings from your recorder.")
    }
}

struct OpenBeanShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ToggleBeanRecordingIntent(),
            phrases: [
                "Toggle recording in \(.applicationName)",
                "Start or stop \(.applicationName)"
            ],
            shortTitle: "Toggle Recording",
            systemImageName: "record.circle"
        )
        AppShortcut(
            intent: StartBeanRecordingIntent(),
            phrases: [
                "Start recording with \(.applicationName)"
            ],
            shortTitle: "Start Recording",
            systemImageName: "mic.fill"
        )
        AppShortcut(
            intent: SyncBeanNowIntent(),
            phrases: [
                "Sync my recorder with \(.applicationName)"
            ],
            shortTitle: "Sync Recorder",
            systemImageName: "arrow.triangle.2.circlepath"
        )
    }
}
