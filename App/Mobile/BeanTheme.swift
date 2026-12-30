// SPDX-License-Identifier: Apache-2.0

import SwiftUI
import UIKit

/// OpenBean iOS 26 Design Tokens.
///
/// One colour, one job:
/// - `accent`: current position and tappable controls.
/// - `signal`: recording and deleting only.
/// - `mark`: the user's own double-tap marks only (warnings use `ink` on `well`).
/// - `outbound`: content leaving this iPhone (black in light mode, white in dark mode).
/// - `ink`: content, speech waves, battery and storage bars.
enum BeanTheme {
    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1
            )
        })
    }

    // MARK: - Surfaces

    static let canvas = dynamic(light: 0xF6F7FA, dark: 0x0E1117)
    static let surface = dynamic(light: 0xFFFFFF, dark: 0x181D26)
    static let well = dynamic(light: 0xECEFF5, dark: 0x222936)
    /// Selected segment or button lifted on top of a `well`.
    static let raised = dynamic(light: 0xFFFFFF, dark: 0x3B4659)
    static let hairline = dynamic(light: 0xDFE4EC, dark: 0x2A3240)

    // MARK: - Ink

    static let ink = dynamic(light: 0x161B26, dark: 0xF0F4FA)
    static let inkSecondary = dynamic(light: 0x4A5468, dark: 0xAEB9CA)
    static let inkTertiary = dynamic(light: 0x5E687C, dark: 0x8490A5)
    static let quiet = dynamic(light: 0xC3CAD7, dark: 0x465167)

    // MARK: - Accent

    static let accent = dynamic(light: 0x2563DB, dark: 0x6B9EFF)
    static let accentSoft = dynamic(light: 0xE8F0FE, dark: 0x1D2E50)
    static let onAccent = dynamic(light: 0xFFFFFF, dark: 0x0E1117)

    // MARK: - Signal (Recording & Deleting Only)

    static let signal = dynamic(light: 0xD63E27, dark: 0xCE3F28)
    static let signalText = dynamic(light: 0xC23420, dark: 0xFF8A72)
    static let signalSoft = dynamic(light: 0xFBE6E2, dark: 0x3A1F1C)

    // MARK: - Mark (User Double-Tap Marks Only)

    static let mark = dynamic(light: 0xE5A419, dark: 0xF2BA3A)
    static let markText = dynamic(light: 0x855700, dark: 0xF2C65C)

    // MARK: - Outbound (Text Leaving This iPhone Only)

    static let outbound = dynamic(light: 0x161B26, dark: 0xF0F4FA)
    static let outboundInk = dynamic(light: 0xF3F6FB, dark: 0x161B26)
    static let outboundInkSecondary = dynamic(light: 0xAAB5C7, dark: 0x4A5468)
    static let outboundLine = dynamic(light: 0x3A4355, dark: 0xC9D1DE)

    /// Subtle circular backing behind dark recorder photos in dark mode so the hardware stays legible.
    static let darkArtworkBacking = Color(red: 0x5A / 255, green: 0x66 / 255, blue: 0x7C / 255)

    // MARK: - Typography (System Font via Text Styles for Dynamic Type)

    /// 34 bold (.largeTitle)
    static let title: Font = .largeTitle.bold()
    /// 27–28 bold (.title)
    static let pageTitle: Font = .title.bold()
    /// 20 semibold (.title3)
    static let section: Font = .title3.weight(.semibold)
    /// 17 semibold (.headline)
    static let rowTitle: Font = .headline
    /// Journal prose fallback font; prefer `.beanJournalStyle()` for exact 19pt / 32pt line height scaling.
    static let journal: Font = .title3
    /// 17 regular (.body)
    static let body: Font = .body
    /// 15 regular (.subheadline)
    static let note: Font = .subheadline
    /// 13 regular (.footnote) — smallest text size outside tab bar labels.
    static let footnote: Font = .footnote

    // MARK: - Layout & Radii

    static let pageMargin: CGFloat = 20
    static let timeColumnWidth: CGFloat = 54
    static let cardRadius: CGFloat = 22
    static let groupRadius: CGFloat = 24
    static let innerRadius: CGFloat = 16
}

// MARK: - Legacy Compatibility (Temporary — Remove Once Remaining Screens Migrate)

extension BeanTheme {
    static let sage = accent
    static let slate = inkSecondary
    static let teal = accent
    static let ochre = mark

    static let editorialTitle: Font = title
    static let editorialHeading: Font = section
    static let editorialBody: Font = body
    static let sectionKicker: Font = footnote.weight(.semibold)
}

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
                    .fill(tint.map { $0.opacity(scheme == .dark ? 0.14 : 0.06) } ?? BeanTheme.surface)
            }
            .overlay {
                if let tint {
                    RoundedRectangle(cornerRadius: BeanTheme.cardRadius, style: .continuous)
                        .strokeBorder(tint.opacity(0.28), lineWidth: 0.5)
                }
            }
    }
}

struct SectionKicker: View {
    let title: LocalizedStringKey
    var trailing: String? = nil

    var body: some View {
        BeanSectionHeader(title, trailing: trailing)
    }
}
