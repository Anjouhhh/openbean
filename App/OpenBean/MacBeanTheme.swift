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
        .macPointerCursor()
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

// MARK: - Quiet Scrollbar (Things 3 / Linear / Craft pattern)

/// Zero-width, non-drawing `NSScroller` subclass so even when SwiftUI `Form` tries to re-enable
/// its backing `NSScrollView` scroller during layout or scrolling, no heavy gray bar can appear.
final class HiddenScroller: NSScroller {
    override class var isCompatibleWithOverlayScrollers: Bool { true }
    override class func scrollerWidth(for controlSize: NSControl.ControlSize, scrollerStyle: NSScroller.Style) -> CGFloat { 0 }
    override func draw(_ dirtyRect: NSRect) {}
    override func drawKnob() {}
    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {}
    override var alphaValue: CGFloat {
        get { 0 }
        set {}
    }
}

/// Suppresses the backing AppKit `NSScrollView`'s heavy system scroller so macOS never shows
/// a persistent gray track or flashes a dark bar on tab switch.
struct QuietScrollerSuppressor: NSViewRepresentable {
    var suppressDescendants: Bool = false

    func makeNSView(context: Context) -> SuppressorView {
        let view = SuppressorView()
        view.suppressDescendants = suppressDescendants
        return view
    }

    func updateNSView(_ nsView: SuppressorView, context: Context) {
        nsView.suppressDescendants = suppressDescendants
        nsView.suppressEnclosingScrollView()
    }

    final class SuppressorView: NSView {
        var suppressDescendants: Bool = false

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            suppressEnclosingScrollView()
            DispatchQueue.main.async { [weak self] in
                self?.suppressEnclosingScrollView()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                self?.suppressEnclosingScrollView()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                self?.suppressEnclosingScrollView()
            }
        }

        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            suppressEnclosingScrollView()
        }

        override func layout() {
            super.layout()
            suppressEnclosingScrollView()
        }

        func suppressEnclosingScrollView() {
            if let sv = findScrollView() {
                Self.suppress(sv)
            }
            if suppressDescendants, let root = superview ?? window?.contentView {
                Self.suppressTree(root)
            }
        }

        static func suppress(_ sv: NSScrollView) {
            if !(sv.verticalScroller is HiddenScroller) {
                sv.verticalScroller = HiddenScroller()
            }
            if !(sv.horizontalScroller is HiddenScroller) {
                sv.horizontalScroller = HiddenScroller()
            }
            if sv.hasVerticalScroller { sv.hasVerticalScroller = false }
            if sv.hasHorizontalScroller { sv.hasHorizontalScroller = false }
            if !sv.autohidesScrollers { sv.autohidesScrollers = true }
            if sv.scrollerStyle != .overlay { sv.scrollerStyle = .overlay }
            if let v = sv.verticalScroller {
                v.isHidden = true
            }
            if let h = sv.horizontalScroller {
                h.isHidden = true
            }
        }

        static func suppressTree(_ view: NSView) {
            if let sv = view as? NSScrollView {
                suppress(sv)
            }
            for sub in view.subviews {
                suppressTree(sub)
            }
        }

        private func findScrollView() -> NSScrollView? {
            if let direct = enclosingScrollView { return direct }
            var node: NSView? = superview
            while let current = node {
                if let sv = current as? NSScrollView { return sv }
                node = current.superview
            }
            return nil
        }
    }
}

private struct QuietScrollMetrics: Equatable {
    var offsetY: CGFloat = 0
    var contentHeight: CGFloat = 0
    var viewportHeight: CGFloat = 1
}

/// Drop-in replacement for vertical `ScrollView` with a whisper-thin 3pt translucent overlay
/// indicator that stays hidden at rest and on tab switch, fading in only while scrolling.
struct MacQuietScrollView<Content: View>: View {
    @ViewBuilder let content: Content

    @State private var metrics = QuietScrollMetrics()
    @State private var hasMounted = false
    @State private var isVisible = false
    @State private var hideTask: Task<Void, Never>?

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            content
                .background(QuietScrollerSuppressor())
        }
        .scrollIndicators(.hidden)
        .onScrollGeometryChange(for: QuietScrollMetrics.self) { geo in
            QuietScrollMetrics(
                offsetY: geo.contentOffset.y + geo.contentInsets.top,
                contentHeight: geo.contentSize.height,
                viewportHeight: max(1, geo.containerSize.height - geo.contentInsets.top - geo.contentInsets.bottom)
            )
        } action: { old, new in
            metrics = new
            guard hasMounted else {
                hasMounted = true
                return
            }
            guard abs(new.offsetY - old.offsetY) >= 0.5,
                  new.contentHeight > new.viewportHeight + 4 else {
                return
            }
            revealTemporarily()
        }
        .overlay(alignment: .trailing) {
            indicatorOverlay
                .allowsHitTesting(false)
        }
        .onDisappear {
            hideTask?.cancel()
            hideTask = nil
            isVisible = false
        }
    }

    @ViewBuilder
    private var indicatorOverlay: some View {
        if metrics.contentHeight > metrics.viewportHeight + 4 {
            GeometryReader { geo in
                let trackPadding: CGFloat = 10
                let trackHeight = max(1, geo.size.height - trackPadding * 2)
                let visibleRatio = min(1, metrics.viewportHeight / max(metrics.contentHeight, 1))
                let thumbHeight = max(28, min(trackHeight, trackHeight * visibleRatio))
                let maxScroll = max(1, metrics.contentHeight - metrics.viewportHeight)
                let progress = min(1, max(0, metrics.offsetY / maxScroll))
                let thumbY = trackPadding + (trackHeight - thumbHeight) * progress

                Capsule()
                    .fill(MacBeanTheme.inkTertiary.opacity(0.32))
                    .frame(width: 3, height: thumbHeight)
                    .position(x: geo.size.width - 5.5, y: thumbY + thumbHeight / 2)
                    .opacity(isVisible ? 1 : 0)
            }
            .frame(width: 12)
        }
    }

    private func revealTemporarily() {
        hideTask?.cancel()
        if !isVisible {
            withAnimation(.easeOut(duration: 0.14)) {
                isVisible = true
            }
        }
        hideTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.35)) {
                isVisible = false
            }
        }
    }
}

/// Applies OpenBean's whisper-thin 3pt translucent quiet scrollbar directly onto a SwiftUI `Form`
/// (suppressing the backing `NSScrollView` track and fading the indicator in only while scrolling).
struct MacQuietFormScrollModifier: ViewModifier {
    @State private var metrics = QuietScrollMetrics()
    @State private var hasMounted = false
    @State private var isVisible = false
    @State private var hideTask: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .scrollIndicators(.hidden)
            .background(QuietScrollerSuppressor(suppressDescendants: true))
            .onScrollGeometryChange(for: QuietScrollMetrics.self) { geo in
                QuietScrollMetrics(
                    offsetY: geo.contentOffset.y + geo.contentInsets.top,
                    contentHeight: geo.contentSize.height,
                    viewportHeight: max(1, geo.containerSize.height - geo.contentInsets.top - geo.contentInsets.bottom)
                )
            } action: { old, new in
                metrics = new
                guard hasMounted else {
                    hasMounted = true
                    return
                }
                guard abs(new.offsetY - old.offsetY) >= 0.5,
                      new.contentHeight > new.viewportHeight + 4 else {
                    return
                }
                revealTemporarily()
            }
            .overlay(alignment: .trailing) {
                indicatorOverlay
                    .allowsHitTesting(false)
            }
            .onDisappear {
                hideTask?.cancel()
                hideTask = nil
                isVisible = false
            }
    }

    @ViewBuilder
    private var indicatorOverlay: some View {
        if metrics.contentHeight > metrics.viewportHeight + 4 {
            GeometryReader { geo in
                let trackPadding: CGFloat = 10
                let trackHeight = max(1, geo.size.height - trackPadding * 2)
                let visibleRatio = min(1, metrics.viewportHeight / max(metrics.contentHeight, 1))
                let thumbHeight = max(28, min(trackHeight, trackHeight * visibleRatio))
                let maxScroll = max(1, metrics.contentHeight - metrics.viewportHeight)
                let progress = min(1, max(0, metrics.offsetY / maxScroll))
                let thumbY = trackPadding + (trackHeight - thumbHeight) * progress

                Capsule()
                    .fill(MacBeanTheme.inkTertiary.opacity(0.32))
                    .frame(width: 3, height: thumbHeight)
                    .position(x: geo.size.width - 5.5, y: thumbY + thumbHeight / 2)
                    .opacity(isVisible ? 1 : 0)
            }
            .frame(width: 12)
        }
    }

    private func revealTemporarily() {
        hideTask?.cancel()
        if !isVisible {
            withAnimation(.easeOut(duration: 0.14)) {
                isVisible = true
            }
        }
        hideTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.35)) {
                isVisible = false
            }
        }
    }
}

extension View {
    func macQuietFormScroll() -> some View {
        modifier(MacQuietFormScrollModifier())
    }
}

// MARK: - Pointing-Hand Cursor & Generous Hit-Area

/// Tracks currently hovered interactive views with a weak set so transitioning between
/// adjacent controls never flickers, leaks the cursor stack, or leaves a stuck hand cursor.
@MainActor
private final class PointerCursorManager {
    static let shared = PointerCursorManager()
    private let hovered = NSHashTable<NSView>.weakObjects()

    func enter(_ view: NSView) {
        hovered.add(view)
        NSCursor.pointingHand.set()
    }

    func exit(_ view: NSView) {
        hovered.remove(view)
        if hovered.count == 0 {
            NSCursor.arrow.set()
        } else {
            NSCursor.pointingHand.set()
        }
    }
}

/// Overlay `NSTrackingArea` bridge so interactive controls (including native AppKit
/// `.bordered`, `.glass`, and `Menu` buttons) show a pointing-hand cursor on hover.
/// `hitTest(_:)` returns `nil` so clicks, tooltips, drags, and menus pass straight through.
struct PointerCursorRect: NSViewRepresentable {
    let enabled: Bool

    func makeNSView(context: Context) -> CursorOverlayView {
        let view = CursorOverlayView()
        view.enabled = enabled
        return view
    }

    func updateNSView(_ nsView: CursorOverlayView, context: Context) {
        nsView.enabled = enabled
        if !enabled {
            PointerCursorManager.shared.exit(nsView)
        }
    }

    final class CursorOverlayView: NSView {
        var enabled = true
        private var trackingArea: NSTrackingArea?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let existing = trackingArea {
                removeTrackingArea(existing)
            }
            let area = NSTrackingArea(
                rect: .zero,
                options: [.mouseEnteredAndExited, .cursorUpdate, .activeInKeyWindow, .inVisibleRect],
                owner: self,
                userInfo: nil
            )
            addTrackingArea(area)
            trackingArea = area
        }

        override func mouseEntered(with event: NSEvent) {
            if enabled {
                MainActor.assumeIsolated { PointerCursorManager.shared.enter(self) }
            }
        }

        override func cursorUpdate(with event: NSEvent) {
            if enabled {
                MainActor.assumeIsolated { PointerCursorManager.shared.enter(self) }
            }
        }

        override func mouseExited(with event: NSEvent) {
            MainActor.assumeIsolated { PointerCursorManager.shared.exit(self) }
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil {
                MainActor.assumeIsolated { PointerCursorManager.shared.exit(self) }
            }
            super.viewWillMove(toWindow: newWindow)
        }
    }
}

private struct MacPointerCursorModifier: ViewModifier {
    let enabled: Bool
    @Environment(\.isEnabled) private var envEnabled

    func body(content: Content) -> some View {
        let active = enabled && envEnabled
        content
            .contentShape(Rectangle())
            .overlay(PointerCursorRect(enabled: active))
    }
}

extension View {
    /// Expands hit-testing to the full frame and shows a pointing-hand cursor when enabled.
    func macPointerCursor(_ enabled: Bool = true) -> some View {
        modifier(MacPointerCursorModifier(enabled: enabled))
    }
}
