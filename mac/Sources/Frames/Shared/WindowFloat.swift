import SwiftUI

/// Keeping the main window above other apps, see-through, so the board can sit over the app
/// being worked in.
enum WindowFloat {
    static let floatsKey = "floatsAboveApps"
    static let opacityKey = "floatingOpacity"
    static let minimumOpacity = 0.2
}

/// Applies the floating preference to the window this view is in.
struct WindowFloatApplier: NSViewRepresentable {
    let floats: Bool
    let opacity: Double

    func makeNSView(context: Context) -> NSView { Probe() }

    func updateNSView(_ view: NSView, context: Context) {
        let probe = view as! Probe
        probe.floats = floats
        probe.opacity = opacity
        probe.apply()
    }

    final class Probe: NSView {
        var floats = false
        var opacity = 1.0

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
        }

        func apply() {
            guard let window else { return }
            window.level = floats ? .floating : .normal
            // Still floats when another app has a full-screen window in front.
            if floats { window.collectionBehavior.insert(.fullScreenAuxiliary) }
            else { window.collectionBehavior.remove(.fullScreenAuxiliary) }
            // The opacity holds whether or not the window is pinned above other apps.
            window.alphaValue = max(WindowFloat.minimumOpacity, min(1, opacity))
        }
    }
}

/// The pin and the opacity slider. They are separate: moving the slider never pins the window.
struct WindowFloatControl: View {
    @AppStorage(WindowFloat.floatsKey) private var floats = false
    @AppStorage(WindowFloat.opacityKey) private var opacity = 1.0
    var sliderWidth: CGFloat = 56

    var body: some View {
        HStack(spacing: 4) {
            Button { withAnimation(.snappy) { floats.toggle() } } label: {
                Image(systemName: floats ? "pin.fill" : "pin")
                    .font(.system(size: 11, weight: .medium))
                    .rotationEffect(.degrees(45))
                    .frame(width: 26, height: 24)
                    .accentSelection(floats)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help(floats ? LocalizedStringKey("Stop keeping Frames above other apps (⌥⌘P)") : LocalizedStringKey("Keep Frames above other apps (⌥⌘P)"))
            Slider(value: $opacity, in: WindowFloat.minimumOpacity...1)
                .controlSize(.mini)
                .frame(minWidth: 28, maxWidth: sliderWidth)
                .help("Window opacity")
        }
        // Dragging the slider must not move the window, even inside a title-bar strip.
        .background(WindowDragBlocker())
    }
}
