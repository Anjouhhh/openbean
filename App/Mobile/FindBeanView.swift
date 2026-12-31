// SPDX-License-Identifier: Apache-2.0

import OpenBeanKit
import OpenBeanLibrary
import SwiftUI

/// 查找录音豆：三圈里点亮哪一圈表示远近（`CBPeripheral.readRSSI()`），圈越小越近；下面是 `10/A2` 查找模式开关
struct FindBeanView: View {
    let model: MobileModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    @State private var rssi: Int?
    @State private var findMyMode = Flavor.launchedWithDemoArg
    @State private var togglingFindMy = false
    @State private var findMyFeedback: String?
    @State private var hapticCount = 0
    @State private var demoStep = 0

    private var device: DeviceController { model.device }
    private var band: ProximityBand { ProximityBand(rssi: rssi) }
    private var finish: BeanFinish { BeanFinish(color: device.info?.deviceColor) }
    private var reachable: Bool { device.isReady || Flavor.isDemo }

    /// 从外到里的第几圈点亮；还没有信号时都不亮
    private var litRing: Int? {
        guard reachable else { return nil }
        switch band {
        case .withinArm: return 2
        case .nearby: return 1
        case .acrossRoom, .distant: return 0
        case .unknown: return nil
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    rings
                    statusCopy
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, BeanTheme.pageMargin)
                .padding(.top, 6)
                .padding(.bottom, 16)
            }
            .safeAreaInset(edge: .bottom) { controlsCard }
            .background(BeanTheme.canvas.ignoresSafeArea())
            .tint(BeanTheme.accent)
            .navigationTitle("Find my recorder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(removing: .title)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel(Text("Close"))
                }
            }
            .sensoryFeedback(.impact(weight: .light), trigger: hapticCount)
            .task { await pollRSSILoop() }
        }
    }

    private var rings: some View {
        Group {
            if reduceMotion {
                ringsContent(pulseOpacity: 1)
            } else {
                PhaseAnimator([1.0, 0.7]) { opacity in
                    ringsContent(pulseOpacity: opacity)
                } animation: { _ in
                    .easeInOut(duration: 1.8)
                }
            }
        }
        .frame(width: 340, height: 340)
        .accessibilityHidden(true)
    }

    private func ringsContent(pulseOpacity: Double) -> some View {
        ZStack {
            ring(0, size: 340, width: 2, color: BeanTheme.hairline, pulseOpacity: pulseOpacity)
            ring(1, size: 252, width: 3, color: BeanTheme.quiet, pulseOpacity: pulseOpacity)
            ring(2, size: 164, width: 3, color: BeanTheme.quiet, pulseOpacity: pulseOpacity)
            if colorScheme == .dark && finish == .obsidian {
                Circle()
                    .fill(BeanTheme.darkArtworkBacking.opacity(0.55))
                    .frame(width: 138, height: 138)
            }
            Image(finish.soloImageName)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: 124, height: 124)
                .opacity(reachable ? 1 : 0.6)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: litRing)
    }

    private func ring(_ index: Int, size: CGFloat, width: CGFloat, color: Color, pulseOpacity: Double) -> some View {
        let lit = litRing == index
        return Circle()
            .strokeBorder(lit ? BeanTheme.accent : color, lineWidth: lit ? 4 : width)
            .frame(width: size, height: size)
            .opacity(lit ? pulseOpacity : 1)
    }

    private var statusCopy: some View {
        VStack(spacing: 6) {
            Text(headlineText)
                .beanPageTitleStyle()
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Text(detailText)
                .font(BeanTheme.note)
                .foregroundStyle(BeanTheme.inkSecondary)
                .multilineTextAlignment(.center)
            signalNote
                .font(BeanTheme.footnote.monospacedDigit())
                .foregroundStyle(BeanTheme.inkTertiary)
        }
    }

    @ViewBuilder private var signalNote: some View {
        if !reachable, let seen = device.lastSeenAt {
            Text("Last seen \(seen.formatted(date: .omitted, time: .shortened))")
        } else if reachable, let rssi {
            Text(verbatim: "\(rssi) dBm")
        }
    }

    private var controlsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: Binding(
                get: { findMyMode },
                set: { next in Task { await setFindMy(next) } }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Find mode")
                        .font(BeanTheme.body)
                        .foregroundStyle(BeanTheme.ink)
                    Text("The recorder keeps broadcasting at low power so it's easier to locate")
                        .font(BeanTheme.footnote)
                        .foregroundStyle(BeanTheme.inkTertiary)
                }
            }
            .tint(BeanTheme.accent)
            .disabled(togglingFindMy || !reachable)

            if let findMyFeedback {
                Text(verbatim: findMyFeedback)
                    .font(BeanTheme.footnote)
                    .foregroundStyle(BeanTheme.inkSecondary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(BeanTheme.surface, in: RoundedRectangle(cornerRadius: BeanTheme.groupRadius, style: .continuous))
        .padding(.horizontal, BeanTheme.pageMargin)
        .padding(.bottom, 8)
    }

    private var headlineText: LocalizedStringKey {
        if !reachable { return "Out of range" }
        switch band {
        case .withinArm: return "Very close, right by you"
        case .nearby: return "Getting closer"
        case .acrossRoom: return "In the same room"
        case .distant: return "Weak signal nearby"
        case .unknown: return "Listening for signal…"
        }
    }

    private var detailText: LocalizedStringKey {
        if !reachable {
            return "Walk around slowly — Bluetooth reconnects automatically as soon as you're near."
        }
        return "Walk around slowly. The smaller the ring, the closer you are."
    }

    private func pollRSSILoop() async {
        while !Task.isCancelled {
            let next: Int?
            if Flavor.launchedWithDemoArg {
                next = -48 // 截图用：固定在手边
            } else if Flavor.isDemo {
                let samples = [-76, -71, -66, -61, -56, -51, -48]
                next = samples[demoStep % samples.count]
                demoStep += 1
            } else {
                next = await device.link.readRSSI()
            }
            if let next {
                let previous = ProximityBand(rssi: rssi)
                rssi = next
                if ProximityBand(rssi: next) != previous, previous != .unknown {
                    hapticCount += 1
                }
            }
            try? await Task.sleep(for: .milliseconds(1200))
        }
    }

    private func setFindMy(_ enabled: Bool) async {
        togglingFindMy = true
        defer { togglingFindMy = false }
        if Flavor.isDemo {
            findMyMode = enabled
            findMyFeedback = enabled
                ? String(localized: "Find mode turned on.")
                : String(localized: "Find mode turned off.")
            return
        }
        guard let session = device.session else {
            findMyFeedback = String(localized: "Connect to the recorder first.")
            return
        }
        do {
            let ok = try await session.setFindMy(enabled)
            if ok {
                findMyMode = enabled
                findMyFeedback = enabled
                    ? String(localized: "Find mode turned on.")
                    : String(localized: "Find mode turned off.")
            } else {
                findMyFeedback = String(localized: "Your firmware didn't confirm this command.")
            }
        } catch {
            findMyFeedback = String(localized: "Couldn't change find mode: \(error.localizedDescription)")
        }
    }
}
