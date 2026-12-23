import AppKit

/// Tablet mode: the whole trackpad maps to the visible canvas region.
///
/// Pure core (`touchesChanged`, `penChanged`) is unit-testable with
/// `TouchSample`s; `activate(in:)` wires touches and the cursor lock.
///
/// Rules:
/// - The first touching finger is tracked by identity.
/// - Finger down while the pen is down → `.began`; pen goes down while the finger
///   is down → `.began` at the hover point.
/// - Finger lift → `.ended`, even if the pen key is still down.
/// - A different finger landing never connects to the previous stroke.
/// - Two or more touches with the pen up → `.cancelled`; drawing is suspended
///   until all fingers lift (two-finger navigation).
/// - A finger landing in one of `buttonZones` never draws. A quick tap there (lifted
///   soon, barely moved) calls `onZoneTap` with the zone's index; held or dragged, the
///   zone under the finger when it lifts is the one called. Lifting anywhere else calls nothing.
/// - With `swipes` to recognize, a second finger landing before the first has clearly been writing
///   makes the touch a multi-finger one: it never inks (a stroke is held back for its first moment)
///   until all fingers lift, and moving the same way it calls `onSwipe` once.
/// - Fingers of one hand land close together; a contact farther off than `fingerSpan`, or one the
///   system calls resting, is a palm and is left out.
/// - With the pen down, extra contacts (a thumb or palm brushing the pad while
///   a key is pressed) are ignored: the tracked finger keeps drawing, or the
///   highest contact takes over (palms rest low on the pad).
public final class TabletInputSource: PenInputSource {
    public weak var sink: PenEventSink?
    public private(set) var isDrawing = false
    public private(set) var isPenDown = false

    /// Updated by `CanvasView` whenever the viewport scrolls, zooms or resizes.
    /// Device aspect is updated from incoming touch samples.
    public var mapping: TabletMapping
    /// Mapped world point of the tracked finger, nil when no single finger is down.
    public private(set) var hoverPoint: CGPoint?
    /// True while 2+ fingers are (or were, until all lift) on the trackpad.
    public private(set) var isSuspended = false
    /// Called when hoverPoint / isSuspended / isDrawing change (overlay redraw).
    public var onStateChange: (() -> Void)?
    /// Normalized trackpad rects (origin bottom-left) reserved as buttons.
    public var buttonZones: [CGRect] = []
    /// Called with the index of the zone tapped.
    public var onZoneTap: ((Int) -> Void)?
    /// The zone lifting the finger now would call.
    private(set) var activeZone: Int? { didSet { if activeZone != oldValue { onActiveZoneChange?(oldValue, activeZone) } } }
    var onActiveZoneChange: ((_ old: Int?, _ new: Int?) -> Void)?
    /// The swipes to recognize; others are left alone.
    var swipes: Set<WritingSwipe> = []
    var onSwipe: ((WritingSwipe) -> Void)?
    /// A second finger landing within this long of the first, or before the first moved
    /// `writingTravel`, makes a multi-finger touch; later ones are a palm or thumb brushing the pad.
    static let swipeLandingTime: TimeInterval = 0.25
    static let writingTravel: CGFloat = 0.05
    /// Farthest a finger lands from its neighbor, in points on the pad (about 45 mm). A palm is farther.
    static let fingerSpan: CGFloat = 128
    /// The same in trackpad widths, for a pad of unknown size.
    static let fingerSpanFraction: CGFloat = 0.35
    /// A stroke is held back this long, or until it moved this far, in case more fingers are landing.
    static let inkHoldTime: TimeInterval = 0.05
    static let inkHoldTravel: CGFloat = 0.02
    /// Wait this long for a third finger before taking two as the whole swipe.
    static let swipeSettleTime: TimeInterval = 0.05
    /// Travel that makes a swipe, in trackpad widths.
    static let swipeTravel: CGFloat = 0.07
    /// Enough for a quick flick whose fingers already lifted.
    static let flickTravel: CGFloat = 0.04
    static let toggleTapDuration: TimeInterval = 0.4
    static let toggleTapTravel: CGFloat = 0.04

    public init(mapping: TabletMapping) {
        self.mapping = mapping
    }

    private weak var view: CanvasView?
    private var trackedID: AnyHashable?
    /// Latest contacts, so pressing the pen key can re-evaluate a suspension.
    private var lastTouching: [TouchSample] = []
    /// Set when the pen goes down under a finger that is already resting on the
    /// pad: the stroke starts only once that finger actually moves, so toggling
    /// the pen never stamps a dot at the resting position.
    private var armedAt: CGPoint?
    /// The first finger down: where, when, and the farthest it has been from there.
    private var first: (id: AnyHashable, start: CGPoint, time: TimeInterval, travel: CGFloat)?
    /// A multi-finger touch, until all fingers lift. `done`: it made its swipe, or can't.
    private var multi: (began: TimeInterval, starts: [AnyHashable: CGPoint], last: [AnyHashable: CGPoint], done: Bool)?
    /// Contacts that brushed the pad while another finger was writing: never ink, even once alone.
    private var ignored: Set<AnyHashable> = []
    /// Where each finger of the last touch was, and when they had all lifted.
    private var lifted: (positions: [AnyHashable: CGPoint], time: TimeInterval)?
    private var positions: [AnyHashable: CGPoint] = [:]
    /// After several fingers lift, the system can still report one of them as down, once, and may never
    /// report its lift. A contact this soon after the lift, where a finger just was, is that echo.
    static let echoTime: TimeInterval = 0.08
    static let echoDistance: CGFloat = 0.08
    /// The start of a stroke not sent yet: another finger may still be landing.
    private var held: [(point: CGPoint, time: TimeInterval)] = []
    /// Mapped fingers to show: the tracked one, or each finger of a multi-finger touch.
    var hoverPoints: [CGPoint] {
        multi == nil ? hoverPoint.map { [$0] } ?? [] : multiTouches.map { mapping.worldPoint(normalized: $0.normalized) }
    }
    /// The fingers of a multi-finger touch, until they lift.
    var multiTouches: [TouchSample] { multi == nil ? [] : lastTouching }
    /// A multi-finger touch began, dropping any stroke its first finger had started.
    var onMultiTouch: (() -> Void)?
    private static let armDistance: CGFloat = 0.015
    /// The tracked finger landed in a button zone: which, where and when, until it lifts.
    /// `canHold` is false for a finger already down when the writing area appeared: lifting it is no choice.
    private var zoneTouch: (zone: Int, start: CGPoint, time: TimeInterval, canHold: Bool)? { didSet { updateActiveZone() } }
    private var lastFinger: CGPoint? { didSet { updateActiveZone() } }
    /// Ignore ink from the finger that was on the pad when the writing area was summoned:
    /// until all fingers lift, or a finger lands `liftGrace` after `requireLift`.
    private var liftRequiredAt: TimeInterval?
    static let liftGrace: TimeInterval = 0.5

    /// Call when the writing area appears: ink waits for the summoning finger to leave.
    public func requireLift(at timestamp: TimeInterval) { liftRequiredAt = timestamp }

    // MARK: Lifecycle

    public func activate(in view: CanvasView) {
        self.view = view
        reset()
    }

    public func deactivate() {
        cancelStroke(timestamp: ProcessInfo.processInfo.systemUptime)
        view = nil
        notifying { reset(); isPenDown = false }
    }

    private func reset() {
        lastTouching = []
        trackedID = nil
        hoverPoint = nil
        isSuspended = false
        armedAt = nil
        zoneTouch = nil
        lastFinger = nil
        first = nil
        multi = nil
        held = []
    }

    private func updateActiveZone() {
        guard let touch = zoneTouch, let p = lastFinger, buttonZones.indices.contains(touch.zone) else { return activeZone = nil }
        // Barely moved: still the zone it landed in, even across a border.
        if hypot(p.x - touch.start.x, p.y - touch.start.y) <= Self.toggleTapTravel { return activeZone = touch.zone }
        activeZone = touch.canHold ? zone(at: p) : nil
    }

    private func zone(at p: CGPoint) -> Int? {
        buttonZones.firstIndex { $0.insetBy(dx: -0.001, dy: -0.001).contains(p) }
    }

    // MARK: Pen

    public func penChanged(_ transition: PenTransition, timestamp: TimeInterval) {
        notifying {
            switch transition {
            case .down:
                isPenDown = true
                if isSuspended, !lastTouching.isEmpty {
                    // Pen intent beats a stale multi-touch suspension.
                    isSuspended = false
                    trackedID = nil
                    process(lastTouching, timestamp, arming: true)
                } else if hoverPoint != nil, !isSuspended, !isDrawing, zoneTouch == nil {
                    armedAt = lastTouching.first { $0.id == trackedID }?.normalized
                }
            case .up:
                isPenDown = false
                armedAt = nil
                if isDrawing { finish(.ended, timestamp) }
            case .cancelled:
                isPenDown = false
                armedAt = nil
                if isDrawing { finish(.cancelled, timestamp) }
            }
        }
    }

    public func cancelStroke(timestamp: TimeInterval) {
        notifying { if isDrawing { finish(.cancelled, timestamp) } }
    }

    // MARK: Touches

    /// All currently touching fingers (empty when all lifted).
    public func touchesChanged(_ touching: [TouchSample], timestamp: TimeInterval) {
        #if DEBUG
        TrackpadLog.touches(touching, timestamp: timestamp)
        #endif
        notifying { process(touching, timestamp) }
        #if DEBUG
        TrackpadLog.state(fingers: hoverPoints.count, drawing: isDrawing, multi: multi != nil)
        #endif
    }

    private func process(_ allTouching: [TouchSample], _ timestamp: TimeInterval, arming: Bool = false) {
        ignored.formIntersection(allTouching.map(\.id))
        ignoreEchoes(in: allTouching, timestamp)
        let allTouching = droppingPalms(from: allTouching.filter {
            !ignored.contains($0.id) && (!$0.isResting || $0.id == trackedID)
        }, timestamp)
        // The lift of a multi-finger touch went missing: these are new fingers.
        if multi != nil, !allTouching.isEmpty, Set(allTouching.map(\.id)).isDisjoint(with: lastTouching.map(\.id)) { reset() }
        lastTouching = allTouching
        let aspect = mapping.deviceAspect
        for t in allTouching { mapping.setDeviceSize(t.deviceSize) }
        if mapping.deviceAspect != aspect { TabletMapping.lastAspect = mapping.deviceAspect }
        if let at = liftRequiredAt, allTouching.isEmpty || timestamp - at > Self.liftGrace { liftRequiredAt = nil }
        if trackMultiTouch(allTouching, timestamp) { return }
        var touching = allTouching
        if touching.count > 1, isPenDown {
            let keep = touching.first { $0.id == trackedID } ?? touching.max { $0.normalized.y < $1.normalized.y }!
            touching = [keep]
            isSuspended = false
        }
        switch touching.count {
        case 0:
            if isDrawing { finish(.ended, timestamp) }
            let tapped = zoneTouch.flatMap { touch -> Int? in
                touch.canHold || timestamp - touch.time <= Self.toggleTapDuration ? activeZone : nil
            }
            reset()
            if let tapped { onZoneTap?(tapped) }
        case 1:
            guard !isSuspended else { return }
            let finger = touching[0]
            let p = mapping.worldPoint(normalized: finger.normalized)
            if trackedID == finger.id {
                hoverPoint = p
                lastFinger = finger.normalized
                if zoneTouch != nil { return }
                if isDrawing {
                    move(to: p, timestamp)
                } else if let a = armedAt, isPenDown {
                    let dx = finger.normalized.x - a.x, dy = finger.normalized.y - a.y
                    if (dx * dx + dy * dy).squareRoot() > Self.armDistance {
                        armedAt = nil
                        begin(at: p, timestamp)
                    }
                }
            } else {
                if isDrawing { finish(.ended, timestamp) }
                trackedID = finger.id
                hoverPoint = p
                lastFinger = finger.normalized
                armedAt = nil
                zoneTouch = nil
                if let zone = zone(at: finger.normalized) {
                    zoneTouch = (zone, finger.normalized, timestamp, liftRequiredAt == nil)
                } else if isPenDown {
                    if arming { armedAt = finger.normalized } else { begin(at: p, timestamp) }
                }
            }
        default:
            if isDrawing { finish(.cancelled, timestamp) }
            isSuspended = true
            trackedID = nil
            hoverPoint = nil
            zoneTouch = nil
        }
    }

    private func ignoreEchoes(in touching: [TouchSample], _ timestamp: TimeInterval) {
        if touching.isEmpty {
            if !positions.isEmpty { lifted = (positions, timestamp) }
            positions = [:]
            return
        }
        if let lifted, positions.isEmpty, lifted.positions.count > 1, timestamp - lifted.time < Self.echoTime {
            ignored.formUnion(touching.filter { t in
                lifted.positions.values.contains { reach(from: $0, to: t.normalized) < Self.echoDistance }
            }.map(\.id))
        }
        for t in touching where !ignored.contains(t.id) { positions[t.id] = t.normalized }
    }

    /// `touching` without contacts too far from the fingers to be one; those stay ignored until they
    /// lift. The fingers are the ones already writing or swiping, else the highest contact (palms
    /// rest low) and those near it.
    private func droppingPalms(from touching: [TouchSample], _ timestamp: TimeInterval) -> [TouchSample] {
        guard !swipes.isEmpty, touching.count > 1 else { return touching }
        let anchor = touching.first { t in
            if let multi { return multi.starts[t.id] != nil }
            return isDrawing && t.id == first?.id && first!.travel > Self.writingTravel
        } ?? touching.max { $0.normalized.y < $1.normalized.y }!
        var near = [anchor], far = touching.filter { $0.id != anchor.id }
        while let i = far.firstIndex(where: { t in near.contains { isFingerDistance($0, t) } }) { near.append(far.remove(at: i)) }
        guard !far.isEmpty else { return touching }
        ignored.formUnion(far.map(\.id))
        if let id = trackedID, ignored.contains(id) {
            if isDrawing { finish(.cancelled, timestamp) } // the palm landed first
            trackedID = nil
            hoverPoint = nil
            armedAt = nil
            zoneTouch = nil
        }
        return near
    }

    private func isFingerDistance(_ a: TouchSample, _ b: TouchSample) -> Bool {
        let widths = reach(from: a.normalized, to: b.normalized)
        return a.deviceSize.width > 0 ? widths * a.deviceSize.width <= Self.fingerSpan : widths <= Self.fingerSpanFraction
    }

    /// True while the fingers on the pad are a multi-finger touch: they mean nothing else.
    private func trackMultiTouch(_ touching: [TouchSample], _ timestamp: TimeInterval) -> Bool {
        guard !swipes.isEmpty || multi != nil else { return false }
        if touching.isEmpty {
            guard multi != nil else { return false }
            recognizeSwipe(travel: Self.flickTravel)
            reset()
            return true
        }
        if multi == nil {
            if touching.count == 1 {
                let t = touching[0]
                if let f = first, f.id == t.id { first?.travel = max(f.travel, reach(from: f.start, to: t.normalized)) }
                else { first = (t.id, t.normalized, timestamp, 0) }
                return false
            }
            if let f = first, isDrawing, timestamp - f.time > Self.swipeLandingTime, f.travel > Self.writingTravel,
               touching.contains(where: { $0.id == f.id }) {
                ignored.formUnion(touching.map(\.id).filter { $0 != f.id })
                lastTouching = touching.filter { $0.id == f.id }
                return false
            }
            if isDrawing { finish(.cancelled, timestamp) }
            multi = (timestamp, [:], [:], liftRequiredAt != nil)
            trackedID = nil
            hoverPoint = nil
            armedAt = nil
            zoneTouch = nil
            lastFinger = nil
            onMultiTouch?()
        }
        guard var m = multi else { return true }
        for t in touching {
            if m.starts[t.id] == nil {
                guard timestamp - m.began <= Self.swipeLandingTime else { continue }
                m.starts[t.id] = first?.id == t.id ? first!.start : t.normalized
            }
            m.last[t.id] = t.normalized
        }
        multi = m
        if timestamp - m.began >= Self.swipeSettleTime { recognizeSwipe(travel: Self.swipeTravel) }
        return true
    }

    /// Distance in trackpad widths, so it means the same in every direction.
    private func reach(from a: CGPoint, to b: CGPoint) -> CGFloat {
        hypot(b.x - a.x, (b.y - a.y) / mapping.deviceAspect)
    }

    private func recognizeSwipe(travel: CGFloat) {
        guard let m = multi, !m.done else { return }
        let moves = m.starts.map { id, start -> CGVector in
            let last = m.last[id] ?? start
            return CGVector(dx: last.x - start.x, dy: (last.y - start.y) / mapping.deviceAspect)
        }
        let mean = CGVector(dx: moves.reduce(0) { $0 + $1.dx } / CGFloat(moves.count),
                            dy: moves.reduce(0) { $0 + $1.dy } / CGFloat(moves.count))
        let length = hypot(mean.dx, mean.dy)
        guard length >= travel,
              // A resting palm or a pinch doesn't move along with the rest.
              moves.allSatisfy({ ($0.dx * mean.dx + $0.dy * mean.dy) / length >= travel / 2 }),
              let made = WritingSwipe(fingers: moves.count, dx: mean.dx, dy: mean.dy), swipes.contains(made) else { return }
        multi?.done = true
        onSwipe?(made)
    }

    // MARK: Emission

    private func begin(at p: CGPoint, _ t: TimeInterval) {
        guard liftRequiredAt == nil else { return }
        isDrawing = true
        if swipes.isEmpty || (first?.travel ?? 0) >= Self.inkHoldTravel { emit(.began, p, t) } else { held = [(p, t)] }
    }

    private func move(to p: CGPoint, _ t: TimeInterval) {
        guard let start = held.first else { return emit(.moved, p, t) }
        held.append((p, t))
        if t - start.time >= Self.inkHoldTime || (first?.travel ?? 1) >= Self.inkHoldTravel { sendHeld() }
    }

    private func sendHeld() {
        let points = held
        held = []
        for (i, e) in points.enumerated() { emit(i == 0 ? .began : .moved, e.point, e.time) }
    }

    private func finish(_ phase: PenPhase, _ t: TimeInterval) {
        if !held.isEmpty {
            guard phase == .ended else { held = []; isDrawing = false; return }
            sendHeld()
        }
        isDrawing = false
        emit(phase, hoverPoint ?? .zero, t)
    }

    private func emit(_ phase: PenPhase, _ p: CGPoint, _ t: TimeInterval) {
        sink?.handle(PenEvent(phase: phase, point: p, timestamp: t))
    }

    /// Runs `body`, then fires `onStateChange` if anything the overlay shows changed.
    private func notifying(_ body: () -> Void) {
        let before = (hoverPoints, isSuspended, isDrawing, mapping)
        body()
        if before.0 != hoverPoints || before.1 != isSuspended || before.2 != isDrawing || before.3 != mapping {
            onStateChange?()
        }
    }
}
