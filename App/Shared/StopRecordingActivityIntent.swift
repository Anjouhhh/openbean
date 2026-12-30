// SPDX-License-Identifier: Apache-2.0

#if os(iOS)
import AppIntents

/// 锁屏实时活动和灵动岛上的「停止」。主 App 和小组件扩展都要编进这个类型；
/// `LiveActivityIntent` 在主 App 进程里执行，扩展里（OPENBEAN_WIDGET）只需要类型本身
struct StopRecordingActivityIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop Bean Recording"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        #if !OPENBEAN_WIDGET
        let model = await MainActor.run { MobileModel.shared }
        await model.device.stopRecording()
        #endif
        return .result()
    }
}
#endif
