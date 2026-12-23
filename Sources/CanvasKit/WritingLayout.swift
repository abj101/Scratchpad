import Foundation

/// Pure placement, wrapping, panel and viewport-follow math for Write mode.
/// World coordinates are y-down; screen distances are divided by magnification.
public enum WritingLayout {
    /// Screen-point margin from the viewport's left edge to a new line, and from
    /// the right edge to the wrap limit.
    public static let screenMargin: CGFloat = 48
    /// A new line starts this fraction of the viewport height from the top.
    public static let topFraction: CGFloat = 0.25
    /// Seconds of idle after pen-up before the pending letter commits.
    public static let commitDelay: TimeInterval = 0.25
    /// Scribe: seconds of idle after pen-up before the pending letter commits.
    public static let scribeCommitDelay: TimeInterval = 0.4
    /// Outside Writing mode, a tap in the top half of the left edge enters it.
    public static let writingEnterZone = CGRect(x: 0, y: 0.5, width: 0.25, height: 0.5)
    /// Text writing guides, as fractions of the cell height from its top: capitals and ascenders
    /// reach `textCapLine`, lowercase reaches `textMidLine`, and letters sit on `textBaseline`.
    public static let textCapLine: CGFloat = MathScript.upperEdge
    public static let textMidLine: CGFloat = 0.5
    public static let textBaseline: CGFloat = MathScript.lowerEdge

    /// The handed layouts' writing area, as fractions of the trackpad's width and height. A lower
    /// height makes the same finger movement write larger, so capitals and symbols need less reach.
    public static let handedAreaSize = CGSize(width: 0.8, height: 0.72)
    /// The trackpad's buttons (normalized, origin bottom-left), where a tap acts instead of writing: Next,
    /// a tall one at the side, and Close in a top corner. Handed: both on the writing hand's side.
    /// Centered: Next at the left, Close at the right.
    public static func scribeZones(for hand: WritingHand = .center) -> [CGRect] {
        let w = buttonWidth(for: hand), h = handedAreaSize.height
        return [CGRect(x: hand == .right ? 1 - w : 0, y: 0, width: w, height: h),
                CGRect(x: hand == .left ? 0 : 1 - w, y: h, width: w, height: 1 - h)]
    }

    private static func buttonWidth(for hand: WritingHand) -> CGFloat { hand == .center ? 0.25 : 1 - handedAreaSize.width }

    /// The rest of the trackpad's top edge, beside Close: the text/math mark, then the last letter's other readings.
    static func suggestionStrip(for hand: WritingHand) -> CGRect {
        let w = buttonWidth(for: hand), h = handedAreaSize.height
        return CGRect(x: hand == .left ? w : 0, y: h, width: 1 - w, height: 1 - h)
    }

    /// The share of the strip the text/math mark takes.
    static let modeMarkFraction: CGFloat = 0.12

    /// `count` equal cells after the mark. For the strip on the trackpad and as drawn, so a tap lands on what it shows.
    static func suggestionCells(_ count: Int, in strip: CGRect) -> [CGRect] {
        let mark = strip.width * modeMarkFraction, width = (strip.width - mark) / CGFloat(max(1, count))
        return (0..<count).map { CGRect(x: strip.minX + mark + CGFloat($0) * width, y: strip.minY, width: width, height: strip.height) }
    }

    /// The writing area in normalized trackpad coordinates. The letter cell fills its height and
    /// starts at its left edge.
    static func writingArea(for hand: WritingHand) -> CGRect {
        guard hand != .center else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
        return CGRect(origin: CGPoint(x: hand == .right ? 0 : 1 - handedAreaSize.width, y: 0), size: handedAreaSize)
    }

    /// The world rect the whole trackpad covers when its writing area sits on `cell`. It keeps the
    /// trackpad's shape, so ink is never stretched.
    public static func trackpadRect(for cell: LetterCell, hand: WritingHand) -> CGRect {
        guard hand != .center else { return cell.rect }
        let r = cell.rect, area = writingArea(for: hand)
        let size = CGSize(width: r.width / area.height, height: r.height / area.height)
        return CGRect(x: r.minX - area.minX * size.width, y: r.maxY - size.height, width: size.width, height: size.height)
    }

    /// The writing area in world coordinates.
    static func writingAreaRect(for cell: LetterCell, hand: WritingHand) -> CGRect {
        worldRect(ofZone: writingArea(for: hand), in: trackpadRect(for: cell, hand: hand))
    }

    /// `zone` (normalized trackpad, origin bottom-left) in the world rect the trackpad maps to.
    public static func worldRect(ofZone zone: CGRect, in r: CGRect) -> CGRect {
        CGRect(x: r.minX + zone.minX * r.width, y: r.minY + (1 - zone.maxY) * r.height,
               width: zone.width * r.width, height: zone.height * r.height)
    }
    /// Scribe: seconds of idle after the last letter before the phrase is sent to recognition.
    public static let scribePhraseDelay: TimeInterval = 1.0
    /// "Spaces only": the line stays open longer, since word breaks are only re-read within an open
    /// line and a pause mid-word would otherwise split the word.
    public static let scribeSpacesPhraseDelay: TimeInterval = 3.0
    /// Scribe: a new block's left inset from the viewport edge, in screen points.
    public static let scribeLeftInset: CGFloat = 48
    /// Scribe: screen-point gap kept between the free area and the floating chrome / panel.
    public static let scribeFreePadding: CGFloat = 12
    /// Scribe: the cell's private world position, far from any content (the strokes never reach the canvas).
    public static let scribeOrigin: CGFloat = -50_000
    /// Screen-point padding kept around the cell when following it.
    public static let followPadding: CGFloat = 24
    /// The panel shows this many cell widths of committed letters left of the cell.
    public static let panelContext: CGFloat = 1
    /// Panel margin above and below the cell, as a fraction of its height (so ink at
    /// the cell's top and bottom isn't on the panel edge).
    public static let panelVerticalPad: CGFloat = 0.08
    public static let panelMargin: CGFloat = 16
    /// Gap from the screen's visible bottom to a new panel.
    public static let panelBottomInset: CGFloat = 24
    public static let panelWidth: CGFloat = 520

    // MARK: Placement

    /// A fresh cell near the top-left of the visible world rect.
    public static func initialCell(visible: CGRect, magnification m: CGFloat,
                                   height: CGFloat, deviceAspect: CGFloat) -> LetterCell {
        LetterCell(margin: visible.minX + screenMargin / m, top: visible.minY + topFraction * visible.height,
                   height: height, deviceAspect: deviceAspect)
    }

    /// Document Write starts on the visible caret line when available, or at
    /// the top-left of the visible text column after scrolling.
    public static func documentCellOrigin(visible: CGRect, column: CGRect, caret: CGRect?) -> CGPoint {
        if let caret, caret.minY < visible.maxY, caret.maxY > visible.minY {
            return CGPoint(x: caret.minX, y: caret.minY)
        }
        return CGPoint(x: column.minX, y: visible.minY)
    }

    /// Wrap limit: the visible right edge less the margin, but always room for two cells.
    public static func rightLimit(visible: CGRect, magnification m: CGFloat, cell: LetterCell) -> CGFloat {
        max(visible.maxX - screenMargin / m, cell.margin + 2 * cell.size.width)
    }

    // MARK: Letters

    /// Inked extent of strokes: point bounds grown by half the line width (no
    /// invalidation slack, unlike `Stroke.bounds`). `.null` for no points.
    public static func letterExtent(_ strokes: [Stroke], includeWidth: Bool = true) -> CGRect {
        strokes.reduce(CGRect.null) { rect, stroke in
            guard let first = stroke.points.first else { return rect }
            var r = CGRect(x: first.x, y: first.y, width: 0, height: 0)
            for p in stroke.points.dropFirst() { r = r.union(CGRect(x: p.x, y: p.y, width: 0, height: 0)) }
            let half = includeWidth ? stroke.width / 2 : 0
            return rect.union(r.insetBy(dx: -half, dy: -half))
        }
    }

    // MARK: Panel

    /// World rect the panel shows: the cell, context to its left, and a little vertical margin.
    public static func panelWorldRect(for cell: LetterCell) -> CGRect {
        let r = cell.rect
        let extra = panelContext * r.width
        let pad = panelVerticalPad * r.height
        return CGRect(x: r.minX - extra, y: r.minY - pad, width: r.width + extra, height: r.height + 2 * pad)
    }

    /// Keep Scribe's chrome stable when the first touch reports the device aspect.
    /// Fit the cell inside a fixed aspect without stretching or clipping its ink.
    public static func scribePanelWorldRect(for cell: LetterCell, hand: WritingHand = .center) -> CGRect {
        let rect = trackpadRect(for: cell, hand: hand)
        let width = max(rect.width, rect.height * TabletMapping.defaultAspect)
        let height = width / TabletMapping.defaultAspect
        return CGRect(x: rect.midX - width / 2, y: rect.midY - height / 2,
                      width: width, height: height)
    }

    /// Cap the screen-point width, shrinking with the canvas while preserving the ink's aspect.
    public static func panelSize(world: CGSize, availableWidth: CGFloat = .infinity) -> CGSize {
        guard world.width > 0, world.height > 0 else { return .zero }
        let width = min(panelWidth, max(0, availableWidth))
        return CGSize(width: width, height: width * world.height / world.width)
    }

    // MARK: Scribe free area

    /// The visible world rect minus the floating chrome at the top and the panel at the
    /// bottom (both in screen points), and `left` screen points at the left edge.
    public static func freeRect(visible: CGRect, magnification m: CGFloat,
                                top: CGFloat, bottom: CGFloat, left: CGFloat = 0) -> CGRect {
        var r = visible
        r.origin.x += left / m
        r.size.width = max(0, r.width - left / m)
        r.origin.y += top / m
        r.size.height = max(0, r.height - (top + bottom) / m)
        return r
    }

    // MARK: Viewport follow

    /// Smallest pan (world units) that brings `target` inside `visible`. A target
    /// larger than `visible` on an axis aligns its leading edge.
    public static func followDelta(target: CGRect, visible: CGRect) -> CGVector {
        func axis(_ lo: CGFloat, _ hi: CGFloat, _ vlo: CGFloat, _ vhi: CGFloat) -> CGFloat {
            if hi - lo > vhi - vlo || lo < vlo { return lo - vlo }
            if hi > vhi { return hi - vhi }
            return 0
        }
        return CGVector(dx: axis(target.minX, target.maxX, visible.minX, visible.maxX),
                        dy: axis(target.minY, target.maxY, visible.minY, visible.maxY))
    }

    /// Scribe: the pan that keeps `caret` inside `free`, resting it a line above the free
    /// area's bottom edge — the panel's top edge, in the layouts that have one. The step is
    /// whole lines, so a new line is one steady glide instead of a jitter per character.
    /// `xInset` pads the caret sideways (screen points, like `followPadding`).
    public static func scribeFollowDelta(caret: CGRect, free: CGRect, lineHeight: CGFloat,
                                         xInset: CGFloat = followPadding) -> CGVector {
        var d = followDelta(target: caret.insetBy(dx: -xInset, dy: 0), visible: free)
        let line = max(lineHeight, 1)
        let past = caret.maxY - (free.maxY - line)
        if past > 0 { d.dy = (past / line).rounded(.up) * line }
        return d
    }

    // MARK: The chase

    /// One frame of the viewport chase: `current` moved the fraction of what is left to
    /// `target` that `dt` buys. First-order, so it never overshoots its target, and
    /// re-aiming between frames is free — the fraction is always of what is still left, so
    /// a new target re-aims the glide in flight instead of restarting it.
    /// Nil when there is nothing to move: within `epsilon` of `target`, or no time passed.
    public static func chaseStep(from current: CGPoint, to target: CGPoint, dt: TimeInterval,
                                 timeConstant: TimeInterval, epsilon: CGFloat = 0.5) -> CGPoint? {
        let dx = target.x - current.x, dy = target.y - current.y
        let distance = hypot(dx, dy)
        guard distance > epsilon, dt > 0, timeConstant > 0 else { return nil }
        let fraction = 1 - exp(-dt / timeConstant)
        return CGPoint(x: current.x + dx * fraction, y: current.y + dy * fraction)
    }
}

/// Sizes of the floating chrome over the canvas, shared by the SwiftUI views that draw it
/// (`ContentView`) and the canvas, which keeps Scribe text clear of it.
public enum FloatingChromeLayout {
    public static let topPadding: CGFloat = 8
    public static let toolBarHeight: CGFloat = 52
    /// The window's top band: everything above the tool bar's bottom edge. Hovering it
    /// shows the traffic lights and the window border; it drags the window.
    public static let topZoneHeight: CGFloat = topPadding + 20
    public static let findBarHeight: CGFloat = 32
    public static let formattingBarHeight: CGFloat = 30
    public static let spacing: CGFloat = 10
    /// Screen points from the top of the canvas to the bottom of the chrome.
    public static func height(findVisible: Bool, formattingVisible: Bool = false) -> CGFloat {
        topPadding + toolBarHeight + (findVisible ? spacing + findBarHeight : 0)
            + (formattingVisible ? spacing + formattingBarHeight : 0)
    }
}
