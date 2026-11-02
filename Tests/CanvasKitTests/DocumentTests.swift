import AppKit
import XCTest
@testable import CanvasKit

final class DocumentBodyTests: XCTestCase {
    func test_typingUndo_afterLayoutConversion_restoresEditor() {
        let scroll = makeScroll()
        let canvas = scroll.canvasView
        let body = try! XCTUnwrap(canvas.documentBodyView)
        let model = canvas.model
        let undo = model.undoManager
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        body.textView.insertText("hello", replacementRange: NSRange(location: 0, length: 0))
        undo.endUndoGrouping()
        canvas.syncDocumentBody()
        undo.beginUndoGrouping()
        model.replaceContents(with: NoteConversion.canvasSnapshot(from: model), actionName: "Convert")
        undo.endUndoGrouping()
        XCTAssertEqual(body.textView.string, "hello")
        undo.undo()
        canvas.prepareForPresentation()
        XCTAssertTrue(canvas.documentBodyView === body)
        undo.undo()
        canvas.syncDocumentBody()
        XCTAssertEqual(body.textView.string, "")
        XCTAssertEqual(model.textBlocks.first?.attributedString.string, "")
        undo.redo()
        canvas.syncDocumentBody()
        XCTAssertEqual(body.textView.string, "hello")
        undo.redo()
        XCTAssertEqual(model.effectiveLayout, .canvas)
        undo.undo()
        canvas.prepareForPresentation()
        XCTAssertTrue(canvas.documentBodyView === body)
        XCTAssertEqual(body.textView.string, "hello")
    }

    func test_formattingBar_textSelection_tracksTraitsAndAlignment() {
        let canvas = makeScroll().canvasView
        let body = try! XCTUnwrap(canvas.documentBodyView)
        let textView = body.textView
        textView.insertText("hello", replacementRange: NSRange(location: 0, length: 0))
        textView.setSelectedRange(NSRange(location: 0, length: 5))

        // Plain body text: no trait toggles, natural (left) alignment.
        canvas.refreshEditingTextFormatting()
        XCTAssertFalse(canvas.settings.editingIsBold)
        XCTAssertFalse(canvas.settings.editingIsItalic)
        XCTAssertFalse(canvas.settings.editingIsUnderline)
        XCTAssertEqual(canvas.settings.editingAlignment, .natural)

        // A bold + italic + underlined run lights all three toggles.
        let storage = body.textStorage
        let range = NSRange(location: 0, length: 5)
        let font = NSFontManager.shared.convert(.systemFont(ofSize: 15), toHaveTrait: [.boldFontMask, .italicFontMask])
        storage.addAttribute(.font, value: font, range: range)
        storage.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: range)
        canvas.refreshEditingTextFormatting()
        XCTAssertTrue(canvas.settings.editingIsBold)
        XCTAssertTrue(canvas.settings.editingIsItalic)
        XCTAssertTrue(canvas.settings.editingIsUnderline)

        // Alignment actions flow through to the bar.
        canvas.performTextAction(#selector(NSText.alignCenter(_:)))
        XCTAssertEqual(canvas.settings.editingAlignment, .center)
        canvas.performTextAction(#selector(NSText.alignRight(_:)))
        XCTAssertEqual(canvas.settings.editingAlignment, .right)
    }

    private func key(_ chars: String, _ flags: NSEvent.ModifierFlags) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                         context: nil, characters: chars, charactersIgnoringModifiers: chars,
                         isARepeat: false, keyCode: 0)!
    }

    private func makeScroll(width: CGFloat = 560) -> CanvasScrollView {
        let scroll = CanvasScrollView(model: CanvasModel(layout: .document), settings: CanvasSettings(), layout: .document)
        scroll.frame = CGRect(x: 0, y: 0, width: width, height: 680)
        scroll.tile()
        return scroll
    }

    func test_documentBody_documentCreated_usesColumnGeometry() {
        let scroll = makeScroll()
        let canvas = scroll.canvasView
        let body = try! XCTUnwrap(canvas.documentBodyView)

        XCTAssertEqual(canvas.model.textBlocks.count, 1)
        XCTAssertTrue(body.isDocumentBody)
        XCTAssertTrue(body.textView.isEditable)
        XCTAssertTrue(body.textView.isSelectable)
        XCTAssertEqual(body.frame.minX, DocumentLayout.sideMargin, accuracy: 0.01)
        XCTAssertEqual(body.frame.minY, DocumentLayout.topInset, accuracy: 0.01)
        XCTAssertEqual(body.frame.width, scroll.contentView.bounds.width - 2 * DocumentLayout.sideMargin, accuracy: 0.01)

        scroll.frame.size.width += 120
        scroll.tile()
        XCTAssertEqual(body.frame.width, scroll.contentView.bounds.width - 2 * DocumentLayout.sideMargin, accuracy: 0.01)
    }

    func test_scribePreview_inDocument_excludesPreviewAndUndoesCommit() {
        let scroll = makeScroll()
        let canvas = scroll.canvasView
        let body = try! XCTUnwrap(canvas.documentBodyView)
        let undo = canvas.model.undoManager
        body.setContents(NSAttributedString(string: "Hello world"))
        canvas.syncDocumentBody()
        undo.removeAllActions()
        var dirtyCount = 0
        canvas.onDocumentEdit = { dirtyCount += 1 }

        let insertion = ScribeText.formattedPhrase(raw: "new", context: "Hello ", following: "world",
                                                   lexicon: ScribeLexicon(isCommon: { _ in false }))
        let preview = NSAttributedString(string: insertion)
        let previewRange = NSRange(location: 6, length: preview.length)
        canvas.documentBodySyncSuspended = true
        body.textStorage.insert(preview, at: previewRange.location)
        canvas.documentBodySyncSuspended = false
        canvas.scribeProvisional = (preview.string, previewRange)
        canvas.syncDocumentBody()
        XCTAssertEqual(canvas.model.textBlocks.first?.attributedString.string, "Hello world")
        XCTAssertEqual(dirtyCount, 0)

        canvas.documentBodySyncSuspended = true
        body.textStorage.deleteCharacters(in: previewRange)
        canvas.documentBodySyncSuspended = false
        canvas.scribeProvisional = nil
        XCTAssertTrue(canvas.insertDocumentText(preview, at: 6, actionName: "Scribe"))
        canvas.syncDocumentBody()
        XCTAssertEqual(body.textView.string, "Hello new world")
        XCTAssertEqual(canvas.model.textBlocks.first?.attributedString.string, "Hello new world")
        XCTAssertGreaterThan(dirtyCount, 0)

        undo.undo()
        canvas.syncDocumentBody()
        XCTAssertEqual(body.textView.string, "Hello world")
        undo.redo()
        canvas.syncDocumentBody()
        XCTAssertEqual(body.textView.string, "Hello new world")
    }

    func test_delete_mixedSelection_removesTextAndInkInOneUndoStep() {
        let scroll = makeScroll()
        let canvas = scroll.canvasView
        let body = try! XCTUnwrap(canvas.documentBodyView)
        let undo = canvas.model.undoManager
        undo.groupsByEvent = false

        // Add text
        undo.beginUndoGrouping()
        body.textView.insertText("hello world", replacementRange: NSRange(location: 0, length: 0))
        undo.endUndoGrouping()

        // Add strokes
        let stroke = Stroke(points: [StrokePoint(x: 10, y: 10, t: 0), StrokePoint(x: 20, y: 20, t: 1)], color: .black, width: 2)
        canvas.model.undoManager.groupsByEvent = false; canvas.model.undoManager.beginUndoGrouping(); canvas.model.add(stroke); canvas.model.undoManager.endUndoGrouping()

        canvas.syncDocumentBody()
        undo.removeAllActions()

        // Select all
        canvas.selectAll(nil)
        XCTAssertGreaterThan(body.textView.selectedRange().length, 0)
        XCTAssertTrue(canvas.selection.selection.contains(stroke.id))

        // Delete
        canvas.delete(nil)

        // Text should be cleared
        XCTAssertEqual(body.textView.string, "")

        // Strokes should be deleted
        XCTAssertFalse(canvas.model.strokes.contains { $0.id == stroke.id })

        // One undo should restore both
        undo.undo()
        canvas.syncDocumentBody()
        XCTAssertEqual(body.textView.string, "hello world")
        XCTAssertTrue(canvas.model.strokes.contains { $0.id == stroke.id })
        XCTAssertFalse(undo.canUndo, "text and ink deletion must be one undo step")
    }

    func test_typing_overSelectAll_removesSelectedInk() {
        let canvas = makeScroll().canvasView
        let body = try! XCTUnwrap(canvas.documentBodyView)
        let undo = canvas.model.undoManager
        undo.groupsByEvent = false
        canvas.settings.tool = .pointer
        let stroke = Stroke(points: [StrokePoint(x: 10, y: 10, t: 0), StrokePoint(x: 20, y: 20, t: 1)], color: .black, width: 2)
        undo.beginUndoGrouping()
        body.textView.insertText("hello world", replacementRange: NSRange(location: 0, length: 0))
        canvas.model.add(stroke)
        undo.endUndoGrouping()
        undo.removeAllActions()

        body.textView.selectAll(nil)
        XCTAssertTrue(canvas.selection.selection.contains(stroke.id))
        undo.beginUndoGrouping()
        body.textView.insertText("x", replacementRange: body.textView.selectedRange())
        undo.endUndoGrouping()
        XCTAssertEqual(body.textView.string, "x")
        XCTAssertFalse(canvas.model.strokes.contains { $0.id == stroke.id })

        undo.undo()
        XCTAssertEqual(body.textView.string, "hello world")
        XCTAssertTrue(canvas.model.strokes.contains { $0.id == stroke.id })
    }

    func test_copy_mixedSelection_preservesTextAndStrokes() {
        let scroll = makeScroll()
        let canvas = scroll.canvasView
        let body = try! XCTUnwrap(canvas.documentBodyView)

        // Add text
        body.textView.insertText("hello", replacementRange: NSRange(location: 0, length: 0))

        // Add strokes
        let stroke = Stroke(points: [StrokePoint(x: 10, y: 10, t: 0), StrokePoint(x: 20, y: 20, t: 1)], color: .black, width: 2)
        canvas.model.undoManager.groupsByEvent = false; canvas.model.undoManager.beginUndoGrouping(); canvas.model.add(stroke); canvas.model.undoManager.endUndoGrouping()

        // Select all
        canvas.selectAll(nil)

        // Copy
        canvas.copy(nil)

        // Read from pasteboard
        let pb = NSPasteboard.general
        let payload = ClipboardPayload.read(from: pb)

        // Should have text and strokes
        XCTAssertNotNil(payload)
        XCTAssertEqual(payload?.textBlocks.count, 1)
        XCTAssertGreaterThan(payload?.textBlocks[0].attributedString.string.count ?? 0, 0)
        XCTAssertEqual(payload?.strokes.count, 1)

        // Plain text should also be on pasteboard
        let plainText = pb.string(forType: .string)
        XCTAssertNotNil(plainText)
        XCTAssertTrue(plainText?.contains("hello") ?? false)
    }

}

import XCTest
@testable import CanvasKit

final class DocumentLayoutTests: XCTestCase {

    func test_topInset_formattingBarClosed_clearsTopBand() {
        XCTAssertEqual(DocumentLayout.topInset, FloatingChromeLayout.topZoneHeight)
    }

    func test_formattingBar_open_movesTextBelowBar() {
        XCTAssertEqual(DocumentLayout.formattingBarDrop,
                       FloatingChromeLayout.formattingBarHeight + FloatingChromeLayout.spacing)
    }

}

import AppKit
import XCTest
@testable import CanvasKit

final class DocumentScrollTests: XCTestCase {
    func test_documentScroll_zoomAndHorizontalScroll_pinsViewport() {
        let scroll = CanvasScrollView(model: CanvasModel(layout: .document), settings: CanvasSettings(), layout: .document)
        scroll.frame = CGRect(x: 0, y: 0, width: 560, height: 680)
        scroll.tile()
        let constrained = scroll.contentView.constrainBoundsRect(CGRect(x: 90, y: -40, width: 560, height: 680))
        XCTAssertEqual(constrained.minX, 0)
        XCTAssertEqual(constrained.minY, 0)
        XCTAssertFalse(scroll.allowsMagnification)
        for zoom in [scroll.zoomIn, scroll.zoomOut, scroll.zoomToFit, scroll.zoomToActualSize] { zoom() }
        XCTAssertEqual(scroll.magnification, 1)
        XCTAssertEqual(scroll.canvasView.frame.width, scroll.contentView.bounds.width)
    }

}

import XCTest
@testable import CanvasKit

/// Lines are 20 pt tall from y = 100. Each paragraph is `10 * lines` characters
/// long and ends in "\n"; the column is x 28...428.
private struct FakeZoneLayout: ZoneLayoutQuerying {
    var paragraphLines: [Int]
    var trailingNewline = true
    let lineHeight: CGFloat = 20
    var textTop: CGFloat { 100 }
    var columnRect: CGRect { CGRect(x: 28, y: 100, width: 400, height: 1000) }

    var paragraphStarts: [Int] {
        var starts = [0]
        var offset = 0
        for lines in paragraphLines { offset += lines * 10; starts.append(offset) }
        return trailingNewline ? starts : Array(starts.dropLast())
    }
    var characterCount: Int { paragraphLines.reduce(0) { $0 + $1 * 10 } }

    func lineBottom(ofCharacterAt index: Int) -> CGFloat? {
        guard index >= 0, index < characterCount else { return nil }
        var offset = 0
        var lines = 0
        for count in paragraphLines {
            offset += count * 10
            lines += count
            if index < offset { return textTop + CGFloat(lines) * lineHeight }
        }
        return nil
    }
}

final class DrawingZoneTests: XCTestCase {
    private func stroke(_ x: Double, _ y: Double, _ x2: Double, _ y2: Double) -> Stroke {
        Stroke(points: [StrokePoint(x: x, y: y, t: 0), StrokePoint(x: x2, y: y2, t: 1)], color: .black, width: 2)
    }

    private func zone(minY: CGFloat, minX: CGFloat = 60, width: CGFloat = 100, height: CGFloat = 60,
                      paragraph: Int = 0, dy: Double = 0) -> DrawingZone {
        DrawingZone(strokeIDs: [UUID()], rect: CGRect(x: minX, y: minY, width: width, height: height),
                    paragraphIndex: paragraph, dy: dy)
    }

    // MARK: Index shifting

    func test_shiftedIndex_editsAtVariousPositions_mapsIndices() {
        // After the edit the text is "ab\ncd\nef\n": paragraphs start at 0, 3, 6, 9.
        let starts = [0, 3, 6, 9]
        let table: [(name: String, index: Int, range: NSRange, delta: Int, expected: Int)] = [
            ("insert above moves it", 6, NSRange(location: 0, length: 0), 3, 9),
            ("insert before a paragraph start keeps the paragraph", 3, NSRange(location: 0, length: 0), 3, 6),
            ("insert below leaves it", 3, NSRange(location: 8, length: 0), 1, 3),
            ("typing at its start snaps back to the start", 3, NSRange(location: 3, length: 0), 1, 3),
            ("typing inside the paragraph", 3, NSRange(location: 5, length: 0), 1, 3),
            ("deleting a paragraph above", 6, NSRange(location: 0, length: 3), -3, 3),
            ("deleting its own start collapses to the edit", 6, NSRange(location: 5, length: 2), -2, 3),
            ("merging paragraphs (deleted newline)", 6, NSRange(location: 2, length: 1), -1, 3),
            ("replacement shorter (7 snaps to its paragraph)", 9, NSRange(location: 0, length: 4), -2, 6),
        ]
        for row in table {
            let result = DrawingZones.shiftedIndex(row.index, editedRange: row.range, changeInLength: row.delta,
                                                   paragraphStarts: starts, characterCount: 9)
            XCTAssertEqual(result, row.expected, row.name)
        }
    }

}

import AppKit
import XCTest
@testable import CanvasKit

final class DrawingZoneIntegrationTests: XCTestCase {
    private let sentence = "The quick brown fox jumps over the lazy dog while the rain keeps falling on the roof. "

    private func makeCanvas(width: CGFloat = 520) -> CanvasView {
        let canvas = CanvasView(model: CanvasModel(layout: .document), settings: CanvasSettings(), layout: .document)
        canvas.setFrameSize(NSSize(width: width, height: 900))
        canvas.documentViewportDidChange()
        return canvas
    }

    private func type(_ text: String, in canvas: CanvasView, at location: Int? = nil) throws {
        let body = try XCTUnwrap(canvas.documentBodyView)
        let at = location ?? body.textStorage.length
        body.textView.setSelectedRange(NSRange(location: at, length: 0))
        body.textView.insertText(text, replacementRange: body.textView.selectedRange())
    }

    private func stroke(_ x: Double, _ y: Double, _ x2: Double, _ y2: Double) -> Stroke {
        Stroke(points: [StrokePoint(x: x, y: y, t: 0), StrokePoint(x: x2, y: y2, t: 1)], color: .black, width: 2)
    }

    private func zone(of stroke: Stroke, in canvas: CanvasView) throws -> DrawingZone {
        try XCTUnwrap(canvas.model.drawingZones?.first { $0.strokeIDs.contains(stroke.id) })
    }

    private func current(_ stroke: Stroke, in canvas: CanvasView) throws -> Stroke {
        try XCTUnwrap(canvas.model.strokes.first { $0.id == stroke.id })
    }

    func test_drawingZone_strokeOverText_excludesTextLines() throws {
        let canvas = makeCanvas()
        try type(String(repeating: sentence, count: 6), in: canvas)
        let body = try XCTUnwrap(canvas.documentBodyView)
        let y = DocumentLayout.topInset + 24
        let ink = stroke(120, y, 260, y + 50)
        canvas.model.add(ink)

        let rect = try zone(of: ink, in: canvas).rect
        XCTAssertEqual(rect, ink.bounds.insetBy(dx: -8, dy: -8))
        let fragments = DocumentTextLayout(body: body).lineFragmentUsedRects()
        XCTAssertFalse(fragments.isEmpty)
        XCTAssertTrue(fragments.allSatisfy { !$0.intersects(rect) }, "text must not sit under the ink")
    }

    func test_drawingZone_paragraphInsertedAbove_movesZoneAndInk() throws {
        let canvas = makeCanvas()
        try type("first\nsecond line of text", in: canvas)
        let body = try XCTUnwrap(canvas.documentBodyView)
        let y = DocumentLayout.topInset + 60
        let ink = stroke(200, y, 260, y + 30)
        canvas.model.add(ink)
        let before = try zone(of: ink, in: canvas)
        let beforeY = try current(ink, in: canvas).bounds.minY

        let undo = canvas.model.undoManager
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        undo.removeAllActions()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        try type("top\n", in: canvas, at: 0)
        undo.endUndoGrouping()
        canvas.reflowDocumentInk()

        let after = try zone(of: ink, in: canvas)
        let lineHeight = DocumentTextLayout(body: body).lineFragmentUsedRects().first?.height ?? 0
        XCTAssertEqual(after.paragraphIndex, before.paragraphIndex + 4)
        XCTAssertEqual(after.dy, before.dy, accuracy: 0.01)
        XCTAssertEqual(try current(ink, in: canvas).bounds.minY - beforeY, lineHeight, accuracy: 1.5)
        XCTAssertEqual(after.rect, try current(ink, in: canvas).bounds.insetBy(dx: -8, dy: -8))

        undo.undo()
        canvas.reflowDocumentInk()
        XCTAssertEqual(body.textView.string, "first\nsecond line of text")
        XCTAssertEqual(try zone(of: ink, in: canvas).paragraphIndex, before.paragraphIndex)
        XCTAssertEqual(try current(ink, in: canvas).bounds.minY, beforeY, accuracy: 0.6)
        undo.redo()
        canvas.reflowDocumentInk()
        XCTAssertEqual(try zone(of: ink, in: canvas).paragraphIndex, before.paragraphIndex + 4)
        XCTAssertGreaterThan(try current(ink, in: canvas).bounds.minY, beforeY)
    }

    func test_drawingZone_strokesErased_shrinksThenRemovesZone() throws {
        let canvas = makeCanvas()
        try type(String(repeating: sentence, count: 4), in: canvas)
        let body = try XCTUnwrap(canvas.documentBodyView)
        let y = DocumentLayout.topInset + 24
        let a = stroke(100, y, 130, y + 30)
        let b = stroke(140, y, 170, y + 120)
        canvas.model.add(a)
        canvas.model.add(b)
        XCTAssertEqual(canvas.model.drawingZones?.count, 1)
        let tall = try zone(of: a, in: canvas).rect

        canvas.model.remove(ids: [b.id])
        let small = try zone(of: a, in: canvas).rect
        XCTAssertEqual(small, try current(a, in: canvas).bounds.insetBy(dx: -8, dy: -8))
        XCTAssertLessThan(small.height, tall.height)
        XCTAssertEqual(body.textView.textContainer?.exclusionPaths.count, 1)

        canvas.model.remove(ids: [a.id])
        XCTAssertEqual(canvas.model.drawingZones, [])
        XCTAssertEqual(body.textView.textContainer?.exclusionPaths.count, 0)
    }

    func test_drawingZone_dragged_reanchorsAndRewrapsText() throws {
        let canvas = makeCanvas()
        try type("one\ntwo\nthree\nfour\n" + String(repeating: sentence, count: 4), in: canvas)
        let body = try XCTUnwrap(canvas.documentBodyView)
        let y = DocumentLayout.topInset + 12
        let ink = stroke(200, y, 240, y + 30)
        canvas.model.add(ink)
        let first = try zone(of: ink, in: canvas)

        canvas.model.translate(ids: [ink.id], by: CGVector(dx: 0, dy: 90))
        let moved = try zone(of: ink, in: canvas)
        XCTAssertGreaterThan(moved.paragraphIndex, first.paragraphIndex)
        let fragments = DocumentTextLayout(body: body).lineFragmentUsedRects()
        XCTAssertTrue(fragments.allSatisfy { !$0.intersects(moved.rect) })
        XCTAssertEqual(moved.rect, try current(ink, in: canvas).bounds.insetBy(dx: -8, dy: -8))
    }

    // MARK: Migration and persistence

    func test_drawingZone_legacySketchSpacer_migratesOnOpen() throws {
        let content = NSMutableAttributedString(string: "hello\n", attributes: TextFormatting.defaultAttributes)
        let spacer = NSMutableAttributedString(attachment: NSTextAttachment(data: nil, ofType: nil))
        spacer.addAttribute(SketchSpacer.marker, value: NSNumber(value: 80), range: NSRange(location: 0, length: 1))
        spacer.append(NSAttributedString(string: "\n", attributes: TextFormatting.defaultAttributes))
        content.append(spacer)
        content.append(NSAttributedString(string: "after", attributes: TextFormatting.defaultAttributes))
        let archived = TextBlock.content(from: content)
        let decoded = TextBlock(origin: .zero, content: archived).attributedString
        XCTAssertEqual(SketchSpacer.ranges(in: decoded).count, 1)

        let ink = stroke(84, 160, 108, 188)
        let block = TextBlock(origin: CGPoint(x: DocumentLayout.sideMargin, y: DocumentLayout.topInset),
                              width: 460, content: archived)
        let legacy = InkAnchor(strokeIDs: [ink.id], kind: .sketch, charIndex: 6, offset: .zero)
        let model = CanvasModel(strokes: [ink], textBlocks: [block], layout: .document, inkAnchors: [legacy])
        let canvas = CanvasView(model: model, settings: CanvasSettings(), layout: .document)
        canvas.setFrameSize(NSSize(width: 520, height: 900))
        canvas.documentViewportDidChange()

        let body = try XCTUnwrap(canvas.documentBodyView)
        XCTAssertTrue(SketchSpacer.ranges(in: body.textStorage).isEmpty)
        XCTAssertFalse(body.textStorage.string.contains("\u{FFFC}"))
        XCTAssertEqual(body.textStorage.string, "hello\nafter")
        XCTAssertNil(model.inkAnchors)
        XCTAssertEqual(model.drawingZones?.count, 1)
        XCTAssertEqual(model.drawingZones?.first?.strokeIDs, [ink.id])
        let rect = try XCTUnwrap(model.drawingZones?.first?.rect)
        XCTAssertTrue(DocumentTextLayout(body: body).lineFragmentUsedRects().allSatisfy { !$0.intersects(rect) })
        // The saved text no longer carries the spacer.
        let saved = try XCTUnwrap(model.textBlocks.first)
        XCTAssertTrue(SketchSpacer.ranges(in: saved.attributedString).isEmpty)
    }

    func test_drawingZone_savedAndLoaded_preservesZones() throws {
        let canvas = makeCanvas()
        try type(String(repeating: sentence, count: 3), in: canvas)
        let y = DocumentLayout.topInset + 24
        let ink = stroke(100, y, 160, y + 40)
        canvas.model.add(ink)
        canvas.syncDocumentBody()
        let zones = try XCTUnwrap(canvas.model.drawingZones)
        XCTAssertEqual(zones.count, 1)

        let data = try JSONEncoder().encode(NoteDocument(model: canvas.model, viewport: nil))
        let decoded = try JSONDecoder().decode(NoteDocument.self, from: data)
        XCTAssertEqual(decoded.drawingZones, zones)

        let reopened = CanvasView(model: decoded.makeModel(), settings: CanvasSettings(), layout: .document)
        reopened.setFrameSize(NSSize(width: 520, height: 900))
        reopened.documentViewportDidChange()
        XCTAssertEqual(reopened.model.drawingZones, zones)
        let body = try XCTUnwrap(reopened.documentBodyView)
        XCTAssertEqual(body.textView.textContainer?.exclusionPaths.count, 1)
        XCTAssertTrue(DocumentTextLayout(body: body).lineFragmentUsedRects().allSatisfy { !$0.intersects(zones[0].rect) })
    }

}
