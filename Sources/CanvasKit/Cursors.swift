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
        regions(in: window).contains { $0.intersects(rect) }
    }

    static func regions(in window: NSWindow) -> [NSRect] {
        guard let content = window.contentView else { return [] }
        return all.allObjects.compactMap {
            guard $0.window === window, !$0.isHiddenOrHasHiddenAncestor else { return nil }
            return $0.convert($0.bounds, to: content)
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

    /// Cross-fade in the last 24 screen points, independent of eraser size or pointer speed.
    static func eraserArrowFraction(distance: CGFloat) -> CGFloat {
        let t = min(1, max(0, 1 - distance / 24))
        return t * t * (3 - 2 * t)
    }

    /// The eraser disc at its screen radius, clipped behind chrome and blended with the native arrow.
    static func eraser(radius: CGFloat, clip: NSRect? = nil,
                       excluding: [NSRect] = [], arrowFraction: CGFloat = 0) -> NSCursor {
        let r = max(radius, 2)
        let pad: CGFloat = 2
        let arrow = NSCursor.arrow
        let center = NSPoint(x: max(r + pad, arrow.hotSpot.x), y: max(r + pad, arrow.hotSpot.y))
        let size = NSSize(width: max(center.x + r + pad, center.x + arrow.image.size.width - arrow.hotSpot.x),
                          height: max(center.y + r + pad, center.y + arrow.image.size.height - arrow.hotSpot.y))
        let image = NSImage(size: size, flipped: true) { _ in
            NSGraphicsContext.saveGraphicsState()
            if let clip { NSBezierPath(rect: clip.offsetBy(dx: center.x, dy: center.y)).addClip() }
            // Subtract each control region separately, including overlapping regions.
            for region in excluding {
                let mask = NSBezierPath(rect: NSRect(origin: .zero, size: size))
                mask.appendRect(region.offsetBy(dx: center.x, dy: center.y))
                mask.windingRule = .evenOdd
                mask.addClip()
            }
            let context = NSGraphicsContext.current?.cgContext
            context?.setAlpha(1 - arrowFraction)
            context?.beginTransparencyLayer(auxiliaryInfo: nil)
            let rect = NSRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
            NSColor.black.withAlphaComponent(0.35).setStroke()
            let outer = NSBezierPath(ovalIn: rect.insetBy(dx: -0.5, dy: -0.5))
            outer.lineWidth = 2
            outer.stroke()
            NSColor.white.withAlphaComponent(0.95).setStroke()
            let inner = NSBezierPath(ovalIn: rect)
            inner.lineWidth = 1
            inner.stroke()
            // Feather the ring's mask over 12 screen points. Nested translucent cutouts
            // accumulate to a gradual fade without blurring the ring or the arrow.
            context?.setBlendMode(.destinationOut)
            for inset in 1...12 {
                NSColor.black.withAlphaComponent(1 / CGFloat(inset + 1)).setFill()
                if let clip {
                    let mask = NSBezierPath(rect: NSRect(origin: .zero, size: size))
                    let interior = clip.insetBy(dx: CGFloat(inset), dy: CGFloat(inset))
                    if !interior.isEmpty { mask.appendRect(interior.offsetBy(dx: center.x, dy: center.y)) }
                    mask.windingRule = .evenOdd
                    mask.fill()
                }
                for region in excluding {
                    NSBezierPath(rect: region.insetBy(dx: -CGFloat(inset), dy: -CGFloat(inset))
                        .offsetBy(dx: center.x, dy: center.y)).fill()
                }
            }
            context?.setBlendMode(.normal)
            context?.endTransparencyLayer()
            NSGraphicsContext.restoreGraphicsState()
            if arrowFraction > 0 {
                let arrow = NSCursor.arrow
                arrow.image.draw(in: NSRect(origin: NSPoint(x: center.x - arrow.hotSpot.x,
                                                            y: center.y - arrow.hotSpot.y), size: arrow.image.size),
                                 from: .zero, operation: .sourceOver, fraction: arrowFraction,
                                 respectFlipped: true, hints: nil)
            }
            return true
        }
        return NSCursor(image: image, hotSpot: center)
    }
}
