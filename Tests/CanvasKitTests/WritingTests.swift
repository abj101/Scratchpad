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
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
        suite = "WritingPanelTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)!
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func note() throws -> NSWindow {
        makeOffscreenWindow(for: NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 200)))
    }

    func test_writingPanel_defaultPlacement_usesNoteOnlyWhenTallAndWideEnough() {
        // Arrange: include an offset display to exercise screen coordinates.
        let screen = NSRect(x: -1920, y: 100, width: 1920, height: 1080)
        let size = NSSize(width: 544, height: 200)
        let cases: [(CGFloat, CGFloat, Bool)] = [
            (900, 599, false), (900, 600, true), (551, 700, false), (552, 700, true),
            (900, 220, false),
        ]
        for (width, height, fits) in cases {
            let note = NSRect(x: -1500, y: 300, width: width, height: height)
            for placement in WritingPanelPlacement.allCases {
                // Act.
                let anchor = WritingPanelWindow.defaultTopLeft(size: size, placement: placement,
                                                               in: screen, noteFrame: note)
                let expected = WritingPanelWindow.defaultTopLeft(size: size, placement: placement,
                                                                 in: fits ? note : screen)
                // Assert: both axes use the same chosen area, including left/right alignment.
                XCTAssertEqual(anchor, expected, "\(width) × \(height), \(placement)")
                if fits {
                    XCTAssertTrue(note.contains(NSRect(x: anchor.x, y: anchor.y - size.height,
                                                       width: size.width, height: size.height)))
                }
            }
        }
    }

    func test_writingPanel_automaticPlacement_isNotSavedAsCustomPosition() throws {
        let note = try note()
        let panel = WritingPanelWindow(defaults: defaults)
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        defer { panel.hide() }

        panel.show(beside: note, size: NSSize(width: 544, height: 200))
        XCTAssertNil(defaults.string(forKey: "WritingPanelTopLeft"))
        panel.savePosition()
        XCTAssertNotNil(defaults.string(forKey: "WritingPanelTopLeft"))

        panel.show(beside: note, size: NSSize(width: 544, height: 200), placement: .left)
        XCTAssertNil(defaults.string(forKey: "WritingPanelTopLeft"), "Changing alignment resets custom placement")
    }

    func test_writingPanel_resizedAndReopened_preservesPlacement() throws {
        let note = try note()
        let otherNote = try self.note()
        let panel = WritingPanelWindow(defaults: defaults)
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        panel.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        let otherPanel = WritingPanelWindow(defaults: defaults)
        otherPanel.alphaValue = 0
        otherPanel.ignoresMouseEvents = true
        otherPanel.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        defer { panel.hide(); otherPanel.hide() }
        panel.show(beside: note, size: NSSize(width: 544, height: 200))
        let placed = panel.frame.offsetBy(dx: -60, dy: 40)
        panel.setFrame(placed, display: false)
        panel.savePosition()
        panel.show(beside: note, size: NSSize(width: 600, height: 350))
        XCTAssertEqual(panel.frame.minX, placed.minX)
        XCTAssertEqual(panel.frame.maxY, placed.maxY)
        XCTAssertTrue(panel.parent === note)

        // Temporary frame changes must not replace the user's saved position.
        panel.setFrameOrigin(NSPoint(x: panel.frame.minX + 100, y: panel.frame.minY + 100))
        panel.hide()
        for _ in 0..<2 {
            panel.show(beside: note, size: NSSize(width: 544, height: 200))
            XCTAssertEqual(panel.frame.minX, placed.minX)
            XCTAssertEqual(panel.frame.maxY, placed.maxY)
            panel.hide()
        }
        otherPanel.show(beside: otherNote, size: NSSize(width: 544, height: 300))
        XCTAssertEqual(otherPanel.frame.minX, placed.minX)
        XCTAssertEqual(otherPanel.frame.maxY, placed.maxY)
    }

    func test_writingPanel_offscreenPlacement_recoversOnlyWhenFullyOffscreen() throws {
        let note = try note()
        let screen = try XCTUnwrap(NSScreen.main)
        let panel = WritingPanelWindow(defaults: defaults)
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        panel.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        defer { panel.hide() }
        let size = NSSize(width: 544, height: 200)
        let partial = NSRect(x: screen.frame.minX - 100, y: screen.frame.midY,
                             width: size.width, height: size.height)
        panel.setFrame(partial, display: false)
        panel.savePosition()
        panel.show(beside: note, size: size)
        XCTAssertEqual(panel.frame, partial)
        panel.hide()
        panel.setFrameOrigin(NSPoint(x: 1_000_000, y: 1_000_000))
        panel.savePosition()
        panel.show(beside: note, size: size)
        XCTAssertTrue(NSScreen.screens.contains { $0.visibleFrame.intersects(panel.frame) })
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
