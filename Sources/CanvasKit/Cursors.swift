import AppKit

// MARK: - Chrome

/// Chrome floating over the canvas: shows the system arrow, and the canvas never sets its own cursor
/// over it. Clicks pass through to the control it sits behind.
open class ArrowCursorView: NSView {
    private static let all = NSHashTable<ArrowCursorView>.weakObjects()

    public override init(frame: NSRect) {
        super.init(frame: frame)
        Self.all.add(self)
    }
    public required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    open override func hitTest(_ point: NSPoint) -> NSView? { nil }
    open override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }

    /// Whether `rect` (in `window`'s content view) touches any chrome on screen.
    static func covers(_ rect: NSRect, in window: NSWindow) -> Bool {
        guard let content = window.contentView else { return false }
        return all.allObjects.contains {
            $0.window === window && !$0.isHiddenOrHasHiddenAncestor && $0.convert($0.bounds, to: content).intersects(rect)
        }
    }
}

// MARK: - SwiftUI host

/// The SwiftUI host around the canvas answers every cursor update that reaches it with the arrow,
/// and AppKit sends it them after each redraw and cursor-rect pass, by routes that never pass the
/// canvas. Its handler is redirected to ask the canvas first, so the arrow never flashes over it.
/// ponytail: swizzles NSHostingView's public `cursorUpdate(with:)`; drop this if SwiftUI ever lets
/// an embedded AppKit view own its cursor.
@MainActor enum HostCursorHook {
    private static let canvases = NSHashTable<CanvasView>.weakObjects()
    private static var hooked = Set<ObjectIdentifier>()

    /// NSHostingView or a SwiftUI subclass of it (the window's root host has another name).
    private static func isHost(_ cls: AnyClass) -> Bool {
        var c: AnyClass? = cls
        while let k = c {
            if NSStringFromClass(k).contains("NSHostingView") { return true }
            c = class_getSuperclass(k)
        }
        return false
    }

    static func install(for canvas: CanvasView, in window: NSWindow) {
        canvases.add(canvas)
        var view = canvas.superview
        while let v = view, !isHost(type(of: v)) { view = v.superview }
        guard let host = view else { return }
        let cls: AnyClass = type(of: host)
        let selector = #selector(NSResponder.cursorUpdate(with:))
        guard hooked.insert(ObjectIdentifier(cls)).inserted, let method = class_getInstanceMethod(cls, selector) else { return }
        typealias Original = @convention(c) (NSView, Selector, NSEvent) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Original.self)
        let replacement: @convention(block) (NSView, NSEvent) -> Void = { host, event in
            let cursor = MainActor.assumeIsolated {
                canvases.allObjects.first { $0.window === host.window }?.intendedCursor()
            }
            if let cursor { cursor.set() } else { original(host, selector, event) }
        }
        method_setImplementation(method, imp_implementationWithBlock(replacement))
    }
}

// MARK: - Tool cursors

enum Cursors {
    /// The pen's cursor: the gray 18-point dot also used by the absolute trackpad overlay.
    static let dot: NSCursor = {
        let size = NSSize(width: 32, height: 32)
        let hotspot = NSPoint(x: 12, y: 12)
        let image = NSImage(size: size, flipped: true) { _ in
            let dot = NSRect(x: hotspot.x - 9, y: hotspot.y - 9, width: 18, height: 18)
            NSColor.systemGray.withAlphaComponent(0.5).setFill()
            NSBezierPath(ovalIn: dot).fill()
            NSColor.systemGray.withAlphaComponent(0.8).setStroke()
            let outline = NSBezierPath(ovalIn: dot.insetBy(dx: 0.5, dy: 0.5))
            outline.lineWidth = 1
            outline.stroke()
            return true
        }
        return NSCursor(image: image, hotSpot: hotspot)
    }()

    /// A circular outline cursor for the eraser, drawn at `radius` screen points
    /// so the ring matches the eraser disc exactly.
    static func eraser(radius: CGFloat) -> NSCursor {
        let r = max(radius, 2)
        let pad: CGFloat = 2
        let side = r * 2 + pad * 2
        let center = NSPoint(x: side / 2, y: side / 2)
        let image = NSImage(size: NSSize(width: side, height: side), flipped: true) { _ in
            let rect = NSRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
            NSColor.black.withAlphaComponent(0.35).setStroke()
            let outer = NSBezierPath(ovalIn: rect.insetBy(dx: -0.5, dy: -0.5))
            outer.lineWidth = 2
            outer.stroke()
            NSColor.white.withAlphaComponent(0.95).setStroke()
            let inner = NSBezierPath(ovalIn: rect)
            inner.lineWidth = 1
            inner.stroke()
            return true
        }
        return NSCursor(image: image, hotSpot: center)
    }
}
