import AppKit

/// A borderless, non-activating child positioned by the writing area setting.
/// Neither movable nor resizable.
final class WritingPanelWindow: NSPanel {
    /// Transparent margin around the panel and pill for their shadows.
    static let padding: CGFloat = 12
    static let minimumNoteHeight: CGFloat = 600
    private var placement = WritingPanelPlacement.attached
    private var noteObservers: [NSObjectProtocol] = []
    /// Set while fading out; a show during the fade cancels the pending removal.
    private var isFadingOut = false
    private var fadeTarget: CGFloat = 1

    private func fade(to alpha: CGFloat, then done: (() -> Void)? = nil) {
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        fadeTarget = alpha
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = reduce ? 0 : 0.18
            animator().alphaValue = alpha
        } completionHandler: { [weak self] in
            // An interrupted or dropped animation must not leave the panel stuck transparent.
            if let self, self.fadeTarget == alpha { self.alphaValue = alpha }
            done?()
        }
    }

    /// Holds the panel and pill, and routes clicks.
    let content = WritingPanelContentView()

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        // The panel and pill draw their own shadows; the window's would trace their alpha as a jagged outline.
        hasShadow = false
        level = .floating
        isReleasedWhenClosed = false
        isMovable = false
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
        acceptsMouseMovedEvents = true
        collectionBehavior.insert(.fullScreenAuxiliary)
        contentView = content
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Recalculates the selected position whenever the note or panel changes size.
    func show(beside note: NSWindow, size: NSSize, placement: WritingPanelPlacement = .attached) {
        // Adding a child window can order it in before its previous zero opacity is restored.
        let shouldReveal = isFadingOut || !isVisible
        self.placement = placement
        let screen = (note.screen ?? NSScreen.main)?.visibleFrame ?? note.frame
        let anchor = Self.defaultTopLeft(size: size, placement: placement, in: screen,
                                         noteFrame: note.convertToScreen(note.contentLayoutRect))
        var target = NSRect(x: anchor.x, y: anchor.y - size.height, width: size.width, height: size.height)
        target.origin.x = min(max(target.minX, screen.minX), max(screen.minX, screen.maxX - target.width))
        target.origin.y = min(max(target.minY, screen.minY), max(screen.minY, screen.maxY - target.height))
        if target != frame { setFrame(target, display: true) }
        if parent !== note {
            stopObservingNote()
            parent?.removeChildWindow(self)
            note.addChildWindow(self, ordered: .above)
        }
        // A show can cancel a hide before the old parent is removed; restore its observers too.
        if noteObservers.isEmpty {
            noteObservers = [NSWindow.didMoveNotification, NSWindow.didResizeNotification,
                             NSWindow.didChangeScreenNotification].map { name in
                NotificationCenter.default.addObserver(forName: name, object: note, queue: .main) { [weak self, weak note] _ in
                    // AppKit moves child windows after posting the parent's move notification.
                    DispatchQueue.main.async { [weak self, weak note] in
                        guard let self, let note, self.parent === note else { return }
                        self.show(beside: note, size: self.frame.size, placement: self.placement)
                    }
                }
            }
        }
        if shouldReveal {
            if !isVisible { alphaValue = 0; orderFront(nil) }
            isFadingOut = false
            fade(to: 1)
        }
    }

    /// Screen-bottom alignment, or centered inside/below the note for Attached.
    static func defaultTopLeft(size: NSSize, placement: WritingPanelPlacement, in screen: NSRect,
                               noteFrame: NSRect? = nil) -> NSPoint {
        let inset = WritingLayout.panelMargin - padding
        let area: NSRect
        if placement == .attached, let noteFrame {
            if noteFrame.height >= minimumNoteHeight,
               noteFrame.height >= size.height + WritingLayout.panelBottomInset + inset {
                area = noteFrame
            } else {
                return NSPoint(x: noteFrame.midX - size.width / 2,
                               y: noteFrame.minY - WritingLayout.panelMargin + padding)
            }
        } else {
            area = screen
        }
        let x: CGFloat = switch placement {
        case .left: area.minX + inset
        case .middle, .attached: area.midX - size.width / 2
        case .right: area.maxX - inset - size.width
        }
        return NSPoint(x: x, y: area.minY + WritingLayout.panelBottomInset - padding + size.height)
    }

    private func stopObservingNote() {
        noteObservers.forEach { NotificationCenter.default.removeObserver($0) }
        noteObservers.removeAll()
    }

    deinit { stopObservingNote() }

    func hide() {
        stopObservingNote()
        guard (isVisible || parent != nil), !isFadingOut else { return }
        isFadingOut = true
        fade(to: 0) { [weak self] in
            guard let self, self.isFadingOut else { return }
            self.isFadingOut = false
            self.parent?.removeChildWindow(self)
            self.orderOut(nil)
        }
    }
}

/// A press on the panel is the pen, forwarded to the note's canvas; its margin is inert.
/// Bottom-anchored, so the panel keeps its place as the pill comes and goes.
final class WritingPanelContentView: NSView {
    /// The note's canvas, which receives the panel's pen input.
    weak var canvasView: CanvasView?
    weak var panel: WritingPanelView?
    private(set) var modeHintView: NSView?
    var modeHintSpace: CGFloat { modeHintView.map { $0.fittingSize.height + 6 } ?? 0 }
    /// A press that began on the panel: its drag and release go to the canvas too.
    private var isForwardingPress = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func setModeHintView(_ view: NSView?) {
        guard modeHintView !== view else { panel?.layoutInSuperview(); return }
        modeHintView?.removeFromSuperview()
        modeHintView = view
        if let view { addSubview(view) }
        panel?.layoutInSuperview()
    }

    func layoutModeHint() {
        guard let modeHintView else { return }
        let size = modeHintView.fittingSize
        modeHintView.frame = CGRect(x: (bounds.width - size.width) / 2,
                                    y: WritingPanelWindow.padding + max(0, (modeHintSpace - size.height) / 2),
                                    width: size.width, height: size.height)
    }

    override func mouseDown(with event: NSEvent) {
        if let panel, let canvasView, panel.frame.contains(convert(event.locationInWindow, from: nil)),
           let note = noteEvent(event) {
            isForwardingPress = true
            canvasView.mouseDown(with: note)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard isForwardingPress, let note = noteEvent(event) else { return }
        canvasView?.mouseDragged(with: note)
    }

    override func mouseUp(with event: NSEvent) {
        guard isForwardingPress else { return }
        isForwardingPress = false
        if let note = noteEvent(event) { canvasView?.mouseUp(with: note) }
    }

    /// `event` re-addressed to the note's window, where the canvas reads its location.
    private func noteEvent(_ event: NSEvent) -> NSEvent? {
        guard let own = window, let note = canvasView?.window else { return nil }
        let location = note.convertPoint(fromScreen: own.convertPoint(toScreen: event.locationInWindow))
        return NSEvent.mouseEvent(with: event.type, location: location, modifierFlags: event.modifierFlags,
                                  timestamp: event.timestamp, windowNumber: note.windowNumber, context: nil,
                                  eventNumber: event.eventNumber, clickCount: event.clickCount, pressure: event.pressure)
    }
}
