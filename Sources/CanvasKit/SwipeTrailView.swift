import AppKit

/// The fingers of a multi-finger touch over the writing panel: a large soft dot for each, with a
/// tail that narrows behind it and catches up when the finger stops or lifts. Takes no events.
final class SwipeTrailView: NSView {
    static let radius: CGFloat = 17
    /// Seconds a spot stays in the tail.
    static let tailTime: TimeInterval = 0.32
    static let growTime: TimeInterval = 0.09
    static let opacity: CGFloat = 0.38

    private struct Trail {
        var points: [(p: CGPoint, t: TimeInterval)]
        let landed: TimeInterval
        var isDown = true
    }
    private var trails: [AnyHashable: Trail] = [:]
    private var link: CADisplayLink?
    var isIdle: Bool { trails.isEmpty }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = WritingPanelView.cornerRadius
        layer?.masksToBounds = true
        autoresizingMask = [.width, .height]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// The fingers down now, in this view's coordinates; ones left out have lifted.
    func show(_ fingers: [AnyHashable: CGPoint], at now: TimeInterval = CACurrentMediaTime()) {
        guard !fingers.isEmpty || !trails.isEmpty else { return }
        for id in trails.keys where fingers[id] == nil { trails[id]?.isDown = false }
        for (id, p) in fingers {
            if trails[id]?.isDown == true { trails[id]?.points.append((p, now)) }
            else { trails[id] = Trail(points: [(p, now)], landed: now) }
        }
        advance(to: now)
        if !trails.isEmpty, link == nil {
            link = displayLink(target: self, selector: #selector(tick))
            link?.add(to: .main, forMode: .common)
        }
    }

    @objc private func tick() { advance(to: CACurrentMediaTime()) }

    func advance(to now: TimeInterval) {
        let life = SuggestionBar.reduceMotion ? 0 : Self.tailTime
        for (id, var trail) in trails {
            // The last spot of a finger still down is the finger itself.
            let head = trail.isDown ? trail.points.last : nil
            trail.points.removeAll { now - $0.t >= life }
            if trail.points.isEmpty, let head { trail.points = [head] }
            trails[id] = trail.points.isEmpty ? nil : trail
        }
        if trails.isEmpty { link?.invalidate(); link = nil }
        needsDisplay = true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { link?.invalidate(); link = nil; trails = [:] }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !trails.isEmpty, let ctx = NSGraphicsContext.current?.cgContext else { return }
        draw(in: ctx, at: CACurrentMediaTime())
    }

    func draw(in ctx: CGContext, at now: TimeInterval) {
        // One translucent layer, so a tail never darkens where it overlaps itself or its dot.
        ctx.saveGState()
        ctx.setAlpha(Self.opacity)
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        ctx.setLineCap(.round)
        ctx.setStrokeColor(NSColor.systemGray.cgColor)
        ctx.setFillColor(NSColor.systemGray.cgColor)
        for trail in trails.values {
            let full = Self.radius * min(1, 0.5 + 0.5 * CGFloat((now - trail.landed) / Self.growTime))
            var last = trail.points[0]
            // Touches arrive slower than frames: until the next is due, the tail stays as wide as the dot.
            let lag = trail.isDown ? min(0.03, now - trail.points[trail.points.count - 1].t) : 0
            func radius(_ t: TimeInterval) -> CGFloat { full * pow(min(1, max(0, 1 - CGFloat((now - lag - t) / Self.tailTime))), 0.8) }
            for next in trail.points.dropFirst() {
                // Short steps keep the taper smooth through a fast flick.
                let steps = max(1, Int(hypot(next.p.x - last.p.x, next.p.y - last.p.y) / 3))
                var from = last.p
                for i in 1...steps {
                    let k = CGFloat(i) / CGFloat(steps)
                    let to = CGPoint(x: last.p.x + (next.p.x - last.p.x) * k, y: last.p.y + (next.p.y - last.p.y) * k)
                    ctx.setLineWidth(2 * radius(last.t + (next.t - last.t) * Double(k)))
                    ctx.strokeLineSegments(between: [from, to])
                    from = to
                }
                last = next
            }
            let r = trail.isDown ? full : radius(last.t)
            ctx.fillEllipse(in: CGRect(x: last.p.x - r, y: last.p.y - r, width: 2 * r, height: 2 * r))
        }
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }
}
