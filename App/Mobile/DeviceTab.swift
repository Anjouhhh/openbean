// SPDX-License-Identifier: Apache-2.0

import Foundation

/// 同步估时共用的时长写法（录音豆面板、「今天」、首次同步的提示）
enum DeviceTab {
    static func minutes(_ s: Double) -> String {
        Duration.seconds(max(60, s)).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}
