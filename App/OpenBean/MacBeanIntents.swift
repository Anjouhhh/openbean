// SPDX-License-Identifier: Apache-2.0

import AppIntents
import Foundation

struct StartMacBeanRecordingIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Bean Recording"
    static let description = IntentDescription("Starts recording on your connected OpenBean recorder.")
    static let openAppWhenRun = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let model = await MainActor.run { AppModel.shared }
        await MainActor.run { model.virtualMic.ignoreNextButtonStart = true }
        await model.device.startRecording()
        await model.device.refreshInfo()
        return .result(dialog: "Recording started on your bean.")
    }
}

struct StopMacBeanRecordingIntent: AppIntent {
    static let title: LocalizedStringResource = "Stop Bean Recording"
    static let description = IntentDescription("Stops and saves the current recording on your bean.")
    static let openAppWhenRun = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let model = await MainActor.run { AppModel.shared }
        await model.device.stopRecording()
        await model.device.refreshInfo()
        return .result(dialog: "Recording stopped and saved.")
    }
}

struct ToggleMacBeanRecordingIntent: AppIntent {
    static let title: LocalizedStringResource = "Toggle Bean Recording"
    static let description = IntentDescription("Starts recording if idle, or stops and saves if currently recording.")
    static let openAppWhenRun = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let model = await MainActor.run { AppModel.shared }
        let wasRecording = await MainActor.run { model.device.isRecording || model.device.info?.recording == true }
        if wasRecording {
            await model.device.stopRecording()
            await model.device.refreshInfo()
            return .result(dialog: "Recording stopped.")
        } else {
            await MainActor.run { model.virtualMic.ignoreNextButtonStart = true }
            await model.device.startRecording()
            await model.device.refreshInfo()
            return .result(dialog: "Recording started.")
        }
    }
}

struct ToggleMacVoiceTypingIntent: AppIntent {
    static let title: LocalizedStringResource = "Toggle Voice Typing"
    static let description = IntentDescription("Starts or stops voice typing using your connected bean.")
    static let openAppWhenRun = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let model = await MainActor.run { AppModel.shared }
        await model.dictation.toggle()
        return .result(dialog: "Toggled voice typing.")
    }
}

struct ToggleVirtualMicIntent: AppIntent {
    static let title: LocalizedStringResource = "Toggle OpenBean Microphone"
    static let description = IntentDescription("Turns the OpenBean virtual Mac microphone on or off.")
    static let openAppWhenRun = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let model = await MainActor.run { AppModel.shared }
        let wasActive = await MainActor.run { model.virtualMic.isActive }
        await model.virtualMic.toggle()
        return .result(dialog: wasActive ? "OpenBean Microphone turned off." : "OpenBean Microphone turned on.")
    }
}

struct SyncMacBeanNowIntent: AppIntent {
    static let title: LocalizedStringResource = "Sync Bean Recordings"
    static let description = IntentDescription("Syncs pending recordings from your bean to this Mac.")
    static let openAppWhenRun = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let model = await MainActor.run { AppModel.shared }
        await model.library.syncAll()
        return .result(dialog: "Syncing recordings from your bean.")
    }
}

struct OpenMacTodayIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Today in OpenBean"
    static let description = IntentDescription("Opens OpenBean directly to Today's personal record.")
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        await MainActor.run {
            let model = AppModel.shared
            model.nav.goHome(model.settings.mode)
            model.openMain?()
        }
        return .result()
    }
}

struct OpenBeanMacShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ToggleMacBeanRecordingIntent(),
            phrases: [
                "Toggle recording in \(.applicationName)",
                "Start or stop \(.applicationName)"
            ],
            shortTitle: "Toggle Recording",
            systemImageName: "record.circle"
        )
        // Legacy built-in voice typing shortcut disabled.
        // AppShortcut(
        //     intent: ToggleMacVoiceTypingIntent(),
        //     phrases: [
        //         "Toggle voice typing in \(.applicationName)",
        //         "Start voice typing with \(.applicationName)"
        //     ],
        //     shortTitle: "Voice Typing",
        //     systemImageName: "mic.fill"
        // )
        AppShortcut(
            intent: ToggleVirtualMicIntent(),
            phrases: [
                "Toggle microphone in \(.applicationName)",
                "Use \(.applicationName) as microphone"
            ],
            shortTitle: "Mac Microphone",
            systemImageName: "waveform.and.mic"
        )
        AppShortcut(
            intent: SyncMacBeanNowIntent(),
            phrases: [
                "Sync my bean with \(.applicationName)"
            ],
            shortTitle: "Sync Bean",
            systemImageName: "arrow.triangle.2.circlepath"
        )
        AppShortcut(
            intent: OpenMacTodayIntent(),
            phrases: [
                "Open Today in \(.applicationName)"
            ],
            shortTitle: "Open Today",
            systemImageName: "sun.max"
        )
    }
}
