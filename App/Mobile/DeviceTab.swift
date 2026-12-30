// SPDX-License-Identifier: Apache-2.0

import OpenBeanKit
import SwiftUI

/// Compatibility wrapper around `BeanSheetView` plus shared duration formatting helper (`minutes`).
struct DeviceTab: View {
    let model: MobileModel

    var body: some View {
        BeanSheetView(model: model, isPresentedAsSheet: false)
    }

    static func minutes(_ s: Double) -> String {
        Duration.seconds(max(60, s)).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}
