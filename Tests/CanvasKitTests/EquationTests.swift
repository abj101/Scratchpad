#if DEBUG
import AppKit
import XCTest
@testable import CanvasKit

@MainActor final class EquationScribeTests: XCTestCase {
    private func canvas(layout: NoteLayout = .canvas) -> CanvasView {
        _ = NSApplication.shared
        let model = CanvasModel()
        model.layout = layout
        let view = CanvasScrollView(model: model, settings: CanvasSettings(), layout: layout)
        view.frame = CGRect(x: 0, y: 0, width: 900, height: 700)
        view.canvasView.renderEquationPreview = { _, _, _ in }
        return view.canvasView
    }

    func test_equationScribe_attributedScribe_preservesProseAndEquationAtTarget() throws {
        let view = canvas()
        var block = TextBlock(origin: CGPoint(x: 20, y: 30), width: 400)
        block.content = TextBlock.content(from: NSAttributedString(string: "Before "))
        view.model.addTextBlock(block)
        view.scribeTarget = block.id
        let equation = EquationAttachment(latex: #"\frac{x^{2}}{\alpha_{i}}"#, fontSize: 16)
        view.appendScribeContentForTesting(NSAttributedString(attachment: equation))
        view.appendScribeContentForTesting(NSAttributedString(string: " after"))
        let result = try XCTUnwrap(view.model.textBlock(id: block.id)).attributedString
        XCTAssertEqual(result.equationPlainText, #"Before \frac{x^{2}}{\alpha_{i}} after"#)
        XCTAssertEqual((result.attribute(.attachment, at: 7, effectiveRange: nil) as? EquationAttachment)?.id, equation.id)
        XCTAssertTrue(view.model.strokes.isEmpty)
    }

    func test_equationScribe_equationSourceSavedBeforePreviewAndUndo_isOneStep() throws {
        let view = canvas()
        let undo = view.model.undoManager
        undo.groupsByEvent = false
        let id = UUID()
        view.applyEquationSourceForTesting(#"\frac{a}{b}"#, id: id)
        let block = try XCTUnwrap(view.model.textBlocks.first)
        let first = try XCTUnwrap(block.attributedString.attribute(.attachment, at: 0, effectiveRange: nil) as? EquationAttachment)
        XCTAssertEqual(first.latex, #"\frac{a}{b}"#)
        XCTAssertNil(first.previewPDF)
        view.applyEquationSourceForTesting(#"\frac{a^{2}}{b}"#, id: id)
        XCTAssertEqual(view.model.textBlocks.first?.plainText, #"\frac{a^{2}}{b}"#)
        undo.undo()
        XCTAssertEqual(view.model.textBlocks.first?.plainText, #"\frac{a}{b}"#)
        undo.undo()
        XCTAssertTrue(view.model.textBlocks.isEmpty)
        undo.redo()
        undo.redo()
        XCTAssertEqual(view.model.textBlocks.first?.plainText, #"\frac{a^{2}}{b}"#)
        XCTAssertTrue(view.model.strokes.isEmpty)
    }

    /// Opening an equation must not show the live field until it holds that equation: the page
    /// still renders the previously edited source for a frame, and hiding the static preview
    /// first showed that stale equation where the click landed. The preview keeps the place
    /// until the field reports the source back, and the live math is put exactly where the
    /// preview drew it instead of on the field box's corner.
    @MainActor func test_liveEquation_sourcePending_preservesPreviewPlacement() async throws {
        let view = canvas()
        let equation = EquationAttachment(latex: #"\frac{a}{b}"#, fontSize: 24,
                                          previewMetrics: EquationPreviewMetrics(width: 28, height: 48, baseline: 27))
        var block = TextBlock(origin: CGPoint(x: 40, y: 40), width: 400)
        block.content = TextBlock.content(from: NSAttributedString(attachment: equation))
        view.model.addTextBlock(block)
        let textView = try XCTUnwrap(view.textViews[block.id])
        let rect = try XCTUnwrap(textView.rectForAttachment(at: 0))

        view.openEquationForTesting(equation.id)
        let editor = try XCTUnwrap(view.mathEditorForTesting, "Opening an equation mounts the live field")
        XCTAssertNil(textView.editingEquationID, "The preview must hold the equation until the field holds it")
        XCTAssertEqual(editor.alphaValue, 0, accuracy: 0.01, "The stale field must not be visible yet")
        try await waitUntil { editor.alphaValue != 0 }
        XCTAssertEqual(textView.editingEquationID, equation.id, "The field must take over once it holds the source")

        // The preview draws the math `fontSize * 0.2` inside the attachment's box (which
        // `rectForAttachment` inflates by 2pt for hit tolerance); the field wraps the same math
        // in its own chrome, so its content inset has to be taken off again.
        let box = rect.insetBy(dx: 2, dy: 2)
        let pad = CGFloat(equation.fontSize) * 0.2
        let expected = textView.convert(CGPoint(x: box.minX + pad, y: box.minY + pad), to: view)
        let math = CGPoint(x: editor.frame.minX + editor.contentInsets.x * textView.scale,
                           y: editor.frame.minY + editor.contentInsets.y * textView.scale)
        XCTAssertEqual(math.x, expected.x, accuracy: 0.75, "The live math must stay on the preview's left")
        XCTAssertEqual(math.y, expected.y, accuracy: 0.75, "The live math must stay on the preview's row")
    }

    func test_equationScribe_documentInsertionBetweenProse_keepsNativeUndo() throws {
        let view = canvas(layout: .document)
        let body = try XCTUnwrap(view.documentBodyView)
        let undo = view.model.undoManager
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        body.textView.insertText("Before after", replacementRange: NSRange(location: 0, length: 0))
        undo.endUndoGrouping()
        view.syncDocumentBody()
        view.scribeDocumentIndex = 7
        view.scribeTarget = view.documentBodyID
        let id = UUID()
        view.applyEquationSourceForTesting("x_{i}^{2}", id: id)
        XCTAssertEqual(body.textStorage.equationPlainText, "Before x_{i}^{2}after")
        XCTAssertEqual(view.model.textBlocks.first?.plainText, "Before x_{i}^{2}after")
        undo.undo()
        view.syncDocumentBody()
        XCTAssertEqual(body.textStorage.string, "Before after")
        undo.redo()
        view.syncDocumentBody()
        XCTAssertEqual(body.textStorage.equationPlainText, "Before x_{i}^{2}after")
        XCTAssertTrue(view.model.strokes.isEmpty)
    }
    func test_equationScribe_decoderRevisionAndRepeated_sourceKeepOneUndoStep() throws {
        for layout: NoteLayout in [.canvas, .document] {
            let view = canvas(layout: layout)
            let undo = view.model.undoManager
            undo.groupsByEvent = false
            let id = UUID()
            view.applyEquationSourceForTesting("log", id: id)
            view.applyEquationSourceForTesting(#"\log"#, id: id, undoable: false)
            view.applyEquationSourceForTesting(#"\log"#, id: id)
            undo.undo()
            if layout == .document { view.syncDocumentBody() }
            XCTAssertTrue(view.model.textBlocks.allSatisfy { $0.attributedString.length == 0 })
            undo.redo()
            if layout == .document { view.syncDocumentBody() }
            XCTAssertEqual(view.model.textBlocks.first?.plainText, #"\log"#)
        }
    }
    func test_equationPreview_errors_preserveSavedSource() throws {
        do {
            let view = canvas()
            var replies: [(Result<MathLiveRenderedPreview, Error>) -> Void] = []
            view.renderEquationPreview = { _, _, completion in replies.append(completion) }
            let undo = view.model.undoManager
            undo.groupsByEvent = false
            let id = UUID()
            view.applyEquationSourceForTesting("x", id: id)
            view.applyEquationSourceForTesting("x^{2}", id: id)
            XCTAssertEqual(replies.count, 2)
            guard replies.count == 2 else { return }
            let previewView = NSView(frame: CGRect(x: 0, y: 0, width: 80, height: 40))
            let pdf = previewView.dataWithPDF(inside: previewView.bounds)
            let preview = MathLiveRenderedPreview(pdfData: pdf, size: CGSize(width: 80, height: 40))
            replies[0](.success(preview))
            var equation = try XCTUnwrap(view.model.textBlocks.first?.attributedString.attribute(.attachment, at: 0, effectiveRange: nil) as? EquationAttachment)
            XCTAssertEqual(equation.latex, "x^{2}")
            XCTAssertNil(equation.previewPDF)
            replies[1](.success(preview))
            equation = try XCTUnwrap(view.model.textBlocks.first?.attributedString.attribute(.attachment, at: 0, effectiveRange: nil) as? EquationAttachment)
            XCTAssertEqual(equation.previewPDF, pdf)
            undo.undo()
            XCTAssertEqual(view.model.textBlocks.first?.plainText, "x")
        }
        do {
            let view = canvas()
            view.renderEquationPreview = { _, _, completion in
                completion(.failure(NSError(domain: "RendererTest", code: 1)))
            }
            view.applyEquationSourceForTesting(#"\frac{x}{y}"#, id: UUID())
            let equation = try XCTUnwrap(view.model.textBlocks.first?.attributedString.attribute(.attachment, at: 0, effectiveRange: nil) as? EquationAttachment)
            XCTAssertEqual(equation.latex, #"\frac{x}{y}"#)
            XCTAssertNotNil(equation.image)
            XCTAssertNil(equation.previewPDF)
            XCTAssertTrue(view.model.strokes.isEmpty)
        }
    }

    func test_equationScribe_activeEquationPreview_isHiddenWithoutChangingStorageOrLayout() throws {
        _ = NSApplication.shared
        let equation = EquationAttachment(latex: "XXXX", fontSize: 28)
        let block = TextBlockView(blockID: UUID(), width: 300)
        block.setContents(NSAttributedString(attachment: equation))
        let host = makeOffscreenWindow(for: block)
        defer { host.close() }
        let originalRect = try XCTUnwrap(block.rectForAttachment(at: 0))
        let originalText = NSAttributedString(attributedString: block.textStorage)
        func snapshot() throws -> Data {
            let bitmap = try XCTUnwrap(block.bitmapImageRepForCachingDisplay(in: block.bounds))
            block.cacheDisplay(in: block.bounds, to: bitmap)
            return try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        }
        let visible = try snapshot()
        block.editingEquationID = equation.id
        let hidden = try snapshot()
        XCTAssertNotEqual(visible, hidden, "The persisted preview must not draw underneath the web editor")
        XCTAssertTrue(block.textStorage.isEqual(to: originalText), "Hiding is presentation-only")
        XCTAssertEqual(block.rectForAttachment(at: 0), originalRect)
        block.editingEquationID = nil
        XCTAssertEqual(try snapshot(), visible, "Finishing must restore the single saved preview")
        let hit = try XCTUnwrap(block.equation(at: CGPoint(x: originalRect.midX, y: originalRect.midY)))
        XCTAssertEqual(hit.0.id, equation.id)
        XCTAssertNil(block.equation(at: CGPoint(x: 280, y: originalRect.midY)),
                     "Nearby prose/whitespace must not open the closest equation")
    }

    private func key(_ code: UInt16, chars: String = "",
                     modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                       timestamp: 0, windowNumber: 0, context: nil,
                                       characters: chars, charactersIgnoringModifiers: chars,
                                       isARepeat: false, keyCode: code))
    }

    /// The preview's left edge is the line's origin: growth goes right, and reaching the
    /// page edge shrinks the preview instead of wrapping it to the next line.
    func test_equationScribe_growingEquation_keepsItsLineOriginWithoutWrapping() throws {
        _ = NSApplication.shared
        func pdf(width: CGFloat) -> Data {
            let view = NSView(frame: CGRect(x: 0, y: 0, width: width, height: 20))
            return view.dataWithPDF(inside: view.bounds)
        }
        func attachment(width: CGFloat) -> EquationAttachment {
            EquationAttachment(latex: "x", fontSize: 16, previewPDF: pdf(width: width),
                               previewMetrics: EquationPreviewMetrics(width: width, height: 20, baseline: 16))
        }
        let block = TextBlockView(blockID: UUID(), width: 200, scale: 1)
        let host = makeOffscreenWindow(for: block)
        defer { host.close() }

        var text = NSMutableAttributedString(string: "Before ")
        text.append(NSAttributedString(attachment: attachment(width: 60)))
        block.setContents(text as NSAttributedString)
        let origin = try XCTUnwrap(block.rectForAttachment(at: 7))

        text = NSMutableAttributedString(string: "Before ")
        text.append(NSAttributedString(attachment: attachment(width: 400)))
        block.setContents(text as NSAttributedString)
        let grown = try XCTUnwrap(block.rectForAttachment(at: 7))

        XCTAssertEqual(grown.minX, origin.minX, accuracy: 0.5,
                       "The line must grow only to the right, never jump to another line's origin")
        XCTAssertGreaterThan(grown.width, origin.width, "The wider preview still uses the space to its right")
        XCTAssertLessThanOrEqual(grown.maxX, block.bounds.width + 1,
                                 "At the page edge the preview shrinks instead of wrapping")
    }

    /// Re-entering Scribe finds the equation the caret sits in or next to, so the
    /// suspended-math restore path can reopen it as the active editor.
    func test_equationScribe_equationAtScribeCaret_findsTheEquationBesideTheCaret() throws {
        let view = canvas(layout: .document)
        let body = try XCTUnwrap(view.documentBodyView)
        let equation = EquationAttachment(latex: #"\frac{a}{b}"#, fontSize: 16)
        let text = NSMutableAttributedString()
        text.append(NSAttributedString(attachment: equation))
        text.append(NSAttributedString(string: " tail"))
        body.setContents(text as NSAttributedString)
        view.syncDocumentBody()
        view.scribeTarget = view.documentBodyID

        view.scribeDocumentIndex = 1 // the caret sits right after the equation
        let found = try XCTUnwrap(view.equationAtScribeCaret())
        XCTAssertEqual(found.equation.id, equation.id)

        view.scribeDocumentIndex = text.length // the caret is past the trailing prose
        XCTAssertNil(view.equationAtScribeCaret(),
                     "Prose between the caret and the equation keeps it out of reach")
    }

    /// ⌘A selects the body text (ink included via `documentTextWillReplace`); Delete must
    /// clear all of it even in Scribe math, where the key otherwise deletes written letters.
    func test_equationScribe_selectAllThenDelete_clearsEverythingInScribeMath() throws {
        let view = canvas(layout: .document)
        let body = try XCTUnwrap(view.documentBodyView)
        body.setContents(NSAttributedString(string: "Hello world"))
        view.syncDocumentBody()
        view.scribeTarget = view.documentBodyID
        view.useScribeMathForTesting()
        view.writingCell = LetterCell(margin: 100, top: 100, height: 32)

        view.selectAllDocumentContent()
        XCTAssertEqual(body.textView.selectedRange(), NSRange(location: 0, length: 11))

        view.keyDown(with: try key(51))
        XCTAssertEqual(body.textStorage.string, "",
                       "⌘A then Delete must clear everything, in any mode")
    }


}


@MainActor final class EquationRecognitionIntegrationTests: XCTestCase {
    func test_equationEditor_selectAllDelete_removesLiveMathInOneStep() async throws {
        _ = NSApplication.shared
        let settings = CanvasSettings()
        settings.handwritingToText = true
        settings.scribeMath = true
        let model = CanvasModel()
        model.layout = .document
        model.undoManager.groupsByEvent = false
        let scroll = CanvasScrollView(model: model, settings: settings, layout: .document)
        scroll.frame = CGRect(x: 0, y: 0, width: 900, height: 700)
        let view = scroll.canvasView
        let window = makeOffscreenWindow(for: scroll)
        defer { window.close() }
        view.renderEquationPreview = { _, _, _ in }
        settings.inputMode = .write
        view.appendScribeContentForTesting("\t")
        view.insertMathSymbol(id: UUID(), latex: "x+1", role: .body)
        let editor = try XCTUnwrap(view.mathEditorForTesting)
        try await waitUntil { editor.isReady }
        await flush(editor)
        window.makeFirstResponder(editor.webView)
        let body = try XCTUnwrap(view.documentBodyView)
        XCTAssertEqual(body.textStorage.string, "\t\u{fffc}")
        // Its measured size can arrive after the flush on a busy machine.
        var mathFrame = CGRect.null
        for _ in 0..<20 where editor.frame != mathFrame {
            mathFrame = editor.frame
            try await Task.sleep(for: .milliseconds(150))
        }

        NSApp.sendEvent(try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
            modifierFlags: .command, timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0)))
        await flush(editor)
        XCTAssertEqual(body.textView.selectedRange(), NSRange(location: 0, length: 2))
        XCTAssertEqual(editor.frame, mathFrame, "Selecting all must keep the equation in place")
        NSApp.sendEvent(try writingKey(51, in: window, characters: "\u{7f}"))
        XCTAssertEqual(body.textStorage.string, "", "One Delete must remove the tab and equation together")
        XCTAssertNil(view.mathEditorForTesting, "The deleted equation must stop drawing immediately")
        try await Task.sleep(for: .milliseconds(100))
        view.syncDocumentBody()
        XCTAssertEqual(body.textStorage.string, "")
        XCTAssertEqual(model.textBlocks.first?.plainText, "")
        model.undoManager.undo()
        XCTAssertEqual(body.textStorage.equationPlainText, "\tx+1")
    }

    func test_equationEditor_selectAllDeleteMultipleLines_leavesNothingBehind() async throws {
        _ = NSApplication.shared
        let settings = CanvasSettings()
        settings.handwritingToText = true
        settings.scribeMath = true
        let model = CanvasModel()
        model.layout = .document
        model.undoManager.groupsByEvent = false
        let scroll = CanvasScrollView(model: model, settings: settings, layout: .document)
        scroll.frame = CGRect(x: 0, y: 0, width: 900, height: 700)
        let view = scroll.canvasView
        let window = makeOffscreenWindow(for: scroll)
        defer { window.close() }
        view.renderEquationPreview = { _, _, _ in }
        settings.inputMode = .write
        view.writingCell = LetterCell(margin: 100, top: 100, height: 32)
        view.writingRightLimit = .greatestFiniteMagnitude
        for latex in ["x+1", "y+2", "z+3"] {
            view.insertMathSymbol(id: UUID(), latex: latex, role: .body)
            let editor = try XCTUnwrap(view.mathEditorForTesting)
            try await waitUntil { editor.isReady }
            await flush(editor)
            XCTAssertTrue(view.handleWritingKey(try writingKey(36, in: window, characters: "\r")))
            try await waitUntil { view.mathEditorForTesting == nil }
        }
        let body = try XCTUnwrap(view.documentBodyView)
        view.selectAllDocumentContent()
        view.keyDown(with: try writingKey(51, in: window))
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(body.textStorage.string, "")
        XCTAssertNil(view.mathEditorForTesting)
    }

    func test_mathLine_growth_retainsPositionAndScale() async throws {
        do {
            _ = NSApplication.shared
            let settings = CanvasSettings()
            let model = CanvasModel()
            let scroll = CanvasScrollView(model: model, settings: settings)
            scroll.frame = CGRect(x: 0, y: 0, width: 900, height: 700)
            let view = scroll.canvasView
            let window = makeOffscreenWindow(for: scroll)
            defer { window.close() }
            view.renderEquationPreview = { _, _, _ in }
            var block = TextBlock(origin: CGPoint(x: 70, y: 70), width: 400)
            block.content = TextBlock.content(from: NSAttributedString(string: "Before ", attributes: TextFormatting.defaultAttributes))
            model.addTextBlock(block)
            view.selection.select([block.id])
            settings.handwritingToText = true
            settings.scribeMath = true
            settings.inputMode = .write
            view.scribeTarget = block.id
            view.insertMathSymbol(id: UUID(), latex: "x", role: .body)
            let editor = try XCTUnwrap(view.mathEditorForTesting)
            try await waitUntil { editor.isReady }
            await flush(editor)
            try await waitUntil { editor.alphaValue > 0 }
            let initial = editor.frame.minX
            let viewportX = scroll.contentView.bounds.minX
            for i in 0..<60 {
                view.insertMathSymbol(id: UUID(), latex: i.isMultiple(of: 2) ? "+" : "1", role: .body)
                await flush(editor)
                XCTAssertEqual(editor.frame.minX, initial, accuracy: 0.5, "Source fallback sizing must not wrap/re-anchor a live equation")
                XCTAssertEqual(scroll.contentView.bounds.minX, viewportX, accuracy: 0.5,
                               "Viewport follow must not pan the whole line horizontally while math grows")
                let x = try await editor.webView.evaluateJavaScript("window.scrollX") as? Double
                XCTAssertEqual(x, 0, "The math web document must not scroll horizontally during input")
            }
        }
        do {
            _ = NSApplication.shared
            let settings = CanvasSettings()
            let model = CanvasModel()
            let scroll = CanvasScrollView(model: model, settings: settings)
            scroll.frame = CGRect(x: 0, y: 0, width: 900, height: 700)
            let view = scroll.canvasView
            let window = makeOffscreenWindow(for: scroll)
            defer { window.close() }
            view.renderEquationPreview = { _, _, _ in }
            settings.handwritingToText = true
            settings.scribeMath = true
            settings.inputMode = .write
            view.insertMathSymbol(id: UUID(), latex: "x", role: .body)
            let editor = try XCTUnwrap(view.mathEditorForTesting)
            try await waitUntil { editor.isReady }
            await flush(editor)
            _ = try await editor.webView.evaluateJavaScript("""
                window.__scaled = [];
                new MutationObserver(() => { const t = document.getElementById('mf').style.transform;
                  if (t && t !== 'none') window.__scaled.push(t); })
                  .observe(document.getElementById('mf'), {attributes: true, attributeFilter: ['style']}); 0
                """)
            for i in 0..<12 {
                view.insertMathSymbol(id: UUID(), latex: i.isMultiple(of: 2) ? "+" : "1", role: .body)
                await flush(editor)
            }
            let scaled = try await editor.webView.evaluateJavaScript("window.__scaled.join(' | ')") as? String
            XCTAssertEqual(scaled, "", "A short equation with room to grow must not shrink as characters are added")
        }
    }


    func test_equationRecognitionIntegration_caret_staysVisibleAfterArrowingOutOfDenominator() async throws {
        _ = NSApplication.shared
        for layout: NoteLayout in [.canvas, .document] {
            let settings = CanvasSettings()
            let model = CanvasModel()
            model.layout = layout
            let scroll = CanvasScrollView(model: model, settings: settings, layout: layout)
            scroll.frame = CGRect(x: 0, y: 0, width: 900, height: 700)
            let view = scroll.canvasView
            let window = makeOffscreenWindow(for: scroll)
            defer { window.close() }
            view.renderEquationPreview = { _, _, _ in }
            settings.handwritingToText = true
            settings.scribeMath = true
            settings.inputMode = .write
            let numerator = UUID()
            view.insertMathSymbol(id: numerator, latex: "a", role: .body)
            let editor = try XCTUnwrap(view.mathEditorForTesting)
            try await waitUntil { editor.isReady }
            await flush(editor)
            view.insertMathFraction(operandIDs: [numerator])
            view.insertMathSymbol(id: UUID(), latex: "b", role: .body)
            await flush(editor)
            // Trackpad input keeps keyboard focus on the canvas, so arrows arrive through navigate().
            window.makeFirstResponder(view)
            _ = try await editor.webView.evaluateJavaScript("document.getElementById('mf').blur(); 0")
            editor.navigate("right")
            await flush(editor)
            try await Task.sleep(for: .milliseconds(150))
            let probe = try await editor.webView.evaluateJavaScript("""
                (() => { const mf = document.getElementById('mf');
                  const caret = mf.shadowRoot.querySelector('.ML__caret');
                  if (!caret) return 'no caret element; pos=' + mf.position + '/' + mf.lastOffset + ' focus=' + mf.hasFocus();
                  const r = caret.getBoundingClientRect(); const s = getComputedStyle(caret);
                  const after = getComputedStyle(caret, '::after');
                  return JSON.stringify({x:r.x, y:r.y, w:r.width, h:r.height, vw:innerWidth, vh:innerHeight,
                    vis:s.visibility, disp:s.display, op:s.opacity, afterW:after.width, afterH:after.height,
                    afterBg:after.backgroundColor, afterBorder:after.borderRightWidth+' '+after.borderRightColor,
                    focus:mf.hasFocus(), pos:mf.position, last:mf.lastOffset, latex:mf.value}); })()
                """) as? String
            XCTAssertEqual(editor.latex, #"\frac{a}{b}"#)
            let focused = try await editor.webView.evaluateJavaScript("document.getElementById('mf').hasFocus()") as? Bool
            XCTAssertEqual(focused, true, "\(layout): arrow navigation must leave a visible caret: \(probe ?? "nil")")
        }
    }

    func test_equationRecognitionIntegration_defaultFontSize_appliesToNewTextAndMathButNotExistingContent() async throws {
        _ = NSApplication.shared
        for layout: NoteLayout in [.canvas, .document] {
            let settings = CanvasSettings()
            settings.defaultFontSize = 24
            let model = CanvasModel()
            model.layout = layout
            let scroll = CanvasScrollView(model: model, settings: settings, layout: layout)
            scroll.frame = CGRect(x: 0, y: 0, width: 900, height: 700)
            let view = scroll.canvasView
            let window = makeOffscreenWindow(for: scroll)
            defer { window.close() }
            view.renderEquationPreview = { _, _, _ in }
            if layout == .document {
                let body = try XCTUnwrap(view.documentBodyView)
                XCTAssertEqual((body.textView.typingAttributes[.font] as? NSFont)?.pointSize, 24)
                settings.defaultFontSize = 26
                XCTAssertEqual((body.textView.typingAttributes[.font] as? NSFont)?.pointSize, 26,
                               "An empty editor should pick up settings changes")
                settings.defaultFontSize = 24
            }
            view.appendScribeContentForTesting("Before ")
            let block = try XCTUnwrap(model.textBlocks.first)
            view.insertMathSymbol(id: UUID(), latex: "x", role: .body)
            let editor = try XCTUnwrap(view.mathEditorForTesting)
            try await waitUntil { editor.isReady }
            await flush(editor)
            XCTAssertEqual(editor.fontSize, 24)
            settings.defaultFontSize = 30
            view.insertMathSymbol(id: UUID(), latex: "+1", role: .body)
            await flush(editor)
            let stored = try XCTUnwrap(model.textBlock(id: block.id)).attributedString
            XCTAssertEqual((stored.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize, 24)
            let equation = try XCTUnwrap(stored.attribute(.attachment, at: 7, effectiveRange: nil) as? EquationAttachment)
            XCTAssertEqual(equation.fontSize, 24, "Changing the default must not resize an active equation")
            view.finishMathEquation(insertNewline: true)
            try await waitUntil { view.mathEditorForTesting == nil }
            view.insertMathSymbol(id: UUID(), latex: "y", role: .body)
            let next = try XCTUnwrap(view.mathEditorForTesting)
            try await waitUntil { next.isReady }
            await flush(next)
            XCTAssertEqual(next.fontSize, 30, "New equations should use the new default")
        }
    }

    /// An inline equation is one attachment character, but it edits like a run of text:
    /// Delete against its edge edits the expression and an arrow steps into it, instead of
    /// wiping it whole or selecting it. Leaving writing mode puts the caret just after the
    /// expression, so those are the keys the user presses first.
    func test_equationEditor_selection_keepsNoteAndEditsEquation() async throws {
        do {
            _ = NSApplication.shared
            let settings = CanvasSettings()
            settings.handwritingToText = true
            settings.scribeMath = true
            let model = CanvasModel()
            model.layout = .document
            model.undoManager.groupsByEvent = false
            let scroll = CanvasScrollView(model: model, settings: settings, layout: .document)
            scroll.frame = CGRect(x: 0, y: 0, width: 900, height: 700)
            let view = scroll.canvasView
            let window = makeOffscreenWindow(for: scroll)
            defer { window.close() }
            view.renderEquationPreview = { _, _, _ in }
            settings.inputMode = .write
            view.appendScribeContentForTesting("Before ")
            view.insertMathSymbol(id: UUID(), latex: "x+1+y", role: .body)
            let editor = try XCTUnwrap(view.mathEditorForTesting)
            try await waitUntil { editor.isReady }
            await flush(editor)
            window.makeFirstResponder(editor.webView)

            settings.toggleWritingMode()
            try await waitUntil { view.mathEditorForTesting == nil }
            let body = try XCTUnwrap(view.documentBodyView)
            XCTAssertEqual(body.textStorage.string, "Before \u{fffc}", "Leaving writing mode keeps the expression")

            // Focus sits in the note with the caret right after the expression. One Backspace
            // edits the expression: it neither wipes it nor selects it as one object.
            window.makeFirstResponder(body.textView)
            body.textView.setSelectedRange(NSRange(location: body.textStorage.length, length: 0))
            body.textView.deleteBackward(nil)
            try await waitUntil { model.textBlocks.first?.plainText == "Before x+1+" }
            XCTAssertEqual(model.textBlocks.first?.plainText, "Before x+1+",
                           "Backspace against the expression drops one symbol")
            XCTAssertEqual(body.textStorage.string, "Before \u{fffc}", "The expression stays in the note")
            XCTAssertEqual(body.textView.selectedRange().length, 0, "The expression is not selected as a unit")

            // Escape closes the field, and the arrow enters the expression from the note again.
            view.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: 2, windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
                charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)))
            try await waitUntil { view.mathEditorForTesting == nil }
            window.makeFirstResponder(body.textView)
            body.textView.setSelectedRange(NSRange(location: body.textStorage.length, length: 0))
            body.textView.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: 3, windowNumber: window.windowNumber, context: nil,
                characters: String(utf16CodeUnits: [0xF702], count: 1),
                charactersIgnoringModifiers: String(utf16CodeUnits: [0xF702], count: 1), isARepeat: false, keyCode: 123)))
            let arrowed = try XCTUnwrap(view.mathEditorForTesting, "A left arrow at the expression enters it")
            try await waitUntil { arrowed.isReady }
            await flush(arrowed)
            try await Task.sleep(for: .milliseconds(50))
            let caret = try await arrowed.webView.evaluateJavaScript("""
                (function(){ const mf = document.getElementById('mf');
                  return JSON.stringify({pos: mf.position, last: mf.lastOffset}); })()
                """) as? String
            let data = try XCTUnwrap(caret?.data(using: .utf8))
            let range = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertGreaterThan(range["last"] as? Int ?? 0, 0, "The expression is open: \(caret ?? "nil")")
            XCTAssertEqual(range["pos"] as? Int, range["last"] as? Int,
                           "The caret enters at the end it was pressed from: \(caret ?? "nil")")
            XCTAssertEqual(model.textBlocks.first?.plainText, "Before x+1+", "An arrow must not edit the expression")
        }
        do {
            _ = NSApplication.shared
            for layout: NoteLayout in [.document, .canvas] {
                let settings = CanvasSettings()
                settings.handwritingToText = true
                settings.scribeMath = true
                let model = CanvasModel()
                model.layout = layout
                model.undoManager.groupsByEvent = false
                let scroll = CanvasScrollView(model: model, settings: settings, layout: layout)
                scroll.frame = CGRect(x: 0, y: 0, width: 900, height: 700)
                let view = scroll.canvasView
                let window = makeOffscreenWindow(for: scroll)
                defer { window.close() }
                view.renderEquationPreview = { _, _, _ in }
                settings.inputMode = .write
                view.insertMathSymbol(id: UUID(), latex: "x+1", role: .body)
                let editor = try XCTUnwrap(view.mathEditorForTesting)
                try await waitUntil { editor.isReady }
                await flush(editor)
                window.makeFirstResponder(editor.webView)
                // ⌘A while the equation field has focus selects the whole note, text and ink.
                view.selectAllDocumentContent()
                editor.navigate("selectAll")
                if let body = view.documentBodyView {
                    XCTAssertGreaterThan(body.textView.selectedRange().length, 0, "\(layout): ⌘A selects the note")
                }

                settings.toggleWritingMode()
                try await waitUntil { view.mathEditorForTesting == nil }
                if let body = view.documentBodyView {
                    XCTAssertEqual(body.textView.selectedRange().length, 0,
                                   "\(layout): leaving writing mode must drop the equation's note-wide selection")
                }

                view.keyDown(with: try writingKey(51, in: window))
                XCTAssertEqual(model.textBlocks.count, 1, "\(layout): Delete after leaving writing mode must keep the expression")
                XCTAssertEqual(model.textBlocks.first?.plainText, "x+1", "\(layout): the expression survives Delete")
                if let body = view.documentBodyView {
                    XCTAssertEqual(body.textStorage.string, "\u{fffc}", "\(layout): the document text is unchanged")
                }
            }
        }
    }

    /// The canvas keeps one MathLive page and retargets it for every equation, so the
    /// second expression opens on a field that is already loaded and laid out instead of
    /// paying for a page load (and the open-time layout race that came with it).
    func test_equationEditor_pageLifecycle_reusesAndReleasesPage() async throws {
        do {
            _ = NSApplication.shared
            let settings = CanvasSettings()
            settings.handwritingToText = false
            settings.inputMode = .write
            let model = CanvasModel()
            let scroll = CanvasScrollView(model: model, settings: settings)
            scroll.frame = CGRect(x: 0, y: 0, width: 900, height: 700)
            let view = scroll.canvasView
            let window = makeOffscreenWindow(for: scroll)
            defer { window.close() }
            view.useScribeMathForTesting()
            view.renderEquationPreview = { _, _, _ in }
            view.writingCell = LetterCell(margin: 100, top: 100, height: 32)
            view.writingRightLimit = .greatestFiniteMagnitude

            let coldStart = Date()
            view.insertMathSymbol(id: UUID(), latex: "x", role: .body)
            let first = try XCTUnwrap(view.mathEditorForTesting, "Handwriting must mount the equation editor")
            try await waitUntil { first.isReady }
            let coldOpen = Date().timeIntervalSince(coldStart)
            XCTAssertTrue(first.isReady, "Bundled MathLive should load offline")
            await flush(first)
            // A marker in the live document proves later equations run in this same page.
            _ = try await first.webView.evaluateJavaScript("window.__livePage = 'first'; 0")

            XCTAssertTrue(view.handleWritingKey(try writingKey(36, in: window, characters: "\r")))
            try await waitUntil { view.mathEditorForTesting == nil }
            XCTAssertNil(view.mathEditorForTesting, "Return must close the equation")

            let warmStart = Date()
            view.insertMathSymbol(id: UUID(), latex: "y", role: .body)
            let second = try XCTUnwrap(view.mathEditorForTesting)
            // The field is live on the same turn the equation opens: a page that had to load
            // could not report ready until an await had passed.
            XCTAssertTrue(second.isReady, "A reused page is live the moment the equation opens")
            try await waitUntil { second.isReady }
            let warmOpen = Date().timeIntervalSince(warmStart)
            XCTAssertTrue(second === first, "Every equation must retarget the page the canvas already has")
            XCTAssertLessThan(warmOpen, 0.05,
                              "Entering the second equation must not wait on a page load (\(warmOpen)s vs \(coldOpen)s for the first)")
            await flush(second)
            XCTAssertEqual(second.latex, "y")
            XCTAssertEqual(model.textBlocks.first?.plainText, "x\ny")
            let token = try await second.webView.evaluateJavaScript("window.__livePage") as? String
            XCTAssertEqual(token, "first", "The reused page must be the document that was already loaded, not a reload")
        }
        do {
            _ = NSApplication.shared
            let settings = CanvasSettings()
            settings.handwritingToText = false
            settings.inputMode = .write
            let model = CanvasModel()
            let scroll = CanvasScrollView(model: model, settings: settings)
            scroll.frame = CGRect(x: 0, y: 0, width: 900, height: 700)
            let view = scroll.canvasView
            let window = makeOffscreenWindow(for: scroll)
            defer { window.close() }
            view.useScribeMathForTesting()
            view.renderEquationPreview = { _, _, _ in }
            view.writingCell = LetterCell(margin: 100, top: 100, height: 32)
            view.writingRightLimit = .greatestFiniteMagnitude
            // A generous window proves the warm re-entry; the release check shortens it below.
            view.mathEditorIdleReleaseDelayForTesting = 2.0

            func closeEquation(_ label: String) async throws {
                XCTAssertTrue(view.handleWritingKey(try writingKey(36, in: window, characters: "\r")),
                              "\(label): Return must close the equation")
                try await waitUntil { view.mathEditorForTesting == nil }
                XCTAssertNil(view.mathEditorForTesting, "\(label): Return must close the equation")
            }

            view.insertMathSymbol(id: UUID(), latex: "x", role: .body)
            let first = try XCTUnwrap(view.mathEditorForTesting, "Handwriting must mount the equation editor")
            try await waitUntil { first.isReady }
            XCTAssertTrue(first.isReady, "Bundled MathLive should load offline")
            try await closeEquation("first")

            // Re-entering inside the idle window is still the loaded page.
            view.insertMathSymbol(id: UUID(), latex: "y", role: .body)
            let warm = try XCTUnwrap(view.mathEditorForTesting, "The next symbol must mount the editor")
            XCTAssertTrue(warm === first, "Editing inside the idle window must keep the loaded page")
            try await waitUntil { warm.isReady }
            view.mathEditorIdleReleaseDelayForTesting = 0.15
            try await closeEquation("warm")

            // Left alone past the idle window the page is gone, web content process included.
            try await waitUntil { view.reusableMathEditorForTesting == nil }
            XCTAssertNil(view.reusableMathEditorForTesting, "An idle note must release the shared MathLive page")
            XCTAssertNil(first.superview)

            // The next expression loads a fresh page instead of the released one.
            view.insertMathSymbol(id: UUID(), latex: "z", role: .body)
            let fresh = try XCTUnwrap(view.mathEditorForTesting, "A new expression must mount a new editor")
            XCTAssertFalse(fresh === first, "The released page must not be reused")
            try await waitUntil { fresh.isReady }
            XCTAssertTrue(fresh.isReady, "The fresh page must load offline too")
            await flush(fresh)
            XCTAssertEqual(fresh.latex, "z")
        }
    }

    /// An idle note must not keep the shared MathLive page (and its web content process)
    /// alive forever, but editing that resumes inside the idle window still finds the warm
    /// page. The next expression after the release mounts a fresh page.


    /// Clicking an equation in the note places the caret where the click landed, so editing
    /// it feels like clicking into a run of text instead of always starting at the end.
    func test_equationRecognitionIntegration_clickingAnEquationInTheNote_placesTheCaretWhereItWasClicked() async throws {
        _ = NSApplication.shared
        let settings = CanvasSettings()
        settings.handwritingToText = true
        settings.scribeMath = true
        let model = CanvasModel()
        model.layout = .document
        model.undoManager.groupsByEvent = false
        let scroll = CanvasScrollView(model: model, settings: settings, layout: .document)
        scroll.frame = CGRect(x: 0, y: 0, width: 900, height: 700)
        let view = scroll.canvasView
        let window = makeOffscreenWindow(for: scroll)
        defer { window.close() }
        view.renderEquationPreview = { _, _, _ in }
        settings.inputMode = .write
        view.appendScribeContentForTesting("Before ")
        view.insertMathSymbol(id: UUID(), latex: "x+1+y", role: .body)
        let editor = try XCTUnwrap(view.mathEditorForTesting)
        try await waitUntil { editor.isReady }
        await flush(editor)
        settings.toggleWritingMode()
        try await waitUntil { view.mathEditorForTesting == nil }
        let body = try XCTUnwrap(view.documentBodyView)
        let rect = try XCTUnwrap(body.rectForAttachment(at: 7))
        let middle = body.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil)
        let click = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: middle, modifierFlags: [],
            timestamp: 1, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        body.textView.mouseDown(with: click)
        let opened = try XCTUnwrap(view.mathEditorForTesting, "A click on the expression opens it")
        try await waitUntil { opened.isReady }
        await flush(opened)
        try await Task.sleep(for: .milliseconds(80))
        let caret = try await opened.webView.evaluateJavaScript("""
            (function(){ const mf = document.getElementById('mf');
              return JSON.stringify({pos: mf.position, last: mf.lastOffset, value: mf.value}); })()
            """) as? String
        let data = try XCTUnwrap(caret?.data(using: .utf8))
        let range = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let last = range["last"] as? Int ?? 0
        // The field is laid out by Auto Layout, so its own geometry can still be empty when
        // the click is routed; flipping through that empty height parked the caret before
        // the first symbol.
        XCTAssertGreaterThan(last, 0, "The expression is open: \(caret ?? "nil")")
        XCTAssertGreaterThan(range["pos"] as? Int ?? 0, 0, "The caret must follow the click into the middle: \(caret ?? "nil")")
        XCTAssertLessThan(range["pos"] as? Int ?? 0, last, "The caret must not jump to the end: \(caret ?? "nil")")
        XCTAssertEqual(model.textBlocks.first?.plainText, "Before x+1+y", "A click must not edit the expression")
    }


    private func writingKey(_ code: UInt16, in window: NSWindow, characters: String = "") throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: characters,
            charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
    }

    func test_equationRecognitionIntegration_cornerAdvance_leavesFilledDenominatorAndDeleteRemovesMathNewlines() async throws {
        _ = NSApplication.shared
        for layout: NoteLayout in [.canvas, .document] {
            let settings = CanvasSettings()
            settings.handwritingToText = true
            settings.scribeMath = true
            let model = CanvasModel()
            model.layout = layout
            model.undoManager.groupsByEvent = false
            let scroll = CanvasScrollView(model: model, settings: settings, layout: layout)
            scroll.frame = CGRect(x: 0, y: 0, width: 900, height: 700)
            let view = scroll.canvasView
            let window = makeOffscreenWindow(for: scroll)
            defer { window.close() }
            settings.inputMode = .write
            XCTAssertEqual(settings.effectiveInputMode, .scribe)
            view.renderEquationPreview = { _, _, _ in }
            view.writingCell = LetterCell(margin: 100, top: 100, height: 32)
            view.tabletSource.buttonZones = WritingLayout.scribeZones()
            let numerator = UUID()
            view.insertMathSymbol(id: numerator, latex: "ab", role: .body)
            let editor = try XCTUnwrap(view.mathEditorForTesting)
            try await waitUntil { editor.isReady }
            XCTAssertTrue(editor.isReady)
            await flush(editor)
            view.insertMathFraction(operandIDs: [numerator])
            view.insertMathSymbol(id: UUID(), latex: "cd", role: .body)
            await flush(editor)
            view.handleTouches([TouchSample(id: AnyHashable(1), normalized: CGPoint(x: 0.03, y: 0.2))], timestamp: 1)
            view.handleTouches([], timestamp: 1.1)
            // Zone taps are dispatched after the touch state update.
            try await Task.sleep(for: .milliseconds(25))
            await flush(editor)
            view.insertMathSymbol(id: UUID(), latex: "+x", role: .body)
            await flush(editor)
            XCTAssertEqual(editor.latex, #"\frac{ab}{cd}+x"#, "Corner advance must leave the denominator")
            XCTAssertTrue(view.isCursorLocked)

            XCTAssertTrue(view.handleWritingKey(try writingKey(36, in: window, characters: "\r")))
            try await waitUntil { view.mathEditorForTesting == nil }
            XCTAssertNil(view.mathEditorForTesting)
            XCTAssertEqual(model.textBlocks.first?.plainText, #"\frac{ab}{cd}+x"# + "\n")
            XCTAssertTrue(view.handleWritingKey(try writingKey(36, in: window, characters: "\r")))
            XCTAssertEqual(model.textBlocks.first?.plainText, #"\frac{ab}{cd}+x"# + "\n\n")
            for remaining in ["\n", ""] {
                XCTAssertTrue(view.handleWritingKey(try writingKey(51, in: window)))
                XCTAssertEqual(model.textBlocks.first?.plainText, #"\frac{ab}{cd}+x"# + remaining,
                               "Delete must remove exactly one newline without deleting the equation")
            }
            model.undoManager.undo()
            if layout == .document { view.syncDocumentBody() }
            XCTAssertEqual(model.textBlocks.first?.plainText, #"\frac{ab}{cd}+x"# + "\n")
        }
    }

    func test_equationRecognitionIntegration_backspaceInEmptyMathLine_returnsToPreviousEquation() async throws {
        _ = NSApplication.shared
        for layout: NoteLayout in [.canvas, .document] {
            let settings = CanvasSettings()
            settings.handwritingToText = true
            settings.scribeMath = true
            let model = CanvasModel()
            model.layout = layout
            let scroll = CanvasScrollView(model: model, settings: settings, layout: layout)
            scroll.frame = CGRect(x: 0, y: 0, width: 900, height: 700)
            let view = scroll.canvasView
            let window = makeOffscreenWindow(for: scroll)
            defer { window.close() }
            settings.inputMode = .write
            view.renderEquationPreview = { _, _, _ in }
            view.writingCell = LetterCell(margin: 100, top: 100, height: 32)
            func settle(_ editor: MathLiveEditorView) async throws {
                try await waitUntil { editor.isReady }
                await flush(editor)
            }
            view.insertMathSymbol(id: UUID(), latex: "x", role: .body)
            try await settle(try XCTUnwrap(view.mathEditorForTesting))
            XCTAssertTrue(view.handleWritingKey(try writingKey(36, in: window, characters: "\r")))
            try await waitUntil { view.mathEditorForTesting == nil }
            view.insertMathSymbol(id: UUID(), latex: "y", role: .body)
            let second = try XCTUnwrap(view.mathEditorForTesting)
            try await settle(second)
            XCTAssertEqual(model.textBlocks.first?.plainText, "x\ny")
            second.navigate("delete")
            try await settle(second)
            // Focus sits in the web field, so Backspace arrives there, not at handleWritingKey.
            _ = try await second.webView.evaluateJavaScript(
                "window.dispatchEvent(new KeyboardEvent('keydown', {key: 'Backspace', bubbles: true, cancelable: true})); 0")
            // The canvas reuses one MathLive page, so the reopened equation is the same
            // instance retargeted at `x`; wait for the field to carry that source again.
            try await waitUntil { view.mathEditorForTesting?.latex == "x" }
            if layout == .document { view.syncDocumentBody() }
            XCTAssertEqual(model.textBlocks.first?.plainText, "x", "\(layout): Backspace on an empty line joins the previous line")
            let reopened = try XCTUnwrap(view.mathEditorForTesting, "\(layout): previous equation reopens for editing")
            XCTAssertTrue(reopened === second, "\(layout): the reopened equation reuses the page the canvas already had")
            try await settle(reopened)
            XCTAssertEqual(reopened.latex, "x")
            let focused = try await reopened.webView.evaluateJavaScript("document.getElementById('mf').hasFocus()") as? Bool
            XCTAssertEqual(focused, true, "\(layout): the reopened equation shows its caret without new input")
        }
    }

    func test_equationRecognitionIntegration_mathDeleteReaches_proseWrittenBeforeSwitching() async throws {
        _ = NSApplication.shared
        for layout: NoteLayout in [.canvas, .document] {
            let settings = CanvasSettings()
            settings.handwritingToText = true
            let model = CanvasModel()
            model.layout = layout
            let scroll = CanvasScrollView(model: model, settings: settings, layout: layout)
            scroll.frame = CGRect(x: 0, y: 0, width: 900, height: 700)
            let view = scroll.canvasView
            let window = makeOffscreenWindow(for: scroll)
            defer { window.close() }
            settings.inputMode = .write
            view.renderEquationPreview = { _, _, _ in }
            view.writingCell = LetterCell(margin: 100, top: 100, height: 32)
            // Math first, then prose after it, then back to math.
            settings.scribeMath = true
            view.insertMathSymbol(id: UUID(), latex: "x", role: .body)
            let editor = try XCTUnwrap(view.mathEditorForTesting)
            try await waitUntil { editor.isReady }
            await flush(editor)
            settings.scribeMath = false
            try await waitUntil { view.mathEditorForTesting == nil }
            view.appendScribeContentForTesting(" hello world")
            settings.scribeMath = true
            try await Task.sleep(for: .milliseconds(100))
            if let reopened = view.mathEditorForTesting {
                try await waitUntil { reopened.isReady }
                // With focus in the web field, Backspace is handled there.
                _ = try await reopened.webView.evaluateJavaScript(
                    "window.dispatchEvent(new KeyboardEvent('keydown', {key: 'Backspace', bubbles: true, cancelable: true})); 0")
                try await waitUntil {
                    if layout == .document { view.syncDocumentBody() }
                    return model.textBlocks.first?.plainText == "x hello"
                }
            } else {
                XCTAssertTrue(view.handleWritingKey(try writingKey(51, in: window)))
            }
            if layout == .document { view.syncDocumentBody() }
            XCTAssertEqual(model.textBlocks.first?.plainText, "x hello worl", "\(layout): Delete in math removes the last prose character")
        }
    }

    func test_mathWriting_commitAtNextPenDown_panelStaysOnTheMappedCell() throws {
        _ = NSApplication.shared
        let settings = CanvasSettings()
        settings.handwritingToText = true
        settings.scribeMath = true
        let model = CanvasModel()
        let scroll = CanvasScrollView(model: model, settings: settings, layout: .canvas)
        scroll.frame = CGRect(x: 0, y: 0, width: 900, height: 700)
        let view = scroll.canvasView
        let window = makeOffscreenWindow(for: scroll)
        defer { window.close() }
        settings.inputMode = .write
        XCTAssertEqual(settings.effectiveInputMode, .scribe)
        view.renderEquationPreview = { _, _, _ in }
        let panel = try XCTUnwrap(view.writingPanel)
        func touch(_ x: CGFloat, _ y: CGFloat, _ t: TimeInterval) {
            view.handleTouches([TouchSample(id: AnyHashable(Int(t)), normalized: CGPoint(x: x, y: y))], timestamp: t)
        }
        view.tabletSource.penChanged(.down, timestamp: 0)
        view.handleTouches([], timestamp: 0.5)
        // A `1`, then the next symbol's pen-down to its right before the idle commit.
        for (k, y) in [0.75, 0.7, 0.5, 0.3, 0.25].enumerated() { touch(0.4, y, 1 + 0.01 * Double(k)) }
        view.handleTouches([], timestamp: 1.1)
        XCTAssertEqual(view.pendingLetter.count, 1)
        let mapped = view.tabletSource.mapping.visibleWorldRect
        for (k, y) in [0.75, 0.7, 0.6].enumerated() { touch(0.6, y, 2 + 0.01 * Double(k)) }
        XCTAssertTrue(view.tabletSource.isDrawing)
        XCTAssertEqual(view.writtenLetters.count, 1, "the pending symbol commits at the next pen-down")
        XCTAssertEqual(view.tabletSource.mapping.visibleWorldRect, mapped, "the mapping holds through the stroke")
        XCTAssertEqual(panel.cell?.rect, view.tabletSource.mapping.visibleWorldRect,
                       "the panel must show the cell the trackpad maps to, or the ink slides under the finger")
    }

    func test_scribeNextTap_afterTheWordCommitted_typesTheSpaceRightAway() throws {
        _ = NSApplication.shared
        let settings = CanvasSettings()
        settings.handwritingToText = true
        settings.writingAssistance = .full
        let model = CanvasModel()
        let scroll = CanvasScrollView(model: model, settings: settings, layout: .canvas)
        scroll.frame = CGRect(x: 0, y: 0, width: 900, height: 700)
        let view = scroll.canvasView
        let window = makeOffscreenWindow(for: scroll)
        defer { window.close() }
        settings.inputMode = .write
        XCTAssertEqual(settings.effectiveInputMode, .scribe)
        view.appendScribeContentForTesting(NSAttributedString(string: "Hello"))
        view.tabletSource.buttonZones = WritingLayout.scribeZones()
        view.handleTouches([], timestamp: 0.5)
        view.handleTouches([TouchSample(id: AnyHashable(1), normalized: CGPoint(x: 0.02, y: 0.25))], timestamp: 1)
        view.handleTouches([], timestamp: 1.1)
        for _ in 0..<20 where model.textBlocks.first?.plainText != "Hello " { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertEqual(model.textBlocks.first?.plainText, "Hello ")
    }

    func test_writing_nextTapWithLetterInProgress_commitsItAndAddsTheSpace() throws {
        _ = NSApplication.shared
        let settings = CanvasSettings()
        settings.handwritingToText = true
        let model = CanvasModel()
        let scroll = CanvasScrollView(model: model, settings: settings, layout: .canvas)
        scroll.frame = CGRect(x: 0, y: 0, width: 900, height: 700)
        let view = scroll.canvasView
        let window = makeOffscreenWindow(for: scroll)
        defer { window.close() }
        settings.inputMode = .write
        XCTAssertEqual(settings.effectiveInputMode, .scribe)
        XCTAssertTrue(settings.writingAutoAdvance)
        let cell = try XCTUnwrap(view.writingCell)
        let bar = Stroke(points: [StrokePoint(x: cell.cursorX + 4, y: cell.top + 2, t: 0),
                                  StrokePoint(x: cell.cursorX + 4, y: cell.top + 12, t: 0.1)],
                         color: RGBA(r: 0, g: 0, b: 0, a: 1), width: 1)
        view.pendingLetter = [bar]
        view.handleTouches([TouchSample(id: AnyHashable(1), normalized: CGPoint(x: 0.03, y: 0.25))], timestamp: 1)
        view.handleTouches([], timestamp: 1.1)
        for _ in 0..<20 where model.textBlocks.first?.plainText.hasSuffix(" ") != true {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertTrue(view.pendingLetter.isEmpty)
        let text = try XCTUnwrap(model.textBlocks.first?.plainText)
        XCTAssertEqual(text.count, 2, "one Next tap: the letter, then the space (got \(text.debugDescription))")
        XCTAssertTrue(text.hasSuffix(" "))
    }

    func test_equationRecognitionIntegration_proseReturnDelete_keepsPrivateWritingCellOnItsInputRow() throws {
        _ = NSApplication.shared
        for layout: NoteLayout in [.canvas, .document] {
            let settings = CanvasSettings()
            settings.handwritingToText = true
            let model = CanvasModel()
            model.layout = layout
            let scroll = CanvasScrollView(model: model, settings: settings, layout: layout)
            scroll.frame = CGRect(x: 0, y: 0, width: 900, height: 700)
            let view = scroll.canvasView
            let window = makeOffscreenWindow(for: scroll)
            defer { window.close() }
            settings.inputMode = .write
            XCTAssertEqual(settings.effectiveInputMode, .scribe)
            view.writingCell = LetterCell(margin: 100, top: 100, height: 32)
            view.appendScribeContentForTesting(NSAttributedString(string: "Hello"))
            let initialTop = try XCTUnwrap(view.writingCell).top
            for _ in 0..<3 { XCTAssertTrue(view.handleWritingKey(try writingKey(36, in: window, characters: "\r"))) }
            XCTAssertEqual(model.textBlocks.first?.plainText, "Hello\n\n\n")
            // A delete swipe works like the Delete key.
            view.tabletSource.onSwipe?(.twoLeft)
            for _ in 0..<20 where model.textBlocks.first?.plainText != "Hello\n\n" { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            XCTAssertEqual(model.textBlocks.first?.plainText, "Hello\n\n", "\(layout): swipe deletes")
            for remaining in ["\n", ""] {
                XCTAssertTrue(view.handleWritingKey(try writingKey(51, in: window)))
                XCTAssertEqual(model.textBlocks.first?.plainText, "Hello" + remaining)
                XCTAssertEqual(view.writingCell?.top, initialTop,
                               "Newlines belong to the output document, not the private trackpad input row")
            }
        }
    }

    func test_equationRecognitionIntegration_singleClick_opensEquationAndOneEscapeClosesItInBothLayouts() async throws {
        _ = NSApplication.shared
        for layout: NoteLayout in [.canvas, .document] {
            let settings = CanvasSettings()
            let model = CanvasModel()
            model.layout = layout
            let scroll = CanvasScrollView(model: model, settings: settings, layout: layout)
            scroll.frame = CGRect(x: 0, y: 0, width: 900, height: 700)
            let window = makeOffscreenWindow(for: scroll)
            defer { window.close() }
            let canvas = scroll.canvasView
            canvas.renderEquationPreview = { _, _, _ in }
            let id = UUID()
            canvas.applyEquationSourceForTesting(#"\frac{ab}{cd}"#, id: id)
            let block = try XCTUnwrap(model.textBlocks.first)
            let textView = try XCTUnwrap(canvas.textViews[block.id])
            let rect = try XCTUnwrap(textView.rectForAttachment(at: 0))
            let point = textView.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil)
            let click = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: point,
                modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            canvas.mouseDown(with: click)
            let editor = try XCTUnwrap(canvas.mathEditorForTesting, "A single click opens the equation")
            try await waitUntil { editor.isReady }
            XCTAssertTrue(editor.isReady)
            await flush(editor)
            // The static preview keeps the equation's place until the field reports the source back.
            try await waitUntil { textView.editingEquationID == id }
            XCTAssertEqual(textView.editingEquationID, id)
            let escape = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
                modifierFlags: [], timestamp: 1, windowNumber: window.windowNumber,
                context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                isARepeat: false, keyCode: 53))
            canvas.keyDown(with: escape)
            try await waitUntil { canvas.mathEditorForTesting == nil }
            XCTAssertNil(canvas.mathEditorForTesting, "Escape must close directly without leaving an editing layer")
            XCTAssertNil(textView.editingEquationID)
            // Escape lands on the pointer tool, which in a document puts the caret back in the body (queued).
            await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
            XCTAssertTrue(window.firstResponder === (layout == .document ? textView.textView : canvas),
                          "\(layout): focus leaves the equation field")
            XCTAssertEqual(model.textBlocks.first?.plainText, #"\frac{ab}{cd}"#)
        }
    }

    func test_equationRecognitionIntegration_fractionCreation_keepsHandwritingCursorLockedAndRoutesTouchesToCanvas() async throws {
        _ = NSApplication.shared
        let settings = CanvasSettings()
        settings.handwritingToText = false
        settings.scribeMath = true
        settings.inputMode = .write
        let scroll = CanvasScrollView(model: CanvasModel(), settings: settings)
        scroll.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        let view = scroll.canvasView
        let window = makeOffscreenWindow(for: scroll)
        defer { window.close() }
        view.useScribeMathForTesting()
        view.mathTidyEnabledForTesting = true
        view.renderEquationPreview = { _, _, _ in }
        view.writingCell = LetterCell(margin: 100, top: 100, height: 32)
        view.writingRightLimit = .greatestFiniteMagnitude
        XCTAssertTrue(view.isCursorLocked)
        XCTAssertFalse(window.isVisible)
        XCTAssertFalse(window.isKeyWindow)
        XCTAssertFalse(scroll.writingWindow.isVisible)
        XCTAssertNil(scroll.writingWindow.parent)

        let slash = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
            modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: "/", charactersIgnoringModifiers: "/", isARepeat: false, keyCode: 44))
        XCTAssertTrue(view.handleWritingKey(slash))
        let editor = try XCTUnwrap(view.mathEditorForTesting)
        XCTAssertTrue(view.isCursorLocked, "Creating a fraction must not reveal the system pointer")
        try await waitUntil { editor.isReady }
        XCTAssertTrue(editor.isReady)
        await flush(editor)
        view.insertMathSymbol(id: UUID(), latex: "ab", role: .body)
        await flush(editor)
        view.navigateMathEquation("down")
        view.insertMathSymbol(id: UUID(), latex: "cd", role: .body)
        await flush(editor)
        XCTAssertEqual(editor.latex, #"\frac{ab}{cd}"#)
        XCTAssertTrue(view.isCursorLocked, "Mounting and navigating math must keep the handwriting lock")
        let overlayPoint = CGPoint(x: editor.frame.midX, y: editor.frame.midY)
        let hitTestPoint = view.convert(overlayPoint, to: view.superview)
        XCTAssertTrue(view.hitTest(hitTestPoint) === view,
                      "The locked pointer must not route trackpad contacts into WebKit")

        let click = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown,
            location: view.convert(overlayPoint, to: nil), modifierFlags: [], timestamp: 1,
            windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        view.mouseDown(with: click)
        XCTAssertFalse(view.isCursorLocked, "An explicit equation click may release the pointer for editing")
        let mouseTarget = try XCTUnwrap(view.hitTest(hitTestPoint))
        XCTAssertTrue(mouseTarget === editor || mouseTarget.isDescendant(of: editor),
                      "Mouse editing must still hit-test the live equation after unlocking")
        view.penKeyMonitor.keyDown(keyCode: PenKeyMonitor.spaceKeyCode, isRepeat: false)
        XCTAssertTrue(view.isCursorLocked, "Resuming handwriting must re-hide and re-lock the pointer")
        XCTAssertTrue(view.hitTest(hitTestPoint) === view)
        view.handleTouches([], timestamp: 1.9)  // the summoning finger has lifted
        view.handleTouches([TouchSample(id: AnyHashable(1), normalized: CGPoint(x: 0.5, y: 0.5))], timestamp: 2)
        XCTAssertTrue(view.tabletSource.isDrawing, "Trackpad input must still begin a handwriting stroke")

        let escape = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
            modifierFlags: [], timestamp: 3, windowNumber: window.windowNumber,
            context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        view.keyDown(with: escape)
        try await waitUntil { view.mathEditorForTesting == nil }
        XCTAssertNil(view.mathEditorForTesting)
        XCTAssertFalse(view.isCursorLocked, "Escape must restore the normal system cursor")
    }

    func test_equationRecognitionIntegration_recognizedHandwriting_savesEditableEquationAndUsesOneNativeUndoStep() async throws {
        _ = NSApplication.shared
        let settings = CanvasSettings()
        settings.handwritingToText = false
        let model = CanvasModel()
        model.undoManager.groupsByEvent = false
        let view = CanvasView(model: model, settings: settings)
        view.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        let window = makeOffscreenWindow(for: view)
        defer { window.close() }
        view.useScribeMathForTesting()
        view.mathTidyEnabledForTesting = true
        view.renderEquationPreview = { _, _, _ in }
        view.writingCell = LetterCell(margin: 100, top: 100, height: 32)
        view.writingRightLimit = .greatestFiniteMagnitude
        let vocabulary = try XCTUnwrap(MathVocabulary.bundled)
        let xClass = try XCTUnwrap(vocabulary.classes.first { $0.labels.first == "x" })
        view.mathGlyphClassifier = MathGlyphClassifier(testClasses: [xClass], temperature: 1,
            decoderConfiguration: .init(lambda: 0, tauSub: 0.8, tauRev: 0.9, disabledLabels: [])) { _, _, _ in [40] }
        view.mathLineDecoderForTesting = MathLineDecoder(languageModel: try XCTUnwrap(MathLanguageModel.bundled),
                                                         lambda: 0, tauSub: 0.8, tauRev: 0.9)
        view.pendingLetter = [Stroke(points: [StrokePoint(x: 110, y: 106, t: 0),
                                             StrokePoint(x: 116, y: 116, t: 0.1)],
                                     color: RGBA(r: 0, g: 0, b: 0, a: 1), width: 2)]
        view.commitPendingLetter(follow: false)
        let editor = try XCTUnwrap(view.mathEditorForTesting)
        try await waitUntil { editor.isReady }
        XCTAssertTrue(editor.isReady)
        guard editor.isReady else { return }
        await flush(editor)
        let block = try XCTUnwrap(model.textBlocks.first)
        let equation = try XCTUnwrap(block.attributedString.attribute(.attachment, at: 0, effectiveRange: nil) as? EquationAttachment)
        XCTAssertEqual(equation.latex, "x")
        XCTAssertTrue(model.strokes.isEmpty)
        model.undoManager.undo()
        // Scribe can retain its empty provisional text target after undo.
        XCTAssertTrue(model.textBlocks.allSatisfy { $0.attributedString.length == 0 })
        model.undoManager.redo()
        XCTAssertEqual(model.textBlocks.first?.plainText, "x")
        XCTAssertTrue(model.strokes.isEmpty)
        view.openEquationForTesting(equation.id)
        let reopened = try XCTUnwrap(view.mathEditorForTesting)
        try await waitUntil { reopened.isReady }
        XCTAssertTrue(reopened.isReady)
        guard reopened.isReady else { return }
        try await reopened.webView.evaluateJavaScript("const mf=document.getElementById('mf'); mf.position=mf.lastOffset; mf.insert('+1');")
        await flush(reopened)
        XCTAssertEqual(model.textBlocks.first?.plainText, "x+1")
        model.undoManager.undo()
        XCTAssertEqual(model.textBlocks.first?.plainText, "x")
        model.undoManager.redo()
        XCTAssertEqual(model.textBlocks.first?.plainText, "x+1")
    }
}

#endif
