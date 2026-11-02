import XCTest
@testable import CanvasKit

@MainActor final class PerformanceTests: XCTestCase {
    private func stroke(_ pts: [(Double, Double)], width: Double = 2.5) -> Stroke {
        Stroke(points: pts.enumerated().map { StrokePoint(x: $1.0, y: $1.1, t: Double($0)) }, color: .black, width: width)
    }

    // MARK: Drag timing

    private func makeCanvas(strokes count: Int, spread: Double = 1) -> (CanvasScrollView, CanvasModel, NSWindow) {
        var rng = SystemRandomNumberGenerator()
        var strokes: [Stroke] = []
        for _ in 0..<count {
            let cx = Double.random(in: -1500...1500, using: &rng) * spread, cy = Double.random(in: -1000...1000, using: &rng) * spread
            var x = cx, y = cy
            let pts = (0..<30).map { i -> (Double, Double) in
                x += Double.random(in: -6...6, using: &rng); y += Double.random(in: -6...6, using: &rng)
                return (x, y)
            }
            strokes.append(stroke(pts))
        }
        let model = CanvasModel(strokes: strokes)
        let settings = CanvasSettings()
        settings.tool = .pointer
        let scroll = CanvasScrollView(model: model, settings: settings)
        scroll.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
        let window = makeOffscreenWindow(for: scroll)

        scroll.layoutSubtreeIfNeeded()
        scroll.centerOn(world: .zero)
        window.orderFrontRegardless()
        scroll.displayIfNeeded()
        return (scroll, model, window)
    }

    private func makeDocument(strokes: [Stroke]) -> (CanvasScrollView, CanvasModel, NSWindow) {
        let model = CanvasModel(strokes: strokes, layout: .document)
        let settings = CanvasSettings()
        settings.tool = .pointer
        let scroll = CanvasScrollView(model: model, settings: settings, layout: .document)
        scroll.frame = NSRect(x: 0, y: 0, width: 900, height: 760)
        let window = makeOffscreenWindow(for: scroll)

        scroll.tile()
        scroll.layoutSubtreeIfNeeded()
        window.orderFrontRegardless()
        scroll.displayIfNeeded()
        return (scroll, model, window)
    }

    func test_movePreview_documentSelection_managesPreviewLayers() {
        let strokes = (0..<50).map { i in
            let x = Double(60 + (i % 10) * 24)
            let y = Double(DocumentLayout.topInset) + 30 + Double(i / 10) * 24
            return stroke([(x, y), (x + 8, y + 6)])
        }
        let (scroll, model, window) = makeDocument(strokes: strokes)
        defer { window.close() }
        let canvas = scroll.canvasView
        let overlay: InkOverlayView = try! XCTUnwrap(canvas.inkOverlayView)
        XCTAssertTrue(canvas.subviews.last === overlay)
        XCTAssertNil(overlay.hitTest(NSPoint(x: 100, y: 120)))
        canvas.settings.tool = Tool.pointer
        XCTAssertTrue(canvas.hitTest(NSPoint(x: 100, y: 120)) === canvas.documentBodyView?.textView)
        canvas.settings.tool = Tool.pointer

        let base = overlay.layer?.sublayers?.count ?? 0
        let ids = Set(model.strokes.prefix(10).map(\.id))
        canvas.selection.select(ids)
        let bounds = canvas.selection.selectionBounds
        let start = CGPoint(x: bounds.midX, y: bounds.midY)
        canvas.selection.pointerDown(at: start, extend: false, hitRadius: 6)
        canvas.selection.pointerDragged(to: CGPoint(x: start.x + 40, y: start.y + 10))
        XCTAssertEqual(overlay.layer?.sublayers?.count ?? 0, base + 1)
        canvas.selection.pointerDragged(to: CGPoint(x: start.x + 80, y: start.y + 20))
        XCTAssertEqual(overlay.layer?.sublayers?.count ?? 0, base + 1)
        canvas.selection.cancelDrag()
        XCTAssertEqual(overlay.layer?.sublayers?.count ?? 0, base)

        canvas.selection.pointerDown(at: start, extend: false, hitRadius: 6)
        canvas.selection.pointerDragged(to: CGPoint(x: start.x + 40, y: start.y + 10))
        canvas.selection.pointerUp(at: CGPoint(x: start.x + 40, y: start.y + 10))
        XCTAssertEqual(overlay.layer?.sublayers?.count ?? 0, base)
        XCTAssertEqual(model.strokes[0].bounds.minX, strokes[0].bounds.minX + 40, accuracy: 1e-9)
        XCTAssertEqual(model.strokes[0].bounds.minY, strokes[0].bounds.minY + 10, accuracy: 1e-9)
    }

    func test_documentOverlay_twoThousandStrokes_rendersInk() throws {
        let strokes = (0..<2_000).map { i -> Stroke in
            let x = Double(40 + (i % 40) * 16)
            let y = Double(DocumentLayout.topInset) + 16 + Double(i / 40) * 10
            return stroke([(x, y), (x + 6, y + 4), (x + 10, y + 1)])
        }
        let (scroll, model, window) = makeDocument(strokes: strokes)
        defer { window.close() }
        let overlay: InkOverlayView = try XCTUnwrap(scroll.canvasView.inkOverlayView)
        XCTAssertEqual(model.strokes.count, 2_000)

        let oldHeight = scroll.canvasView.frame.height
        scroll.centerOnDocument(worldY: oldHeight + scroll.contentView.bounds.height)
        XCTAssertEqual(scroll.canvasView.frame.height, oldHeight)
        XCTAssertEqual(overlay.frame, scroll.canvasView.bounds)
    }

    func test_movePreview_canvasSelection_managesPreviewLayers() {
        let (scroll, model, window) = makeCanvas(strokes: 50)
        defer { window.close() }
        let canvas = scroll.canvasView
        let base = canvas.layer?.sublayers?.count ?? 0
        let ids = Set(model.strokes.prefix(10).map(\.id))
        canvas.selection.select(ids)
        let b = canvas.selection.selectionBounds
        let start = CGPoint(x: b.midX, y: b.midY)
        canvas.selection.pointerDown(at: start, extend: false, hitRadius: 6)
        XCTAssertEqual(canvas.layer?.sublayers?.count ?? 0, base)
        canvas.selection.pointerDragged(to: CGPoint(x: start.x + 40, y: start.y + 10))
        XCTAssertEqual(canvas.layer?.sublayers?.count ?? 0, base + 1)
        canvas.selection.pointerDragged(to: CGPoint(x: start.x + 80, y: start.y + 20))
        XCTAssertEqual(canvas.layer?.sublayers?.count ?? 0, base + 1)
        canvas.selection.cancelDrag()
        XCTAssertEqual(canvas.layer?.sublayers?.count ?? 0, base)
        XCTAssertEqual(canvas.selection.selectionBounds, b)

        let before = model.strokes[0].bounds
        canvas.selection.pointerDown(at: start, extend: false, hitRadius: 6)
        canvas.selection.pointerDragged(to: CGPoint(x: start.x + 40, y: start.y + 10))
        canvas.selection.pointerUp(at: CGPoint(x: start.x + 40, y: start.y + 10))
        XCTAssertEqual(canvas.layer?.sublayers?.count ?? 0, base)
        let moved = model.strokes[0].bounds, expected = before.offsetBy(dx: 40, dy: 10)
        XCTAssertEqual(moved.minX, expected.minX, accuracy: 1e-9)
        XCTAssertEqual(moved.minY, expected.minY, accuracy: 1e-9)
        XCTAssertEqual(moved.width, expected.width, accuracy: 1e-9)
        XCTAssertEqual(moved.height, expected.height, accuracy: 1e-9)
        XCTAssertEqual(model.undoManager.undoActionName, "Move")
    }

}
