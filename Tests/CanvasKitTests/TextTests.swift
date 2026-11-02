import XCTest
@testable import CanvasKit

final class TextTests: XCTestCase {

    // MARK: - TextBlock content round-trip

    private func roundTrip(_ string: NSAttributedString) -> NSAttributedString {
        TextBlock(origin: .zero, content: TextBlock.content(from: string)).attributedString
    }

    /// Regression: RTF kept the NSTextList but dropped the "\t1.\t" marker text,
    /// so lists turned into plain text after editing ended.
    func test_textContent_roundTrip_preservesListsAlignmentAndLinks() {
        let list = NSTextList(markerFormat: NSTextList.MarkerFormat("{decimal}."), options: 0)
        let style = NSMutableParagraphStyle()
        style.textLists = [list]
        style.alignment = .center
        let attr = NSMutableAttributedString(string: "\t1.\tFirst\n\t2.\tSecond", attributes: [
            .paragraphStyle: style, .font: NSFont.systemFont(ofSize: 15), .foregroundColor: NSColor.red,
        ])
        attr.addAttribute(.link, value: URL(string: "https://example.com")!, range: NSRange(location: 4, length: 5))

        let back = roundTrip(attr)
        XCTAssertEqual(back.string, attr.string)
        let backStyle = back.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        XCTAssertEqual(backStyle?.textLists.first?.markerFormat.rawValue, "{decimal}.")
        XCTAssertEqual(backStyle?.alignment, .center)
        XCTAssertEqual(back.attribute(.link, at: 5, effectiveRange: nil) as? URL, URL(string: "https://example.com"))
        XCTAssertEqual(back.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, NSColor.red)
    }

    // MARK: - CanvasModel text blocks

    func test_textBlock_removeThenUndo_restoresBlock() {
        let model = CanvasModel()
        model.undoManager.groupsByEvent = false

        let block = TextBlock(origin: CGPoint(x: 50, y: 50))

        model.undoManager.beginUndoGrouping()
        model.addTextBlock(block)
        model.undoManager.endUndoGrouping()

        XCTAssertEqual(model.textBlocks.count, 1)

        model.undoManager.beginUndoGrouping()
        model.removeTextBlock(id: block.id)
        model.undoManager.endUndoGrouping()

        XCTAssertEqual(model.textBlocks.count, 0)

        model.undoManager.undo()
        XCTAssertEqual(model.textBlocks.count, 1)
        XCTAssertEqual(model.textBlocks[0].id, block.id)
    }

    func test_textBlockUpdate_identicalContent_isNoOp() {
        let block = TextBlock(origin: CGPoint(x: 50, y: 50))
        let model = CanvasModel(textBlocks: [block])
        model.undoManager.groupsByEvent = false
        var changedIds: [Set<UUID>] = []
        model.onTextBlocksChange = { changedIds.append($0) }

        model.undoManager.beginUndoGrouping()
        model.updateTextBlock(block, actionName: "Edit")
        model.undoManager.endUndoGrouping()
        XCTAssertTrue(changedIds.isEmpty, "Identical update must not notify")

        var updated = block
        updated.width = 200
        model.undoManager.beginUndoGrouping()
        model.updateTextBlock(updated, actionName: "Edit")
        model.undoManager.endUndoGrouping()
        XCTAssertEqual(changedIds, [[block.id]])
        XCTAssertTrue(model.undoManager.canUndo)
    }

    // MARK: - TextFormatting

    func test_paragraphStyle_headingAppliedToMiddle_changesOnlyParagraph() {
        let storage = NSMutableAttributedString(string: "Line 1\nLine 2\nLine 3")
        let range = NSRange(location: 7, length: 6) // "Line 2"

        TextFormatting.apply(.heading(1), to: storage, range: range)

        let font = storage.attribute(.font, at: 8, effectiveRange: nil) as? NSFont
        XCTAssertNotNil(font)
        XCTAssertEqual(font?.pointSize, 26)
        XCTAssertTrue(font?.fontDescriptor.symbolicTraits.contains(.bold) ?? false)
    }

    func test_url_validAndInvalidInput_returnsExpectedURL() {
        let cases: [(String, String?, String?)] = [
            ("https://example.com", "https", "example.com"),
            ("example.com", "https", "example.com"),
            ("mailto:user@example.com", "mailto", nil),
            ("nodot", nil, nil), ("hello world", nil, nil)
        ]
        for (input, scheme, host) in cases {
            let url = TextFormatting.url(from: input)
            XCTAssertEqual(url?.scheme, scheme, "input: \(input)")
            if let host { XCTAssertEqual(url?.host, host, "input: \(input)") }
            if scheme == nil { XCTAssertNil(url, "input: \(input)") }
        }
    }

}

/// The style label and size field the formatting bar reads back from the caret.
final class TextStyleCaretTests: XCTestCase {
    private var block: TextBlockView!
    private var textView: NSTextView { block.textView }

    override func setUp() {
        block = TextBlockView(blockID: UUID(), width: 300)
        block.beginEditing()
        // No event loop in tests: give each simulated edit its own undo group.
        textView.undoManager?.groupsByEvent = false
    }

    private func edit(_ body: () -> Void) {
        textView.undoManager?.beginUndoGrouping()
        defer { textView.undoManager?.endUndoGrouping() }
        body()
    }

    func test_fontSize_selectionChanged_preservesTraits() {
        edit { textView.insertText("Head", replacementRange: textView.selectedRange()) }
        textView.setSelectedRange(NSRange(location: 0, length: 4))
        textView.textStorage?.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: 26),
                                           range: NSRange(location: 0, length: 4))
        edit { textView.setEditingFontSize(20) }
        let font = textView.textStorage?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        XCTAssertEqual(font?.pointSize, 20)
        XCTAssertTrue(font?.fontDescriptor.symbolicTraits.contains(.bold) == true)
        XCTAssertEqual(TextFormatting.paragraphStyleKind(for: font), .heading(2))
    }

}

import XCTest
@testable import CanvasKit

/// Notes-style list typing, driven through a real TextBlockView: characters via
/// insertText and Return/Backspace via doCommand(by:), the paths keystrokes take.
final class ListTypingTests: XCTestCase {
    private var block: TextBlockView!
    private var textView: NSTextView { block.textView }

    override func setUp() {
        block = TextBlockView(blockID: UUID(), width: 300)
        block.beginEditing()
        // No event loop in tests: give each simulated keystroke its own undo group.
        textView.undoManager?.groupsByEvent = false
    }

    private func type(_ s: String) {
        for ch in s {
            textView.undoManager?.beginUndoGrouping()
            defer { textView.undoManager?.endUndoGrouping() }
            switch ch {
            case "\n": textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            case "\u{8}": textView.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
            case "\t": textView.doCommand(by: #selector(NSResponder.insertTab(_:)))
            case "\u{19}": textView.doCommand(by: #selector(NSResponder.insertBacktab(_:)))
            default: textView.insertText(String(ch), replacementRange: textView.selectedRange())
            }
        }
    }

    private func toggleBullet() {
        textView.undoManager?.beginUndoGrouping()
        defer { textView.undoManager?.endUndoGrouping() }
        textView.toggleBulletList(nil)
    }

    private func toggleNumbered() {
        textView.undoManager?.beginUndoGrouping()
        defer { textView.undoManager?.endUndoGrouping() }
        textView.toggleNumberList(nil)
    }

    private func lists(at index: Int) -> [NSTextList] {
        (textView.textStorage?.attribute(.paragraphStyle, at: index, effectiveRange: nil) as? NSParagraphStyle)?.textLists ?? []
    }

    func test_bulletList_toggledTwice_restoresPlainParagraph() {
        type("Milk")
        toggleBullet()
        toggleBullet()
        XCTAssertEqual(textView.string, "Milk")
        XCTAssertTrue(lists(at: 0).isEmpty)
    }

    func test_numberedList_numberDotAndReturn_continuesList() {
        type("1. One\nTwo")
        XCTAssertEqual(textView.string, "\t1.\tOne\n\t2.\tTwo")
        XCTAssertEqual(lists(at: textView.string.utf16.count - 1).first?.markerFormat.rawValue, "{decimal}.")
    }

    func test_list_returnOnEmptyItem_exitsList() {
        type("* a\n\nplain")
        XCTAssertEqual(textView.string, "\t•\ta\nplain")
        XCTAssertTrue(lists(at: textView.string.utf16.count - 1).isEmpty)
    }

    func test_autoList_undo_restoresTypedText() {
        type("* ")
        XCTAssertEqual(textView.string, "\t•\t")
        textView.undoManager?.undo()
        XCTAssertEqual(textView.string, "*")
    }

    func test_list_commitRoundTrip_preservesList() {
        type("1. One\nTwo")
        let back = TextBlock(origin: .zero, content: TextBlock.content(from: textView.attributedString())).attributedString
        XCTAssertEqual(back.string, "\t1.\tOne\n\t2.\tTwo")
    }

    // MARK: Renumbering and nesting

    private func depth(at index: Int) -> Int { lists(at: index).count }

    func test_numberedList_insertInMiddle_renumbersFollowingItems() {
        type("1. a\nb\nc")
        textView.setSelectedRange(NSRange(location: 5, length: 0)) // end of "a"
        type("\nx")
        XCTAssertEqual(textView.string, "\t1.\ta\n\t2.\tx\n\t3.\tb\n\t4.\tc")
    }

    func test_numberedList_tabThenShiftTab_nestsAndResumesNumbering() {
        type("1. a\n\tsub\nnext\u{19}")
        XCTAssertEqual(textView.string, "\t1.\ta\n\t1.\tsub\n\t2.\tnext")
        XCTAssertEqual(depth(at: 7), 2, "'sub' is nested")
        XCTAssertEqual(depth(at: textView.string.utf16.count - 1), 1, "'next' is back at the top level")
    }

}

#if DEBUG
import AppKit
import XCTest
@testable import CanvasKit

#endif

import XCTest
@testable import CanvasKit

final class TextScaleTests: XCTestCase {

    // MARK: - Codable

    func test_textBlock_legacyDataWithoutScale_defaultsToOne() throws {
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(TextBlock(origin: .zero))) as! [String: Any]
        json.removeValue(forKey: "scale")
        let decoded = try JSONDecoder().decode(TextBlock.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(decoded.scale, 1)
    }

}

import XCTest
@testable import CanvasKit

@MainActor
final class FindMatchesTests: XCTestCase {
    override func setUp() { MockHandwritingRecognizer.version = 1 }

    func block(_ text: String, at origin: CGPoint) -> TextBlock {
        TextBlock(origin: origin, height: 20, content: TextBlock.content(from: NSAttributedString(string: text)))
    }

    func test_textSearch_caseAndDiacriticsDiffer_returnsMatchingRanges() {
        let b = block("Café au lait, CAFE", at: .zero)
        let matches = FindMatches.text("cafe", in: [b])
        XCTAssertEqual(matches.map(\.kind), [.text(blockID: b.id, range: NSRange(location: 0, length: 4)),
                                             .text(blockID: b.id, range: NSRange(location: 14, length: 4))])
        XCTAssertTrue(FindMatches.text("zzz", in: [b]).isEmpty)
        XCTAssertTrue(FindMatches.text("", in: [b]).isEmpty)
    }

    func test_textSearch_equationSourceMatches_highlightsAttachment() {
        let content = NSMutableAttributedString(string: "f(x) = ")
        content.append(NSAttributedString(attachment: EquationAttachment(latex: #"\frac{x^2}{\alpha}"#,
                                                                           fontSize: 16)))
        content.append(NSAttributedString(string: " + 1"))
        let b = TextBlock(origin: .zero, content: TextBlock.content(from: content))

        let matches = FindMatches.text("alpha", in: [b])
        XCTAssertEqual(matches.map(\.kind), [.text(blockID: b.id, range: NSRange(location: 7, length: 1))])
    }

    func test_search_textAndInk_returnsReadingOrder() async {
        let mock = MockHandwritingRecognizer()
        let model = CanvasModel()
        let low = inkStroke(CGRect(x: 0, y: 300, width: 20, height: 30))
        let high = inkStroke(CGRect(x: 100, y: 0, width: 20, height: 30))
        mock.texts[low.id] = "find me"
        mock.texts[high.id] = "also FIND"
        model.add(low); model.add(high)
        let text = block("find here", at: CGPoint(x: 0, y: 150))
        model.addTextBlock(text)
        let indexer = HandwritingIndexer(model: model, recognizer: mock, cache: nil, delay: 5)
        await indexer.flushNow()

        let ink = await FindMatches.ink("find", cache: indexer.cache, strokes: model.strokes, recognizer: mock)
        let all = FindMatches.ordered(FindMatches.text("find", in: model.textBlocks) + ink)
        XCTAssertEqual(all.map(\.kind), [.ink(strokeIDs: [high.id]),
                                         .text(blockID: text.id, range: NSRange(location: 0, length: 4)),
                                         .ink(strokeIDs: [low.id])])
        XCTAssertEqual(all[0].bounds, high.bounds)
    }

    func test_replaceInk_withTextBlock_undoesAsOneStep() {
        let um = UndoManager()
        um.groupsByEvent = false
        let model = CanvasModel(undoManager: um)
        let a = inkStroke(CGRect(x: 0, y: 0, width: 10, height: 10)), b = inkStroke(CGRect(x: 20, y: 0, width: 10, height: 10))
        um.beginUndoGrouping(); model.add(a); model.add(b); um.endUndoGrouping()
        let tb = block("hi", at: .zero)
        um.beginUndoGrouping()
        model.replace(strokeIDs: [a.id, b.id], with: tb, actionName: "Convert to Text")
        um.endUndoGrouping()
        XCTAssertTrue(model.strokes.isEmpty)
        XCTAssertEqual(model.textBlocks.map(\.id), [tb.id])
        XCTAssertEqual(um.undoActionName, "Convert to Text")
        um.undo()
        XCTAssertEqual(model.strokes.map(\.id), [a.id, b.id])
        XCTAssertTrue(model.textBlocks.isEmpty)
        um.redo()
        XCTAssertTrue(model.strokes.isEmpty)
        XCTAssertEqual(model.textBlocks.map(\.id), [tb.id])
    }
}
