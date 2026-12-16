import SwiftUI
import AppKit
import WebKit

enum WorkspaceKey {
    case delete, escape, copy, cut, selectAll, duplicate, space, group, ungroup
    /// fit: everything (⌘1 or ⇧1); fitSelection: the selection fills the view (⇧2).
    case zoomIn, zoomOut, actualSize, fit, fitSelection
    case front, back
    /// + and - without Command: one layer up or down; `held` while the key is held down.
    case layerUp(held: Bool), layerDown(held: Bool)
    /// Tab and Return, used by mind maps to add branches.
    case tab, enter
    /// ⌘V; `plain` with ⇧⌘V or ⌥⇧⌘V, which leave the look of copied text behind.
    case paste(plain: Bool)
    case arrow(dx: CGFloat, dy: CGFloat)
}

/// Delivers keyboard, scroll and pinch events to a workspace without taking
/// them away from text fields or the sidebar.
struct WorkspaceEvents: NSViewRepresentable {
    var onKey: (WorkspaceKey) -> Bool = { _ in false }
    /// delta, location, command key held
    var onScroll: ((CGSize, CGPoint, Bool) -> Void)?
    /// magnification delta, location
    var onMagnify: ((CGFloat, CGPoint) -> Void)?
    /// Where a right-click landed, just before its menu opens.
    var onRightClick: ((CGPoint) -> Void)?
    /// A key pressed while writing in a text field of the workspace; true when it was used.
    var onTextKey: ((NSEvent, NSTextView) -> Bool)?

    func makeNSView(context: Context) -> MonitorView { MonitorView() }
    func updateNSView(_ view: MonitorView, context: Context) { view.handlers = self }
    static func dismantleNSView(_ view: MonitorView, coordinator: ()) { view.stop() }

    final class MonitorView: NSView {
        var handlers: WorkspaceEvents?
        private var monitor: Any?
        private var observer: Any?

        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .scrollWheel, .magnify, .leftMouseDown, .rightMouseDown]) { [weak self] event in
                guard let self, self.handle(event) else { return event }
                return nil
            }
            // A website hands over Backspace and Delete when you are not typing into it.
            observer = NotificationCenter.default.addObserver(forName: SiteBrowser.deleteKey, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let window = self.window, window.isKeyWindow, window.attachedSheet == nil else { return }
                    _ = self.handlers?.onKey(.delete)
                }
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
        }

        private func handle(_ event: NSEvent) -> Bool {
            guard let window, event.window === window, window.attachedSheet == nil, let handlers else { return false }
            if event.type == .leftMouseDown {
                // A Control-click opens the menu too.
                if event.modifierFlags.contains(.control) { rightClick(event) }
                releaseKeyboard(event, in: window)
                return false
            }
            if event.type == .rightMouseDown {
                rightClick(event)
                return false
            }
            if event.type == .keyDown {
                let responder = window.firstResponder
                if let view = responder as? NSTextView, let onTextKey = handlers.onTextKey, onTextKey(event, view) { return true }
                if responder is NSText || responder is NSTableView || SiteBrowser.hasFocus(responder) { return false }
                guard let key = Self.key(for: event) else { return false }
                return handlers.onKey(key)
            }
            let point = convert(event.locationInWindow, from: nil)
            guard bounds.contains(point) else { return false }
            if event.type == .magnify, let onMagnify = handlers.onMagnify {
                onMagnify(event.magnification, point)
                return true
            }
            if event.type == .scrollWheel, let onScroll = handlers.onScroll {
                let step: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 12
                onScroll(CGSize(width: event.scrollingDeltaX * step, height: event.scrollingDeltaY * step),
                         point, event.modifierFlags.contains(.command))
                return true
            }
            return false
        }

        private func rightClick(_ event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil)
            if bounds.contains(point) { handlers?.onRightClick?(point) }
        }

        /// A press on the board takes the keyboard back from a website or the address bar,
        /// so Backspace and the arrow keys act on the board, not on whatever was last typed in.
        private func releaseKeyboard(_ event: NSEvent, in window: NSWindow) {
            guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
            let responder = window.firstResponder
            guard responder is NSText || SiteBrowser.hasFocus(responder) else { return }
            var view = window.contentView?.hitTest(event.locationInWindow)
            while let current = view {
                if current is NSText || current is NSTextField || current is WKWebView { return }
                view = current.superview
            }
            window.makeFirstResponder(nil)
        }

        private static func key(for event: NSEvent) -> WorkspaceKey? {
            let command = event.modifierFlags.contains(.command)
            let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
            switch event.keyCode {
            case 51, 117: return .delete
            case 53: return .escape
            case 49: return .space
            case 48 where !command: return event.modifierFlags.contains(.shift) ? nil : .tab
            case 36, 76: return command ? nil : .enter
            // ⇧1 and ⇧2 by key position, so they work whatever the keyboard layout.
            case 18 where !command && event.modifierFlags.contains(.shift): return .fit
            case 19 where !command && event.modifierFlags.contains(.shift): return .fitSelection
            case 123: return .arrow(dx: -step, dy: 0)
            case 124: return .arrow(dx: step, dy: 0)
            case 125: return .arrow(dx: 0, dy: step)
            case 126: return .arrow(dx: 0, dy: -step)
            default: break
            }
            let character = event.charactersIgnoringModifiers?.lowercased()
            if command {
                switch character {
                case "c": return event.modifierFlags.contains(.shift) ? nil : .copy
                case "x": return event.modifierFlags.contains(.shift) ? nil : .cut
                case "v": return .paste(plain: event.modifierFlags.contains(.shift))
                case "a": return .selectAll
                case "d": return .duplicate
                case "g": return event.modifierFlags.contains(.shift) ? .ungroup : .group
                case "=", "+": return .zoomIn
                case "-": return .zoomOut
                case "0": return .actualSize
                case "1": return .fit
                default: return nil
                }
            }
            switch character {
            case "]": return .front
            case "[": return .back
            case "+", "=": return .layerUp(held: event.isARepeat)
            case "-", "_": return .layerDown(held: event.isARepeat)
            default: return nil
            }
        }
    }
}

/// Makes the enclosing scroll view use overlay scrollers, which only appear
/// while scrolling, even when the system is set to always show them.
struct OverlayScrollers: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Probe() }
    func updateNSView(_ view: NSView, context: Context) { (view as? Probe)?.apply() }

    private final class Probe: NSView {
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); apply() }
        func apply() {
            DispatchQueue.main.async { [weak self] in
                guard let scrollView = self?.enclosingScrollView else { return }
                scrollView.scrollerStyle = .overlay
                scrollView.autohidesScrollers = true
            }
        }
    }
}

/// Ends any text editing in the key window.
@MainActor func endTextEditing() {
    NSApp.keyWindow?.makeFirstResponder(nil)
}
