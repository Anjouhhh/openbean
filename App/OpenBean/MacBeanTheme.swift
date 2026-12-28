// SPDX-License-Identifier: Apache-2.0

import AppKit
import SwiftUI

/// OpenBean macOS Visual Language (Scheme 2 · Things 3 Glacier White × Modern Cobalt Blue):
/// - Light mode: Glacier White (#F6F7FA) + Pure White Surface (#FFFFFF) + Cobalt Blue (#2E6FE8)
/// - Dark mode: Deep Navy-Obsidian (#0E1117) + Slate Surface (#161B22) + Luminous Cobalt (#5490FF)
/// - Signal Vermilion (#E24A33 / #F26346) is reserved strictly for active recording, LED bloom, warnings & destructive actions.
/// - Pure sans-serif typography (SF Pro / PingFang SC) throughout — zero serif fonts.
enum MacBeanTheme {
    private static func dynamic(light: (CGFloat, CGFloat, CGFloat), dark: (CGFloat, CGFloat, CGFloat)) -> Color {
        Color(NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [.darkAqua, .vibrantDark, .aqua, .vibrantLight])
            let isDark = (match == .darkAqua || match == .vibrantDark)
            let c = isDark ? dark : light
            return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1)
        })
    }

    // MARK: - Surfaces

    /// Main canvas (glacier white / deep navy-obsidian)
    static let canvas = dynamic(light: (0.965, 0.969, 0.980), dark: (0.055, 0.067, 0.090))
    /// Elevated paper card surface
    static let surface = dynamic(light: (1.000, 1.000, 1.000), dark: (0.086, 0.106, 0.133))
    /// Subtle inset well / pill background
    static let well = dynamic(light: (0.925, 0.937, 0.961), dark: (0.129, 0.153, 0.200))
    /// Whisper-thin hairline border / divider
    static let hairline = dynamic(light: (0.882, 0.898, 0.933), dark: (0.169, 0.200, 0.259))

    // MARK: - Ink

    static let ink = dynamic(light: (0.086, 0.106, 0.149), dark: (0.941, 0.957, 0.980))
    static let inkSecondary = dynamic(light: (0.376, 0.416, 0.486), dark: (0.569, 0.612, 0.682))
    static let inkTertiary = dynamic(light: (0.549, 0.584, 0.651), dark: (0.384, 0.431, 0.510))

    // MARK: - Signal Palette

    /// Primary calm UI accent (Modern Cobalt Blue: navigation, toggles, checkboxes, standard CTAs, playback)
    static let accent = dynamic(light: (0.180, 0.435, 0.910), dark: (0.329, 0.565, 1.000))
    /// Reserved exclusively for active recording, LED bloom, low-battery/storage alerts, errors & destructive actions
    static let signal = dynamic(light: (0.886, 0.290, 0.200), dark: (0.949, 0.388, 0.275))
    /// Calm ready / decision indicator (Balanced Emerald)
    static let sage = dynamic(light: (0.165, 0.553, 0.420), dark: (0.278, 0.729, 0.569))
    /// In-case / syncing quiet background tone (Steel Blue)
    static let slate = dynamic(light: (0.322, 0.447, 0.600), dark: (0.435, 0.580, 0.761))
    /// Cloud / uploaded indicator (Mineral Teal)
    static let teal = dynamic(light: (0.125, 0.561, 0.549), dark: (0.251, 0.749, 0.733))
    /// Double-tap mark / attention highlight (Things 3 Warm Amber Gold)
    static let ochre = dynamic(light: (0.898, 0.643, 0.098), dark: (0.949, 0.729, 0.227))

    // MARK: - Typography (Pure Sans-Serif, Things 3 crispness)

    static let pageTitle: Font = .system(size: 30, weight: .bold)
    static let sectionHeading: Font = .system(size: 16, weight: .semibold)
    static let bodyLead: Font = .system(size: 16, weight: .regular)
    static let sectionKicker: Font = .system(size: 11, weight: .semibold)

    // MARK: - Radii

    static let cardRadius: CGFloat = 14
    static let innerRadius: CGFloat = 10
}

/// Clean Things 3 paper card container with crisp 0.5pt hairline stroke and restrained shadow.
struct MacPaperCard<Content: View>: View {
    var tint: Color? = nil
    var padding: CGFloat = 16
    var radius: CGFloat = MacBeanTheme.cardRadius
    @ViewBuilder var content: () -> Content
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(padding)
            .background {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(tint.map { $0.opacity(scheme == .dark ? 0.14 : 0.065) } ?? MacBeanTheme.surface)
                    .shadow(color: Color.black.opacity(scheme == .dark ? 0.20 : 0.03), radius: 8, x: 0, y: 2)
            }
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(tint.map { $0.opacity(0.28) } ?? MacBeanTheme.hairline.opacity(scheme == .dark ? 0.85 : 0.75), lineWidth: 0.5)
            }
    }
}

/// Whisper-thin 0.5pt divider matching Things 3 list rhythm.
struct MacHairline: View {
    var leading: CGFloat = 0
    var trailing: CGFloat = 0

    var body: some View {
        Rectangle()
            .fill(MacBeanTheme.hairline.opacity(0.75))
            .frame(height: 0.5)
            .padding(.leading, leading)
            .padding(.trailing, trailing)
    }
}

/// Small uppercase tracked section header (calm architectural feel).
struct MacSectionKicker: View {
    let title: LocalizedStringKey
    var trailing: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(MacBeanTheme.sectionKicker)
                .tracking(0.8)
                .textCase(.uppercase)
                .foregroundStyle(MacBeanTheme.inkSecondary)
            Spacer()
            if let trailing {
                Text(verbatim: trailing)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(MacBeanTheme.inkTertiary)
            }
        }
    }
}

/// Things 3 tactile rounded-square checkbox with Modern Cobalt Blue fill and spring pop animation.
struct MacCheckBox: View {
    @Binding var isOn: Bool
    var size: CGFloat = 16
    var cornerRadius: CGFloat = 5

    var body: some View {
        Button {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.68)) {
                isOn.toggle()
            }
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(isOn ? MacBeanTheme.accent : MacBeanTheme.surface)
                    .frame(width: size, height: size)
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(isOn ? MacBeanTheme.accent : MacBeanTheme.inkTertiary.opacity(0.65), lineWidth: isOn ? 0 : 1.4)
                    .frame(width: size, height: size)
                if isOn {
                    Image(systemName: "checkmark")
                        .font(.system(size: size * 0.58, weight: .bold))
                        .foregroundStyle(.white)
                        .transition(.scale(scale: 0.4).combined(with: .opacity))
                }
            }
            .contentShape(Rectangle().inset(by: -4))
        }
        .buttonStyle(.plain)
    }
}

/// Compact pill badge for hardware and sync states.
struct MacStatusPill: View {
    let text: String
    let tint: Color
    var pulsing = false
    @State private var pulse = false

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(tint)
                .frame(width: 6, height: 6)
                .opacity(pulsing ? (pulse ? 0.45 : 1.0) : 1.0)
            Text(verbatim: text)
                .font(.caption.weight(.medium))
                .foregroundStyle(tint)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(tint.opacity(0.12)))
        .onAppear {
            if pulsing {
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                    pulse = true
                }
            }
        }
    }
}
