import AppKit
import XCTest
@testable import CanvasKit

final class CursorTests: XCTestCase {
    override func setUp() {
        super.setUp()
        // AppKit loads the native arrow image when the application is initialized.
        _ = NSApplication.shared
    }

    func test_eraserClipsAtEveryEdgeWithoutShrinkingOrMovingHotspot() throws {
        let radius: CGFloat = 30
        let whole = Cursors.eraser(radius: radius)
        let wholePixels = try visiblePixels(whole.image)
        let clips = [
            NSRect(x: -10, y: -40, width: 50, height: 80),
            NSRect(x: -40, y: -40, width: 50, height: 80),
            NSRect(x: -40, y: -10, width: 80, height: 50),
            NSRect(x: -40, y: -40, width: 80, height: 50),
        ]
        for clip in clips {
            let cursor = Cursors.eraser(radius: radius, clip: clip)
            XCTAssertEqual(cursor.image.size, whole.image.size)
            XCTAssertEqual(cursor.hotSpot, whole.hotSpot)
            let pixels = try visiblePixels(cursor.image)
            XCTAssertGreaterThan(pixels, 0, "The part inside the canvas must remain visible")
            XCTAssertLessThan(pixels, wholePixels, "The part outside the canvas must disappear")
        }
        XCTAssertEqual(try visiblePixels(Cursors.eraser(radius: radius, clip: .zero).image), 0)
    }

    func test_eraserHidesBehindOverlappingToolRegions() throws {
        let region = NSRect(x: -40, y: -40, width: 40, height: 80)
        let whole = Cursors.eraser(radius: 30)
        let hidden = Cursors.eraser(radius: 30, excluding: [region])
        let overlapping = Cursors.eraser(radius: 30, excluding: [region, region])
        XCTAssertGreaterThan(try visiblePixels(hidden.image), 0)
        XCTAssertLessThan(try visiblePixels(hidden.image), try visiblePixels(whole.image))
        XCTAssertEqual(try visiblePixels(hidden.image), try visiblePixels(overlapping.image))
        let covered = Cursors.eraser(radius: 30, excluding: [NSRect(x: -40, y: -40, width: 80, height: 80)])
        XCTAssertEqual(try visiblePixels(covered.image), 0)
        let arrow = Cursors.eraser(radius: 30, clip: .zero, arrowFraction: 1)
        XCTAssertGreaterThan(try visiblePixels(arrow.image), 0, "Only the ring clips behind tools and edges")
    }

    func test_eraserFadeFollowsCenterDistanceInBothDirections() {
        XCTAssertEqual(Cursors.eraserArrowFraction(distance: 100), 0)
        XCTAssertEqual(Cursors.eraserArrowFraction(distance: 24), 0)
        XCTAssertEqual(Cursors.eraserArrowFraction(distance: 12), 0.5)
        XCTAssertEqual(Cursors.eraserArrowFraction(distance: 0), 1)
        XCTAssertEqual(Cursors.eraserArrowFraction(distance: -10), 1)
        let approaching = [CGFloat(24), 18, 12, 6, 0].map(Cursors.eraserArrowFraction)
        XCTAssertEqual(approaching, approaching.sorted())
        XCTAssertEqual(Array(approaching.reversed()), [CGFloat(0), 6, 12, 18, 24].map(Cursors.eraserArrowFraction))
    }

    func test_eraserToolBoundaryFeathersOpacity() throws {
        let whole = Cursors.eraser(radius: 30)
        let feathered = Cursors.eraser(radius: 30, excluding: [NSRect(x: -40, y: -40, width: 40, height: 80)])
        func columnAlpha(_ cursor: NSCursor, offset: Int) throws -> CGFloat {
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(cursor.image.tiffRepresentation)))
            let x = Int(cursor.hotSpot.x) + offset
            return (0..<bitmap.pixelsHigh).map { bitmap.colorAt(x: x, y: $0)?.alphaComponent ?? 0 }.max() ?? 0
        }
        let near = try columnAlpha(feathered, offset: 4)
        XCTAssertGreaterThan(near, 0)
        XCTAssertLessThan(near, try columnAlpha(whole, offset: 4))
        XCTAssertEqual(try columnAlpha(feathered, offset: 16), try columnAlpha(whole, offset: 16), accuracy: 0.01)
    }

    private func visiblePixels(_ image: NSImage) throws -> Int {
        let data = try XCTUnwrap(image.tiffRepresentation)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: data))
        var count = 0
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                if (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0 { count += 1 }
            }
        }
        return count
    }
}
