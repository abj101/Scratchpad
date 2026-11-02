import XCTest
@testable import CanvasKit

final class SelectionTests: XCTestCase {

    func step(_ um: UndoManager, _ body: () -> Void) {
        um.beginUndoGrouping()
        body()
        um.endUndoGrouping()
    }

    // MARK: - Model: allIDs and contains

    func test_documentSelection_mixedObjects_exposesOnlyInk() {
        let model = CanvasModel()
        let stroke = Stroke(points: [StrokePoint(x: 150, y: 150, t: 0)], color: .black, width: 2)
        let body = TextBlock(origin: .zero, width: 100, height: 100)
        model.add(stroke)
        model.addTextBlock(body)
        let selection = SelectionController(model: model, includesTextBlocks: false)

        selection.pointerDown(at: CGPoint(x: 50, y: 50), extend: false, hitRadius: 1)
        selection.pointerDragged(to: CGPoint(x: 100, y: 100))
        XCTAssertTrue(selection.selection.isEmpty)
        selection.cancelDrag()

        selection.selectAll()
        XCTAssertEqual(selection.selection, [stroke.id])
        selection.deleteSelection()
        XCTAssertTrue(model.strokes.isEmpty)
        XCTAssertEqual(model.textBlocks.map(\.id), [body.id])
    }

    // MARK: - Model: hitObject

    func test_hitObject_overlappingTextBlocks_returnsTopmost() {
        let um = UndoManager()
        um.groupsByEvent = false
        let model = CanvasModel(undoManager: um)
        let t1 = TextBlock(origin: CGPoint(x: 0, y: 0), width: 100, height: 100)
        let t2 = TextBlock(origin: CGPoint(x: 10, y: 10), width: 100, height: 100)
        step(um) { model.addTextBlock(t1); model.addTextBlock(t2) }

        let hitID = model.hitObject(at: CGPoint(x: 50, y: 50), radius: 1)
        XCTAssertEqual(hitID, t2.id)
    }

    // MARK: - Model: objects(in:)

    func test_objectsInRect_strokeSegmentCrossesRect_includesStroke() {
        let um = UndoManager()
        um.groupsByEvent = false
        let model = CanvasModel(undoManager: um)
        let stroke = Stroke(
            points: [
                StrokePoint(x: -50, y: -50, t: 0),
                StrokePoint(x: 50, y: 50, t: 0.1)
            ],
            color: .black,
            width: 1
        )
        step(um) { model.add(stroke) }

        let result = model.objects(in: CGRect(x: 0, y: 0, width: 10, height: 10))
        XCTAssertEqual(result, [stroke.id])
    }

    // MARK: - Model: translate

    func test_selectionTranslate_undo_restoresPositions() {
        let um = UndoManager()
        um.groupsByEvent = false
        let model = CanvasModel(undoManager: um)
        let stroke = Stroke(
            points: [StrokePoint(x: 0, y: 0, t: 0)],
            color: .black,
            width: 1
        )
        step(um) { model.add(stroke) }
        step(um) { model.translate(ids: [stroke.id], by: CGVector(dx: 5, dy: 5)) }

        um.undo()
        XCTAssertEqual(model.strokes[0].points[0].x, 0)
        XCTAssertEqual(model.strokes[0].points[0].y, 0)
    }

    // MARK: - Model: delete

    func test_selectionDelete_undo_restoresOriginalIndices() {
        let um = UndoManager()
        um.groupsByEvent = false
        let model = CanvasModel(undoManager: um)
        let s1 = Stroke(points: [StrokePoint(x: 0, y: 0, t: 0)], color: .black, width: 1)
        let s2 = Stroke(points: [StrokePoint(x: 10, y: 10, t: 0)], color: .black, width: 1)
        let s3 = Stroke(points: [StrokePoint(x: 20, y: 20, t: 0)], color: .black, width: 1)
        step(um) { model.add(s1); model.add(s2); model.add(s3) }
        step(um) { model.delete(ids: [s2.id]) }

        XCTAssertEqual(model.strokes.count, 2)
        XCTAssertEqual(model.strokes[0].id, s1.id)
        XCTAssertEqual(model.strokes[1].id, s3.id)

        um.undo()
        XCTAssertEqual(model.strokes.count, 3)
        XCTAssertEqual(model.strokes[0].id, s1.id)
        XCTAssertEqual(model.strokes[1].id, s2.id)
        XCTAssertEqual(model.strokes[2].id, s3.id)
    }

    // MARK: - Model: bringToFront

    func test_bringToFront_multipleObjects_preservesRelativeOrder() {
        let um = UndoManager()
        um.groupsByEvent = false
        let model = CanvasModel(undoManager: um)
        let s1 = Stroke(points: [StrokePoint(x: 0, y: 0, t: 0)], color: .black, width: 1)
        let s2 = Stroke(points: [StrokePoint(x: 10, y: 10, t: 0)], color: .black, width: 1)
        let s3 = Stroke(points: [StrokePoint(x: 20, y: 20, t: 0)], color: .black, width: 1)
        step(um) { model.add(s1); model.add(s2); model.add(s3) }
        step(um) { model.bringToFront(ids: [s1.id, s2.id]) }

        XCTAssertEqual(model.strokes[0].id, s3.id)
        XCTAssertEqual(model.strokes[1].id, s1.id)
        XCTAssertEqual(model.strokes[2].id, s2.id)
    }

    // MARK: - SelectionController: pointer selection

    func test_selection_shiftClick_togglesObject() {
        let um = UndoManager()
        um.groupsByEvent = false
        let model = CanvasModel(undoManager: um)
        let s1 = Stroke(points: [StrokePoint(x: 50, y: 50, t: 0)], color: .black, width: 2)
        let s2 = Stroke(points: [StrokePoint(x: 100, y: 100, t: 0)], color: .black, width: 2)
        step(um) { model.add(s1); model.add(s2) }

        let controller = SelectionController(model: model)
        controller.pointerDown(at: CGPoint(x: 50, y: 50), extend: false, hitRadius: 5)
        XCTAssertEqual(controller.selection, [s1.id])

        controller.pointerDown(at: CGPoint(x: 100, y: 100), extend: true, hitRadius: 5)
        XCTAssertEqual(controller.selection, [s1.id, s2.id])

        controller.pointerDown(at: CGPoint(x: 50, y: 50), extend: true, hitRadius: 5)
        XCTAssertEqual(controller.selection, [s2.id])
    }

    // MARK: - SelectionController: dragging and moving

    func test_selectionDrag_pointerUp_commitsTranslation() {
        let um = UndoManager()
        um.groupsByEvent = false
        let model = CanvasModel(undoManager: um)
        let stroke = Stroke(
            points: [StrokePoint(x: 50, y: 50, t: 0)],
            color: .black,
            width: 2
        )
        step(um) { model.add(stroke) }

        let controller = SelectionController(model: model)
        controller.pointerDown(at: CGPoint(x: 50, y: 50), extend: false, hitRadius: 5)
        controller.pointerDragged(to: CGPoint(x: 100, y: 100))
        step(um) { controller.pointerUp(at: CGPoint(x: 100, y: 100)) }

        XCTAssertEqual(model.strokes[0].points[0].x, 100)
        XCTAssertEqual(model.strokes[0].points[0].y, 100)
        XCTAssertTrue(um.canUndo)
    }

    // MARK: - SelectionController: marquee selection

    func test_marquee_shiftDrag_extendsSelection() {
        let um = UndoManager()
        um.groupsByEvent = false
        let model = CanvasModel(undoManager: um)
        let s1 = Stroke(points: [StrokePoint(x: 25, y: 25, t: 0)], color: .black, width: 1)
        let s2 = Stroke(points: [StrokePoint(x: 75, y: 75, t: 0)], color: .black, width: 1)
        step(um) { model.add(s1); model.add(s2) }

        let controller = SelectionController(model: model)
        controller.pointerDown(at: CGPoint(x: 0, y: 0), extend: false, hitRadius: 0)
        controller.pointerDragged(to: CGPoint(x: 50, y: 50))

        XCTAssertEqual(controller.selection, [s1.id])
        controller.pointerUp(at: CGPoint(x: 50, y: 50))

        controller.pointerDown(at: CGPoint(x: 50, y: 50), extend: true, hitRadius: 0)
        controller.pointerDragged(to: CGPoint(x: 100, y: 100))

        XCTAssertTrue(controller.selection.contains(s1.id))
        XCTAssertTrue(controller.selection.contains(s2.id))
    }

    func test_marquee_cancel_restoresPreviousSelection() {
        let um = UndoManager()
        um.groupsByEvent = false
        let model = CanvasModel(undoManager: um)
        let s1 = Stroke(points: [StrokePoint(x: 50, y: 50, t: 0)], color: .black, width: 2)
        step(um) { model.add(s1) }

        let controller = SelectionController(model: model)
        controller.pointerDown(at: CGPoint(x: 50, y: 50), extend: false, hitRadius: 5)
        XCTAssertEqual(controller.selection, [s1.id])

        controller.pointerDown(at: CGPoint(x: 0, y: 0), extend: true, hitRadius: 0)
        controller.pointerDragged(to: CGPoint(x: 100, y: 100))

        controller.cancelDrag()
        XCTAssertEqual(controller.selection, [s1.id])
        XCTAssertNil(controller.marqueeRect)
    }

    // MARK: - Invalidation

    /// Removing a selected object must still repaint where its outline was drawn.
    func test_selectionPrune_removedObjects_invalidatesTheirBounds() {
        let um = UndoManager()
        um.groupsByEvent = false
        let model = CanvasModel(undoManager: um)
        let a = Stroke(points: [StrokePoint(x: 0, y: 0, t: 0), StrokePoint(x: 10, y: 0, t: 0)], color: .black, width: 1)
        let b = Stroke(points: [StrokePoint(x: 200, y: 0, t: 0), StrokePoint(x: 210, y: 0, t: 0)], color: .black, width: 1)
        step(um) { model.add(a); model.add(b) }
        let selection = SelectionController(model: model)
        selection.select([a.id, b.id])
        var dirty = CGRect.null
        selection.onChange = { dirty = dirty.union($0) }
        step(um) { model.remove(ids: [b.id]) }
        selection.pruneMissing()
        XCTAssertTrue(dirty.contains(b.bounds), "stale outline around the removed stroke must be invalidated")
    }
}

import XCTest
@testable import CanvasKit

final class ResizeTests: XCTestCase {

    func step(_ um: UndoManager, _ body: () -> Void) {
        um.beginUndoGrouping()
        body()
        um.endUndoGrouping()
    }

    // MARK: - Model: scale

    func test_scale_undo_restoresOriginalStrokes() {
        let um = UndoManager()
        um.groupsByEvent = false
        let model = CanvasModel(undoManager: um)
        let originalPoints = [StrokePoint(x: 0, y: 0, t: 0), StrokePoint(x: 10, y: 10, t: 0.1)]
        let stroke = Stroke(points: originalPoints, color: .black, width: 2)
        step(um) { model.add(stroke) }

        let from = CGRect(x: 0, y: 0, width: 10, height: 10)
        let to = CGRect(x: 0, y: 0, width: 20, height: 20)
        step(um) { model.scale(ids: [stroke.id], from: from, to: to) }

        let scaled = model.strokes[0]
        XCTAssertEqual(scaled.points[1].x, 20, accuracy: 0.001)

        um.undo()
        let restored = model.strokes[0]
        XCTAssertEqual(restored.points[0].x, 0, accuracy: 0.001)
        XCTAssertEqual(restored.points[0].y, 0, accuracy: 0.001)
        XCTAssertEqual(restored.points[1].x, 10, accuracy: 0.001)
        XCTAssertEqual(restored.points[1].y, 10, accuracy: 0.001)
        XCTAssertEqual(restored.width, 2, accuracy: 0.001)
    }

    // MARK: - Selection: resizing drag

    func test_resize_dragCorner_preservesAspectRatio() {
        let um = UndoManager()
        um.groupsByEvent = false
        let model = CanvasModel(undoManager: um)
        let stroke = Stroke(
            points: [StrokePoint(x: 0, y: 0, t: 0), StrokePoint(x: 100, y: 50, t: 0.1)],
            color: .black,
            width: 1
        )
        step(um) { model.add(stroke) }

        let selection = SelectionController(model: model)
        selection.select([stroke.id])

        let bounds = selection.selectionBounds
        selection.pointerDown(at: CGPoint(x: bounds.minX, y: bounds.minY), extend: false, hitRadius: 5)

        let originalAspectRatio = bounds.width / bounds.height

        // Drag to scale up
        selection.pointerDragged(to: CGPoint(x: bounds.minX - 100, y: bounds.minY - 50))

        if let (_, live) = selection.liveResize {
            let liveAspectRatio = live.width / live.height
            XCTAssertEqual(liveAspectRatio, originalAspectRatio, accuracy: 0.001)
        }
    }

    func test_resize_pointerUp_commitsTransform() {
        let um = UndoManager()
        um.groupsByEvent = false
        let model = CanvasModel(undoManager: um)
        let stroke = Stroke(
            points: [StrokePoint(x: 0, y: 0, t: 0), StrokePoint(x: 100, y: 100, t: 0.1)],
            color: .black,
            width: 2
        )
        step(um) { model.add(stroke) }

        let selection = SelectionController(model: model)
        selection.select([stroke.id])

        let bounds = selection.selectionBounds
        selection.pointerDown(at: CGPoint(x: bounds.minX, y: bounds.minY), extend: false, hitRadius: 5)

        let originalPoints = model.strokes[0].points
        selection.pointerDragged(to: CGPoint(x: bounds.minX - 100, y: bounds.minY - 100))
        step(um) { selection.pointerUp(at: CGPoint(x: bounds.minX - 100, y: bounds.minY - 100)) }

        let scaled = model.strokes[0].points
        XCTAssertNotEqual(scaled, originalPoints)
        XCTAssertNil(selection.liveResize)
    }

    func test_resize_cancel_restoresOriginalGeometry() {
        let um = UndoManager()
        um.groupsByEvent = false
        let model = CanvasModel(undoManager: um)
        let stroke = Stroke(
            points: [StrokePoint(x: 0, y: 0, t: 0), StrokePoint(x: 100, y: 100, t: 0.1)],
            color: .black,
            width: 2
        )
        step(um) { model.add(stroke) }

        let selection = SelectionController(model: model)
        selection.select([stroke.id])

        let bounds = selection.selectionBounds
        let originalPoints = model.strokes[0].points
        selection.pointerDown(at: CGPoint(x: bounds.minX, y: bounds.minY), extend: false, hitRadius: 5)
        selection.pointerDragged(to: CGPoint(x: bounds.minX - 100, y: bounds.minY - 100))
        selection.cancelDrag()

        XCTAssertEqual(model.strokes[0].points, originalPoints)
        XCTAssertNil(selection.liveResize)
    }

    // MARK: - expandHit hook

    func test_expandHit_zoneStroke_selectsWholeZone() {
        let um = UndoManager()
        um.groupsByEvent = false
        let model = CanvasModel(undoManager: um)

        let stroke1 = Stroke(points: [StrokePoint(x: 0, y: 0, t: 0), StrokePoint(x: 10, y: 10, t: 0.1)], color: .black, width: 2)
        let stroke2 = Stroke(points: [StrokePoint(x: 15, y: 15, t: 0), StrokePoint(x: 25, y: 25, t: 0.1)], color: .black, width: 2)
        let stroke3 = Stroke(points: [StrokePoint(x: 100, y: 100, t: 0), StrokePoint(x: 110, y: 110, t: 0.1)], color: .black, width: 2)
        step(um) { model.add(stroke1); model.add(stroke2); model.add(stroke3) }

        let selection = SelectionController(model: model)
        var zoneID: UUID?

        // Group strokes into zones
        let strokes = [stroke1, stroke2, stroke3]
        var zones = DrawingZones.grouping(strokes)
        zoneID = zones.first?.id
        model.drawingZones = zones

        // Set up expandHit hook to return zone members
        selection.expandHit = { id in
            guard let zones = model.drawingZones else { return [id] }
            if let zone = zones.first(where: { $0.strokeIDs.contains(id) }) {
                return zone.strokeIDs
            }
            return [id]
        }

        // Click on stroke1, which is in a zone with stroke2
        selection.pointerDown(at: CGPoint(x: 5, y: 5), extend: false, hitRadius: 5)

        // Both strokes should be selected
        XCTAssertTrue(selection.selection.contains(stroke1.id))
        XCTAssertTrue(selection.selection.contains(stroke2.id))
        XCTAssertFalse(selection.selection.contains(stroke3.id))
    }
}
