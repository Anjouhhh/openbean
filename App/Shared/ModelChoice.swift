// SPDX-License-Identifier: Apache-2.0

import Foundation
import OpenBeanVoice

/// 整理时文字去哪里：本版本仅使用苹果端侧模型或关闭，绝不自动向任何网络服务发送内容
struct LLMDisclosure: Equatable, Sendable {
    let choice: LLMChoice
    let sendsTextOffDevice: Bool
    let serviceName: String?
    var serviceReady = true

    var sentence: String {
        switch choice {
        case .onDevice:
            #if os(macOS)
            return String(localized: "Automatic summaries are written by Apple Intelligence on this Mac. Nothing is sent automatically.")
            #else
            return String(localized: "Automatic summaries and the diary stay on this iPhone using Apple's on-device model. To use an external service, open a transcribed recording, choose Organize with My AI, review the text, and explicitly confirm sending.")
            #endif
        case .service, .none:
            if OnDeviceLLM.availability.isAvailable {
                return String(localized: "Automatic on-device summaries are turned off and nothing is sent automatically. To use an external service, open a transcribed recording, choose Organize with My AI, review the text, and explicitly confirm sending.")
            }
            return String(localized: "Apple Intelligence is unavailable on this iPhone. Automatic tasks stay local; to use an external service, open a transcribed recording, choose Organize with My AI, review the text, and explicitly confirm sending.")
        }
    }
}

@MainActor
extension Settings {
    /// 仅解析为苹果端侧模型（可用且未显式关闭）或关闭（`.none`）
    var llmChoice: LLMChoice {
        LLMChoiceRule.resolve(stored: llmChoiceStored, onDevice: OnDeviceLLM.availability, isMac: false)
    }

    /// 离线隐私版不自动构造网络 LLM 服务（保留属性兼容调用方）
    var llmService: LLMService? { nil }

    /// 整理用的后端：仅在苹果端侧模型选中且可用时返回 `OnDeviceLLM()`
    var llmBackend: (any LLMBackend)? {
        guard llmChoice == .onDevice, OnDeviceLLM.availability.isAvailable else { return nil }
        return OnDeviceLLM()
    }

    var llmDisclosure: LLMDisclosure {
        let choice = llmChoice
        return LLMDisclosure(choice: choice, sendsTextOffDevice: false, serviceName: nil, serviceReady: llmBackend != nil)
    }

    /// 保留以兼容旧调用方（不执行任何网络服务配置）
    func selectProvider(_ id: String) {}

    static func keyAccount(_ provider: String) -> String { "llmKey." + provider }
}
