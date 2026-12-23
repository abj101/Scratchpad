import SwiftUI
import AppKit
import Combine
import CanvasKit

/// The note window's chrome geometry. The window's frame is the ring's outer edge: the canvas sits
/// `margin` in from the sides and bottom and below the title bar, whose height is the band. Being one
/// window, the system tiles, resizes, drags and full-screens it like any other, ring included.
enum WindowEdgeBorder {
    /// Glass between the canvas and the window edge.
    static let margin: CGFloat = 6
    /// The band above the canvas until the real title bar height is measured.
    static let topBand: CGFloat = 28
    /// The system window corner radius, where macOS can't report it (before macOS 27).
    static var fallbackCornerRadius: CGFloat {
        if #available(macOS 26, *) { 16 } else { 10 }
    }
    /// How long the band (or the summon shortcut) is held to lock the note in front, or unlock it.
    static let lockHold: TimeInterval = 1.2
    /// A press shorter than this shows no glow, so an ordinary click or drag doesn't light the ring.
    static let pulseDelay: TimeInterval = 0.2
    /// The ring's glow at the moment the hold completes; the lock then blooms to full and fades.
    static let holdPeak = 0.8

    /// The ring's glow `held` seconds into a hold: a single eased swell (sine in-out), no beats.
    static func holdGlow(held: TimeInterval) -> Double {
        let p = min(1, max(0, (held - pulseDelay) / (lockHold - pulseDelay)))
        return holdPeak * (1 - cos(.pi * p)) / 2
    }

    /// The window's corner radius as the system draws it.
    static func systemCornerRadius(_ proxy: GeometryProxy) -> CGFloat {
        if #available(macOS 27, *), let radii = proxy.concentricCornerRadii { return radii.bottomLeading }
        return fallbackCornerRadius
    }
}

private struct WindowCornerRadiusKey: PreferenceKey {
    static let defaultValue = WindowEdgeBorder.fallbackCornerRadius
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

private struct CanvasCornerRadiusKey: EnvironmentKey {
    static let defaultValue = WindowEdgeBorder.fallbackCornerRadius - WindowEdgeBorder.margin
}

extension EnvironmentValues {
    /// The canvas's corner radius: concentric with the window's, one margin in.
    var canvasCornerRadius: CGFloat {
        get { self[CanvasCornerRadiusKey.self] }
        set { self[CanvasCornerRadiusKey.self] = newValue }
    }
}

/// The note window's content: the glass ring filling the window, the canvas inset inside it, and the
/// lock card centered on the canvas. Reads the system's corner radius so every corner is concentric with it.
struct NoteWindowChrome<Content: View>: View {
    @ObservedObject var state: WindowChromeState
    @ViewBuilder let content: () -> Content
    @State private var windowRadius = WindowEdgeBorder.fallbackCornerRadius

    var body: some View {
        let full = state.isFullScreen
        let m = full ? 0 : WindowEdgeBorder.margin
        ZStack {
            if !full {
                WindowRing(state: state, radius: windowRadius)
                RingResizeHandles()
            }
            content()
                .environment(\.canvasCornerRadius, full ? 0 : max(0, windowRadius - m))
                .padding(EdgeInsets(top: full ? 0 : state.bandHeight, leading: m, bottom: m, trailing: m))
            LockCard(state: state)
        }
        .ignoresSafeArea()
        .background(GeometryReader { proxy in
            Color.clear.preference(key: WindowCornerRadiusKey.self, value: WindowEdgeBorder.systemCornerRadius(proxy))
        })
        .onPreferenceChange(WindowCornerRadiusKey.self) { radius in
            MainActor.assumeIsolated { windowRadius = radius }
        }
    }
}

/// The glass ring: fills the window behind the canvas, faded in when the pointer nears an edge, and
/// lighting up while the band or the summon shortcut is held toward the lock.
private struct WindowRing: View {
    @ObservedObject var state: WindowChromeState
    let radius: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let tint = Color(white: 0.22).opacity(0.7)

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        TimelineView(.animation(paused: !state.isGlowing)) { context in
            let glow = glow(at: context.date)
            ZStack {
                // The glass itself brightens, as if lit from within, rather than being painted over.
                glass(shape)
                    .brightness(glow * 0.32)
                    .saturation(1 + glow * 0.4)
                // A soft bloom that only adds light to what is there (plus-lighter), with no hard edge.
                shape.strokeBorder(Color.white.opacity(glow * 0.35), lineWidth: 10)
                    .blur(radius: 9)
                    .blendMode(.plusLighter)
                    .clipShape(shape)
            }
        }
        .opacity(state.showsBorder || state.isGlowing ? 1 : 0)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: state.showsBorder)
        .allowsHitTesting(false)
    }

    @ViewBuilder private func glass(_ shape: RoundedRectangle) -> some View {
        if #available(macOS 26, *) {
            Color.clear.glassEffect(.regular, in: shape)
        } else {
            shape.fill(.ultraThinMaterial).overlay(shape.fill(Self.tint))
        }
    }

    /// Swells (eased) while held; when the lock lands it blooms to full and eases away; when the hold is
    /// let go early it eases down from wherever it had reached.
    private func glow(at now: Date) -> Double {
        if let start = state.holdStart { return WindowEdgeBorder.holdGlow(held: now.timeIntervalSince(start)) }
        if let flash = state.lockFlash {
            let t = now.timeIntervalSince(flash)
            let peak = WindowEdgeBorder.holdPeak
            if t < 0.18 { let x = t / 0.18; return peak + (1 - peak) * (1 - pow(1 - x, 3)) }   // ease out to full
            let x = min(1, (t - 0.18) / 0.9)
            return 1 - (x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2)                 // ease in-out to nothing
        }
        if let release = state.holdRelease {
            let x = min(1, now.timeIntervalSince(release) / 0.35)
            return state.releaseLevel * pow(1 - x, 3)                                           // ease out to nothing
        }
        return 0
    }
}

/// Resizing from the glass ring itself (the sides, the bottom and the bottom corners), not only the
/// window's outermost edge. The band on top is the title bar, which drags.
private struct RingResizeHandles: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { RingResizeView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

private final class RingResizeView: NSView {
    private enum Edge { case left, right, bottom, bottomLeft, bottomRight }
    private var active: Edge?
    private var startMouse = NSPoint.zero
    private var startFrame = NSRect.zero
    /// How far along the ring from a bottom corner the diagonal resize reaches.
    private static let corner: CGFloat = 22

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func edge(at p: NSPoint) -> Edge? {
        let m = WindowEdgeBorder.margin, c = Self.corner, w = bounds.width
        let left = p.x < m, right = p.x > w - m, bottom = p.y < m
        guard left || right || bottom else { return nil }
        if p.x < c && p.y < c { return .bottomLeft }
        if p.x > w - c && p.y < c { return .bottomRight }
        return left ? .left : right ? .right : .bottom
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let superview, edge(at: convert(point, from: superview)) != nil else { return nil }
        return self
    }

    private static func cursor(_ edge: Edge) -> NSCursor {
        if #available(macOS 15.0, *) {
            switch edge {
            case .left: return .frameResize(position: .left, directions: .all)
            case .right: return .frameResize(position: .right, directions: .all)
            case .bottom: return .frameResize(position: .bottom, directions: .all)
            case .bottomLeft: return .frameResize(position: .bottomLeft, directions: .all)
            case .bottomRight: return .frameResize(position: .bottomRight, directions: .all)
            }
        }
        return edge == .bottom ? .resizeUpDown : .resizeLeftRight
    }

    override func resetCursorRects() {
        let m = WindowEdgeBorder.margin, c = Self.corner, b = bounds
        addCursorRect(NSRect(x: 0, y: c, width: m, height: b.height - c), cursor: Self.cursor(.left))
        addCursorRect(NSRect(x: b.width - m, y: c, width: m, height: b.height - c), cursor: Self.cursor(.right))
        addCursorRect(NSRect(x: c, y: 0, width: b.width - 2 * c, height: m), cursor: Self.cursor(.bottom))
        // The corner squares, minus the canvas inside them.
        addCursorRect(NSRect(x: 0, y: 0, width: c, height: m), cursor: Self.cursor(.bottomLeft))
        addCursorRect(NSRect(x: 0, y: m, width: m, height: c - m), cursor: Self.cursor(.bottomLeft))
        addCursorRect(NSRect(x: b.width - c, y: 0, width: c, height: m), cursor: Self.cursor(.bottomRight))
        addCursorRect(NSRect(x: b.width - m, y: m, width: m, height: c - m), cursor: Self.cursor(.bottomRight))
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        active = edge(at: convert(event.locationInWindow, from: nil))
        startMouse = NSEvent.mouseLocation
        startFrame = window.frame
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window, let active else { return }
        let mouse = NSEvent.mouseLocation
        let dx = mouse.x - startMouse.x, dy = mouse.y - startMouse.y
        let min = window.frameRect(forContentRect: NSRect(origin: .zero, size: window.contentMinSize)).size
        var frame = startFrame
        if [.left, .bottomLeft].contains(active) {
            frame.size.width = max(min.width, startFrame.width - dx)
            frame.origin.x = startFrame.maxX - frame.width
        }
        if [.right, .bottomRight].contains(active) { frame.size.width = max(min.width, startFrame.width + dx) }
        if [.bottom, .bottomLeft, .bottomRight].contains(active) {
            frame.size.height = max(min.height, startFrame.height - dy)
            frame.origin.y = startFrame.maxY - frame.height
        }
        window.setFrame(frame, display: true)
    }

    override func mouseUp(with event: NSEvent) { active = nil }
}

/// "Locked to Front" / "Unlocked": a small glass card centered on the note, for a moment.
private struct LockCard: View {
    @ObservedObject var state: WindowChromeState

    var body: some View {
        ZStack {
            if let toast = state.toast {
                Label(toast.text, systemImage: toast.symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .modifier(GlassCard())
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
                    .id(toast.id)
                    .accessibilityAddTraits(.isStaticText)
            }
        }
        .animation(.spring(duration: 0.3, bounce: 0.2), value: state.toast)
        .allowsHitTesting(false)
    }
}

private struct GlassCard: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content.glassEffect(.regular, in: .rect(cornerRadius: 14))
        } else {
            content.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }
}

/// The note title. Transparent to the mouse until renaming, so the band under it still drags the window.
private final class TitleLabel: NSTextField {
    override func hitTest(_ point: NSPoint) -> NSView? { isEditable ? super.hitTest(point) : nil }
}

private final class ChromeActionButton: NSButton {
    var isActive = false { didSet { updateAppearance() } }
    private var isHovered = false { didSet { updateAppearance() } }
    private var tracking: NSTrackingArea?

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        tracking = area
        addTrackingArea(area)
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    func updateAppearance() {
        wantsLayer = true
        layer?.cornerRadius = 5
        layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(isActive ? 0.18 : isHovered ? 0.1 : 0).cgColor
        setAccessibilityValue(isActive ? "Open" : "Closed")
    }
}

/// The note's title and the New Note / Notes / Settings buttons, placed in the note window's own title bar
/// beside its real traffic lights. Everything else in the band is the native title bar: it drags the window
/// (to a screen edge to tile it), and double-clicking it does what System Settings says.
/// Double-click the title to rename the note, like Finder.
@MainActor final class TitleBand: NSObject, NSTextFieldDelegate {
    private weak var state: WindowChromeState?
    private weak var window: NSWindow?
    private let titleField = TitleLabel(labelWithString: "")
    private var actionButtons: [ChromeActionButton] = []
    private var libraryWindow: NSPanel?
    private var titleObservation: NSKeyValueObservation?
    private var observers: [NSObjectProtocol] = []
    private var monitor: Any?
    private var fade: AnyCancellable?
    /// The title when editing began; non-nil while editing.
    private var titleBeforeEdit: String?

    private var lights: [NSButton] {
        [.closeButton, .miniaturizeButton, .zoomButton].compactMap { window?.standardWindowButton($0) }
    }

    init(state: WindowChromeState) {
        self.state = state
        super.init()
        titleField.font = .titleBarFont(ofSize: 0)
        titleField.textColor = .labelColor
        titleField.alignment = .center
        titleField.lineBreakMode = .byTruncatingTail
        titleField.cell?.usesSingleLineMode = true
        titleField.delegate = self
        let icons: [(symbol: String, help: String, action: Selector)] = [
            ("square.and.pencil", "New Note", #selector(newNote)),
            ("folder", "Notes", #selector(toggleLibrary)),
            ("gearshape", "Settings", #selector(showSettings)),
        ]
        actionButtons = icons.map { icon in
            let button = ChromeActionButton(image: NSImage(systemSymbolName: icon.symbol, accessibilityDescription: icon.help)!,
                                            target: self, action: icon.action)
            button.isBordered = false
            button.toolTip = icon.help
            button.updateAppearance()
            return button
        }
        fade = state.$showsBorder.combineLatest(state.$isFullScreen).sink { [weak self] shows, full in
            self?.fadeChrome(in: shows && !full)
        }
        observers.append(NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.syncActionButtonStates() }
            })
        observers.append(NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: nil, queue: .main) { [weak self] _ in
                DispatchQueue.main.async { self?.syncActionButtonStates() }
            })
        // The title passes clicks to the title bar (drags, holds), except a double-click on its text, which renames.
        monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self, let window = self.window, event.window === window, self.titleBeforeEdit == nil,
                  event.clickCount == 2, self.isOnTitleText(event) else { return event }
            self.beginEditingTitle()
            return nil
        }
    }

    func attach(to window: NSWindow?) {
        guard window !== self.window else { layout(); return }
        self.window = window
        guard let window, let bar = window.standardWindowButton(.closeButton)?.superview else { return }
        bar.addSubview(titleField)
        actionButtons.forEach { bar.addSubview($0) }
        titleObservation = window.observe(\.title, options: [.initial, .new]) { [weak self] window, _ in
            MainActor.assumeIsolated {
                guard let self, self.titleBeforeEdit == nil else { return }
                self.titleField.stringValue = window.title
            }
        }
        layout()
        fadeChrome(in: state?.showsBorder == true && state?.isFullScreen != true)
    }

    /// The lights, title and buttons show with the ring; in full screen the system title bar shows the lights.
    private func fadeChrome(in shows: Bool) {
        let full = state?.isFullScreen == true
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.18
            lights.forEach { $0.animator().alphaValue = shows || full ? 1 : 0 }
            ([titleField] + actionButtons).forEach { $0.animator().alphaValue = shows ? 1 : 0 }
        } completionHandler: { [weak window] in
            // The shadow traces the window's alpha: the ring when it shows, the canvas when it doesn't.
            window?.invalidateShadow()
        }
    }

    /// AppKit restyles the lights as the window activates or resizes; re-apply their fade and the layout.
    func refresh() {
        let shows = state?.showsBorder == true && state?.isFullScreen != true
        lights.forEach { $0.alphaValue = shows || state?.isFullScreen == true ? 1 : 0 }
        layout()
    }

    /// Centered in the band, as wide as it can be without reaching the traffic lights or the action buttons.
    private func layout() {
        guard let bar = titleField.superview, let close = lights.first, let zoom = lights.last else { return }
        let size: CGFloat = 24
        // The last glyph's right edge sits just inside the canvas's right edge (one margin in).
        let glyphWidth = actionButtons.last?.image?.size.width ?? size
        var x = bar.bounds.width - WindowEdgeBorder.margin - 5 + (size - glyphWidth) / 2
        for button in actionButtons.reversed() {
            x -= size
            button.frame = NSRect(x: x, y: close.frame.midY - 11, width: size, height: 22)
        }
        let left = zoom.frame.maxX + 8, right = x - 6
        let height = titleField.intrinsicContentSize.height
        titleField.frame = NSRect(x: left, y: close.frame.midY - height / 2, width: max(0, right - left), height: height)
    }

    // MARK: Actions

    @objc private func newNote() { state?.newNote?() }

    @objc private func toggleLibrary() {
        if let panel = libraryWindow, Summon.isShowing(panel) { panel.close(); return }
        guard let makeView = state?.libraryView else { return }
        let panel = libraryWindow ?? NSPanel(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable],
                                             backing: .buffered, defer: true)
        panel.title = "Notes"
        panel.isReleasedWhenClosed = false
        let host = NSHostingController(rootView: makeView())
        // Fixed size up front: otherwise the panel opens empty and resizes as SwiftUI lays out.
        host.sizingOptions = []
        panel.contentViewController = host
        panel.setContentSize(NSSize(width: 300, height: 380))
        libraryWindow = panel
        Summon.openCompanion(panel)
        syncActionButtonStates()
    }

    @objc private func showSettings() {
        state?.toggleSettings?()
        syncActionButtonStates()
    }

    private func syncActionButtonStates() {
        guard actionButtons.count == 3 else { return }
        actionButtons[1].isActive = libraryWindow?.isVisible == true
        actionButtons[2].isActive = NSApp.windows.contains { $0 !== window && $0.isVisible && $0.title.contains("Settings") }
    }

    // MARK: Title editing

    /// True when a click lands on the drawn title text, not the blank part of the field.
    private func isOnTitleText(_ event: NSEvent) -> Bool {
        let bounds = titleField.bounds
        let textWidth = min(titleField.attributedStringValue.size().width, bounds.width)
        let textRect = NSRect(x: bounds.midX - textWidth / 2 - 4, y: bounds.minY, width: textWidth + 8, height: bounds.height)
        return textRect.contains(titleField.convert(event.locationInWindow, from: nil))
    }

    private func beginEditingTitle() {
        titleBeforeEdit = titleField.stringValue
        titleField.isEditable = true
        state?.isEditingTitle = true
        window?.makeFirstResponder(titleField)
        titleField.currentEditor()?.selectAll(nil)
    }

    /// Escape puts the old title back; the end-editing handler then sees no change.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.cancelOperation(_:)), let old = titleBeforeEdit else { return false }
        titleField.stringValue = old
        window?.makeFirstResponder(nil)
        return true
    }

    /// Return, Escape, Tab or clicking into the note all land here.
    func controlTextDidEndEditing(_ notification: Notification) {
        guard let old = titleBeforeEdit else { return }
        titleBeforeEdit = nil
        titleField.isEditable = false
        let name = titleField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty, name != old { state?.rename?(name) }
        // Show what the note is really called now (unchanged if the rename failed).
        titleField.stringValue = window?.title ?? old
        DispatchQueue.main.async { [weak self] in
            guard let self, self.titleBeforeEdit == nil else { return }
            self.titleField.stringValue = self.window?.title ?? self.titleField.stringValue
        }
        state?.isEditingTitle = false
    }

    deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
        observers.forEach(NotificationCenter.default.removeObserver)
    }
}
