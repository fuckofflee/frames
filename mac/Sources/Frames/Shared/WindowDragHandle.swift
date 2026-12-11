import SwiftUI

/// Dragging here moves the window. The title bar is hidden, so a few strips stand in for it.
struct WindowDragHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Handle() }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class Handle: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
    }
}

/// Put behind a control that sits in a window-dragging strip, such as a slider: the strip's
/// handle would otherwise answer the click and move the window instead of the control.
struct WindowDragBlocker: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Blocker() }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class Blocker: NSView {
        override var mouseDownCanMoveWindow: Bool { false }
    }
}
