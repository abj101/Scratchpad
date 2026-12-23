import AppKit
import XCTest
@testable import CanvasKit

final class NoteTitleTests: XCTestCase {
    private func block(_ text: String, x: Double = 0, y: Double = 0) -> TextBlock {
        TextBlock(origin: CGPoint(x: x, y: y), content: TextBlock.content(from: NSAttributedString(string: text)))
    }

    func test_title_multipleTextBlocks_choosesTopmostThenLeftmost() {
        let blocks = [block("Lower", y: 100), block("Right", x: 50, y: 0), block("Left", x: -50, y: 0)]
        XCTAssertEqual(NoteTitle.derive(from: blocks), "Left")
    }

    private func cache(_ lines: [(String, Double, Double)]) -> HandwritingCache {
        HandwritingCache(recognitionVersion: 1, lines: lines.map {
            .init(digest: $0.0, strokeIDs: [], bounds: CGRect(x: $0.2, y: $0.1, width: 100, height: 20), text: $0.0)
        })
    }

    func test_title_handwritingAndText_usesReadingOrder() {
        let blocks = [block("Typed", y: 50)]
        XCTAssertEqual(NoteTitle.derive(from: blocks, handwriting: cache([("Written", 10, 0)])), "Written")
        XCTAssertEqual(NoteTitle.derive(from: blocks, handwriting: cache([("Written", 80, 0)])), "Typed")
    }

    func test_titleSanitize_specialCharacters_removesInvalidContent() {
        XCTAssertEqual(NoteTitle.sanitize("\t•\tBuy milk"), "Buy milk")
        XCTAssertEqual(NoteTitle.sanitize("\t1.\tFirst step"), "First step")
        XCTAssertEqual(NoteTitle.sanitize("a/b: c"), "a b c")
        XCTAssertEqual(NoteTitle.sanitize("..hidden"), "hidden")
        XCTAssertEqual(NoteTitle.sanitize(".4"), "0.4")
        XCTAssertNil(NoteTitle.sanitize(" \t "))
    }

    func test_titleSanitize_longInput_truncatesAtWordBreak() {
        let title = NoteTitle.sanitize("The quick brown fox jumps over the lazy dog and keeps running")!
        XCTAssertLessThanOrEqual(title.count, NoteTitle.maxLength)
        XCTAssertEqual(title, "The quick brown fox jumps over the lazy")
        XCTAssertEqual(NoteTitle.sanitize(String(repeating: "x", count: 60))?.count, NoteTitle.maxLength)
    }

    func test_title_matchingDefaultNames_recognizesNumberedNames() {
        XCTAssertTrue(NoteTitle.isDefault("Untitled"))
        XCTAssertTrue(NoteTitle.isDefault("Untitled 12"))
        XCTAssertFalse(NoteTitle.isDefault("Untitled draft"))
        XCTAssertFalse(NoteTitle.isDefault("Untitled "))
        XCTAssertTrue(NoteTitle.matches("groceries 2", base: "Groceries"))
        XCTAssertFalse(NoteTitle.matches("Groceries list", base: "Groceries"))
    }

    func test_autosaver_namedByUserAndEdit_persistsAndReportsEdit() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("Note.\(NotePackage.fileExtension)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let um = UndoManager()
        um.groupsByEvent = false
        let model = CanvasModel(undoManager: um)
        let saver = NoteAutosaver(model: model, url: url, delay: 10)
        var edits = 0
        saver.onEdit = { edits += 1 }
        um.beginUndoGrouping()
        model.addTextBlock(block("Hi"))
        um.endUndoGrouping()
        XCTAssertEqual(edits, 1)
        saver.namedByUser = false
        XCTAssertTrue(saver.flush())
        XCTAssertEqual(try NotePackage.read(from: url).namedByUser, false)
    }
}

final class NamedByUserTests: XCTestCase {
    private func doc(_ named: Bool?, _ automatic: String?) -> NoteDocument {
        var d = NoteDocument()
        d.namedByUser = named
        d.automaticName = automatic
        return d
    }

    func test_title_externalRename_detectsUserNaming() {
        XCTAssertTrue(NoteTitle.isNamedByUser(doc(false, "Groceries"), currentName: "Shopping"))
        XCTAssertFalse(NoteTitle.isNamedByUser(doc(false, "Groceries"), currentName: "Groceries"))
        XCTAssertFalse(NoteTitle.isNamedByUser(doc(false, "Groceries"), currentName: "Groceries 2"))
    }

}

final class SemanticTitleTests: XCTestCase {

    // MARK: - Helper for TextBlocks

    private func block(_ text: String, x: Double = 0, y: Double = 0) -> TextBlock {
        TextBlock(origin: CGPoint(x: x, y: y), content: TextBlock.content(from: NSAttributedString(string: text)))
    }

    private func cache(_ lines: [(String, Double, Double)]) -> HandwritingCache {
        HandwritingCache(recognitionVersion: 1, lines: lines.map {
            .init(digest: $0.0, strokeIDs: [], bounds: CGRect(x: $0.2, y: $0.1, width: 100, height: 20), text: $0.0)
        })
    }

    func test_namingText_handwritingAndText_preservesReadingOrder() {
        let blocks = [block("Typed", y: 50)]
        let hw = cache([("Top", 0, 0), ("Bottom", 100, 0)])
        XCTAssertEqual(NoteTitle.namingText(from: blocks, handwriting: hw), "Top\nTyped\nBottom")
    }

    // MARK: - namingText Tests

    func test_namingText_equationAttachment_includesLatex() {
        let line = NSMutableAttributedString(string: "Solve ")
        line.append(NSAttributedString(attachment: EquationAttachment(latex: "x^2 = 4", fontSize: 16)))
        let blocks = [TextBlock(origin: .zero, content: TextBlock.content(from: line))]
        XCTAssertEqual(NoteTitle.namingText(from: blocks), "Solve x^2 = 4")
    }

    // MARK: - cleanSuggestion Tests

    func test_cleanSuggestion_variedInput_returnsCleanTitle() {
        let cases: [(String, String?)] = [
            ("\"Calculus Limits\"", "Calculus Limits"),
            ("Title: Foo Bar", "Foo Bar"),
            ("Limits, Homework!", "Limits Homework"),
            ("Kid's Plan", "Kid's Plan"),
            ("Long-term Plan", "Long-term Plan"),
            ("One Two Three Four Five Six Seven", "One Two Three Four Five"),
            ("\n\nSecond Line\nThird Line", "Second Line"),
            ("", nil), ("   \t   ", nil), ("!!!", nil),
            ("a/b/c", "A b c"), ("a:b:c", "A b c"),
            ("\"Title: My Shopping/Groceries List!\"", "My Shopping Groceries List"),
            ("grocery list", "Grocery list")
        ]
        for (input, expected) in cases {
            XCTAssertEqual(NoteTitle.cleanSuggestion(input), expected, "input: \(input)")
        }
    }

    // MARK: - Model name checks

    func test_isNameable_nothingToName_isFalse() {
        let isWord: (String) -> Bool = { $0 != "hhhshs" }
        for text in [".4", "42", "7 8 9", "x", "2+2", "hhhshs"] {
            XCTAssertFalse(NoteTitle.isNameable(text, isWord: isWord), text)
        }
        for text in ["buy bread", "F = ma", "\\frac{1}{2} + \\frac{1}{3}"] {
            XCTAssertTrue(NoteTitle.isNameable(text, isWord: isWord), text)
        }
    }

    /// Pairs the on-device model really returned.
    func test_isSupported_rejectsNamesTheNoteDoesNotSay() {
        for (title, text) in [("Milk Eggs Bread", ".4"), ("Milk Eggs Bread", "buy bread"), ("Gibberish", "hello"),
                              ("Food Items", "milk\neggs")] {
            XCTAssertFalse(NoteTitle.isSupported(title, by: text), "\(title) for \(text)")
        }
        for (title, text) in [("Milk Eggs Bread", "Milk\neggs\nbread\nbutter"), ("Gift for Dad", "gift for dad"),
                              ("Dentist Appointment Tuesday", "call dentist tuesday to reschedule cleaning"),
                              ("Quadratic Equation", "x^2 + 5x + 6 = 0")] {
            XCTAssertTrue(NoteTitle.isSupported(title, by: text), "\(title) for \(text)")
        }
    }

    // MARK: - needsSemanticTitle Tests

    func test_semanticTitle_skipsUserNamedAndUnchangedNotes() {
        let text = "same text"
        XCTAssertFalse(NoteTitle.needsSemanticTitle(namedByUser: true, text: text, lastDigest: nil))
        XCTAssertFalse(NoteTitle.needsSemanticTitle(namedByUser: false, text: text, lastDigest: NoteTitle.digest(text)))
    }

    // MARK: - Persistence Tests

    func test_noteDocument_legacyDataWithoutDigest_decodesNil() throws {
        let oldJsonString = """
        {"version":1,"strokes":[],"textBlocks":[],"namedByUser":false}
        """
        let data = oldJsonString.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(NoteDocument.self, from: data)

        XCTAssertNil(decoded.semanticDigest)
    }

    func test_autosaver_changedSemanticDigest_persistsLatestValue() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let url = tempDir.appendingPathComponent("Test.\(NotePackage.fileExtension)")
        let model = CanvasModel()
        let autosaver = NoteAutosaver(model: model, url: url, delay: 10)

        let digest1 = NoteTitle.digest("first")
        autosaver.semanticDigest = digest1
        autosaver.markDirty()
        XCTAssertTrue(autosaver.flush())

        var doc = try NotePackage.read(from: url)
        XCTAssertEqual(doc.semanticDigest, digest1)

        let digest2 = NoteTitle.digest("second")
        autosaver.semanticDigest = digest2
        autosaver.markDirty()
        XCTAssertTrue(autosaver.flush())

        doc = try NotePackage.read(from: url)
        XCTAssertEqual(doc.semanticDigest, digest2)
    }

}
