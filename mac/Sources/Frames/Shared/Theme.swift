import SwiftUI

enum Theme {
    /// The colour behind boards and lists: near white, near black, or pure black in the Black theme.
    static var canvas: CanvasColor { CanvasColor() }
    /// The colour of side panels such as Browse: the system's control background, or black.
    static var panel: PanelColor { PanelColor() }
    static let placeholder = Color.primary.opacity(0.05)
    static let hairline = Color.primary.opacity(0.10)

    /// The corner radii used across the app, always with continuous corners.
    enum Radius {
        /// Fields, swatches, small buttons.
        static let small: CGFloat = 8
        /// Selected rows and tabs, toolbars, call-to-action buttons.
        static let medium: CGFloat = 12
        /// Panels.
        static let large: CGFloat = 16
    }

    static func rounded(_ radius: CGFloat) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
    }
}

struct PanelColor: View {
    @Environment(\.pureBlack) private var pureBlack

    var body: some View {
        pureBlack ? Color.black : Color(nsColor: .controlBackgroundColor)
    }
}

/// A floating surface: Liquid Glass on macOS 26 and later, frosted material with a hairline before.
struct GlassSurface<S: InsettableShape>: ViewModifier {
    let shape: S

    func body(content: Content) -> some View {
        // glassEffect needs the macOS 26 SDK (Swift 6.2); older toolchains, like CI's, build the fallback only.
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            fallback(content)
        }
        #else
        fallback(content)
        #endif
    }

    private func fallback(_ content: Content) -> some View {
        content
            .background(.regularMaterial, in: shape)
            .overlay(shape.strokeBorder(Theme.hairline))
    }
}

/// The soft shadow macOS puts under windows: a tight, darker edge and a wide, faint drop.
/// `scale` follows the board's zoom so the shadow keeps its proportions.
struct WindowShadow: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    var scale: CGFloat = 1
    var isShown = true

    func body(content: Content) -> some View {
        let s = min(max(scale, 0.25), 2)
        let k: Double = isShown ? 1 : 0
        let dark = scheme == .dark
        content
            .shadow(color: .black.opacity((dark ? 0.45 : 0.16) * k), radius: 1 * s, y: 0.5 * s)
            .shadow(color: .black.opacity((dark ? 0.6 : 0.2) * k), radius: 14 * s, y: 7 * s)
    }
}

extension View {
    func glassSurface<S: InsettableShape>(in shape: S) -> some View { modifier(GlassSurface(shape: shape)) }
    func windowShadow(scale: CGFloat = 1, isShown: Bool = true) -> some View { modifier(WindowShadow(scale: scale, isShown: isShown)) }
}

struct CanvasColor: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.pureBlack) private var pureBlack

    var body: some View {
        scheme == .light ? Color(white: 0.985) : pureBlack ? Color.black : Color(white: 0.105)
    }
}

/// The floating control strip in the corner of a workspace.
struct FloatingBar<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        // In a narrow area the strip scrolls sideways instead of running past the edges.
        ViewThatFits(in: .horizontal) {
            strip
            ScrollView(.horizontal, showsIndicators: false) { strip }
                .scrollClipDisabled(false)
        }
    }

    private var strip: some View {
        HStack(spacing: 14) { content }
            .buttonStyle(GlassButtonStyle())
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .tint(Color.secondary)
            .fixedSize()
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14)
            .frame(height: 32)
            .glassSurface(in: Capsule())
            .shadow(color: .black.opacity(0.08), radius: 8, y: 2)
            .padding(16)
    }
}

struct BarButton: View {
    let symbol: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 18, height: 22).contentShape(Rectangle())
        }
        .help(LocalizedStringKey(help))
        .accessibilityLabel(LocalizedStringKey(help))
    }
}

/// The look of a selected tab, row or button, shared everywhere and in both light and dark mode:
/// the accent colour as the background, with black or white text, whichever reads better on it.
struct AccentSelection: ViewModifier {
    @Environment(\.accent) private var accent
    let selected: Bool
    var hovered = false
    var radius: CGFloat = Theme.Radius.medium
    /// A light shade of the accent, for something selected inside something else that is selected.
    var soft = false

    func body(content: Content) -> some View {
        content
            .foregroundStyle(selected ? (soft ? Color.primary : accent.ink) : Color.secondary)
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(selected ? accent.opacity(soft ? 0.24 : 1) : Color.primary.opacity(hovered ? 0.06 : 0)))
    }
}

extension Color {
    /// Black or white, whichever is easier to read on this colour.
    var ink: Color {
        guard let c = NSColor(self).usingColorSpace(.sRGB) else { return .black }
        let lin = { (v: CGFloat) -> CGFloat in v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let luminance = 0.2126 * lin(c.redComponent) + 0.7152 * lin(c.greenComponent) + 0.0722 * lin(c.blueComponent)
        return luminance > 0.18 ? .black : .white
    }
}

extension View {
    func accentSelection(_ selected: Bool, hovered: Bool = false, radius: CGFloat = Theme.Radius.medium, soft: Bool = false) -> some View {
        modifier(AccentSelection(selected: selected, hovered: hovered, radius: radius, soft: soft))
    }
}

/// A call-to-action: accent background and black or white text, like selected controls.
struct AccentButtonStyle: ButtonStyle {
    @Environment(\.accent) private var accent

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(accent.ink)
            .padding(.horizontal, 18)
            .frame(minHeight: 38)
            .background(accent.opacity(configuration.isPressed ? 0.8 : 1), in: Theme.rounded(Theme.Radius.medium))
            .shadow(color: .black.opacity(0.25), radius: 4, y: 1)
            .contentShape(Rectangle())
    }
}
