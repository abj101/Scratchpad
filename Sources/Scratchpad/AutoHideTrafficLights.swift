import SwiftUI
import CanvasKit

/// Window chrome state shared by the window hook, the ring and the title band.
final class WindowChromeState: ObservableObject {
    struct Toast: Equatable {
        let id = UUID()
        let text: String
        let symbol: String
    }

    @Published var showsBorder = false
    /// The note title in the band is being edited.
    @Published var isEditingTitle = false
    /// The window is entering, in or leaving full screen: no ring, no margins.
    @Published var isFullScreen = false
    /// The title bar's height, which the canvas sits below.
    @Published var bandHeight = WindowEdgeBorder.topBand
    /// When the band or the summon shortcut went down, while it is held toward the lock.
    @Published var holdStart: Date?
    /// When a hold was let go early, and the glow it had reached, which then eases away.
    @Published var holdRelease: Date?
    var releaseLevel = 0.0
    /// When the lock (or unlock) landed; drives the ring's closing bloom.
    @Published var lockFlash: Date?
    var isGlowing: Bool { holdStart != nil || holdRelease != nil || lockFlash != nil }
    /// The card centered on the note, shown for a moment.
    @Published var toast: Toast?
    /// Renames the open note; set by `ContentView`.
    var rename: ((String) -> Void)?
    var toggleSettings: (() -> Void)?
    /// Creates a note in the current folder and opens it; set by `ContentView`.
    var newNote: (() -> Void)?
    /// The note library panel content; set by `ContentView`.
    var libraryView: (() -> AnyView)?

    func show(_ toast: Toast) {
        self.toast = toast
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            if self?.toast == toast { self?.toast = nil }
        }
    }
}

/// Sets up the note window (transparent, the ring drawn inside its frame), drives the ring from the
/// pointer, and turns a long press on the glass band into the lock to front.
/// Background of the window's content; it has no visible content of its own.
struct AutoHideTrafficLights: NSViewRepresentable {
    let state: WindowChromeState

    func makeNSView(context: Context) -> NSView { HostView(state: state) }
    func updateNSView(_ nsView: NSView, context: Context) { (nsView as? HostView)?.refresh() }

    private final class HostView: NSView {
        private let state: WindowChromeState
        private let band: TitleBand
        private var observers: [NSObjectProtocol] = []
        private var monitors: [Any] = []
        private static let edgeSlop: CGFloat = 12
        private static let showDwell: TimeInterval = 0.15
        private var showDelay: DispatchWorkItem?
        /// Watches a press on the band for a release or a drag, either of which cancels the hold.
        private var bandHoldWatch: Timer?

        init(state: WindowChromeState) {
            self.state = state
            band = TitleBand(state: state)
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            monitors.forEach(NSEvent.removeMonitor)
            monitors = []
            guard let window else { return }
            // The ring is drawn inside the frame; the corners and everything outside the glass stay see-through.
            window.isOpaque = false
            window.backgroundColor = .clear
            window.titlebarAppearsTransparent = true
            window.acceptsMouseMovedEvents = true
            band.attach(to: window)
            if Summon.window !== window {
                Summon.window = window
                Summon.onLockChange = { [weak self] locked in self?.lockChanged(locked) }
                Summon.onHold = { [weak self] phase in self?.holdChanged(phase) }
                DispatchQueue.main.async { Summon.show(window) }
            }
            monitors.append(NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] event in
                self?.updateBorderState()
                return event
            } as Any)
            // The local monitor never sees the pointer outside the window, where the ring is left from.
            monitors.append(NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
                self?.updateBorderState()
            } as Any)
            monitors.append(NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                self?.bandPressed(event)
                return event
            } as Any)
            refresh()
            // The title bar is laid out just after the window appears.
            for delay in [0.1, 0.4, 1.0] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.refresh() }
            }
            // AppKit restyles the lights as the window activates or resizes; re-apply right away and once it settles.
            for name in [NSWindow.didResizeNotification, NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
                         NSWindow.didBecomeMainNotification, NSWindow.didResignMainNotification,
                         NSWindow.didEndLiveResizeNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    self?.refresh()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self?.refresh() }
                })
            }
            // Settings or Notes opening, closing or taking key: they keep the ring on.
            for name in [NSWindow.didBecomeKeyNotification, NSWindow.willCloseNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { self?.updateBorderState() }
                })
            }
            for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                    MainActor.assumeIsolated { Summon.levelCompanions() }
                })
            }
            for (name, full) in [(NSWindow.willEnterFullScreenNotification, true), (NSWindow.didExitFullScreenNotification, false)] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    self?.state.isFullScreen = full
                    self?.refresh()
                })
            }
        }

        deinit {
            observers.forEach(NotificationCenter.default.removeObserver)
            monitors.forEach(NSEvent.removeMonitor)
        }

        func refresh() {
            guard let window else { return }
            Summon.applyBehavior(window)
            CloseToHide.install(on: window)
            if !state.isFullScreen {
                let band = window.frame.height - window.contentLayoutRect.height
                if band > 0, band != state.bandHeight { state.bandHeight = band }
            }
            self.band.refresh()
            updateBorderState()
        }

        // MARK: Ring

        /// The ring shows while the pointer is near the canvas edge or over the band, while resizing, renaming,
        /// or while Settings or Notes is open; always, if the user turned that on.
        private func borderWanted() -> Bool {
            guard let window, !state.isFullScreen, !window.styleMask.contains(.fullScreen) else { return false }
            if UserDefaults.standard.object(forKey: "alwaysShowBorder") as? Bool ?? true || state.isEditingTitle { return true }
            if NSApp.windows.contains(where: { $0.isVisible && Summon.isCompanion($0) }) { return true }
            guard window.isKeyWindow, !CursorLock.isAnyLocked else { return false }
            if window.inLiveResize { return true }
            let p = window.mouseLocationOutsideOfEventStream
            let bounds = NSRect(origin: .zero, size: window.frame.size)
            let m = WindowEdgeBorder.margin, slop = Self.edgeSlop
            let canvas = NSRect(x: m, y: m, width: bounds.width - 2 * m, height: bounds.height - m - state.bandHeight)
            return bounds.insetBy(dx: -slop, dy: -slop).contains(p) && !canvas.insetBy(dx: slop, dy: slop).contains(p)
        }

        private func updateBorderState() {
            guard window != nil else { return }
            guard borderWanted() else {
                showDelay?.cancel()
                showDelay = nil
                if state.showsBorder { state.showsBorder = false }
                return
            }
            // Passing through an edge on the way elsewhere shouldn't flash the ring; show once the pointer lingers.
            guard !state.showsBorder, showDelay == nil else { return }
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.showDelay = nil
                if self.borderWanted() { self.state.showsBorder = true }
            }
            showDelay = work
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.showDwell, execute: work)
        }

        // MARK: Lock to front

        /// A press held still on the glass band locks the note in front, or unlocks it. The press still
        /// reaches the title bar, so moving it drags the window as usual (and cancels the hold).
        private func bandPressed(_ event: NSEvent) {
            guard let window, event.window === window, event.clickCount == 1, !state.isFullScreen,
                  event.locationInWindow.y >= window.frame.height - state.bandHeight,
                  !(window.contentView?.superview?.hitTest(event.locationInWindow) is NSButton) else { return }
            let startMouse = NSEvent.mouseLocation, startOrigin = window.frame.origin
            Summon.beginHold()
            // The title bar's drag runs its own event loop, so watch the mouse rather than its events.
            bandHoldWatch?.invalidate()
            let watch = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self, weak window] timer in
                MainActor.assumeIsolated {
                    let mouse = NSEvent.mouseLocation
                    let released = NSEvent.pressedMouseButtons & 1 == 0
                    let moved = hypot(mouse.x - startMouse.x, mouse.y - startMouse.y) > 3 || window?.frame.origin != startOrigin
                    guard released || moved || !Summon.isHolding else { return }
                    timer.invalidate()
                    self?.bandHoldWatch = nil
                    Summon.cancelHold()
                }
            }
            RunLoop.main.add(watch, forMode: .common)
            bandHoldWatch = watch
        }

        private func holdChanged(_ phase: Summon.HoldPhase) {
            switch phase {
            case .began:
                state.holdRelease = nil
                state.holdStart = Date()
            case .completed:
                state.holdStart = nil
            case .cancelled:
                guard let start = state.holdStart else { return }
                state.releaseLevel = WindowEdgeBorder.holdGlow(held: Date().timeIntervalSince(start))
                state.holdStart = nil
                let release = Date()
                state.holdRelease = release
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                    if self?.state.holdRelease == release { self?.state.holdRelease = nil }
                }
            }
        }

        private func lockChanged(_ locked: Bool) {
            state.lockFlash = Date()
            let flash = state.lockFlash
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                if self?.state.lockFlash == flash { self?.state.lockFlash = nil }
            }
            state.show(.init(text: locked ? "Locked to Front" : "Unlocked", symbol: locked ? "pin.fill" : "pin.slash"))
            NSAccessibility.post(element: window as Any, notification: .announcementRequested,
                                 userInfo: [.announcement: locked ? "Locked to front" : "Unlocked", .priority: NSAccessibilityPriorityLevel.high.rawValue])
        }
    }
}
