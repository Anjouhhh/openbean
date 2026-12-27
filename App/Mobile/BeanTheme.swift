// SPDX-License-Identifier: Apache-2.0

import SwiftUI
import UIKit

/// OpenBean iOS 27 Visual Language:
/// Warm archival paper meets Braun / Leica physical audio hardware.
/// - Light mode: Warm Alabaster Paper (#F7F5F0) + Crisp Ivory Cards (#FFFFFF) + Signal Vermilion (#D94F30)
/// - Dark mode: Deep Obsidian Ink (#0D0D0F) + Elevated Graphite (#17171B) + Luminous Vermilion (#F06A4B)
enum BeanTheme {
    /// Adaptive dynamic UIColor helper
    private static func dynamic(light: (CGFloat, CGFloat, CGFloat), dark: (CGFloat, CGFloat, CGFloat)) -> Color {
        Color(UIColor { traits in
            let c = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
        })
    }

    // MARK: - Surfaces

    /// Main editorial canvas (warm paper / deep obsidian)
    static let canvas = dynamic(light: (0.969, 0.961, 0.941), dark: (0.051, 0.051, 0.059))
    /// Elevated editorial card surface
    static let surface = dynamic(light: (1.000, 0.998, 0.992), dark: (0.098, 0.098, 0.114))
    /// Subtle nested pill / inset well
    static let well = dynamic(light: (0.941, 0.929, 0.902), dark: (0.145, 0.145, 0.165))
    /// Hairline architectural divider / card border
    static let hairline = dynamic(light: (0.890, 0.875, 0.843), dark: (0.180, 0.180, 0.204))

    // MARK: - Ink

    static let ink = dynamic(light: (0.098, 0.094, 0.086), dark: (0.961, 0.953, 0.933))
    static let inkSecondary = dynamic(light: (0.431, 0.416, 0.388), dark: (0.620, 0.604, 0.573))
    static let inkTertiary = dynamic(light: (0.600, 0.580, 0.545), dark: (0.450, 0.435, 0.412))

    // MARK: - Signal Palette (Braun / Leica inspired)

    /// Primary signature accent & live recording signal (Terracotta / Signal Vermilion)
    static let signal = dynamic(light: (0.851, 0.310, 0.188), dark: (0.941, 0.416, 0.294))
    /// Calm ready / wearing indicator (Sage Jade)
    static let sage = dynamic(light: (0.180, 0.545, 0.388), dark: (0.286, 0.725, 0.533))
    /// In-case / syncing quiet background tone (Slate Blue)
    static let slate = dynamic(light: (0.275, 0.400, 0.545), dark: (0.451, 0.608, 0.788))
    /// Cloud / uploaded indicator (Mineral Teal)
    static let teal = dynamic(light: (0.165, 0.549, 0.510), dark: (0.275, 0.745, 0.698))
    /// Bookmark / attention highlight (Warm Ochre)
    static let ochre = dynamic(light: (0.788, 0.510, 0.118), dark: (0.941, 0.678, 0.255))

    // MARK: - Typography

    static let editorialTitle: Font = .system(.largeTitle, design: .serif, weight: .semibold)
    static let editorialHeading: Font = .system(.title3, design: .serif, weight: .semibold)
    static let editorialBody: Font = .system(.body, design: .serif)
    static let sectionKicker: Font = .system(.caption2, weight: .semibold)

    // MARK: - Radii & Spacing

    static let cardRadius: CGFloat = 22
    static let innerRadius: CGFloat = 14
}

/// Editorial card container with warm surface, hairline stroke, and restrained shadow.
struct EditorialCard<Content: View>: View {
    var tint: Color? = nil
    var padding: CGFloat = 18
    @ViewBuilder var content: () -> Content
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(padding)
            .background {
                RoundedRectangle(cornerRadius: BeanTheme.cardRadius, style: .continuous)
                    .fill(tint.map { $0.opacity(scheme == .dark ? 0.14 : 0.07) } ?? BeanTheme.surface)
                    .shadow(color: Color.black.opacity(scheme == .dark ? 0.22 : 0.035), radius: 12, x: 0, y: 4)
            }
            .overlay {
                RoundedRectangle(cornerRadius: BeanTheme.cardRadius, style: .continuous)
                    .strokeBorder(tint.map { $0.opacity(0.32) } ?? BeanTheme.hairline, lineWidth: 0.75)
            }
    }
}

/// Small uppercase tracked section header (hardware-engraving feel).
struct SectionKicker: View {
    let title: LocalizedStringKey
    var trailing: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(BeanTheme.sectionKicker)
                .tracking(0.9)
                .textCase(.uppercase)
                .foregroundStyle(BeanTheme.inkSecondary)
            Spacer()
            if let trailing {
                Text(verbatim: trailing)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(BeanTheme.inkTertiary)
            }
        }
        .padding(.horizontal, 4)
    }
}
