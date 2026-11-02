import XCTest
import AppKit
@testable import CanvasKit

final class PersistenceTests: XCTestCase {

    // MARK: - NoteDocument tests

    func test_noteDocument_layoutAndAnchorsRoundTrip_preservesValues() throws {
        let strokeID = UUID()
        let anchor = InkAnchor(strokeIDs: [strokeID], kind: .glyph, charIndex: 4, offset: CGVector(dx: 3, dy: -2))
        let original = NoteDocument(strokes: [], textBlocks: [], layout: .document, inkAnchors: [anchor])
        let decoded = try JSONDecoder().decode(NoteDocument.self, from: JSONEncoder().encode(original))

        XCTAssertEqual(decoded.layout, .document)
        XCTAssertEqual(decoded.inkAnchors, [anchor])
        XCTAssertEqual(decoded.makeModel().layout, .document)
        XCTAssertEqual(decoded.makeModel().inkAnchors, [anchor])
    }

    func test_noteDocument_legacyLayoutMissing_defaultsToCanvas() throws {
        let data = Data(#"{"version":1,"strokes":[],"textBlocks":[]}"#.utf8)
        let document = try JSONDecoder().decode(NoteDocument.self, from: data)

        XCTAssertNil(document.layout)
        XCTAssertEqual(document.makeModel().effectiveLayout, .canvas)
    }

    func test_noteDocument_textAttributesRoundTrip_preservesFormatting() throws {
        let boldFont = NSFont.boldSystemFont(ofSize: 14)
        let redColor = NSColor.red
        let textString = NSMutableAttributedString(string: "Bold Red Text")
        textString.setAttributes([.font: boldFont, .foregroundColor: redColor], range: NSRange(location: 0, length: 4))

        let textContent = TextBlock.content(from: textString)
        let textBlock = TextBlock(id: UUID(), origin: .zero, width: 100, height: 30, content: textContent)
        let doc = NoteDocument(strokes: [], textBlocks: [textBlock], viewport: nil)

        let encoded = try JSONEncoder().encode(doc)
        let decoded = try JSONDecoder().decode(NoteDocument.self, from: encoded)
        let decodedString = decoded.textBlocks[0].attributedString

        XCTAssertEqual(decodedString.string, "Bold Red Text")

        let attrs = decodedString.attributes(at: 0, effectiveRange: nil)
        let font = attrs[.font] as? NSFont
        XCTAssertTrue(font?.fontDescriptor.symbolicTraits.contains(.bold) ?? false)

        let color = attrs[.foregroundColor] as? NSColor
        let redSRGB = NSColor.red.usingColorSpace(.sRGB) ?? NSColor.red
        guard let colorSRGB = color?.usingColorSpace(.sRGB) ?? color else { return }
        XCTAssertEqual(colorSRGB.redComponent, redSRGB.redComponent, accuracy: 0.01)
        XCTAssertEqual(colorSRGB.greenComponent, redSRGB.greenComponent, accuracy: 0.01)
        XCTAssertEqual(colorSRGB.blueComponent, redSRGB.blueComponent, accuracy: 0.01)
    }

    func test_notePackage_multipleEquationsReopened_preservesEditableEquations() throws {
        let first = EquationAttachment(latex: #"\frac{x}{y}"#, fontSize: 16)
        let preview = NSView(frame: NSRect(x: 0, y: 0, width: 40, height: 24))
        let second = EquationAttachment(latex: #"\alpha^{2}"#, fontSize: 18,
                                        previewPDF: preview.dataWithPDF(inside: preview.bounds),
                                        previewMetrics: .init(width: 40, height: 24, baseline: 18))
        let previewImage = try XCTUnwrap(second.image)
        XCTAssertTrue(previewImage.representations.contains { $0 is NSBitmapImageRep })
        XCTAssertTrue(previewImage.representations.contains { $0 is NSPDFImageRep })
        for equation in [first, second] {
            let image = try XCTUnwrap(equation.image)
            let cgImage = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
            let png = try XCTUnwrap(NSBitmapImageRep(cgImage: cgImage).representation(using: .png, properties: [:]))
            XCTAssertFalse(png.isEmpty)
        }
        let content = NSMutableAttributedString(string: "Result: ")
        content.append(NSAttributedString(attachment: first))
        content.append(NSAttributedString(string: " + "))
        content.append(NSAttributedString(attachment: second))
        let rtfd = try content.data(from: NSRange(location: 0, length: content.length),
                                    documentAttributes: [.documentType: NSAttributedString.DocumentType.rtfd])
        XCTAssertFalse(rtfd.isEmpty)
        let block = TextBlock(origin: .zero, width: 300, content: TextBlock.content(from: content))
        let document = NoteDocument(textBlocks: [block], layout: .document)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("equation-reopen-\(UUID().uuidString).scratch", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: url) }

        try NotePackage.write(document, to: url)
        let reopened = try NotePackage.read(from: url)
        let reopenedText = try XCTUnwrap(reopened.textBlocks.first).attributedString
        var equations: [EquationAttachment] = []
        reopenedText.enumerateAttribute(.attachment, in: NSRange(location: 0, length: reopenedText.length)) {
            value, _, _ in
            if let equation = value as? EquationAttachment { equations.append(equation) }
        }

        XCTAssertEqual(reopened.version, 2)
        XCTAssertEqual(equations.map(\.id), [first.id, second.id])
        XCTAssertEqual(equations.map(\.latex), [first.latex, second.latex])
    }

    func test_equationPreview_corruptData_usesSourceFallback() throws {
        let attachment = EquationAttachment(latex: #"\sqrt{x}"#, fontSize: .greatestFiniteMagnitude,
                                            previewPDF: Data("not a PDF".utf8),
                                            previewMetrics: .init(width: .infinity, height: -20, baseline: .nan))
        XCTAssertNotNil(attachment.image)
        XCTAssertTrue(attachment.bounds.origin.x.isFinite && attachment.bounds.origin.y.isFinite)
        XCTAssertTrue(attachment.bounds.width.isFinite && attachment.bounds.height.isFinite)
        XCTAssertEqual(attachment.fontSize, 512)
        XCTAssertEqual(attachment.previewMetrics?.width, 1)
        XCTAssertEqual(attachment.previewMetrics?.height, 1)
        XCTAssertEqual(attachment.previewMetrics?.baseline, 1)
        XCTAssertGreaterThan(attachment.bounds.width, 1, "Source fallback must not use corrupt preview geometry")

        let preview = NSView(frame: CGRect(x: 0, y: 0, width: 100, height: 60))
        let oversized = EquationAttachment(latex: #"\frac{x}{y}"#, fontSize: 16,
                                            previewPDF: preview.dataWithPDF(inside: preview.bounds),
                                            previewMetrics: .init(width: 100, height: 60, baseline: 40))
        let narrow = NSTextContainer(size: NSSize(width: 24, height: 100))
        let fitted = oversized.attachmentBounds(for: narrow, proposedLineFragment: CGRect(origin: .zero, size: narrow.size),
                                                 glyphPosition: .zero, characterIndex: 0)
        XCTAssertLessThanOrEqual(fitted.width, 24)
        XCTAssertEqual(fitted.height, 14.4, accuracy: 0.01)
        XCTAssertTrue(fitted.width.isFinite && fitted.height.isFinite)
    }

    // MARK: - NotePackage tests

    func test_notePackage_writtenAndRead_preservesDocument() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let stroke = Stroke(
            id: UUID(),
            points: [
                StrokePoint(x: 0, y: 0, t: 0),
                StrokePoint(x: 20, y: 30, t: 0.5)
            ],
            color: .orange,
            width: 4.5
        )
        let viewport = Viewport(center: CGPoint(x: 50, y: 100), magnification: 2)
        let original = NoteDocument(strokes: [stroke], textBlocks: [], viewport: viewport)

        let packageURL = tempDir.appendingPathComponent("TestNote.\(NotePackage.fileExtension)")
        try NotePackage.write(original, to: packageURL)

        // Verify directory structure
        XCTAssertTrue(FileManager.default.fileExists(atPath: packageURL.path))
        let documentURL = packageURL.appendingPathComponent(NotePackage.documentFileName)
        XCTAssertTrue(FileManager.default.fileExists(atPath: documentURL.path))

        // Read back and verify
        let read = try NotePackage.read(from: packageURL)
        XCTAssertEqual(read.version, NoteDocument.currentVersion)
        XCTAssertEqual(read.strokes.count, 1)
        XCTAssertEqual(read.strokes[0].id, stroke.id)
        XCTAssertEqual(read.strokes[0].width, 4.5)
        XCTAssertEqual(read.viewport, viewport)
    }

    func test_notePackage_missingDocument_reportsError() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let emptyPackageURL = tempDir.appendingPathComponent("Empty.\(NotePackage.fileExtension)")
        try FileManager.default.createDirectory(at: emptyPackageURL, withIntermediateDirectories: true)

        XCTAssertThrowsError(try NotePackage.read(from: emptyPackageURL)) { error in
            XCTAssertEqual(error as? NotePackageError, .missingDocument)
        }
    }

    func test_notePackage_futureVersion_reportsError() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let packageURL = tempDir.appendingPathComponent("BadVersion.\(NotePackage.fileExtension)")
        try FileManager.default.createDirectory(at: packageURL, withIntermediateDirectories: true)

        let documentURL = packageURL.appendingPathComponent(NotePackage.documentFileName)
        let jsonString = """
        {"version":\(NoteDocument.currentVersion + 1),"strokes":[],"textBlocks":[]}
        """
        try jsonString.data(using: .utf8)!.write(to: documentURL)

        XCTAssertThrowsError(try NotePackage.read(from: packageURL)) { error in
            if let pkgError = error as? NotePackageError {
                if case .unsupportedVersion(let v) = pkgError {
                    XCTAssertEqual(v, NoteDocument.currentVersion + 1)
                } else {
                    XCTFail("Expected unsupportedVersion error")
                }
            } else {
                XCTFail("Expected NotePackageError")
            }
        }
    }

    // MARK: - NoteLibrary tests

    func test_noteLibrary_duplicateNoteNames_generatesUniqueNames() throws {
        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suiteName = UUID().uuidString
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let library = try NoteLibrary(root: tempRoot, defaults: defaults)

        let url1 = try library.createNote(named: "Untitled")
        XCTAssertTrue(url1.lastPathComponent.hasPrefix("Untitled"))

        let url2 = try library.createNote(named: "Untitled")
        XCTAssertNotEqual(url1, url2)
        XCTAssertTrue(url2.lastPathComponent.contains("2"))

        let url3 = try library.createNote(named: "Untitled")
        XCTAssertTrue(url3.lastPathComponent.contains("3"))
    }

    func test_noteLibrary_renameToTakenName_reportsError() throws {
        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suiteName = UUID().uuidString
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let library = try NoteLibrary(root: tempRoot, defaults: defaults)
        _ = try library.createNote(named: "Note1")
        let url2 = try library.createNote(named: "Note2")

        XCTAssertThrowsError(try library.rename(url2, to: "Note1")) { error in
            XCTAssertEqual(error as? NoteLibraryError, .nameTaken)
        }
    }

    func test_noteLibrary_moveWithNameCollision_generatesUniqueName() throws {
        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suiteName = UUID().uuidString
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let library = try NoteLibrary(root: tempRoot, defaults: defaults)
        let folderURL = try library.createFolder(named: "Folder")
        try library.createNote(in: folderURL, named: "Note")
        let note2URL = try library.createNote(named: "Note")

        let movedURL = try library.move(note2URL, into: folderURL)

        XCTAssertTrue(movedURL.path.contains(folderURL.lastPathComponent))
        XCTAssertTrue(movedURL.lastPathComponent.contains("2"))
    }

    func test_noteLibrary_moveIntoDescendant_reportsError() throws {
        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suiteName = UUID().uuidString
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let library = try NoteLibrary(root: tempRoot, defaults: defaults)
        let parentURL = try library.createFolder(named: "Parent")
        let childURL = try library.createFolder(in: parentURL, named: "Child")

        XCTAssertThrowsError(try library.move(parentURL, into: childURL)) { error in
            XCTAssertEqual(error as? NoteLibraryError, .invalidMove)
        }
    }

    func test_noteLibrary_trashedNote_removesRecentEntry() throws {
        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suiteName = UUID().uuidString
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let library = try NoteLibrary(root: tempRoot, defaults: defaults)
        let url1 = try library.createNote(named: "Note1")
        let url2 = try library.createNote(named: "Note2")

        library.noteOpened(url1)
        library.noteOpened(url2)
        XCTAssertEqual(library.recents.count, 2)

        try library.moveToTrash(url2)
        XCTAssertEqual(library.recents.count, 1)
        XCTAssertEqual(library.recents[0], url1)
    }

    // MARK: - NoteAutosaver tests

    func test_autosaver_flush_synchronizesLiveContents() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("Live.scratch")
        let body = TextBlock(origin: .zero)
        let model = CanvasModel(textBlocks: [body], layout: .document)
        let saver = NoteAutosaver(model: model, url: url)
        saver.beforeSnapshot = {
            var updated = body
            updated.content = TextBlock.content(from: NSAttributedString(string: "Latest typing"))
            model.updateTextBlock(updated, actionName: nil)
        }
        saver.markDirty()
        XCTAssertTrue(saver.flush())
        XCTAssertEqual(try NotePackage.read(from: url).textBlocks.first?.attributedString.string, "Latest typing")
    }

    func test_autosaver_repeatedDirtyEvents_coalescesWrites() throws {
        let model = CanvasModel()
        let stroke = Stroke(
            id: UUID(),
            points: [StrokePoint(x: 0, y: 0, t: 0)],
            color: .blue,
            width: 2
        )
        model.add(stroke)

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let url = tempDir.appendingPathComponent("Test.\(NotePackage.fileExtension)")
        let autosaver = NoteAutosaver(model: model, url: url, delay: 0.05)

        autosaver.markDirty()
        autosaver.markDirty()
        autosaver.markDirty()

        let expectation = XCTestExpectation(description: "Saves coalesced")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1)

        let doc = try NotePackage.read(from: url)
        XCTAssertEqual(doc.strokes.count, 1)
    }

    func test_autosaver_undo_marksDocumentDirty() throws {
        let model = CanvasModel()
        model.undoManager.groupsByEvent = false
        let stroke = Stroke(
            id: UUID(),
            points: [StrokePoint(x: 0, y: 0, t: 0)],
            color: .black,
            width: 2
        )

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let url = tempDir.appendingPathComponent("Test.\(NotePackage.fileExtension)")
        let autosaver = NoteAutosaver(model: model, url: url, delay: 0.05)

        model.undoManager.beginUndoGrouping()
        model.add(stroke)
        model.undoManager.endUndoGrouping()

        XCTAssertTrue(autosaver.isDirty)

        let expectation = XCTestExpectation(description: "Saved after dirty")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1)

        XCTAssertFalse(autosaver.isDirty)

        model.undoManager.undo()
        XCTAssertTrue(autosaver.isDirty)
    }

    // MARK: - SettingsPersistence tests

    func test_defaultFontSize_savedOrInvalidValue_persistsAndValidates() throws {
        let suiteName = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = CanvasSettings()
        let persistence = SettingsPersistence(settings: settings, defaults: defaults)
        XCTAssertEqual(settings.defaultFontSize, 15)
        settings.defaultFontSize = 24.5
        XCTAssertEqual(defaults.double(forKey: "settings.defaultFontSize"), 24.5)
        let restored = CanvasSettings()
        _ = SettingsPersistence(settings: restored, defaults: defaults)
        XCTAssertEqual(restored.defaultFontSize, 24.5)
        settings.defaultFontSize = 200
        XCTAssertEqual(settings.defaultFontSize, 72)
        XCTAssertEqual(defaults.double(forKey: "settings.defaultFontSize"), 72)
        settings.defaultFontSize = -1
        XCTAssertEqual(settings.defaultFontSize, 8)
        settings.defaultFontSize = .nan
        XCTAssertEqual(settings.defaultFontSize, 15)
        XCTAssertEqual(defaults.double(forKey: "settings.defaultFontSize"), 15)
        withExtendedLifetime(persistence) {}
        for invalid: Double in [0, 200, .infinity] {
            defaults.set(invalid, forKey: "settings.defaultFontSize")
            let fresh = CanvasSettings()
            _ = SettingsPersistence(settings: fresh, defaults: defaults)
            XCTAssertEqual(fresh.defaultFontSize, 15, "Invalid saved sizes keep the default")
        }
    }

    // MARK: Discard (lead)

    func test_autosaver_discardAfterTrash_doesNotWrite() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let url = tempDir.appendingPathComponent("Gone.\(NotePackage.fileExtension)")
        let um = UndoManager()
        um.groupsByEvent = false
        let model = CanvasModel(undoManager: um)
        let saver = NoteAutosaver(model: model, url: url, delay: 0.05)
        XCTAssertTrue(saver.flush() || !saver.isDirty)
        try NotePackage.write(NoteDocument(), to: url)
        try FileManager.default.removeItem(at: url) // simulates trashing
        saver.discard()
        um.beginUndoGrouping()
        model.add(Stroke(points: [StrokePoint(x: 0, y: 0, t: 0)], color: .black, width: 2))
        um.endUndoGrouping() // e.g. a text draft committed during teardown
        XCTAssertFalse(saver.flush())
        saver.close()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }
}

import XCTest
@testable import CanvasKit

final class ClipboardTests: XCTestCase {

    func step(_ um: UndoManager, _ body: () -> Void) {
        um.beginUndoGrouping()
        body()
        um.endUndoGrouping()
    }

    // MARK: - ClipboardPayload reidentified

    func test_clipboard_multipleEquationCopies_preserveLatexAndUseFreshIDs() throws {
        let equations = [EquationAttachment(latex: #"x^{2}"#, fontSize: 18),
                         EquationAttachment(latex: #"\frac{a}{b}"#, fontSize: 16)]
        let content = NSMutableAttributedString(string: "left ")
        content.append(NSAttributedString(attachment: equations[0]))
        content.append(NSAttributedString(string: " plus "))
        content.append(NSAttributedString(attachment: equations[1]))
        content.append(NSAttributedString(string: " right"))
        let block = TextBlock(origin: .zero, content: TextBlock.content(from: content))
        let copy = ClipboardPayload(textBlocks: [block]).reidentified(offsetBy: .zero).textBlocks[0]
        var copied: [EquationAttachment] = []
        copy.attributedString.enumerateAttribute(.attachment, in: NSRange(location: 0, length: copy.attributedString.length)) {
            value, _, _ in
            if let equation = value as? EquationAttachment { copied.append(equation) }
        }

        XCTAssertEqual(copied.map(\.latex), equations.map(\.latex))
        XCTAssertTrue(zip(copied, equations).allSatisfy { $0.0.id != $0.1.id })
        XCTAssertEqual(copy.plainText, "left x^{2} plus \\frac{a}{b} right")

        let pasteboard = NSPasteboard(name: NSPasteboard.Name("equation-copy-\(UUID())"))
        defer { pasteboard.releaseGlobally() }
        ClipboardPayload(textBlocks: [block]).write(to: pasteboard)
        XCTAssertEqual(pasteboard.string(forType: .string), "left x^{2} plus \\frac{a}{b} right")
        let restored = try XCTUnwrap(ClipboardPayload.read(from: pasteboard)?.textBlocks.first)
        var restoredEquations: [EquationAttachment] = []
        restored.attributedString.enumerateAttribute(.attachment, in: NSRange(location: 0, length: restored.attributedString.length)) {
            value, _, _ in
            if let equation = value as? EquationAttachment { restoredEquations.append(equation) }
        }
        XCTAssertEqual(restoredEquations.map(\.id), equations.map(\.id))
        XCTAssertEqual(restoredEquations.map(\.latex), equations.map(\.latex))
    }

    func test_clipboard_nativeTextCopyPaste_preservesEquationsAndPlainText() {
        _ = NSApplication.shared
        let equation = EquationAttachment(latex: #"\frac{x}{y}"#, fontSize: 18)
        let source = NSMutableAttributedString(string: "value ")
        source.append(NSAttributedString(attachment: equation))
        let copyView = TextBlockView(blockID: UUID(), width: 320)
        copyView.setContents(source)
        copyView.beginEditing()
        copyView.textView.setSelectedRange(NSRange(location: 0, length: source.length))
        NSPasteboard.general.clearContents()
        copyView.textView.copy(nil)
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), #"value \frac{x}{y}"#)

        let pasteView = TextBlockView(blockID: UUID(), width: 320)
        pasteView.setContents(NSAttributedString())
        pasteView.beginEditing()
        pasteView.textView.paste(nil)
        var pasted: EquationAttachment?
        pasteView.textStorage.enumerateAttribute(.attachment,
                                                  in: NSRange(location: 0, length: pasteView.textStorage.length)) {
            value, _, _ in pasted = value as? EquationAttachment
        }
        XCTAssertNotNil(pasted)
        XCTAssertEqual(pasted?.latex, equation.latex)
        XCTAssertNotEqual(pasted?.id, equation.id)
        NSPasteboard.general.clearContents()
    }

    // MARK: - CanvasModel paste

    func test_paste_undo_removesPastedObjects() {
        let um = UndoManager()
        um.groupsByEvent = false
        let model = CanvasModel(undoManager: um)

        let s = Stroke(points: [StrokePoint(x: 0, y: 0, t: 0)], color: .black, width: 1)
        let payload = ClipboardPayload(strokes: [s])

        step(um) { model.paste(payload, offsetBy: .zero) }
        XCTAssertEqual(model.strokes.count, 1)

        um.undo()
        XCTAssertEqual(model.strokes.count, 0)
    }

    // MARK: Canvas actions

    func test_duplicate_canvasSelection_selectsOffsetCopyAndUndoesTogether() {
        let s = Stroke(points: [StrokePoint(x: 0, y: 0, t: 0), StrokePoint(x: 10, y: 10, t: 1)], color: .black, width: 2)
        let model = CanvasModel(strokes: [s])
        let settings = CanvasSettings()
        settings.tool = .pointer
        let canvas = CanvasView(model: model, settings: settings)
        canvas.selection.select([s.id])
        canvas.duplicate(nil)
        XCTAssertEqual(model.strokes.count, 2)
        XCTAssertEqual(canvas.selection.selection, [model.strokes[1].id])
        XCTAssertEqual(model.strokes[1].bounds, s.bounds.offsetBy(dx: 20, dy: 20))
        XCTAssertEqual(model.undoManager.undoActionName, "Duplicate")
        model.undoManager.undo()
        XCTAssertEqual(model.strokes, [s])
    }
}

import XCTest
@testable import CanvasKit

final class NoteConversionTests: XCTestCase {
    func test_conversion_documentToCanvas_preservesTextAndInkGeometry() {
        let body = block("Heading\nBody", at: CGPoint(x: 28, y: 72), width: 500)
        let stroke = line(id: UUID(), x: 120, y: 240)
        let zone = DrawingZone(strokeIDs: [stroke.id], rect: stroke.bounds)
        let model = CanvasModel(strokes: [stroke], textBlocks: [body], layout: .document, drawingZones: [zone])

        let snapshot = NoteConversion.canvasSnapshot(from: model, bodyID: body.id)

        XCTAssertEqual(snapshot.layout, .canvas)
        XCTAssertEqual(snapshot.textBlocks, [body])
        XCTAssertEqual(snapshot.strokes, [stroke])
        XCTAssertNil(snapshot.drawingZones)
    }

    func test_conversion_canvasToDocument_ordersRowsAndMapsInk() {
        let right = block("right", at: CGPoint(x: 180, y: 100), width: 100)
        let left = block("left", at: CGPoint(x: 30, y: 108), width: 100)
        let next = block("next", at: CGPoint(x: 30, y: 140), width: 100)
        let ink = line(id: UUID(), x: 190, y: 104)
        let model = CanvasModel(strokes: [ink], textBlocks: [right, next, left], layout: .canvas)

        let snapshot = NoteConversion.documentSnapshot(from: model, viewportWidth: 560)

        XCTAssertEqual(snapshot.layout, .document)
        XCTAssertEqual(snapshot.textBlocks.count, 1)
        let body = try! XCTUnwrap(snapshot.textBlocks.first)
        XCTAssertEqual(body.attributedString.string, "left\n\nright\n\nnext")
        XCTAssertEqual(body.origin, CGPoint(x: 28, y: DocumentLayout.topInset))
        XCTAssertEqual(body.width, 504)
        XCTAssertEqual(snapshot.strokes, [ink])
        XCTAssertNil(snapshot.drawingZones) // the document groups the ink into zones when it opens
    }

    func test_conversion_canvasDocumentCanvas_preservesEquations() throws {
        let first = EquationAttachment(latex: #"\frac{x_1}{y}"#, fontSize: 16)
        let second = EquationAttachment(latex: #"\beta^{3}"#, fontSize: 16)
        let upper = equationBlock("x = ", first, at: CGPoint(x: 30, y: 40))
        let lower = equationBlock("and ", second, at: CGPoint(x: 30, y: 100))
        let canvas = CanvasModel(textBlocks: [lower, upper], layout: .canvas)

        let documentSnapshot = NoteConversion.documentSnapshot(from: canvas, viewportWidth: 600)
        let documentBody = try XCTUnwrap(documentSnapshot.textBlocks.first).attributedString
        let documentModel = CanvasModel(textBlocks: documentSnapshot.textBlocks, layout: .document)
        let canvasSnapshot = NoteConversion.canvasSnapshot(from: documentModel, bodyID: documentSnapshot.textBlocks[0].id)
        let restored = try XCTUnwrap(canvasSnapshot.textBlocks.first).attributedString

        func equations(in text: NSAttributedString) -> [(UUID, String)] {
            var result: [(UUID, String)] = []
            text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, _, _ in
                if let equation = value as? EquationAttachment { result.append((equation.id, equation.latex)) }
            }
            return result
        }
        XCTAssertEqual(equations(in: documentBody).map { $0.0 }, [first.id, second.id])
        XCTAssertEqual(equations(in: restored).map { $0.0 }, [first.id, second.id])
        XCTAssertEqual(equations(in: restored).map { $0.1 }, [first.latex, second.latex])
    }

    private func block(_ text: String, at origin: CGPoint, width: Double) -> TextBlock {
        TextBlock(origin: origin, width: width, content: TextBlock.content(from: NSAttributedString(string: text)))
    }

    private func equationBlock(_ prefix: String, _ equation: EquationAttachment, at origin: CGPoint) -> TextBlock {
        let content = NSMutableAttributedString(string: prefix)
        content.append(NSAttributedString(attachment: equation))
        return TextBlock(origin: origin, width: 180, content: TextBlock.content(from: content))
    }

    private func line(id: UUID, x: Double, y: Double) -> Stroke {
        Stroke(id: id, points: [StrokePoint(x: x, y: y, t: 0), StrokePoint(x: x + 12, y: y, t: 0.1)],
               color: .black, width: 2)
    }
}
