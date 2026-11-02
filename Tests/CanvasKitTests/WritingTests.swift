import XCTest
@testable import CanvasKit

final class WritingLayoutTests: XCTestCase {
    func test_scribePanel_deviceAspectArrives_preservesPanelSize() {
        let initial = LetterCell(margin: 0, top: 0, height: 32, deviceAspect: 1.6)
        for aspect: CGFloat in [1.5, 1.65, 2.0] {
            let measured = LetterCell(margin: 0, top: 0, height: 32, deviceAspect: aspect)
            let world = WritingLayout.scribePanelWorldRect(for: measured)
            XCTAssertTrue(world.contains(measured.rect))
            let expected = WritingLayout.panelSize(world: WritingLayout.scribePanelWorldRect(for: initial).size)
            let actual = WritingLayout.panelSize(world: world.size)
            XCTAssertEqual(actual.width, expected.width, accuracy: 0.001)
            XCTAssertEqual(actual.height, expected.height, accuracy: 0.001)
        }
    }

    func test_writingPanel_capsWidthAndShrinksWithCanvasWithoutDistortingInk() {
        let world = CGSize(width: 160, height: 100)
        for available: CGFloat in [900, 520, 320, 180, 0] {
            let size = WritingLayout.panelSize(world: world, availableWidth: available)
            XCTAssertEqual(size.width, min(available, WritingLayout.panelWidth))
            XCTAssertEqual(size.height, size.width * world.height / world.width)
        }
    }

    private let acc: CGFloat = 1e-9

    private func assertRect(_ a: CGRect, _ b: CGRect, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.minX, b.minX, accuracy: acc, file: file, line: line)
        XCTAssertEqual(a.minY, b.minY, accuracy: acc, file: file, line: line)
        XCTAssertEqual(a.width, b.width, accuracy: acc, file: file, line: line)
        XCTAssertEqual(a.height, b.height, accuracy: acc, file: file, line: line)
    }

    private func stroke(_ pts: [(Double, Double)], width: Double = 2) -> Stroke {
        Stroke(points: pts.enumerated().map { StrokePoint(x: $1.0, y: $1.1, t: Double($0) * 0.01) },
               color: .black, width: width)
    }

    // MARK: initialCell

    func test_documentCell_caretVisibility_changesPlacement() {
        let visible = CGRect(x: 0, y: 200, width: 900, height: 600)
        let column = CGRect(x: 28, y: 72, width: 844, height: 2000)
        XCTAssertEqual(WritingLayout.documentCellOrigin(
            visible: visible, column: column, caret: CGRect(x: 180, y: 340, width: 0, height: 24)),
                       CGPoint(x: 180, y: 340))
        XCTAssertEqual(WritingLayout.documentCellOrigin(
            visible: visible, column: column, caret: CGRect(x: 180, y: 40, width: 0, height: 24)),
                       CGPoint(x: 28, y: 200))
    }

    // MARK: followDelta

    private let visible = CGRect(x: 0, y: 0, width: 100, height: 100)

    func test_followDelta_targetAtViewportEdges_movesOnlyAsNeeded() {
        let cases: [(CGRect, CGVector)] = [
            (CGRect(x: 10, y: 10, width: 20, height: 20), CGVector(dx: 0, dy: 0)),
            (CGRect(x: 90, y: 10, width: 20, height: 20), CGVector(dx: 10, dy: 0)),
            (CGRect(x: 10, y: 90, width: 20, height: 20), CGVector(dx: 0, dy: 10)),
            (CGRect(x: -15, y: 10, width: 20, height: 20), CGVector(dx: -15, dy: 0)),
            (CGRect(x: 10, y: -5, width: 20, height: 20), CGVector(dx: 0, dy: -5)),
            (CGRect(x: 20, y: 30, width: 200, height: 200), CGVector(dx: 20, dy: 30))
        ]
        for (target, expected) in cases {
            let delta = WritingLayout.followDelta(target: target, visible: visible)
            XCTAssertEqual(delta.dx, expected.dx, accuracy: acc, "target: \(target)")
            XCTAssertEqual(delta.dy, expected.dy, accuracy: acc, "target: \(target)")
        }
    }

    // MARK: Scribe follow

    /// Free area 72 from the top of a 100pt viewport, so it ends at 172. A 10pt line means the
    /// caret rests with its bottom at 162 — one line above the panel's top edge.
    private let scribeFree = CGRect(x: 0, y: 72, width: 100, height: 100)

    func test_scribeFollow_caretNearPanel_movesOneLine() {
        // Crossed the resting line by anything up to a whole line: one step, so a new line is
        // one steady glide rather than a per-character nudge.
        for y in [153.0, 160.0, 162.0] {
            let d = WritingLayout.scribeFollowDelta(caret: CGRect(x: 10, y: y, width: 0, height: 10),
                                                    free: scribeFree, lineHeight: 10, xInset: 0)
            XCTAssertEqual(d.dy, 10, accuracy: acc, "caret at \(y)")
        }
    }

    func test_scribeFollow_caretBeyondRestingLine_movesWholeLines() {
        let d = WritingLayout.scribeFollowDelta(caret: CGRect(x: 10, y: 165, width: 0, height: 10),
                                                free: scribeFree, lineHeight: 10, xInset: 0)
        XCTAssertEqual(d.dy, 20, accuracy: acc)
    }

    // MARK: strokeSink

    private func drawLine(_ tc: ToolController) {
        tc.handle(PenEvent(phase: .began, point: CGPoint(x: 0, y: 0), timestamp: 0))
        for i in 1...5 {
            tc.handle(PenEvent(phase: .moved, point: CGPoint(x: Double(i) * 10, y: Double(i) * 10),
                               timestamp: Double(i) * 0.1))
        }
        tc.handle(PenEvent(phase: .ended, point: CGPoint(x: 50, y: 50), timestamp: 0.5))
    }

    func test_strokeSink_whenConfigured_receivesStrokeInsteadOfModel() {
        let model = CanvasModel()
        let settings = CanvasSettings()
        settings.tool = .pen
        let tc = ToolController(model: model, settings: settings)
        tc.smoothingEnabled = false
        var received: [Stroke] = []
        tc.strokeSink = { received.append($0) }
        drawLine(tc)
        XCTAssertEqual(received.count, 1)
        XCTAssertGreaterThanOrEqual(received[0].points.count, 5)
        XCTAssertTrue(model.strokes.isEmpty)
    }

}

import AppKit
import XCTest
@testable import CanvasKit

@MainActor final class WritingPanelTests: XCTestCase {
    func test_writingPanel_reopeningInsideCanvas_restoresOpacity() throws {
        let screen = try XCTUnwrap(NSScreen.main).visibleFrame
        let note = makeOffscreenWindow(for: NSView(frame: NSRect(x: 0, y: 0, width: 700, height: 700)))
        note.setFrame(NSRect(x: screen.minX + 20, y: screen.minY + 20, width: 700, height: 700), display: false)
        let panel = WritingPanelWindow()
        panel.ignoresMouseEvents = true
        defer { panel.hide(); note.close() }
        let size = NSSize(width: 544, height: 200)
        panel.show(beside: note, size: size, placement: .attached)
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        panel.hide()
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        XCTAssertEqual(panel.alphaValue, 0)
        panel.show(beside: note, size: size, placement: .attached)
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        XCTAssertTrue(panel.isVisible)
        XCTAssertEqual(panel.alphaValue, 1, "Reattaching must restore opacity even if AppKit already ordered the child in")

        // A resize can briefly hide and re-show the area before its fade finishes.
        panel.hide()
        panel.show(beside: note, size: size, placement: .attached)
        note.setFrameOrigin(NSPoint(x: note.frame.minX + 20, y: note.frame.minY))
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        let anchor = WritingPanelWindow.defaultTopLeft(size: size, placement: .attached,
                                                       in: screen, noteFrame: note.frame)
        XCTAssertEqual(panel.frame.minX, anchor.x, accuracy: 1)
        XCTAssertEqual(panel.alphaValue, 1)
    }

    func test_writingPanel_screenPlacements_ignoreNoteFrame() {
        let screen = NSRect(x: -1920, y: 100, width: 1920, height: 1080)
        let size = NSSize(width: 544, height: 200)
        let inset = WritingLayout.panelMargin - WritingPanelWindow.padding
        let expectedY = screen.minY + WritingLayout.panelBottomInset - WritingPanelWindow.padding + size.height
        let positions: [(WritingPanelPlacement, CGFloat)] = [
            (.left, screen.minX + inset),
            (.middle, screen.midX - size.width / 2),
            (.right, screen.maxX - inset - size.width),
        ]
        for (placement, expectedX) in positions {
            for note in [NSRect(x: -1500, y: 300, width: 900, height: 700),
                         NSRect(x: -1000, y: 500, width: 400, height: 300)] {
                let anchor = WritingPanelWindow.defaultTopLeft(size: size, placement: placement,
                                                               in: screen, noteFrame: note)
                XCTAssertEqual(anchor.x, expectedX, "\(placement)")
                XCTAssertEqual(anchor.y, expectedY, "\(placement)")
            }
        }
    }

    func test_writingPanel_attachedPlacement_dependsOnlyOnHeight() {
        let screen = NSRect(x: -1920, y: 100, width: 1920, height: 1080)
        let size = NSSize(width: 544, height: 200)
        let inset = WritingLayout.panelMargin - WritingPanelWindow.padding
        let cases: [(CGFloat, CGFloat, Bool)] = [
            (900, 599, false), (900, 600, true),
            (size.width + 2 * inset - 1, 700, true), (size.width + 2 * inset, 700, true),
            (300, 700, true),
        ]
        for (width, height, fits) in cases {
            let note = NSRect(x: -1500, y: 500, width: width, height: height)
            let anchor = WritingPanelWindow.defaultTopLeft(size: size, placement: .attached,
                                                           in: screen, noteFrame: note)
            XCTAssertEqual(anchor.x, note.midX - size.width / 2, "\(width) × \(height)")
            let expectedY = fits
                ? note.minY + WritingLayout.panelBottomInset - WritingPanelWindow.padding + size.height
                : note.minY - WritingLayout.panelMargin + WritingPanelWindow.padding
            XCTAssertEqual(anchor.y, expectedY, "\(width) × \(height)")
            if fits && width >= size.width {
                XCTAssertTrue(note.contains(NSRect(x: anchor.x, y: anchor.y - size.height,
                                                   width: size.width, height: size.height)))
            }
        }
    }

    func test_writingPanel_screenPlacements_noteMoves_stayScreenAnchored() throws {
        let screen = try XCTUnwrap(NSScreen.main).visibleFrame
        let note = makeOffscreenWindow(for: NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300)))
        note.setFrame(NSRect(x: screen.midX - 200, y: screen.midY, width: 400, height: 300), display: false)
        let panel = WritingPanelWindow()
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        panel.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        defer { panel.hide(); note.close() }
        let size = NSSize(width: 120, height: 60)

        for placement in [WritingPanelPlacement.left, .middle, .right] {
            panel.show(beside: note, size: size, placement: placement)
            let initial = panel.frame
            note.setFrameOrigin(NSPoint(x: note.frame.minX + 20, y: note.frame.minY + 10))
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            XCTAssertEqual(panel.frame.minX, initial.minX, accuracy: 1, "\(placement)")
            XCTAssertEqual(panel.frame.minY, initial.minY, accuracy: 1, "\(placement)")
            XCTAssertFalse(panel.isKeyWindow)
        }
    }

    func test_writingPanel_attachedNoteMovesAndResizes_repositionsWithoutTakingKey() throws {
        let screen = try XCTUnwrap(NSScreen.main).visibleFrame
        let note = makeOffscreenWindow(for: NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300)))
        note.setFrame(NSRect(x: screen.midX - 200, y: screen.midY, width: 400, height: 300), display: false)
        let panel = WritingPanelWindow()
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        panel.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        defer { panel.hide(); note.close() }
        let size = NSSize(width: 120, height: 60)

        panel.show(beside: note, size: size, placement: .attached)
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertFalse(panel.isMovable)
        XCTAssertFalse(panel.isMovableByWindowBackground)
        XCTAssertFalse(panel.isKeyWindow)
        XCTAssertTrue(panel.parent === note)
        let initial = panel.frame

        note.setFrame(NSRect(x: note.frame.minX + 30, y: note.frame.minY + 20,
                             width: note.frame.width + 40, height: note.frame.height), display: false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        let anchor = WritingPanelWindow.defaultTopLeft(size: size, placement: .attached,
                                                       in: screen, noteFrame: note.frame)
        XCTAssertNotEqual(panel.frame, initial)
        XCTAssertEqual(panel.frame.minX, anchor.x, accuracy: 1)
        XCTAssertEqual(panel.frame.maxY, anchor.y, accuracy: 1)
        XCTAssertFalse(panel.isKeyWindow)
    }
}

import XCTest
@testable import CanvasKit

final class LetterCellTests: XCTestCase {
    private let acc: CGFloat = 1e-9

    /// Height 10, aspect 2: a 20 x 10 cell with its top-left at (100, 50).
    private func makeCell() -> LetterCell {
        LetterCell(margin: 100, top: 50, height: 10, deviceAspect: 2)
    }

    // MARK: commit

    func test_letterCell_commit_movesInkAndAdvancesCursor() {
        var cell = makeCell()
        let letter = CGRect(x: 300, y: 50, width: 15, height: 10)
        let dx = cell.commit(letter: letter)
        XCTAssertEqual(dx, -200, accuracy: acc)
        XCTAssertEqual(letter.minX + dx, 100, accuracy: acc)
        // shifted maxX = 115, plus 0.12 * 10.
        XCTAssertEqual(cell.cursorX, letter.maxX + dx + 1.2, accuracy: acc)
        XCTAssertEqual(cell.cursorX, 116.2, accuracy: acc)
    }

    // MARK: newLine

    func test_letterCell_newLine_movesDownAndResetsCursor() {
        var cell = makeCell()
        cell.cursorX = 180
        let previousBottom = cell.rect.maxY
        cell.newLine()
        XCTAssertEqual(cell.top, 62, accuracy: acc)
        XCTAssertEqual(cell.cursorX, 100, accuracy: acc)
        XCTAssertGreaterThan(cell.rect.minY, previousBottom)
        XCTAssertEqual(cell.margin, 100, accuracy: acc)
    }

    // MARK: wrap

    func test_letterCell_cursorOverLimit_wrapsToNewLine() {
        var cell = makeCell()
        cell.cursorX = 150
        cell.wrap(at: 160)
        XCTAssertEqual(cell.top, 62, accuracy: acc)
        XCTAssertEqual(cell.cursorX, 100, accuracy: acc)
    }

}
