import XCTest
@testable import CanvasKit

@MainActor final class PerformanceTests: XCTestCase {
    private func stroke(_ pts: [(Double, Double)], width: Double = 2.5) -> Stroke {
        Stroke(points: pts.enumerated().map { StrokePoint(x: $1.0, y: $1.1, t: Double($0)) }, color: .black, width: width)
    }

    private func makeScroll(layout: NoteLayout, strokes: [Stroke]) -> (CanvasScrollView, CanvasModel, NSWindow) {
        let model = CanvasModel(strokes: strokes, layout: layout)
        let settings = CanvasSettings()
        settings.tool = .pointer
        let scroll = CanvasScrollView(model: model, settings: settings, layout: layout)
        scroll.frame = NSRect(x: 0, y: 0, width: 900, height: 760)
        let window = makeOffscreenWindow(for: scroll)
        scroll.tile()
        scroll.layoutSubtreeIfNeeded()
        if layout == .canvas { scroll.centerOn(world: .zero) }
        scroll.displayIfNeeded()
        return (scroll, model, window)
    }

    func test_movePreview_selection_managesPreviewLayers() throws {
        for layout in [NoteLayout.canvas, .document] {
            let source = (0..<50).map { i -> Stroke in
                let x = Double((layout == .document ? 60 : 0) + (i % 10) * 24)
                let y = (layout == .document ? Double(DocumentLayout.topInset) + 30 : 0) + Double(i / 10) * 24
                return stroke([(x, y), (x + 8, y + 6)])
            }
            let (scroll, model, window) = makeScroll(layout: layout, strokes: source)
            defer { window.close() }
            let canvas = scroll.canvasView
            let overlay = layout == .document ? try XCTUnwrap(canvas.inkOverlayView) : nil
            if let overlay {
                XCTAssertTrue(canvas.subviews.last === overlay)
                XCTAssertNil(overlay.hitTest(NSPoint(x: 100, y: 120)))
                XCTAssertTrue(canvas.hitTest(NSPoint(x: 100, y: 120)) === canvas.documentBodyView?.textView)
            }
            let targetLayer = overlay?.layer ?? canvas.layer
            let base = targetLayer?.sublayers?.count ?? 0
            let ids = Set(model.strokes.prefix(10).map(\.id))
            canvas.selection.select(ids)
            let bounds = canvas.selection.selectionBounds
            let start = CGPoint(x: bounds.midX, y: bounds.midY)
            canvas.selection.pointerDown(at: start, extend: false, hitRadius: 6)
            if layout == .canvas { XCTAssertEqual(canvas.layer?.sublayers?.count ?? 0, base) }
            canvas.selection.pointerDragged(to: CGPoint(x: start.x + 40, y: start.y + 10))
            XCTAssertEqual(targetLayer?.sublayers?.count ?? 0, base + 1)
            canvas.selection.pointerDragged(to: CGPoint(x: start.x + 80, y: start.y + 20))
            XCTAssertEqual(targetLayer?.sublayers?.count ?? 0, base + 1)
            canvas.selection.cancelDrag()
            XCTAssertEqual(targetLayer?.sublayers?.count ?? 0, base)
            if layout == .canvas { XCTAssertEqual(canvas.selection.selectionBounds, bounds) }

            let before = model.strokes[0].bounds
            canvas.selection.pointerDown(at: start, extend: false, hitRadius: 6)
            canvas.selection.pointerDragged(to: CGPoint(x: start.x + 40, y: start.y + 10))
            canvas.selection.pointerUp(at: CGPoint(x: start.x + 40, y: start.y + 10))
            XCTAssertEqual(targetLayer?.sublayers?.count ?? 0, base)
            let moved = model.strokes[0].bounds
            XCTAssertEqual(moved.minX, before.minX + 40, accuracy: 1e-9)
            XCTAssertEqual(moved.minY, before.minY + 10, accuracy: 1e-9)
            if layout == .canvas {
                XCTAssertEqual(moved.width, before.width, accuracy: 1e-9)
                XCTAssertEqual(moved.height, before.height, accuracy: 1e-9)
                XCTAssertEqual(model.undoManager.undoActionName, "Move")
            }
        }
    }

    func test_documentOverlay_twoThousandStrokes_rendersInk() throws {
        let strokes = (0..<2_000).map { i -> Stroke in
            let x = Double(40 + (i % 40) * 16)
            let y = Double(DocumentLayout.topInset) + 16 + Double(i / 40) * 10
            return stroke([(x, y), (x + 6, y + 4), (x + 10, y + 1)])
        }
        let (scroll, model, window) = makeScroll(layout: .document, strokes: strokes)
        defer { window.close() }
        let overlay: InkOverlayView = try XCTUnwrap(scroll.canvasView.inkOverlayView)
        XCTAssertEqual(model.strokes.count, 2_000)

        let oldHeight = scroll.canvasView.frame.height
        scroll.centerOnDocument(worldY: oldHeight + scroll.contentView.bounds.height)
        XCTAssertEqual(scroll.canvasView.frame.height, oldHeight)
        XCTAssertEqual(overlay.frame, scroll.canvasView.bounds)
    }

}
