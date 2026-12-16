import SwiftUI

/// Taps on a Force Touch trackpad, so handling things on a board has some weight. The trackpad
/// plays them only while a finger rests on it, which is exactly when dragging, pinching or
/// moving the pointer. A mouse plays nothing.
@MainActor
enum Haptics {
    static let preferenceKey = "trackpadFeedback"

    static var isOn: Bool { UserDefaults.standard.object(forKey: preferenceKey) as? Bool ?? true }

    /// Picked up, or put down: a double click, like a latch.
    static func grab() { double() }
    static func drop() { double() }
    /// Caught by an alignment guide, or settled onto an angle.
    static func align() { play(.alignment) }
    /// The pointer came onto something that can be clicked.
    static func hover() { play(.generic) }

    /// How far the zoom goes between two ticks: a ratchet that clicks all along a pinch.
    private static let zoomNotch: CGFloat = log(1.07)

    /// Ticks each notch a zoom from `old` to `new` goes through, and at either end of the range.
    static func zoomed(from old: CGFloat, to new: CGFloat, range: ClosedRange<CGFloat>) {
        guard old > 0, new > 0, abs(new - old) > 0.0001 else { return }
        let notch = { (s: CGFloat) in Int((log(s) / zoomNotch).rounded(.down)) }
        let atEnd = (new <= range.lowerBound + 0.0001 && old > range.lowerBound + 0.0001)
            || (new >= range.upperBound - 0.0001 && old < range.upperBound - 0.0001)
        if atEnd { play(.levelChange) } else if notch(new) != notch(old) { play(.levelChange) }
    }

    private static var lastPlayed = Date.distantPast

    private static func double() {
        play(.generic)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(75))
            play(.generic)
        }
    }

    private static func play(_ pattern: NSHapticFeedbackManager.FeedbackPattern) {
        guard isOn else { return }
        // Two taps closer than this blur into a buzz.
        let now = Date()
        guard now.timeIntervalSince(lastPlayed) > 0.035 else { return }
        lastPlayed = now
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }
}

/// Shows that something can be clicked: it lights up under the pointer, with a tap on the trackpad.
struct HoverHighlight: ViewModifier {
    var radius: CGFloat = 6
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .foregroundStyle(hovering ? Color.primary : Color.secondary)
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(Color.primary.opacity(hovering ? 0.10 : 0))
                .padding(-3))
            .onHover { inside in
                if inside && !hovering { Haptics.hover() }
                withAnimation(.easeOut(duration: 0.12)) { hovering = inside }
            }
    }
}

/// The buttons of floating glass bars: plain, but they light up under the pointer and dip when pressed.
struct GlassButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .modifier(HoverHighlight())
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

extension View {
    func hoverHighlight(radius: CGFloat = 6) -> some View { modifier(HoverHighlight(radius: radius)) }
}
