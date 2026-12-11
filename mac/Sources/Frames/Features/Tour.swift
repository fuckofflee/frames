import SwiftUI
import AppKit

/// The parts of the window that the tour points at. Each is marked with `.tourTarget(_:)`.
enum TourTarget: Hashable {
    case window, projects, sections, notes, search, float, presets, areaBar, area, research, settings
}

struct TourStep {
    let target: TourTarget?
    let symbol: String
    let title: LocalizedStringKey
    let text: LocalizedStringKey
}

/// A first-launch walkthrough: the window dims, one control at a time is lit, and a card says
/// what it does. Shown once by itself; Help ▸ Show Tour and Settings bring it back.
@MainActor @Observable
final class Tour {
    static let shared = Tour()
    static let seenKey = "tourSeen"

    static let steps: [TourStep] = [
        TourStep(target: nil, symbol: "sparkles", title: "Welcome to Frames",
                 text: "Frames keeps a project’s references, boards and notes in one window. This short tour shows what each part does. Use ← and → or Return to move, Esc to leave."),
        TourStep(target: .projects, symbol: "folder", title: "Projects",
                 text: "Every project is listed here: click one to open it. Right-click a project to rename it, give it a colour, save it as a template, back it up or send it with AirDrop. New Project starts blank or from a template (⌘N)."),
        TourStep(target: .sections, symbol: "square.grid.2x2", title: "Sections",
                 text: "A project is made of sections: Moodboard, Storyboard, Colour Palette, Typography and Mind Map. Add one here (⌘T). Drag sections to reorder them, double-click one to rename it."),
        TourStep(target: .notes, symbol: "note.text", title: "Notes",
                 text: "Each project has its own notes. Click to open them next to your boards (⇧⌘N). ⌥⌘N writes a new note."),
        TourStep(target: .search, symbol: "magnifyingglass", title: "Search",
                 text: "Find tags, descriptions, text and sources in all your projects at once (⌘F)."),
        TourStep(target: .float, symbol: "pin", title: "Keep on top",
                 text: "The pin keeps Frames above other apps (⌥⌘P). The slider makes the window see-through, to compare or trace while you work in another app."),
        TourStep(target: .presets, symbol: "rectangle.3.group", title: "Layout presets",
                 text: "Each tab is a saved layout of areas. Switch with ⌘1, ⌘2… The + makes a new preset from the current layout. Double-click a tab to rename it, drag it to reorder."),
        TourStep(target: .areaBar, symbol: "rectangle.split.2x1", title: "Areas",
                 text: "The window is split into areas. The menu at the top left of an area picks what it shows: any board, the notes or Research. Point at an area to split it, enlarge it or close it. Drag the gap between two areas to resize them."),
        TourStep(target: .area, symbol: "photo.on.rectangle", title: "Boards",
                 text: "Drop or paste images, videos, GIFs and links onto a board. Each kind of board has its own tools along its top, such as export. ⌘↩ presents the storyboard, ⌘E exports the section."),
        TourStep(target: .research, symbol: "globe", title: "Research",
                 text: "Research is a browser inside Frames, with Are.na, Pinterest, YouTube and your own favourite sites. Drag what you find straight onto a board. Show or hide it with ⇧⌘A, or pick it in an area’s menu."),
        TourStep(target: .settings, symbol: "gearshape", title: "Settings",
                 text: "Theme, accent colour, background picture, language, updates and storage. An orange dot here means a new version is ready."),
        TourStep(target: nil, symbol: "checkmark.circle", title: "You’re all set",
                 text: "See this tour again any time from Help ▸ Show Tour, or from Settings."),
    ]

    /// The step showing, or nil when the tour is closed.
    private(set) var index: Int?
    @ObservationIgnored fileprivate var probes: [TourTarget: Weak] = [:]
    @ObservationIgnored private var panel: TourPanel?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var keys: Any?
    @ObservationIgnored private weak var host: NSWindow?

    fileprivate final class Weak { weak var view: NSView?; init(_ view: NSView) { self.view = view } }

    var isShowing: Bool { index != nil }
    var step: TourStep? { index.map { Self.steps[$0] } }

    /// Shows the tour once, the first time Frames opens.
    func startIfFirstLaunch() {
        guard !UserDefaults.standard.bool(forKey: Self.seenKey) else { return }
        start()
    }

    func start() {
        guard let window = probes[.window]?.view?.window ?? NSApp.mainWindow ?? NSApp.keyWindow else { return }
        window.makeKeyAndOrderFront(nil)
        if panel == nil { open(over: window) }
        withAnimation(.snappy(duration: 0.25)) { index = 0 }
    }

    func next() {
        guard let index else { return }
        if index + 1 < Self.steps.count { withAnimation(.snappy(duration: 0.25)) { self.index = index + 1 } } else { finish() }
    }

    func back() {
        guard let index, index > 0 else { return }
        withAnimation(.snappy(duration: 0.25)) { self.index = index - 1 }
    }

    func finish() {
        UserDefaults.standard.set(true, forKey: Self.seenKey)
        index = nil
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        if let keys { NSEvent.removeMonitor(keys) }
        keys = nil
        if let panel {
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
        }
        panel = nil
    }

    // MARK: Window

    private func open(over window: NSWindow) {
        let panel = TourPanel(contentRect: window.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        panel.appearance = window.effectiveAppearance
        let overlay = NSHostingView(rootView: TourOverlay().modifier(Themed()))
        overlay.frame = NSRect(origin: .zero, size: window.frame.size)
        overlay.autoresizingMask = [.width, .height]
        panel.contentView = overlay
        window.addChildWindow(panel, ordered: .above)
        panel.setFrame(window.frame, display: true)
        self.panel = panel

        self.host = window
        for name in [NSWindow.didResizeNotification, NSWindow.didMoveNotification,
                     NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { _ in
                MainActor.assumeIsolated { Tour.shared.followWindow() }
            })
        }
        observers.append(NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { _ in
            MainActor.assumeIsolated { Tour.shared.finish() }
        })
        // Keys work without taking focus from the main window.
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let code = event.keyCode
            let handled = MainActor.assumeIsolated { Tour.shared.handleKey(code) }
            return handled ? nil : event
        }
    }

    /// Keeps the overlay over the window as it moves, resizes or goes full screen.
    private func followWindow() {
        guard let host, let panel else { return }
        panel.setFrame(host.frame, display: true)
    }

    /// Esc leaves; →, Return, Enter and Space go on; ← goes back.
    private func handleKey(_ code: UInt16) -> Bool {
        guard isShowing else { return false }
        switch code {
        case 53: finish()
        case 124, 36, 76, 49: next()
        case 123: back()
        default: return false
        }
        return true
    }

    // MARK: Targets

    fileprivate func register(_ target: TourTarget, _ view: NSView) { probes[target] = Weak(view) }

    fileprivate func unregister(_ target: TourTarget, _ view: NSView) {
        if probes[target]?.view === view { probes[target] = nil }
    }

    /// Where a target is, in the tour panel's coordinates (origin at the top left).
    func frame(of target: TourTarget) -> CGRect? {
        guard let panel, let probe = probes[target]?.view as? TourProbe.Probe, let window = probe.window,
              !probe.isHiddenOrHasHiddenAncestor else { return nil }
        // The probe's own NSView is not always sized like the SwiftUI view it marks, so the frame
        // comes from SwiftUI: global frames are measured from the top left of the window's content.
        let global = probe.globalFrame
        guard global.width > 2, global.height > 2 else { return nil }
        let height = window.contentView?.bounds.height ?? window.frame.height
        let inWindow = CGRect(x: global.minX, y: height - global.maxY, width: global.width, height: global.height)
        let screen = window.convertToScreen(inWindow)
        let p = panel.frame
        let rect = CGRect(x: screen.minX - p.minX, y: p.maxY - screen.maxY, width: screen.width, height: screen.height)
        return rect.intersection(CGRect(origin: .zero, size: p.size)).isNull ? nil : rect
    }
}

private final class TourPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

// MARK: Marking targets

extension View {
    /// Marks this view as a place the tour can point at.
    func tourTarget(_ target: TourTarget, when active: Bool = true) -> some View {
        background {
            if active {
                GeometryReader { geo in TourProbe(target: target, frame: geo.frame(in: .global)) }
            }
        }
    }
}

private struct TourProbe: NSViewRepresentable {
    let target: TourTarget
    let frame: CGRect

    func makeNSView(context: Context) -> Probe { Probe(target: target) }
    func updateNSView(_ view: Probe, context: Context) { view.globalFrame = frame }

    final class Probe: NSView {
        let target: TourTarget
        var globalFrame = CGRect.zero
        init(target: TourTarget) { self.target = target; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError() }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            MainActor.assumeIsolated {
                if window != nil { Tour.shared.register(target, self) } else { Tour.shared.unregister(target, self) }
            }
        }
    }
}

// MARK: Overlay

private struct TourOverlay: View {
    private let tour = Tour.shared
    @Environment(\.accent) private var accent
    private let cardWidth: CGFloat = 330

    var body: some View {
        // Follows the targets as the window is resized or the sidebar scrolls.
        TimelineView(.periodic(from: .now, by: 0.2)) { _ in
            GeometryReader { geo in
                if let index = tour.index {
                    let step = Tour.steps[index]
                    // A little larger than the target, but kept inside the window so the ring shows all round.
                    let hole = step.target.flatMap { tour.frame(of: $0) }?.insetBy(dx: -6, dy: -6)
                        .intersection(CGRect(origin: .zero, size: geo.size).insetBy(dx: 2, dy: 2))
                    ZStack(alignment: .topLeading) {
                        Path { path in
                            path.addRect(CGRect(origin: .zero, size: geo.size))
                            if let hole { path.addRoundedRect(in: hole, cornerSize: CGSize(width: 10, height: 10)) }
                        }
                        .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))
                        if let hole {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(accent, lineWidth: 2)
                                .frame(width: hole.width, height: hole.height)
                                .offset(x: hole.minX, y: hole.minY)
                                .allowsHitTesting(false)
                        }
                        card(step, index: index)
                            .frame(width: cardWidth)
                            .position(position(near: hole, in: geo.size))
                            .id(index)
                            .transition(.opacity)
                    }
                }
            }
        }
        .ignoresSafeArea()
    }

    private func card(_ step: TourStep, index: Int) -> some View {
        let last = index == Tour.steps.count - 1
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: step.symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(accent.ink)
                    .frame(width: 28, height: 28)
                    .background(accent, in: Circle())
                Text(step.title).font(.system(size: 15, weight: .semibold))
                Spacer(minLength: 0)
                Text(verbatim: "\(index + 1)/\(Tour.steps.count)").font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
            }
            Text(step.text)
                .font(.system(size: 12.5))
                .foregroundStyle(.primary.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                if !last {
                    Button("Skip Tour") { tour.finish() }
                        .buttonStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if index > 0 {
                    Button("Back") { tour.back() }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 12)
                        .frame(height: 28)
                        .background(Color.primary.opacity(0.08), in: Theme.rounded(Theme.Radius.small))
                }
                Button(last ? "Done" : index == 0 ? "Start" : "Next") { tour.next() }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accent.ink)
                    .padding(.horizontal, 14)
                    .frame(height: 28)
                    .background(accent, in: Theme.rounded(Theme.Radius.small))
            }
            .padding(.top, 2)
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
        .shadow(color: .black.opacity(0.35), radius: 18, y: 6)
    }

    /// Next to the lit part where there is room: right, left, below, then above. Centred without one.
    private func position(near hole: CGRect?, in size: CGSize) -> CGPoint {
        let half = cardWidth / 2, gap: CGFloat = 18, cardHeight: CGFloat = 210, margin: CGFloat = 16
        let clampX = { (x: CGFloat) in min(max(x, half + margin), size.width - half - margin) }
        let clampY = { (y: CGFloat) in min(max(y, cardHeight / 2 + margin), size.height - cardHeight / 2 - margin) }
        guard let hole else { return CGPoint(x: size.width / 2, y: size.height / 2) }
        if hole.maxX + gap + cardWidth + margin <= size.width, hole.width < size.width * 0.5 {
            return CGPoint(x: hole.maxX + gap + half, y: clampY(hole.minY + cardHeight / 2))
        }
        if hole.minX - gap - cardWidth - margin >= 0, hole.width < size.width * 0.5 {
            return CGPoint(x: hole.minX - gap - half, y: clampY(hole.minY + cardHeight / 2))
        }
        if hole.maxY + gap + cardHeight + margin <= size.height {
            return CGPoint(x: clampX(hole.midX), y: hole.maxY + gap + cardHeight / 2)
        }
        if hole.minY - gap - cardHeight - margin >= 0 {
            return CGPoint(x: clampX(hole.midX), y: hole.minY - gap - cardHeight / 2)
        }
        // A large target, such as a whole area: the card sits inside it.
        return CGPoint(x: clampX(hole.midX), y: clampY(hole.midY))
    }
}
