import XCTest
@testable import CanvasKit

// MARK: - Recording sink for test assertions

final class RecordingSink: PenEventSink {
    var events: [PenEvent] = []

    func handle(_ event: PenEvent) {
        events.append(event)
    }

    var phases: [PenPhase] {
        events.map(\.phase)
    }
}

// MARK: - TabletMapping tests

final class TabletMappingTests: XCTestCase {

    func test_tabletMapping_wideDevice_fitsAspect() {
        // Wide visible rect, narrow trackpad (default 1.6 aspect = wide)
        let wide = CGRect(x: 0, y: 0, width: 1000, height: 100)
        let mapping = TabletMapping(visibleWorldRect: wide, inset: 0)
        let active = mapping.activeRect

        // Active rect should be height-limited and centered
        XCTAssertLessThanOrEqual(active.height, 100)
        XCTAssertGreaterThan(active.width, 0)
        // Check it's centered
        XCTAssertEqual(active.minY + active.height / 2, wide.minY + wide.height / 2)
    }

}

// MARK: - PenKeyMonitor tests

final class PenKeyMonitorTests: XCTestCase {

    func test_penKey_holdMode_followsPressAndRelease() {
        let monitor = PenKeyMonitor(penKey: .space, activation: .hold)
        var transitions: [PenTransition] = []
        monitor.onTransition = { transitions.append($0) }

        // Space down
        monitor.keyDown(keyCode: PenKeyMonitor.spaceKeyCode, isRepeat: false)
        XCTAssertEqual(monitor.isPenDown, true)
        XCTAssertEqual(transitions, [.down])

        // Space up
        transitions.removeAll()
        monitor.keyUp(keyCode: PenKeyMonitor.spaceKeyCode)
        XCTAssertEqual(monitor.isPenDown, false)
        XCTAssertEqual(transitions, [.up])
    }

    func test_penKey_toggleMode_togglesOnPress() {
        let monitor = PenKeyMonitor(penKey: .space, activation: .toggle)
        var transitions: [PenTransition] = []
        monitor.onTransition = { transitions.append($0) }

        // First press
        monitor.keyDown(keyCode: PenKeyMonitor.spaceKeyCode, isRepeat: false)
        XCTAssertEqual(monitor.isPenDown, true)
        XCTAssertEqual(transitions, [.down])

        // Release (no emission)
        transitions.removeAll()
        monitor.keyUp(keyCode: PenKeyMonitor.spaceKeyCode)
        XCTAssertEqual(transitions, [])
        XCTAssertEqual(monitor.isPenDown, true)

        // Second press (toggle off)
        transitions.removeAll()
        monitor.keyDown(keyCode: PenKeyMonitor.spaceKeyCode, isRepeat: false)
        XCTAssertEqual(monitor.isPenDown, false)
        XCTAssertEqual(transitions, [.up])
    }

    func test_penKey_changedWhileDown_cancelsActivePress() {
        let monitor = PenKeyMonitor(penKey: .space, activation: .hold)
        var transitions: [PenTransition] = []
        monitor.onTransition = { transitions.append($0) }

        monitor.keyDown(keyCode: PenKeyMonitor.spaceKeyCode, isRepeat: false)
        XCTAssertEqual(transitions, [.down])

        transitions.removeAll()
        monitor.penKey = .option
        // Changing penKey while down should emit cancelled
        XCTAssertEqual(monitor.isPenDown, false)
        XCTAssertEqual(transitions, [.cancelled])
    }

}

// MARK: - RelativeInputSource tests

final class RelativeInputSourceTests: XCTestCase {

    func test_relativeInput_firstMovement_beginsAtArmingPoint() {
        let source = RelativeInputSource()
        let sink = RecordingSink()
        source.sink = sink

        source.pointerLocation = { CGPoint(x: 10, y: 20) }
        source.penChanged(.down, timestamp: 1.0)
        source.pointerMoved(to: CGPoint(x: 15, y: 25), timestamp: 1.1)

        XCTAssertEqual(sink.phases, [.began, .moved])
        XCTAssertEqual(sink.events[0].point, CGPoint(x: 10, y: 20))
        XCTAssertEqual(sink.events[1].point, CGPoint(x: 15, y: 25))

        sink.events.removeAll()
        source.pointerMoved(to: CGPoint(x: 20, y: 30), timestamp: 1.2)
        XCTAssertEqual(sink.phases, [.moved])
    }

    func test_relativeInput_cancel_endsActiveStroke() {
        let source = RelativeInputSource()
        let sink = RecordingSink()
        source.sink = sink

        source.pointerLocation = { CGPoint(x: 10, y: 20) }
        source.penChanged(.down, timestamp: 1.0)
        source.pointerMoved(to: CGPoint(x: 15, y: 25), timestamp: 1.1)

        sink.events.removeAll()
        source.cancelStroke(timestamp: 1.5)

        XCTAssertEqual(source.isDrawing, false)
        XCTAssertEqual(sink.phases, [.cancelled])
    }

}

// MARK: - TabletInputSource tests

final class TabletInputSourceTests: XCTestCase {

    func test_tabletInput_fingerLiftsMidStroke_endsStroke() {
        let mapping = TabletMapping(visibleWorldRect: CGRect(x: 0, y: 0, width: 100, height: 100), inset: 0)
        let source = TabletInputSource(mapping: mapping)
        let sink = RecordingSink()
        source.sink = sink

        source.penChanged(.down, timestamp: 1.0)
        source.touchesChanged([TouchSample(id: AnyHashable(1), normalized: CGPoint(x: 0.5, y: 0.5))], timestamp: 1.0)

        sink.events.removeAll()
        source.touchesChanged([TouchSample(id: AnyHashable(1), normalized: CGPoint(x: 0.6, y: 0.6))], timestamp: 1.05)

        let hasMoved = sink.phases.contains(.moved)
        XCTAssertTrue(hasMoved)

        sink.events.removeAll()
        source.touchesChanged([], timestamp: 1.1)

        XCTAssertEqual(sink.phases, [.ended])
    }

    private func finger(_ id: Int, _ x: Double, _ y: Double) -> TouchSample {
        TouchSample(id: AnyHashable(id), normalized: CGPoint(x: x, y: y))
    }

    func test_tabletInput_requireLift_ignoresSummoningFingerUntilLiftOrGrace() {
        let source = TabletInputSource(mapping: TabletMapping(visibleWorldRect: CGRect(x: 0, y: 0, width: 100, height: 100), inset: 0))
        let sink = RecordingSink()
        source.sink = sink
        source.penChanged(.down, timestamp: 1.0)

        source.requireLift(at: 1.0)
        source.touchesChanged([finger(1, 0.5, 0.5)], timestamp: 1.1)
        source.touchesChanged([finger(1, 0.6, 0.6)], timestamp: 1.2)
        XCTAssertFalse(source.isDrawing, "the finger that summoned the writing area must not ink")
        source.touchesChanged([], timestamp: 1.3)
        source.touchesChanged([finger(1, 0.5, 0.5)], timestamp: 1.35)
        XCTAssertTrue(source.isDrawing, "a fresh touch after the lift inks")
        source.touchesChanged([], timestamp: 1.4)

        source.requireLift(at: 2.0)
        source.touchesChanged([finger(1, 0.5, 0.5)], timestamp: 2.0 + TabletInputSource.liftGrace + 0.1)
        XCTAssertTrue(source.isDrawing, "a finger landing after the grace period inks without a lift")
    }

    func test_tabletInput_twoFingersWithPenUp_suspendsUntilLift() {
        let source = TabletInputSource(mapping: TabletMapping(visibleWorldRect: CGRect(x: 0, y: 0, width: 100, height: 100), inset: 0))
        let sink = RecordingSink()
        source.sink = sink

        source.touchesChanged([finger(1, 0.5, 0.5)], timestamp: 1.0)
        source.touchesChanged([finger(1, 0.5, 0.5), finger(2, 0.3, 0.3)], timestamp: 1.05)

        XCTAssertTrue(source.isSuspended)
        XCTAssertNil(source.hoverPoint)

        sink.events.removeAll()
        source.touchesChanged([], timestamp: 1.1)
        XCTAssertFalse(source.isSuspended)
        XCTAssertEqual(sink.phases, [])

        source.touchesChanged([finger(1, 0.7, 0.7)], timestamp: 1.15)
        XCTAssertFalse(source.isSuspended)
        XCTAssertFalse(source.isDrawing, "pen is up")
        XCTAssertNotNil(source.hoverPoint)
    }

    func test_tabletInput_penDownWithTwoContacts_usesHighestContact() {
        let source = TabletInputSource(mapping: TabletMapping(visibleWorldRect: CGRect(x: 0, y: 0, width: 100, height: 100), inset: 0))
        let sink = RecordingSink()
        source.sink = sink

        source.touchesChanged([finger(1, 0.5, 0.1)], timestamp: 1.0)
        source.touchesChanged([finger(1, 0.5, 0.1), finger(2, 0.5, 0.8)], timestamp: 1.02)
        XCTAssertTrue(source.isSuspended)

        source.penChanged(.down, timestamp: 1.05)

        XCTAssertFalse(source.isSuspended)
        XCTAssertEqual(sink.phases, [], "armed, not drawing, until the finger moves")

        source.touchesChanged([finger(1, 0.5, 0.1), finger(2, 0.6, 0.8)], timestamp: 1.1)
        XCTAssertTrue(source.isDrawing)
        XCTAssertEqual(sink.phases, [.began])
        XCTAssertLessThan(sink.events.last?.point.y ?? 100, 50, "uses the upper contact (world y is down)")
    }

    func test_tabletInput_newFingerAfterLift_startsNewStroke() {
        let mapping = TabletMapping(visibleWorldRect: CGRect(x: 0, y: 0, width: 100, height: 100), inset: 0)
        let source = TabletInputSource(mapping: mapping)
        let sink = RecordingSink()
        source.sink = sink

        source.penChanged(.down, timestamp: 1.0)
        source.touchesChanged([TouchSample(id: AnyHashable(1), normalized: CGPoint(x: 0.2, y: 0.2))], timestamp: 1.0)

        // First stroke at one point
        XCTAssertEqual(sink.phases, [.began])

        sink.events.removeAll()
        // Lift and touch elsewhere with different id
        source.touchesChanged([], timestamp: 1.05)

        source.touchesChanged([TouchSample(id: AnyHashable(2), normalized: CGPoint(x: 0.8, y: 0.8))], timestamp: 1.1)

        // Should have ended first stroke and begun second at new location
        let phases = sink.phases
        XCTAssertTrue(phases.contains(.ended))
        XCTAssertTrue(phases.contains(.began))

        // Find the began event and check it's at the new location
        if let beganIdx = phases.lastIndex(of: .began) {
            let beganEvent = sink.events[beganIdx]
            let newPoint = mapping.worldPoint(normalized: CGPoint(x: 0.8, y: 0.8))
            XCTAssertEqual(beganEvent.point.x, newPoint.x, accuracy: 1)
            XCTAssertEqual(beganEvent.point.y, newPoint.y, accuracy: 1)
        }
    }

}

// MARK: - Additional coverage

final class PenKeyModifierTests: XCTestCase {

    func test_penKey_cancelWhileModifierHeld_requiresFreshPress() {
        let monitor = PenKeyMonitor(penKey: .option, activation: .hold)
        var transitions: [PenTransition] = []
        monitor.onTransition = { transitions.append($0) }

        monitor.flagsChanged(option: true, function: false)
        monitor.cancel() // e.g. window resigned key while Option held
        monitor.flagsChanged(option: false, function: false) // stale release ignored
        XCTAssertEqual(transitions, [.down, .cancelled])
        XCTAssertFalse(monitor.isPenDown)
    }

}

// MARK: - InputMode
