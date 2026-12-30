// SPDX-License-Identifier: Apache-2.0

import Foundation

/// 「整理」（摘要、段摘要、日记）用哪种后端
public enum LLMChoice: String, Sendable, Equatable {
    /// 苹果端侧模型
    case onDevice
    /// Retained for decoding legacy UserDefaults values; never selected in the local-only build.
    case service
    /// 不自动整理（或端侧模型不可用）
    case none
}

/// 选择规则：仅解析为苹果端侧模型或关闭（`.onDevice` / `.none`），绝不自动启用网络服务
public enum LLMChoiceRule {
    public static func resolve(stored: String, onDevice: OnDeviceAvailability, isMac: Bool) -> LLMChoice {
        switch stored {
        case LLMChoice.none.rawValue:
            return .none
        case LLMChoice.onDevice.rawValue:
            return onDevice.isAvailable ? .onDevice : .none
        default:
            return onDevice.isAvailable ? .onDevice : .none
        }
    }

    public static func sendsTextOffDevice(_ choice: LLMChoice, endpoint: String) -> Bool {
        false
    }

    public static func needsCloudConfirmation(currentlySendsOut: Bool, toSendsOut: Bool, alreadyConfirmed: Bool) -> Bool {
        false
    }

    public static func usable(_ choice: LLMChoice, sendsOut: Bool, confirmed: Bool) -> Bool {
        choice == .onDevice
    }

    public static func serviceName(provider: String, endpoint: String) -> String? {
        nil
    }
}
