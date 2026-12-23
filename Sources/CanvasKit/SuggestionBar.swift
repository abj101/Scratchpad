import AppKit

/// The top edge of the writing panel: a mark for text or math, then the last letter's other readings
/// to pick from (tapped on the same spot of the trackpad, or clicked), or a short notice.
/// Placed by `WritingPanelView`; only the readings take clicks.
public final class SuggestionBar: NSView {
    static let fontSize: CGFloat = 15
    private static let insetX: CGFloat = 18
    private static let previewPadX: CGFloat = 6

    /// The target's recent committed words.
    var context: String? { didSet { if context != oldValue { update(contextChanged: true) } } }
    /// The word being written, as it will be typed (may carry a leading space).
    var preview: String? { didSet { if preview != oldValue { update(previewChanged: true) } } }
    /// A short notice replacing the text, e.g. a failed recognition.
    var message: String? {
        didSet {
            guard message != oldValue else { return }
            update()
            onChoicesChange?()
            if message != nil { shake() }
        }
    }

    /// The model's best guesses for the last letter or symbol, most likely first.
    var candidates: [String] = [] { didSet { if candidates != oldValue { rebuildCandidates(); onChoicesChange?() } } }
    /// The candidates showing: a notice takes their place.
    var choices: [String] { message == nil ? candidates : [] }
    var onChoicesChange: (() -> Void)?
    /// The candidate under a finger on the trackpad.
    var touchedChoice: Int? { didSet { updateCandidateHover() } }
    /// Which kind of writing is on. Only a mark: a swipe, ⌃M or the menu switches it.
    var mathOn = false { didSet { if mathOn != oldValue { updateMark() } } }
    private let mark = NSImageView()
    /// Called with the chosen candidate.
    var onSelect: ((String) -> Void)?
    private var candidateLayers: [CATextLayer] = []
    private var hoveredCandidate: Int? { didSet { updateCandidateHover() } }

    private let font = NSFont.systemFont(ofSize: SuggestionBar.fontSize)
    private let contextLayer = CATextLayer()
    private let previewLayer = CATextLayer()
    private let highlightLayer = CALayer()
    private let messageLayer = CATextLayer()
    /// Soft gray behind the candidate under the pointer or finger.
    private let hoverLayer = CALayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        // The canvas is always light; match it.
        appearance = NSAppearance(named: .aqua)
        wantsLayer = true
        guard let layer else { return }
        highlightLayer.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.14).cgColor
        highlightLayer.opacity = 0
        hoverLayer.backgroundColor = NSColor(white: 0, alpha: 0.07).cgColor
        hoverLayer.opacity = 0
        hoverLayer.cornerRadius = 8
        hoverLayer.actions = ["position": NSNull(), "bounds": NSNull()]
        for text in [contextLayer, previewLayer, messageLayer] {
            text.font = font
            text.fontSize = font.pointSize
            text.truncationMode = .start
        }
        contextLayer.alignmentMode = .right
        contextLayer.foregroundColor = NSColor(white: 0.1, alpha: 0.55).cgColor
        previewLayer.foregroundColor = NSColor(white: 0.1, alpha: 1).cgColor
        messageLayer.alignmentMode = .center
        messageLayer.truncationMode = .end
        [hoverLayer, highlightLayer, contextLayer, previewLayer, messageLayer].forEach(layer.addSublayer)
        mark.imageScaling = .scaleNone
        addSubview(mark)
        updateMark()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public override var isFlipped: Bool { true }
    /// The candidate under `point` (bar coordinates); the whole height counts.
    private func candidate(at point: NSPoint) -> String? {
        candidateIndex(at: point).map { choices[$0] }
    }

    private func candidateIndex(at point: NSPoint) -> Int? {
        WritingLayout.suggestionCells(choices.count, in: bounds).firstIndex { $0.contains(point) }
    }

    private func updateMark() {
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            .applying(.init(paletteColors: [mathOn ? .controlAccentColor : NSColor(white: 0, alpha: 0.35)]))
        mark.image = NSImage(systemSymbolName: mathOn ? "function" : "textformat",
                             accessibilityDescription: mathOn ? "Math" : "Text")?.withSymbolConfiguration(config)
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, candidate(at: convert(point, from: superview)) != nil else { return nil }
        return self
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero,
                                      options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                      owner: self, userInfo: nil))
    }

    public override func mouseMoved(with event: NSEvent) {
        hoveredCandidate = candidateIndex(at: convert(event.locationInWindow, from: nil))
    }

    public override func mouseExited(with event: NSEvent) { hoveredCandidate = nil }

    public override func mouseDown(with event: NSEvent) {
        if let label = candidate(at: convert(event.locationInWindow, from: nil)) { onSelect?(label) }
    }

    private func rebuildCandidates() {
        candidateLayers.forEach { $0.removeFromSuperlayer() }
        hoveredCandidate = nil
        candidateLayers = candidates.map { label in
            let text = CATextLayer()
            text.font = font
            text.fontSize = font.pointSize
            text.string = label
            text.alignmentMode = .center
            // The panel is always light; resolve to dark ink before storing it in the layer.
            text.foregroundColor = NSColor(white: 0.1, alpha: 1).cgColor
            text.contentsScale = window?.backingScaleFactor ?? 2
            layer?.addSublayer(text)
            return text
        }
        update()
    }

    private func updateCandidateHover() {
        guard let index = touchedChoice ?? hoveredCandidate, choices.indices.contains(index) else {
            hoverLayer.opacity = 0
            return
        }
        hoverLayer.frame = WritingLayout.suggestionCells(choices.count, in: bounds)[index].insetBy(dx: 4, dy: 6)
        hoverLayer.opacity = 1
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 2
        for text in [contextLayer, previewLayer, messageLayer] { text.contentsScale = scale }
    }

    func layout(in frame: CGRect) {
        guard frame != self.frame else { return }
        self.frame = frame
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        update()
        CATransaction.commit()
    }

    // MARK: Content

    private var lineHeight: CGFloat { ceil(font.ascender - font.descender + font.leading) }

    private func width(of text: String) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    /// Frame of the preview word in bar coordinates (where a finished word lands); the
    /// right end of the text area when there is none.
    var previewTextRect: CGRect {
        let y = (bounds.height - lineHeight) / 2
        guard let word = trimmedPreview else {
            return CGRect(x: bounds.maxX - Self.insetX, y: y, width: 0, height: lineHeight)
        }
        let w = min(width(of: word), bounds.width - 2 * Self.insetX)
        return CGRect(x: bounds.maxX - Self.insetX - w, y: y, width: w, height: lineHeight)
    }

    private var trimmedPreview: String? {
        guard let p = preview?.trimmingCharacters(in: .whitespaces), !p.isEmpty else { return nil }
        return p
    }

    private func update(contextChanged: Bool = false, previewChanged: Bool = false) {
        guard bounds.width > 0 else { return }
        let showMessage = message != nil
        let showCandidates = !showMessage && !candidates.isEmpty
        let word = showCandidates ? nil : trimmedPreview
        let y = (bounds.height - lineHeight) / 2
        let left = bounds.width * WritingLayout.modeMarkFraction
        mark.frame = CGRect(x: 0, y: 0, width: left, height: bounds.height)

        messageLayer.string = message
        messageLayer.foregroundColor = NSColor.systemOrange.cgColor
        messageLayer.frame = CGRect(x: left, y: y, width: max(0, bounds.width - left - Self.insetX), height: lineHeight)
        messageLayer.opacity = showMessage ? 1 : 0

        if contextChanged { contextLayer.add(Self.fade, forKey: "contents") }
        if previewChanged, word != nil { previewLayer.add(Self.fade, forKey: "contents") }

        let previewRect = previewTextRect
        let space = word == nil ? 0 : width(of: " ") + Self.previewPadX
        contextLayer.string = context
        contextLayer.foregroundColor = NSColor(white: 0.1, alpha: 0.55).cgColor
        contextLayer.alignmentMode = .right
        contextLayer.frame = CGRect(x: left, y: y, width: max(0, previewRect.minX - space - left), height: lineHeight)
        contextLayer.opacity = showMessage || showCandidates ? 0 : 1
        layoutCandidates(visible: showCandidates, y: y)

        previewLayer.string = word
        previewLayer.frame = previewRect
        previewLayer.opacity = showMessage || word == nil ? 0 : 1
        highlightLayer.frame = previewRect.insetBy(dx: -Self.previewPadX, dy: -3)
        highlightLayer.cornerRadius = highlightLayer.frame.height / 2
        highlightLayer.opacity = showMessage || word == nil ? 0 : 1
    }

    private func layoutCandidates(visible: Bool, y: CGFloat) {
        for (text, cell) in zip(candidateLayers, WritingLayout.suggestionCells(candidates.count, in: bounds)) {
            text.frame = CGRect(x: cell.minX, y: y, width: cell.width, height: lineHeight)
            text.opacity = visible ? 1 : 0
        }
        updateCandidateHover()
    }

    private static var fade: CATransition {
        let t = CATransition()
        t.type = .fade
        t.duration = 0.18
        return t
    }

    // MARK: Animations

    /// The macOS "nope" shake.
    private func shake() {
        guard !Self.reduceMotion, let layer else { return }
        let shake = CAKeyframeAnimation(keyPath: "transform.translation.x")
        shake.values = [0, -8, 7, -5, 3, -1, 0]
        shake.duration = 0.4
        shake.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(shake, forKey: "shake")
    }

    static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
}
