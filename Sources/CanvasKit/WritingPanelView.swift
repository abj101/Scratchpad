import AppKit

/// Magnified view of the Write mode letter cell. It lives in its own floating window
/// (`WritingPanelWindow`), so it neither scrolls nor zooms with the note, and it never
/// takes mouse or trackpad events.
public final class WritingPanelView: NSView {
    private let model: CanvasModel
    private let toolController: ToolController

    /// The cell being written into; nil hides the panel's content.
    var cell: LetterCell? {
        didSet {
            guard cell != oldValue else { return }
            if cell.map(panelRect)?.size != oldValue.map(panelRect)?.size { layoutInSuperview() }
            needsDisplay = true
        }
    }
    /// Scribe: the panel fits the cell inside stable proportions, the word's letters (in
    /// the cell's private space) are drawn instead of model ink, with `suggestionBar` along the top.
    var isScribe = false {
        didSet {
            guard isScribe != oldValue else { return }
            layoutInSuperview()
            syncBarVisibility()
            needsDisplay = true
        }
    }
    /// Scribe: the word's committed letters.
    var bufferedStrokes: [Stroke] = [] { didSet { strokesChanged(from: oldValue, to: bufferedStrokes + pendingStrokes) } }
    /// Scribe's suggestions, laid over the panel's top edge and shown with it. A sibling, so it can be clicked.
    weak var suggestionBar: SuggestionBar?
    /// The note whose window hosts the panel.
    weak var host: CanvasScrollView?

    #if DEBUG
    var isGlyphCapture = false { didSet { layoutInSuperview(); needsDisplay = true } }
    #endif
    /// Text writing draws its buffered line (not yet text); math draws the model's ink.
    private var drawsBufferedLine: Bool { isScribe && !mathOn }

    public override var isHidden: Bool { didSet { syncBarVisibility(); layoutInSuperview(); host?.updateDocumentSize() } }

    private func syncBarVisibility() {
        suggestionBar?.isHidden = isHidden || !isScribe
    }

    /// The in-progress letter's finished strokes, not yet in the model.
    var pendingStrokes: [Stroke] = [] { didSet { strokesChanged(from: oldValue, to: pendingStrokes + bufferedStrokes) } }

    // MARK: Interpreted ink fade

    /// Scribe ink leaving the panel (interpreted, or set aside as unreadable) fades out instead
    /// of vanishing: drawn once, as it was, into an overlay that fades and goes away.
    /// Off while the user deletes: deleted ink just goes.
    var fadesRemovedInk = true
    /// World rect of the last draw: the cell can move before its ink leaves, so a fade starts
    /// from where the ink was on screen.
    private var drawnWorldRect: CGRect?

    private func strokesChanged(from old: [Stroke], to new: [Stroke]) {
        needsDisplay = true
        let kept = Set(new.map(\.id))
        let gone = old.filter { !kept.contains($0.id) }
        guard isScribe, fadesRemovedInk, !gone.isEmpty, let w = drawnWorldRect ?? worldRect, bounds.width > 0 else { return }
        let s = bounds.width / w.width
        let image = NSImage(size: bounds.size, flipped: true) { [weak self] _ in
            guard let self, let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.scaleBy(x: s, y: s)
            ctx.translateBy(x: -w.minX, y: -w.minY)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            for stroke in gone { self.draw(stroke.path, color: stroke.color.cgColor, width: stroke.width, in: ctx) }
            return true
        }
        let ghost = NSImageView(frame: bounds)
        ghost.image = image
        ghost.imageScaling = .scaleNone
        addSubview(ghost)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.45
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            ghost.animator().alphaValue = 0
        } completionHandler: { ghost.removeFromSuperview() }
    }

    /// Mapped finger positions (world); they stay visible above ink while drawing.
    var hoverPoints: [CGPoint] = [] { didSet { if hoverPoints != oldValue { needsDisplay = true } } }
    private lazy var swipeTrail: SwipeTrailView = {
        let view = SwipeTrailView(frame: bounds)
        addSubview(view)
        return view
    }()

    /// The fingers of a multi-finger touch. Placed on the panel's trackpad outline, not in the world:
    /// a swipe's own command can move the cell under them.
    func showFingers(_ fingers: [TouchSample]) {
        guard let cell, let w = worldRect, bounds.width > 0 else { return swipeTrail.show([:]) }
        let pad = WritingLayout.trackpadRect(for: cell, hand: hand), s = bounds.width / w.width
        swipeTrail.show(Dictionary(fingers.map { f in
            (f.id, CGPoint(x: (pad.minX + f.normalized.x * pad.width - w.minX) * s,
                           y: (pad.minY + (1 - f.normalized.y) * pad.height - w.minY) * s))
        }, uniquingKeysWith: { $1 }))
    }

    /// Scribe's trackpad buttons are shown, and whether math input is on.
    var showsZones = false { didSet { if showsZones != oldValue { needsDisplay = true } } }
    var mathOn = false { didSet { suggestionBar?.mathOn = mathOn; if mathOn != oldValue { needsDisplay = true } } }
    /// Which trackpad layout the panel mirrors.
    var hand: WritingHand = .center { didSet { if hand != oldValue { activeZone = nil; layoutInSuperview() } } }
    /// Panel-space frames of the edge zones from the last draw, for the tap glow.
    private var zoneFrames: [CGRect] = []

    /// The zone under a finger held on an edge: it glows until the finger moves on or lifts.
    var activeZone: Int? {
        didSet {
            guard activeZone != oldValue else { return }
            activeGlow?.removeFromSuperlayer()
            activeGlow = activeZone.flatMap(edgeGlow)
            if let activeGlow { layer?.addSublayer(activeGlow) }
        }
    }
    private var activeGlow: CALayer?

    /// Accent glow over just `zone`, reaching to the panel's edge, clipped to its rounded shape.
    private func edgeGlow(_ zone: Int) -> CALayer? {
        guard zoneFrames.indices.contains(zone) else { return nil }
        let zoneFrame = zoneFrames[zone], unit = WritingLayout.scribeZones(for: hand)[zone]
        let right = unit.midX > 0.5
        // The cell is shorter than the panel: stretch the outer zones to the panel's edge.
        let minY = unit.maxY > 0.99 ? bounds.minY : zoneFrame.minY
        let maxY = unit.minY < 0.01 ? bounds.maxY : zoneFrame.maxY
        let minX = unit.minX < 0.01 ? bounds.minX : zoneFrame.minX
        let maxX = unit.maxX > 0.99 ? bounds.maxX : zoneFrame.maxX
        let rect = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY).intersection(bounds)
        guard !rect.isEmpty else { return nil }
        let glow = CAGradientLayer()
        glow.frame = rect
        glow.startPoint = CGPoint(x: right ? 1 : 0, y: 0.5)
        glow.endPoint = CGPoint(x: right ? 0 : 1, y: 0.5)
        let accent = NSColor.controlAccentColor
        glow.colors = [accent.withAlphaComponent(0.6).cgColor, accent.withAlphaComponent(0).cgColor]
        let mask = CAShapeLayer()
        var shift = CGAffineTransform(translationX: -rect.minX, y: -rect.minY)
        mask.path = CGPath(roundedRect: bounds, cornerWidth: Self.cornerRadius, cornerHeight: Self.cornerRadius, transform: &shift)
        glow.mask = mask
        return glow
    }

    /// The triggered zone's glow, faded out by Core Animation (no redraws).
    func flashEdge(_ zone: Int) {
        guard let host = layer, let glow = edgeGlow(zone) else { return }
        glow.opacity = 0
        host.addSublayer(glow)
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.duration = 0.45
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        CATransaction.begin()
        CATransaction.setCompletionBlock { glow.removeFromSuperlayer() }
        glow.add(fade, forKey: "fade")
        CATransaction.commit()
    }

    static let cornerRadius: CGFloat = 10
    static let hoverRadius: CGFloat = 9

    init(model: CanvasModel, toolController: ToolController) {
        self.model = model
        self.toolController = toolController
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.18
        layer?.shadowRadius = 8
        layer?.shadowOffset = CGSize(width: 0, height: -2)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public override var isFlipped: Bool { true }
    public override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func panelRect(for cell: LetterCell) -> CGRect {
        isScribe ? WritingLayout.scribePanelWorldRect(for: cell, hand: hand) : WritingLayout.panelWorldRect(for: cell)
    }

    /// World rect currently shown, or nil without a cell.
    var worldRect: CGRect? { cell.map(panelRect) }

    /// World units per panel point; nil until laid out with a cell.
    var worldPerPoint: CGFloat? {
        guard let w = worldRect, bounds.width > 0 else { return nil }
        return w.width / bounds.width
    }

    // MARK: Layout

    /// Sized by `WritingLayout.panelSize`. The window hugs it and is shown only while it is.
    func layoutInSuperview() {
        guard let host, let container = superview else { return }
        let availableWidth = max(0, host.contentView.frame.width - 2 * WritingLayout.panelMargin)
        let size = worldRect.map { WritingLayout.panelSize(world: $0.size, availableWidth: availableWidth) } ?? .zero
        let pad = WritingPanelWindow.padding
        let frame = CGRect(x: pad, y: pad, width: size.width, height: size.height).integral
        if frame != self.frame { self.frame = frame }
        layer?.shadowPath = CGPath(roundedRect: CGRect(origin: .zero, size: frame.size),
                                   cornerWidth: Self.cornerRadius, cornerHeight: Self.cornerRadius, transform: nil)
        if let cell, let w = worldRect, w.width > 0 {
            let strip = panelFrame(ofZone: WritingLayout.suggestionStrip(for: hand), cell: cell, world: w)
            suggestionBar?.layout(in: container.convert(strip, from: self))
        }
        if isHidden || size.width == 0 {
            host.writingWindow.hide()
        } else if let note = host.window {
            host.writingWindow.show(beside: note, size: NSSize(width: size.width + 2 * pad,
                                                               height: size.height + 2 * pad),
                                         placement: toolController.settings.writingPanelPlacement)
        }
        needsDisplay = true
    }

    // MARK: Drawing

    public override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, let cell, let w = worldRect, bounds.width > 0 else { return }
        let shape = CGPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
                           cornerWidth: Self.cornerRadius, cornerHeight: Self.cornerRadius, transform: nil)
        ctx.saveGState()
        ctx.addPath(shape)
        ctx.clip()
        ctx.setFillColor(toolController.settings.backgroundColor.cgColor)
        ctx.fill(bounds)

        drawnWorldRect = w
        let s = bounds.width / w.width
        ctx.scaleBy(x: s, y: s)
        ctx.translateBy(x: -w.minX, y: -w.minY)
        let r = cell.rect
        let area = WritingLayout.writingAreaRect(for: cell, hand: hand)

        // Plain paper throughout: the icons and guides alone show where the buttons and writing area are.
        if mathOn || isScribe {
            // Capital/superscript line and baseline/subscript line in both modes.
            ctx.setLineWidth(1 / s)
            ctx.setLineDash(phase: 0, lengths: [2 / s, 3 / s])
            // Start past Next so the guides don't run under its icon.
            let inset = showsZones && hand == .center ? WritingLayout.scribeZones()[0].width * r.width : 0
            // The lowercase (mid) line is text-only and fainter.
            let guides: [(CGFloat, CGFloat)] = [(WritingLayout.textCapLine, 0.4), (WritingLayout.textBaseline, 0.4)]
                + (mathOn ? [] : [(WritingLayout.textMidLine, 0.15)])
            for (f, alpha) in guides {
                let y = r.minY + f * r.height
                ctx.setStrokeColor(NSColor.systemGray.withAlphaComponent(alpha).cgColor)
                ctx.strokeLineSegments(between: [CGPoint(x: area.minX + inset, y: y), CGPoint(x: area.maxX, y: y)])
            }
            ctx.setLineDash(phase: 0, lengths: [])
        }

        let hidden = toolController.pendingErase

        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        if drawsBufferedLine {
            for stroke in bufferedStrokes { draw(stroke.path, color: stroke.color.cgColor, width: stroke.width, in: ctx) }
        } else {
            for stroke in model.strokes(intersecting: w) where !hidden.contains(stroke.id) {
                draw(stroke.path, color: stroke.color.cgColor, width: stroke.width, in: ctx)
            }
        }
        for stroke in pendingStrokes {
            draw(stroke.path, color: stroke.color.cgColor, width: stroke.width, in: ctx)
        }
        if var live = toolController.liveStroke {
            let last = live.points.last?.t ?? 0
            live.points += toolController.livePrediction.map { StrokePoint(x: $0.x, y: $0.y, t: last) }
            draw(live.path, color: live.color.cgColor, width: live.width, in: ctx)
        }

        for h in hoverPoints {
            let rad = Self.hoverRadius / s
            let dot = CGRect(x: h.x - rad, y: h.y - rad, width: 2 * rad, height: 2 * rad)
            ctx.setFillColor(NSColor.systemGray.withAlphaComponent(0.5).cgColor)
            ctx.fillEllipse(in: dot)
            ctx.setStrokeColor(NSColor.systemGray.withAlphaComponent(0.8).cgColor)
            ctx.setLineWidth(1 / s)
            ctx.strokeEllipse(in: dot.insetBy(dx: 0.5 / s, dy: 0.5 / s))
        }
        ctx.restoreGState()

        if showsZones { drawZoneButtons(cell: cell, world: w) }

        ctx.addPath(shape)
        ctx.setStrokeColor(NSColor(white: 0, alpha: 0.15).cgColor)
        ctx.setLineWidth(1)
        ctx.strokePath()
    }

    /// A normalized trackpad zone in panel coordinates.
    private func panelFrame(ofZone zone: CGRect, cell: LetterCell, world w: CGRect) -> CGRect {
        let r = WritingLayout.worldRect(ofZone: zone, in: WritingLayout.trackpadRect(for: cell, hand: hand)), s = bounds.width / w.width
        return CGRect(x: (r.minX - w.minX) * s, y: (r.minY - w.minY) * s, width: r.width * s, height: r.height * s)
    }

    /// Scribe's trackpad edges (`WritingLayout.scribeZones`, same order): with no button chrome.
    private func drawZoneButtons(cell: LetterCell, world w: CGRect) {
        let icons = [("arrow.right", "Next"), ("xmark", "Close")]
        zoneFrames = []
        for (zone, (symbol, name)) in zip(WritingLayout.scribeZones(for: hand), icons) {
            let frame = panelFrame(ofZone: zone, cell: cell, world: w)
            zoneFrames.append(frame)
            let size = min(18, frame.width * 0.5)
            guard size > 4 else { continue }
            let config = NSImage.SymbolConfiguration(pointSize: size, weight: .semibold)
                .applying(.init(paletteColors: [NSColor(white: 0, alpha: 0.35)]))
            guard let image = NSImage(systemSymbolName: symbol, accessibilityDescription: name)?
                .withSymbolConfiguration(config), image.size.width > 0, image.size.height > 0 else { continue }
            image.draw(in: CGRect(x: frame.midX - image.size.width / 2, y: frame.midY - image.size.height / 2,
                                  width: image.size.width, height: image.size.height),
                       from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
    }

    private func draw(_ path: CGPath, color: CGColor, width: Double, in ctx: CGContext) {
        ctx.setStrokeColor(color)
        ctx.setLineWidth(width)
        ctx.addPath(path)
        ctx.strokePath()
    }

    // MARK: Scribe ⇄ math morph

    /// The panel as it looked before a Scribe ⇄ math switch rebuilt it.
    struct Morph {
        fileprivate let frame: CGRect
        fileprivate let image: CGImage?
    }

    static let morphDuration: CFTimeInterval = 0.32
    private var morphHost: NSView?
    private var morphToken = 0

    /// Call before the switch, while the old panel is still up.
    func beginMorph() -> Morph? {
        finishRunningMorph()
        guard !isHidden, frame.width > 0, superview != nil else { return nil }
        return Morph(frame: frame, image: snapshot())
    }

    /// Call after the switch: the old panel springs into the new frame while crossfading to the
    /// new look.
    func finishMorph(_ old: Morph) {
        guard !isHidden, frame.width > 0, let container = superview, !SuggestionBar.reduceMotion else { return }
        morphToken += 1
        let token = morphToken
        let target = frame
        let host = FlightHostView(frame: container.bounds)
        container.addSubview(host, positioned: .above, relativeTo: self)
        morphHost = host
        let from = host.convert(old.frame, from: container), to = host.convert(target, from: container)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let images = [(old.image, 1.0, 0.0), (snapshot(), 0.0, 1.0)]
        for (image, a, b) in images {
            guard let image else { continue }
            let layer = CALayer()
            layer.contents = image
            layer.contentsGravity = .resize
            layer.frame = to
            layer.opacity = Float(b)
            layer.shadowColor = NSColor.black.cgColor
            layer.shadowOpacity = 0.18
            layer.shadowRadius = 8
            layer.shadowOffset = CGSize(width: 0, height: -2)
            host.layer?.addSublayer(layer)
            let group = CAAnimationGroup()
            group.animations = [Self.animation("position", CGPoint(x: from.midX, y: from.midY), CGPoint(x: to.midX, y: to.midY)),
                                Self.animation("bounds.size", from.size, to.size),
                                Self.animation("opacity", a, b)]
            group.duration = Self.morphDuration
            group.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer.add(group, forKey: "morph")
        }
        CATransaction.commit()
        alphaValue = 0

        DispatchQueue.main.asyncAfter(deadline: .now() + Self.morphDuration) { [weak self] in
            guard let self, token == self.morphToken else { return }
            self.finishRunningMorph()
        }
    }

    /// Ends any morph at once: removes its layers and restores the panel.
    private func finishRunningMorph() {
        guard let host = morphHost else { return }
        morphHost = nil
        host.removeFromSuperview()
        alphaValue = 1
    }

    private static func animation(_ key: String, _ from: Any, _ to: Any) -> CABasicAnimation {
        let a = CABasicAnimation(keyPath: key)
        a.fromValue = from
        a.toValue = to
        return a
    }

    /// The panel as drawn now.
    private func snapshot() -> CGImage? {
        guard bounds.width > 0, bounds.height > 0, let rep = bitmapImageRepForCachingDisplay(in: bounds) else { return nil }
        cacheDisplay(in: bounds, to: rep)
        return rep.cgImage
    }

}

/// Transient, event-transparent layer host for the word flight.
private final class FlightHostView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
