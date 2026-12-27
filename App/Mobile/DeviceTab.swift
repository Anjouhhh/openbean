// SPDX-License-Identifier: Apache-2.0

import OpenBeanKit
import SwiftUI

/// Compatibility wrapper around `BeanSheetView` plus shared formatting helpers (`minutes`, `wifiExplanation`).
struct DeviceTab: View {
    let model: MobileModel

    var body: some View {
        BeanSheetView(model: model, isPresentedAsSheet: false)
    }

    static func wifiExplanation(seconds: Double, heart: Bool) -> String {
        let t = minutes(seconds)
        return heart
            ? String(localized: "Your iPhone joins the Heart bean's own Wi‑Fi for about \(t), then goes back to your usual Wi‑Fi. iOS asks once to join the network. Meanwhile there's no internet over Wi‑Fi; mobile data may take over. Keep OpenBean open: if you leave it, what was received is kept and Bluetooth continues from there.")
            : String(localized: "Your iPhone joins the recorder's own Wi‑Fi for about \(t), then goes back to your usual Wi‑Fi. iOS asks once to join the network. Meanwhile there's no internet over Wi‑Fi; mobile data may take over. Keep OpenBean open: if you leave it, what was received is kept and Bluetooth continues from there.")
    }

    static func minutes(_ s: Double) -> String {
        Duration.seconds(max(60, s)).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}
