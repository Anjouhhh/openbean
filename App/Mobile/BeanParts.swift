// SPDX-License-Identifier: Apache-2.0

import SwiftUI

// MARK: - Formatting

enum BeanFormat {
    /// Clock time formatted as `HH:mm` (e.g. `08:52`, `18:10`).
    static func clockTime(_ date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", comps.hour ?? 0, comps.minute ?? 0)
    }

    /// Playback position or elapsed recording timer formatted as `05:12` (or `1:05:12` over an hour).
    static func playbackClock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        if total >= 3600 {
            return String(format: "%d:%02d:%02d", total / 3600, (total / 60) % 60, total % 60)
        }
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    /// Human duration matching the design copy: `"40 sec"` / `"40 秒"`, `"26 min"` / `"26 分钟"`, `"2 hr 7 min"` / `"2 小时 7 分"`.
    static func duration(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded()))
        if s < 60 {
            return String(localized: "\(max(1, s)) sec")
        }
        let totalMinutes = Int((seconds / 60).rounded())
        if totalMinutes < 60 {
            return String(localized: "\(totalMinutes) min")
        }
        let hours = totalMinutes / 60
        let mins = totalMinutes % 60
        if mins == 0 {
            return String(localized: "\(hours) hr")
        }
        return String(localized: "\(hours) hr \(mins) min")
    }

    /// Joins short clauses with a localised comma (`", "` in English, `"，"` in Chinese)
    /// instead of a noun list conjunction.
    static func clauses(_ parts: [String]) -> String {
        parts.filter { !$0.isEmpty }.joined(separator: String(localized: ", "))
    }
}

// MARK: - Journal Prose Modifier (19pt / 32pt Line Height, Dynamic Type Scaled)

private struct BeanJournalModifier: ViewModifier {
    @ScaledMetric private var fontSize: CGFloat
    @ScaledMetric private var lineSpacing: CGFloat

    init(size: CGFloat, lineSpacing: CGFloat) {
        _fontSize = ScaledMetric(wrappedValue: size, relativeTo: .body)
        _lineSpacing = ScaledMetric(wrappedValue: lineSpacing, relativeTo: .body)
    }

    func body(content: Content) -> some View {
        content
            .font(.system(size: fontSize, weight: .regular))
            .lineSpacing(lineSpacing)
            .foregroundStyle(BeanTheme.ink)
    }
}

private struct BeanPageTitleModifier: ViewModifier {
    @ScaledMetric(relativeTo: .title) private var fontSize: CGFloat = 27
    @ScaledMetric(relativeTo: .title) private var lineSpacing: CGFloat = 4

    func body(content: Content) -> some View {
        content
            .font(.system(size: fontSize, weight: .bold))
            .lineSpacing(lineSpacing)
            .foregroundStyle(BeanTheme.ink)
    }
}

extension View {
    /// Journal prose is 19/32; the recording detail sets the same face a step smaller.
    func beanJournalStyle(size: CGFloat = 19, lineSpacing: CGFloat = 9) -> some View {
        modifier(BeanJournalModifier(size: size, lineSpacing: lineSpacing))
    }

    func beanPageTitleStyle() -> some View {
        modifier(BeanPageTitleModifier())
    }
}

// MARK: - Section Header

/// 20pt semibold section heading with optional trailing note (e.g. `"To-dos"` / `"3 left"`).
struct BeanSectionHeader: View {
    private let titleText: Text
    private let trailing: String?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(_ title: LocalizedStringKey, trailing: String? = nil) {
        self.titleText = Text(title)
        self.trailing = trailing
    }

    init(verbatim title: String, trailing: String? = nil) {
        self.titleText = Text(verbatim: title)
        self.trailing = trailing
    }

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 2) {
                    headerTitle
                    if let trailing, !trailing.isEmpty {
                        trailingNote(trailing)
                    }
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    headerTitle
                    Spacer(minLength: 8)
                    if let trailing, !trailing.isEmpty {
                        trailingNote(trailing)
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var headerTitle: some View {
        titleText
            .font(BeanTheme.section)
            .foregroundStyle(BeanTheme.ink)
    }

    private func trailingNote(_ text: String) -> some View {
        Text(verbatim: text)
            .font(BeanTheme.note.monospacedDigit())
            .foregroundStyle(BeanTheme.inkSecondary)
    }
}

// MARK: - 54 pt Time Column Row

/// Shared list and timeline row with a 54 pt leading column reserved solely for the clock time
/// (and optional double-tap mark flag). Stacks vertically at accessibility text sizes.
struct BeanTimeRow<Content: View>: View {
    let time: String
    var timeColor: Color = BeanTheme.inkTertiary
    var timeWeight: Font.Weight = .medium
    var marked: Bool = false
    var columnWidth: CGFloat = BeanTheme.timeColumnWidth
    /// When set, the mark flag is a button (for example "play from this mark").
    var onMark: (() -> Void)? = nil
    @ViewBuilder var content: () -> Content
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    timeText
                    if marked { markIcon }
                }
                content()
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    timeText
                    if marked { markIcon }
                }
                .frame(width: columnWidth, alignment: .leading)
                .padding(.top, 1)

                content()
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var timeText: some View {
        Text(verbatim: time)
            .font(BeanTheme.note.monospacedDigit().weight(timeWeight))
            .foregroundStyle(timeColor)
            .lineLimit(1)
    }

    @ViewBuilder private var markIcon: some View {
        if let onMark {
            // The negative padding keeps the 44 pt target from moving the layout.
            Button(action: onMark) {
                flag
                    .padding(.vertical, 14)
                    .padding(.trailing, 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.vertical, -14)
            .padding(.trailing, -30)
            .accessibilityLabel("Play from your mark")
        } else {
            flag.accessibilityHidden(true)
        }
    }

    private var flag: some View {
        Image(systemName: "flag.fill")
            .font(BeanTheme.footnote)
            .foregroundStyle(BeanTheme.mark)
    }
}

// MARK: - Hairline

/// 0.5 pt divider using `BeanTheme.hairline`.
struct BeanHairline: View {
    var leading: CGFloat = 0

    var body: some View {
        Rectangle()
            .fill(BeanTheme.hairline)
            .frame(height: 0.5)
            .padding(.leading, leading)
            .accessibilityHidden(true)
    }
}

// MARK: - Button Styles (Primary / Quiet / Record / Outbound / On-Outbound)

struct BeanCapsuleButtonStyle: ButtonStyle {
    enum Variant {
        case primary
        case quiet
        case record
        case outbound
        case onOutbound
    }

    let variant: Variant
    var compact: Bool = false

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(compact ? BeanTheme.note.weight(.semibold) : BeanTheme.body.weight(.semibold))
            .foregroundStyle(foreground)
            .padding(.horizontal, compact ? 16 : 20)
            .frame(maxWidth: compact ? nil : .infinity)
            .frame(minHeight: compact ? 44 : 52)
            .background(background, in: Capsule())
            .opacity(opacity(pressed: configuration.isPressed))
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
            .contentShape(Capsule())
    }

    private var background: Color {
        switch variant {
        case .primary: return BeanTheme.accent
        case .quiet: return BeanTheme.well
        case .record: return BeanTheme.signal
        case .outbound: return BeanTheme.outbound
        case .onOutbound: return BeanTheme.outboundInk
        }
    }

    private var foreground: Color {
        switch variant {
        case .primary: return BeanTheme.onAccent
        case .quiet: return isEnabled ? BeanTheme.ink : BeanTheme.inkTertiary
        case .record: return .white
        case .outbound: return BeanTheme.outboundInk
        case .onOutbound: return BeanTheme.outbound
        }
    }

    private func opacity(pressed: Bool) -> Double {
        if !isEnabled { return variant == .quiet ? 1 : 0.45 }
        return pressed ? 0.84 : 1
    }
}

extension ButtonStyle where Self == BeanCapsuleButtonStyle {
    static var beanPrimary: BeanCapsuleButtonStyle { .init(variant: .primary) }
    static func beanPrimary(compact: Bool) -> BeanCapsuleButtonStyle { .init(variant: .primary, compact: compact) }

    static var beanQuiet: BeanCapsuleButtonStyle { .init(variant: .quiet) }
    static func beanQuiet(compact: Bool) -> BeanCapsuleButtonStyle { .init(variant: .quiet, compact: compact) }

    static var beanRecord: BeanCapsuleButtonStyle { .init(variant: .record) }
    static func beanRecord(compact: Bool) -> BeanCapsuleButtonStyle { .init(variant: .record, compact: compact) }

    static var beanOutbound: BeanCapsuleButtonStyle { .init(variant: .outbound) }
    static func beanOutbound(compact: Bool) -> BeanCapsuleButtonStyle { .init(variant: .outbound, compact: compact) }

    static var beanOnOutbound: BeanCapsuleButtonStyle { .init(variant: .onOutbound) }
    static func beanOnOutbound(compact: Bool) -> BeanCapsuleButtonStyle { .init(variant: .onOutbound, compact: compact) }
}

// MARK: - Filter Chip

/// Capsule chip used for filters and people tags.
/// Interactive chips provide a 44 pt minimum tap target around the 36 pt visual pill.
struct BeanFilterChip: View {
    private let labelText: Text
    let isSelected: Bool
    let action: (() -> Void)?

    init(_ title: LocalizedStringKey, isSelected: Bool = false, action: (() -> Void)? = nil) {
        self.labelText = Text(title)
        self.isSelected = isSelected
        self.action = action
    }

    init(verbatim title: String, isSelected: Bool = false, action: (() -> Void)? = nil) {
        self.labelText = Text(verbatim: title)
        self.isSelected = isSelected
        self.action = action
    }

    var body: some View {
        if let action {
            Button(action: action) {
                pill
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
        } else {
            pill
        }
    }

    private var pill: some View {
        labelText
            .font(BeanTheme.note.weight(.medium))
            .foregroundStyle(isSelected ? BeanTheme.canvas : BeanTheme.inkSecondary)
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .background(isSelected ? BeanTheme.ink : BeanTheme.well, in: Capsule())
    }
}

// MARK: - Settings Group & Rows

/// Grouped settings card (`surface` fill, 24 pt continuous radius, 16 pt horizontal padding)
/// with optional header above and footer below.
struct BeanSettingsGroup<Content: View>: View {
    var title: LocalizedStringKey? = nil
    var footer: LocalizedStringKey? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                Text(title)
                    .font(BeanTheme.rowTitle)
                    .foregroundStyle(BeanTheme.ink)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                    .accessibilityAddTraits(.isHeader)
            }

            VStack(spacing: 0) {
                content()
            }
            .padding(.horizontal, 16)
            .background(
                RoundedRectangle(cornerRadius: BeanTheme.groupRadius, style: .continuous)
                    .fill(BeanTheme.surface)
            )

            if let footer {
                Text(footer)
                    .font(BeanTheme.footnote)
                    .foregroundStyle(BeanTheme.inkTertiary)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
            }
        }
    }
}

/// Standard row inside `BeanSettingsGroup`: title, optional subtitle, optional value, optional chevron.
struct BeanSettingsRow: View {
    private let titleText: Text
    private let subtitleText: Text?
    private let valueText: String?
    private let showsChevron: Bool
    private let titleColor: Color
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(
        _ title: LocalizedStringKey,
        subtitle: LocalizedStringKey? = nil,
        value: String? = nil,
        showsChevron: Bool = true,
        titleColor: Color = BeanTheme.ink
    ) {
        self.titleText = Text(title)
        self.subtitleText = subtitle.map { Text($0) }
        self.valueText = value
        self.showsChevron = showsChevron
        self.titleColor = titleColor
    }

    init(
        verbatim title: String,
        subtitle: String? = nil,
        value: String? = nil,
        showsChevron: Bool = true,
        titleColor: Color = BeanTheme.ink
    ) {
        self.titleText = Text(verbatim: title)
        self.subtitleText = subtitle.map { Text(verbatim: $0) }
        self.valueText = value
        self.showsChevron = showsChevron
        self.titleColor = titleColor
    }

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    labels
                    if valueText != nil || showsChevron {
                        HStack(spacing: 6) {
                            trailingValue
                            Spacer(minLength: 0)
                            if showsChevron { chevron }
                        }
                    }
                }
            } else {
                HStack(spacing: 12) {
                    labels
                    Spacer(minLength: 8)
                    HStack(spacing: 6) {
                        trailingValue
                        if showsChevron { chevron }
                    }
                }
            }
        }
        .padding(.vertical, subtitleText == nil ? 14 : 12)
        .frame(minHeight: subtitleText == nil ? 52 : 66, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var labels: some View {
        VStack(alignment: .leading, spacing: 2) {
            titleText
                .font(BeanTheme.body)
                .foregroundStyle(titleColor)
                .multilineTextAlignment(.leading)
            if let subtitleText {
                subtitleText
                    .font(BeanTheme.footnote)
                    .foregroundStyle(BeanTheme.inkTertiary)
                    .multilineTextAlignment(.leading)
            }
        }
    }

    @ViewBuilder
    private var trailingValue: some View {
        if let valueText, !valueText.isEmpty {
            Text(verbatim: valueText)
                .font(BeanTheme.note.monospacedDigit())
                .foregroundStyle(BeanTheme.inkSecondary)
                .multilineTextAlignment(.trailing)
        }
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(BeanTheme.footnote.weight(.semibold))
            .foregroundStyle(BeanTheme.inkTertiary)
            .accessibilityHidden(true)
    }
}

/// Toggle row inside `BeanSettingsGroup`.
struct BeanSettingsToggleRow: View {
    let title: LocalizedStringKey
    var subtitle: LocalizedStringKey? = nil
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(BeanTheme.body)
                    .foregroundStyle(BeanTheme.ink)
                if let subtitle {
                    Text(subtitle)
                        .font(BeanTheme.footnote)
                        .foregroundStyle(BeanTheme.inkTertiary)
                }
            }
        }
        .tint(BeanTheme.accent)
        .padding(.vertical, subtitle == nil ? 10 : 12)
        .frame(minHeight: subtitle == nil ? 52 : 66)
    }
}

// MARK: - Segmented Control (Matches tr.png & trDark.png)

/// Capsule segmented control: `well` track with `raised` selected capsule
/// (`#FFFFFF` with subtle shadow in light mode, `#3B4659` in dark mode).
struct BeanSegmentedControl<Option: Hashable>: View {
    @Binding var selection: Option
    let options: [Option]
    let title: (Option) -> String

    @Namespace private var highlight
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.self) { option in
                let isSelected = option == selection
                Button {
                    if reduceMotion {
                        selection = option
                    } else {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                            selection = option
                        }
                    }
                } label: {
                    Text(verbatim: title(option))
                        .font(BeanTheme.note.weight(isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? BeanTheme.ink : BeanTheme.inkSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 34)
                        .padding(.horizontal, 8)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(BeanTheme.raised)
                                    .shadow(
                                        color: Color(red: 15 / 255, green: 22 / 255, blue: 38 / 255)
                                            .opacity(colorScheme == .dark ? 0 : 0.10),
                                        radius: 3,
                                        x: 0,
                                        y: 1
                                    )
                                    .matchedGeometryEffect(id: "beanSegmentSelected", in: highlight)
                            }
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(.horizontal, 3)
        .frame(minHeight: 40)
        .background {
            Capsule()
                .fill(BeanTheme.well)
                .padding(.vertical, 2)
        }
    }
}

// MARK: - Recorder Artwork Thumbnail

/// Hardware artwork thumbnail for the recorder bar, onboarding, and sheets.
/// Adds a `#5A667C` backing behind dark obsidian hardware in dark mode: a solid disc for
/// compact thumbnails, or a soft radial glow for hero sizes over a speech wave.
struct BeanDeviceThumb: View {
    enum DarkBacking {
        case disc
        case glow
    }

    let finish: BeanFinish
    var docked: Bool = false
    var size: CGFloat = 36
    var dimmed: Bool = false
    var darkBacking: DarkBacking = .disc
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let showDarkBacking = colorScheme == .dark && finish == .obsidian
        let insetForDisc = showDarkBacking && darkBacking == .disc
        ZStack {
            if showDarkBacking {
                switch darkBacking {
                case .disc:
                    Circle()
                        .fill(BeanTheme.darkArtworkBacking)
                case .glow:
                    Circle()
                        .fill(
                            RadialGradient(
                                stops: [
                                    .init(color: BeanTheme.darkArtworkBacking.opacity(0.85), location: 0),
                                    .init(color: BeanTheme.darkArtworkBacking.opacity(0.60), location: 0.45),
                                    .init(color: BeanTheme.darkArtworkBacking.opacity(0.28), location: 0.68),
                                    .init(color: BeanTheme.darkArtworkBacking.opacity(0.08), location: 0.86),
                                    .init(color: BeanTheme.darkArtworkBacking.opacity(0), location: 1)
                                ],
                                center: .center,
                                startRadius: 0,
                                endRadius: size * 0.5
                            )
                        )
                }
            }
            if docked && finish == .obsidian {
                Image("BeanBlackDocked")
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .padding(insetForDisc ? size * 0.06 : 0)
            } else if docked {
                Image(finish.caseImageName)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .padding(size * 0.06)
            } else {
                Image(finish.soloImageName)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .padding(insetForDisc ? size * 0.06 : 0)
            }
        }
        .frame(width: size, height: size)
        .opacity(dimmed ? 0.45 : 1)
        .accessibilityHidden(true)
    }
}
