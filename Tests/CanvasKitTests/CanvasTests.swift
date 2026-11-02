import XCTest
@testable import CanvasKit

final class CanvasKitTests: XCTestCase {

    func test_canvasView_layoutSelected_usesCorrectCoordinateOrigin() {
        let settings = CanvasSettings()
        let canvas = CanvasView(model: CanvasModel(), settings: settings)
        let document = CanvasView(model: CanvasModel(), settings: settings, layout: .document)

        XCTAssertEqual(canvas.worldToView(.zero), CGPoint(x: CanvasView.documentSize / 2, y: CanvasView.documentSize / 2))
        XCTAssertEqual(document.worldToView(.zero), .zero)
        let rect = CGRect(x: -20, y: 35, width: 100, height: 80)
        XCTAssertEqual(document.worldRect(for: document.viewRect(for: rect)), rect)
    }

    // MARK: - Stroke Codable

    func test_stroke_encodedAndDecoded_preservesProperties() throws {
        let original = Stroke(
            id: UUID(),
            points: [
                StrokePoint(x: 10, y: 20, t: 0),
                StrokePoint(x: 30, y: 40, t: 0.1),
                StrokePoint(x: 50, y: 60, t: 0.2)
            ],
            color: .blue,
            width: 2.5
        )

        let encoded = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(Stroke.self, from: encoded)

        XCTAssertEqual(original, decoded)
    }

    // MARK: - Stroke bounds

    func test_strokeBounds_nonzeroWidth_includesHalfWidth() {
        let stroke = Stroke(
            points: [
                StrokePoint(x: 0, y: 0, t: 0),
                StrokePoint(x: 10, y: 10, t: 0.1)
            ],
            color: .black,
            width: 4
        )

        let bounds = stroke.bounds
        // Should include half width (2) plus slack (2) = 4 padding on each side
        XCTAssertTrue(bounds.width > 10, "Bounds width should exceed stroke extent")
        XCTAssertTrue(bounds.height > 10, "Bounds height should exceed stroke extent")
    }

    // MARK: - CanvasModel

    func test_undo_removedStroke_restoresOriginalIndex() {
        let model = CanvasModel()
        model.undoManager.groupsByEvent = false

        let stroke1 = Stroke(points: [StrokePoint(x: 0, y: 0, t: 0)], color: .black, width: 2)
        let stroke2 = Stroke(points: [StrokePoint(x: 10, y: 10, t: 0)], color: .blue, width: 2)
        let stroke3 = Stroke(points: [StrokePoint(x: 20, y: 20, t: 0)], color: .red, width: 2)

        model.undoManager.beginUndoGrouping()
        model.add(stroke1)
        model.undoManager.endUndoGrouping()

        model.undoManager.beginUndoGrouping()
        model.add(stroke2)
        model.undoManager.endUndoGrouping()

        model.undoManager.beginUndoGrouping()
        model.add(stroke3)
        model.undoManager.endUndoGrouping()

        XCTAssertEqual(model.strokes.count, 3)

        model.undoManager.beginUndoGrouping()
        model.remove(ids: [stroke2.id])
        model.undoManager.endUndoGrouping()

        XCTAssertEqual(model.strokes.count, 2)

        model.undoManager.undo()

        XCTAssertEqual(model.strokes.count, 3)
        XCTAssertEqual(model.strokes[1].id, stroke2.id)
    }

    // MARK: - ToolController

    func test_pen_dragged_addsStroke() {
        let model = CanvasModel()
        let settings = CanvasSettings()
        settings.tool = .pen
        settings.color = .red
        settings.width = 3.5

        let controller = ToolController(model: model, settings: settings)
        controller.smoothingEnabled = false

        let pt1 = CGPoint(x: 0, y: 0)
        let pt2 = CGPoint(x: 10, y: 10)
        let pt3 = CGPoint(x: 20, y: 20)
        let pt4 = CGPoint(x: 30, y: 30)
        let pt5 = CGPoint(x: 40, y: 40)
        let pt6 = CGPoint(x: 50, y: 50)

        let t0 = ProcessInfo.processInfo.systemUptime

        controller.handle(PenEvent(phase: .began, point: pt1, timestamp: t0))
        controller.handle(PenEvent(phase: .moved, point: pt2, timestamp: t0 + 0.1))
        controller.handle(PenEvent(phase: .moved, point: pt3, timestamp: t0 + 0.2))
        controller.handle(PenEvent(phase: .moved, point: pt4, timestamp: t0 + 0.3))
        controller.handle(PenEvent(phase: .moved, point: pt5, timestamp: t0 + 0.4))
        controller.handle(PenEvent(phase: .moved, point: pt6, timestamp: t0 + 0.5))
        controller.handle(PenEvent(phase: .ended, point: pt6, timestamp: t0 + 0.5))

        XCTAssertEqual(model.strokes.count, 1)
        let stroke = model.strokes[0]
        XCTAssertEqual(stroke.color, .red)
        XCTAssertEqual(stroke.width, 3.5)
        XCTAssertGreaterThanOrEqual(stroke.points.count, 5)
    }

    func test_eraser_cancelled_preservesStroke() {
        let model = CanvasModel()
        let settings = CanvasSettings()
        settings.tool = .eraser
        settings.width = 100 // disc covers the whole stroke

        let stroke = Stroke(
            points: [
                StrokePoint(x: 0, y: 0, t: 0),
                StrokePoint(x: 10, y: 10, t: 0.1)
            ],
            color: .black,
            width: 2
        )
        model.add(stroke)

        let controller = ToolController(model: model, settings: settings)
        let t0 = ProcessInfo.processInfo.systemUptime

        controller.handle(PenEvent(phase: .began, point: CGPoint(x: 0, y: 0), timestamp: t0))

        XCTAssertTrue(controller.pendingErase.contains(stroke.id))
        XCTAssertEqual(model.strokes.count, 1)

        controller.handle(PenEvent(phase: .cancelled, point: CGPoint(x: 0, y: 0), timestamp: t0))

        XCTAssertTrue(controller.pendingErase.isEmpty)
        XCTAssertEqual(model.strokes.count, 1)
    }

    func test_eraser_undo_restoresStrokeInOneStep() {
        let model = CanvasModel()
        model.undoManager.groupsByEvent = false
        let settings = CanvasSettings()
        let stroke = Stroke(points: [StrokePoint(x: 0, y: 0, t: 0), StrokePoint(x: 10, y: 10, t: 0.1)], color: .black, width: 2)

        model.undoManager.beginUndoGrouping()
        model.add(stroke)
        model.undoManager.endUndoGrouping()

        settings.tool = .eraser
        settings.width = 100 // disc covers the whole stroke, so it is fully erased
        let controller = ToolController(model: model, settings: settings)
        model.undoManager.beginUndoGrouping()
        controller.handle(PenEvent(phase: .began, point: .zero, timestamp: 0))
        controller.handle(PenEvent(phase: .ended, point: .zero, timestamp: 0))
        model.undoManager.endUndoGrouping()
        XCTAssertEqual(model.strokes.count, 0)

        model.undoManager.undo()
        XCTAssertEqual(model.strokes.map(\.id), [stroke.id])
        model.undoManager.redo()
        XCTAssertTrue(model.strokes.isEmpty)
        model.undoManager.undo()
        model.undoManager.undo()
        XCTAssertTrue(model.strokes.isEmpty, "second undo removes the drawn stroke")
    }

    func test_eraser_crossingStroke_removesOnlyIntersectingPart() {
        let model = CanvasModel()
        let settings = CanvasSettings()
        settings.tool = .eraser
        settings.width = 10 // disc radius 5: the middle goes, the two ends stay

        let stroke = Stroke(points: [
            StrokePoint(x: 0, y: 0, t: 0),
            StrokePoint(x: 20, y: 0, t: 0.1),
            StrokePoint(x: 40, y: 0, t: 0.2),
        ], color: .black, width: 2)
        model.add(stroke)

        let controller = ToolController(model: model, settings: settings)
        let t0 = ProcessInfo.processInfo.systemUptime
        controller.handle(PenEvent(phase: .began, point: CGPoint(x: 20, y: 0), timestamp: t0))
        controller.handle(PenEvent(phase: .ended, point: CGPoint(x: 20, y: 0), timestamp: t0))

        XCTAssertFalse(model.contains(id: stroke.id), "the original whole stroke is gone")
        XCTAssertEqual(model.strokes.count, 2, "the two ends survive as separate pieces")
        let runs = model.strokes.map { $0.points.map(\.x) }.sorted { ($0.first ?? 0) < ($1.first ?? 0) }
        XCTAssertEqual(runs, [[0], [40]])
    }
}

import XCTest
@testable import CanvasKit

final class LODTests: XCTestCase {
    private func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }

    private func distance(_ p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        guard len2 > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = min(max(((p.x - a.x) * dx + (p.y - a.y) * dy) / len2, 0), 1)
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }

    private func noisyStroke(count: Int = 200) -> Stroke {
        var rng = SystemRandomNumberGenerator()
        var x = 0.0, y = 0.0
        let pts = (0..<count).map { i -> StrokePoint in
            x += 1; y += Double.random(in: -0.8...0.8, using: &rng)
            return StrokePoint(x: x, y: y, t: Double(i))
        }
        return Stroke(points: pts, color: .black, width: 2)
    }

    // MARK: Redraw on zoom

    /// Zooming rescales existing tiles, so a magnification change that keeps the
    /// grid step and LOD level must still repaint the visible region once.
}

import AppKit
import XCTest
@testable import CanvasKit

final class MouseDrawingTests: XCTestCase {

    func test_trackpadPress_absoluteAndWritingModes_drawsStroke() throws {
        for mode in [InputMode.tablet, .write, .scribe] {
            let settings = CanvasSettings()
            let model = CanvasModel()
            let scrollView = CanvasScrollView(model: model, settings: settings)
            scrollView.frame = CGRect(x: 0, y: 0, width: 560, height: 680)
            scrollView.tile()
            let view = scrollView.canvasView
            settings.handwritingToText = mode == .scribe
            settings.inputMode = mode
            view.toolController.smoothingEnabled = false
            func touch(_ x: CGFloat, _ time: TimeInterval) {
                view.handleTouches([TouchSample(id: 1, normalized: CGPoint(x: x, y: 0.5))], timestamp: time)
            }
            func click(_ type: NSEvent.EventType, _ time: TimeInterval) throws -> NSEvent {
                try XCTUnwrap(NSEvent.mouseEvent(with: type, location: .zero,
                    modifierFlags: [], timestamp: time, windowNumber: 0, context: nil,
                    eventNumber: 0, clickCount: 1, pressure: 1))
            }
            touch(0.4, 1)
            XCTAssertNil(view.toolController.liveStroke)
            view.mouseDown(with: try click(.leftMouseDown, 2))
            XCTAssertTrue(settings.penIsDown, "Press in \(mode)")
            // Absolute input waits for deliberate movement before laying ink.
            touch(0.6, 3)
            XCTAssertNotNil(view.toolController.liveStroke, "Stroke starts in \(mode)")
            touch(0.65, 3.5)
            XCTAssertGreaterThan(view.toolController.liveStroke?.points.count ?? 0, 1, "Movement in \(mode)")
            view.mouseUp(with: try click(.leftMouseUp, 4))
            XCTAssertFalse(settings.penIsDown)
            XCTAssertNil(view.toolController.liveStroke)
            XCTAssertEqual(model.strokes.count, mode == .tablet ? 1 : 0)
            touch(0.7, 5)
            XCTAssertNil(view.toolController.liveStroke, "Release stops ink in \(mode)")
            view.mouseDown(with: try click(.leftMouseDown, 6))
            touch(0.8, 7)
            XCTAssertNotNil(view.toolController.liveStroke)
            view.cancelGesture()
            XCTAssertFalse(settings.penIsDown)
            XCTAssertNil(view.toolController.liveStroke)
        }
    }

    func test_toggleStroke_switchingInputMode_commitsStroke() throws {
        let settings = CanvasSettings()
        settings.activation = .toggle
        let model = CanvasModel()
        let view = CanvasView(model: model, settings: settings)
        view.toolController.smoothingEnabled = false
        view.relativeSource.pointerLocation = { CGPoint(x: 10, y: 10) }

        let key = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
            modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil,
            characters: " ", charactersIgnoringModifiers: " ", isARepeat: false,
            keyCode: PenKeyMonitor.spaceKeyCode))
        view.keyDown(with: key)
        view.relativeSource.pointerMoved(to: CGPoint(x: 20, y: 10), timestamp: 1.1)
        XCTAssertNotNil(view.toolController.liveStroke)

        settings.inputMode = .tablet

        let stroke = try XCTUnwrap(model.strokes.first)
        XCTAssertTrue(model.allIDs.contains(stroke.id))
        XCTAssertEqual(model.hitObject(at: CGPoint(x: 15, y: 10), radius: 2), stroke.id)
        view.selection.pointerDown(at: CGPoint(x: 15, y: 10), extend: false, hitRadius: 2)
        XCTAssertEqual(view.selection.selection, [stroke.id])
        view.selection.deleteSelection()
        XCTAssertFalse(model.contains(id: stroke.id))
        XCTAssertNil(view.toolController.liveStroke)
    }

}

import XCTest
@testable import CanvasKit

final class StrokeModelerTests: XCTestCase {
    /// Deterministic pseudo-noise in -1...1.
    private func noise(_ i: Int) -> Double {
        let x = sin(Double(i) * 12.9898 + 78.233) * 43758.5453
        return (x - x.rounded(.down)) * 2 - 1
    }

    /// A 100 Hz horizontal drag at 100 pt/s with perpendicular noise.
    private func noisyLine(count: Int = 60, amplitude: Double = 1.5) -> [(p: CGPoint, t: Double)] {
        (0..<count).map { i in
            (CGPoint(x: 10 + Double(i), y: 50 + noise(i) * amplitude), Double(i) * 0.01)
        }
    }

    private func run(_ input: [(p: CGPoint, t: Double)], params: StrokeModelerParams = .default) -> [ModeledPoint] {
        var m = StrokeModeler(params: params)
        var out = m.begin(input[0].p, t: input[0].t)
        for s in input.dropFirst().dropLast() { out += m.update(s.p, t: s.t) }
        out += m.end(input.last!.p, t: input.last!.t)
        return out
    }

}

import XCTest
@testable import CanvasKit

final class ColorCodeTests: XCTestCase {

    func test_colorSlots_savingOneSlot_preservesOtherSlots() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = CanvasSettings()
        let persistence = SettingsPersistence(settings: settings, defaults: defaults)
        settings.savedColors[1] = try XCTUnwrap(RGBA(colorCode: "#123456"))
        settings.savedColors[4] = try XCTUnwrap(RGBA(colorCode: "rgba(255, 0, 0, 0.5)"))
        settings.savedColors[1] = try XCTUnwrap(RGBA(colorCode: "#ABCDEF"))
        let restored = CanvasSettings()
        let restoredPersistence = SettingsPersistence(settings: restored, defaults: defaults)
        XCTAssertEqual(restored.savedColors, settings.savedColors)
        XCTAssertEqual(restored.savedColors[1]?.hexCode, "#ABCDEF")
        XCTAssertNil(restored.savedColors[0])
        XCTAssertNil(restored.savedColors[2])
        XCTAssertNil(restored.savedColors[3])
        withExtendedLifetime((persistence, restoredPersistence)) {}
    }

    func test_colorSlots_invalidStoredCount_keepsEmptySlots() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(try JSONEncoder().encode([RGBA.black]), forKey: "settings.savedColors")
        let settings = CanvasSettings()
        let persistence = SettingsPersistence(settings: settings, defaults: defaults)
        XCTAssertEqual(settings.savedColors.count, 5)
        XCTAssertTrue(settings.savedColors.allSatisfy { $0 == nil })
        withExtendedLifetime(persistence) {}
    }

}

import AppKit
import XCTest
@testable import CanvasKit

import AppKit
import XCTest
@testable import CanvasKit

final class WidthShortcutTests: XCTestCase {
    private func key(_ value: String, type: NSEvent.EventType = .keyDown, repeatKey: Bool = false) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
                                      timestamp: 1, windowNumber: 0, context: nil,
                                      characters: value, charactersIgnoringModifiers: value,
                                      isARepeat: repeatKey, keyCode: value == "e" ? 14 : 0))
    }

    private func scroll(_ delta: Int32) throws -> NSEvent {
        let cg = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .line,
                                      wheelCount: 1, wheel1: delta, wheel2: 0, wheel3: 0))
        return try XCTUnwrap(NSEvent(cgEvent: cg))
    }

    func test_toolMenus_openInAbsoluteModes_suspendTabletInput() throws {
        for mode in [InputMode.tablet, .write, .scribe] {
            let settings = CanvasSettings()
            settings.handwritingToText = mode == .scribe
            let model = CanvasModel()
            let view = CanvasView(model: model, settings: settings)
            settings.inputMode = mode
            defer { settings.inputMode = .pen }
            for shortcut in ["w", "e"] {
                try view.keyDown(with: key(shortcut))
                XCTAssertFalse(view.isCursorLocked, "Menu in \(mode)")
                XCTAssertTrue(view.currentCursor() === NSCursor.arrow)
                view.handleTouches([TouchSample(id: 1, normalized: CGPoint(x: 0.4, y: 0.5))], timestamp: 1)
                let pen = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
                    modifierFlags: [], timestamp: 2, windowNumber: 0, context: nil,
                    characters: " ", charactersIgnoringModifiers: " ", isARepeat: false,
                    keyCode: PenKeyMonitor.spaceKeyCode))
                view.keyDown(with: pen)
                view.handleTouches([TouchSample(id: 1, normalized: CGPoint(x: 0.8, y: 0.5))], timestamp: 3)
                XCTAssertFalse(settings.penIsDown)
                XCTAssertNil(view.toolController.liveStroke)
                XCTAssertTrue(model.strokes.isEmpty)
                try view.keyUp(with: key(shortcut, type: .keyUp))
                XCTAssertEqual(settings.inputMode, mode)
            }
        }
    }
}

import AppKit
import XCTest
@testable import CanvasKit

final class ZoomLimitTests: XCTestCase {
    func test_zoom_commandsAndRestoredViewport_respectLimits() {
        let view = CanvasScrollView(model: CanvasModel(), settings: CanvasSettings())
        view.frame = CGRect(x: 0, y: 0, width: 560, height: 680)
        view.tile()
        // AppKit uses these same bounds for pinch magnification.
        XCTAssertEqual(view.minMagnification, 0.25)
        XCTAssertEqual(view.maxMagnification, 4)
        for _ in 0..<30 { view.zoomOut() }
        XCTAssertEqual(view.magnification, 0.25)
        for _ in 0..<30 { view.zoomIn() }
        XCTAssertEqual(view.magnification, 4)
        view.setViewport(Viewport(magnification: 0.01))
        XCTAssertEqual(view.magnification, 0.25)
        view.setViewport(Viewport(magnification: 20))
        XCTAssertEqual(view.magnification, 4)
        view.zoomToActualSize()
        XCTAssertEqual(view.magnification, 1)
    }

}
