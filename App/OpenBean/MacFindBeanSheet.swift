// SPDX-License-Identifier: Apache-2.0

import OpenBeanKit
import OpenBeanLibrary
import SwiftUI

/// Concentric RSSI proximity radar sheet for locating the Bean nearby (`readRSSI()` + `10/A2` Find My Mode).
struct MacFindBeanSheet: View {
    let device: DeviceController
    @Environment(\.dismiss) private var dismiss

    @State private var rssi: Int?
    @State private var smoothedStrength: Double = 0
    @State private var findMyMode = false
    @State private var togglingFindMy = false
    @State private var findMyFeedback: String?
    @State private var pulse = false
    @State private var demoStep = 0

    private var band: ProximityBand { ProximityBand(rssi: rssi) }
    private var finish: MacBeanFinish { MacBeanFinish(color: device.info?.deviceColor) }

    private var radarTint: Color {
        switch band {
        case .withinArm: return MacBeanTheme.sage
        case .nearby: return MacBeanTheme.accent
        case .acrossRoom: return MacBeanTheme.ochre
        case .distant, .unknown: return MacBeanTheme.slate
        }
    }

    var body: some View {
        VStack(spacing: 18) {
            HStack {
                Text("Find my bean")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(MacBeanTheme.ink)
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }

            radarStage

            VStack(spacing: 6) {
                Text(headlineText)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(MacBeanTheme.ink)
                Text(detailText)
                    .font(.callout)
                    .foregroundStyle(MacBeanTheme.inkSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    if let rssi {
                        Text(verbatim: "\(rssi) dBm")
                            .font(.caption.monospacedDigit().weight(.medium))
                            .foregroundStyle(radarTint)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(radarTint.opacity(0.12)))
                    }
                    if let seen = device.lastSeenAt {
                        Text("Last seen \(seen.formatted(date: .omitted, time: .shortened))")
                            .font(.caption)
                            .foregroundStyle(MacBeanTheme.inkTertiary)
                    }
                }
                .padding(.top, 2)
            }

            MacPaperCard(padding: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(isOn: Binding(
                        get: { findMyMode },
                        set: { next in Task { await setFindMy(next) } }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Find My mode")
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(MacBeanTheme.ink)
                            Text("Keeps the bean broadcasting in low-power locate mode.")
                                .font(.caption)
                                .foregroundStyle(MacBeanTheme.inkSecondary)
                        }
                    }
                    .tint(MacBeanTheme.accent)
                    .disabled(togglingFindMy || (!device.isReady && !Flavor.isFake))

                    if let msg = findMyFeedback {
                        Text(msg)
                            .font(.caption)
                            .foregroundStyle(MacBeanTheme.inkSecondary)
                    }
                }
            }
        }
        .padding(24)
        .frame(width: 440, height: 500)
        .background(MacBeanTheme.canvas)
        .tint(MacBeanTheme.accent)
        .task { await pollRSSILoop() }
        .onAppear {
            withAnimation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
    }

    private var radarStage: some View {
        ZStack {
            ForEach(0..<4, id: \.self) { i in
                let base: CGFloat = 86 + CGFloat(i) * 44
                let ringAlpha = max(0.08, (0.30 - Double(i) * 0.06) * max(0.35, smoothedStrength))
                Circle()
                    .strokeBorder(radarTint.opacity(pulse ? ringAlpha : ringAlpha * 0.55), lineWidth: i == 0 ? 1.8 : 1.1)
                    .frame(width: base, height: base)
                    .scaleEffect(pulse ? 1.04 : 0.96)
            }

            Circle()
                .fill(
                    RadialGradient(
                        colors: [radarTint.opacity(0.24 * max(0.25, smoothedStrength)), radarTint.opacity(0)],
                        center: .center,
                        startRadius: 10,
                        endRadius: 120
                    )
                )
                .frame(width: 230, height: 230)

            MacBeanHardwareGlyph(
                mode: device.isReady || Flavor.isFake ? .wearing : .searching,
                size: 68,
                finish: finish
            )
            .scaleEffect(0.95 + smoothedStrength * 0.12)
            .animation(.spring(response: 0.45, dampingFraction: 0.78), value: smoothedStrength)
        }
        .frame(height: 220)
    }

    private var headlineText: String {
        if !device.isReady && !Flavor.isFake { return String(localized: "Out of range") }
        switch band {
        case .withinArm: return String(localized: "Right next to you")
        case .nearby: return String(localized: "Getting closer")
        case .acrossRoom: return String(localized: "In the same room")
        case .distant: return String(localized: "Weak signal nearby")
        case .unknown: return String(localized: "Listening for signal…")
        }
    }

    private var detailText: String {
        if !device.isReady && !Flavor.isFake {
            return String(localized: "Keep OpenBean open — Bluetooth reconnects automatically once the bean is nearby.")
        }
        switch band {
        case .withinArm: return String(localized: "Check your collar, pocket, or desk within arm's reach.")
        case .nearby: return String(localized: "Signal is strong. Look around your immediate area.")
        case .acrossRoom: return String(localized: "Move closer to see if the ring strengthens.")
        case .distant: return String(localized: "Likely behind a wall or in another bag.")
        case .unknown: return String(localized: "Hold still for a moment while measuring signal strength.")
        }
    }

    private func pollRSSILoop() async {
        while !Task.isCancelled {
            let next: Int?
            if Flavor.isFake {
                let samples = [-76, -71, -66, -61, -56, -51, -48]
                next = samples[demoStep % samples.count]
                demoStep += 1
            } else {
                next = await device.link.readRSSI()
            }
            if let next {
                rssi = next
                smoothedStrength = ProximityBand.strength(rssi: next)
            }
            try? await Task.sleep(for: .milliseconds(1200))
        }
    }

    private func setFindMy(_ enabled: Bool) async {
        togglingFindMy = true
        defer { togglingFindMy = false }
        if Flavor.isFake {
            findMyMode = enabled
            findMyFeedback = enabled
                ? String(localized: "Find My beacon enabled on your bean.")
                : String(localized: "Find My beacon turned off.")
            return
        }
        guard let session = device.session else {
            findMyFeedback = String(localized: "Connect to your bean first.")
            return
        }
        do {
            let ok = try await session.setFindMy(enabled)
            if ok {
                findMyMode = enabled
                findMyFeedback = enabled
                    ? String(localized: "Find My beacon enabled on your bean.")
                    : String(localized: "Find My beacon turned off.")
            } else {
                findMyFeedback = String(localized: "Your firmware didn't confirm this command.")
            }
        } catch {
            findMyFeedback = String(localized: "Couldn't update Find My mode: \(error.localizedDescription)")
        }
    }
}
