import XCTest
@testable import CanvasKit

/// A stroke running diagonally across `rect` (bounds are the rect plus width padding).
func inkStroke(_ rect: CGRect, width: Double = 2, id: UUID = UUID()) -> Stroke {
    Stroke(id: id, points: [StrokePoint(x: rect.minX, y: rect.minY, t: 0),
                            StrokePoint(x: rect.maxX, y: rect.maxY, t: 0.1)], color: .black, width: width)
}

final class HandwritingLinesTests: XCTestCase {
    func ids(_ lines: [HandwritingLine]) -> [[UUID]] { lines.map(\.strokeIDs) }

    func test_lines_emptyAndRows_followReadingOrder() {
        do {
            XCTAssertEqual(HandwritingLines.group([]), [])
        }
        do {
            let a1 = inkStroke(CGRect(x: 0, y: 0, width: 20, height: 30))
            let a2 = inkStroke(CGRect(x: 40, y: 2, width: 20, height: 30))
            let b1 = inkStroke(CGRect(x: 0, y: 100, width: 20, height: 30))
            let b2 = inkStroke(CGRect(x: 40, y: 102, width: 20, height: 30))
            let lines = HandwritingLines.group([b2, a2, b1, a1])
            XCTAssertEqual(ids(lines), [[a1.id, a2.id], [b1.id, b2.id]])
        }
        do {
            let s = (0..<4).map { inkStroke(CGRect(x: Double($0) * 30, y: 0, width: 20, height: 30)) }
            XCTAssertEqual(ids(HandwritingLines.group(s.reversed())), [s.map(\.id)])
        }
    }

    func test_lines_strokeSpacing_groupsWords() {
        do {
            let letter = inkStroke(CGRect(x: 0, y: 20, width: 12, height: 40))
            let word = inkStroke(CGRect(x: 30, y: 20, width: 12, height: 40))
            let dot = inkStroke(CGRect(x: 4, y: 6, width: 1, height: 1))      // i-dot above the letter
            let bar = inkStroke(CGRect(x: 28, y: 30, width: 18, height: 1))   // crossbar between
            let lines = HandwritingLines.group([letter, word, dot, bar])
            XCTAssertEqual(lines.count, 1)
            XCTAssertEqual(Set(lines[0].strokeIDs), [letter.id, word.id, dot.id, bar.id])
        }
        do {
            let a = inkStroke(CGRect(x: 0, y: 0, width: 20, height: 30))
            let b = inkStroke(CGRect(x: 40, y: 0, width: 20, height: 30))
            let far = inkStroke(CGRect(x: 600, y: 0, width: 20, height: 30))
            let lines = HandwritingLines.group([a, b, far])
            XCTAssertEqual(ids(lines), [[a.id, b.id], [far.id]])
        }
        do {
            let a = inkStroke(CGRect(x: 0, y: 0, width: 20, height: 30))
            let b = inkStroke(CGRect(x: 100, y: 0, width: 20, height: 30))
            XCTAssertEqual(HandwritingLines.group([a, b]).count, 1)
        }
    }

    func test_lines_singleAndMultipleStrokes_preserveBounds() {
        do {
            let a = inkStroke(CGRect(x: 0, y: 0, width: 20, height: 30))
            let b = inkStroke(CGRect(x: 40, y: 0, width: 20, height: 30))
            XCTAssertEqual(HandwritingLines.group([a, b])[0].bounds, a.bounds.union(b.bounds))
        }
        do {
            let a = inkStroke(CGRect(x: 5, y: 5, width: 10, height: 10))
            XCTAssertEqual(ids(HandwritingLines.group([a])), [[a.id]])
        }
    }
}

final class InkNormalizationTests: XCTestCase {
    func test_normalization_strokeSize_scalesWithoutEnlarging() {
        do {
            let strokes = (0..<3).map { inkStroke(CGRect(x: Double($0) * 100 + 500, y: 300, width: 40, height: 120)) }
            let n = InkNormalization(strokes: strokes)
            let h = strokes[0].bounds.height
            XCTAssertEqual(n.scale, 12 / h, accuracy: 1e-9)
            let origin = strokes.reduce(CGRect.null) { $0.union($1.bounds) }.origin
            let p = n.toPaper(origin)
            XCTAssertEqual(p.x, 72, accuracy: 1e-9)
            XCTAssertEqual(p.y, 72, accuracy: 1e-9)
        }
        do {
            let n = InkNormalization(strokes: [inkStroke(CGRect(x: 0, y: 0, width: 4, height: 4))])
            XCTAssertEqual(n.scale, 1)
        }
    }

    func test_normalization_transform_roundTripsAndHandlesEmpty() {
        do {
            let strokes = [inkStroke(CGRect(x: 200, y: 400, width: 80, height: 90)),
                           inkStroke(CGRect(x: 300, y: 410, width: 80, height: 90))]
            let n = InkNormalization(strokes: strokes)
            let rect = strokes[1].bounds
            let paper = CGRect(origin: n.toPaper(rect.origin), size: CGSize(width: rect.width * n.scale, height: rect.height * n.scale))
            let back = n.toWorld(paper)
            XCTAssertEqual(back.minX, rect.minX, accuracy: 1e-6)
            XCTAssertEqual(back.minY, rect.minY, accuracy: 1e-6)
            XCTAssertEqual(back.width, rect.width, accuracy: 1e-6)
            XCTAssertEqual(back.height, rect.height, accuracy: 1e-6)
        }
        do {
            let n = InkNormalization(strokes: [])
            XCTAssertEqual(n.transform, .identity)
        }
    }
}

final class HandwritingCacheTests: XCTestCase {
    func entry(_ text: String) -> HandwritingCache.Entry {
        .init(digest: "d\(text)", strokeIDs: [UUID()], bounds: CGRect(x: 1, y: 2, width: 3, height: 4), text: text)
    }

    func test_cache_documents_roundTripAndDecodeOldJSON() throws {
        do {
            var doc = NoteDocument()
            doc.handwriting = HandwritingCache(recognitionVersion: 3, lines: [entry("hello"), entry("")])
            let decoded = try JSONDecoder().decode(NoteDocument.self, from: JSONEncoder().encode(doc))
            XCTAssertEqual(decoded.handwriting, doc.handwriting)
            XCTAssertEqual(decoded.version, NoteDocument.currentVersion)
        }
        do {
            let data = try JSONEncoder().encode(NoteDocument())
            var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            json.removeValue(forKey: "handwriting")
            let decoded = try JSONDecoder().decode(NoteDocument.self, from: JSONSerialization.data(withJSONObject: json))
            XCTAssertNil(decoded.handwriting)
        }
    }

    func test_cache_textAndDigest_reflectContent() {
        do {
            let c = HandwritingCache(recognitionVersion: 1, lines: [entry("one"), entry(""), entry("two")])
            XCTAssertEqual(c.text, "one\ntwo")
        }
        do {
            let a = inkStroke(CGRect(x: 0, y: 0, width: 10, height: 10))
            let b = inkStroke(CGRect(x: 20, y: 0, width: 10, height: 10))
            XCTAssertEqual(HandwritingCache.digest(of: [a, b]), HandwritingCache.digest(of: [b, a]))
            XCTAssertEqual(HandwritingCache.digest(of: [a, b]), HandwritingCache.digest(of: [a, b]))
        }
        do {
            let a = inkStroke(CGRect(x: 0, y: 0, width: 10, height: 10))
            var moved = a
            moved.points[1].x += 1
            var wider = a
            wider.width = 3
            let base = HandwritingCache.digest(of: [a])
            XCTAssertNotEqual(base, HandwritingCache.digest(of: [moved]))
            XCTAssertNotEqual(base, HandwritingCache.digest(of: [wider]))
            var recolored = a
            recolored.color = .red
            XCTAssertEqual(base, HandwritingCache.digest(of: [recolored]))
        }
    }

    func test_autosaver_handwritingChanges_persistCache() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = CanvasModel()
        let saver = NoteAutosaver(model: model, url: dir.appendingPathComponent("n.scratchpad"))
        saver.handwriting = HandwritingCache(recognitionVersion: 2, lines: [entry("hi")])
        saver.markDirty()
        XCTAssertTrue(saver.flush())
        let loaded = try NotePackage.read(from: dir.appendingPathComponent("n.scratchpad"))
        XCTAssertEqual(loaded.handwriting?.text, "hi")
    }
}

@MainActor
final class HandwritingIndexerTests: XCTestCase {
    override func setUp() { MockHandwritingRecognizer.version = 1 }

    /// A one-stroke line at row `row`.
    func line(_ row: Int, text: String, _ mock: MockHandwritingRecognizer) -> Stroke {
        let s = inkStroke(CGRect(x: 0, y: Double(row) * 200, width: 20, height: 30))
        mock.texts[s.id] = text
        return s
    }

    func makeIndexer(_ model: CanvasModel, _ mock: MockHandwritingRecognizer?, cache: HandwritingCache? = nil,
                     delay: TimeInterval = 0.05) -> HandwritingIndexer {
        HandwritingIndexer(model: model, recognizer: mock, cache: cache, delay: delay)
    }

    func test_indexer_publishingAndDebouncing_updatesCache() async throws {
        do {
            let mock = MockHandwritingRecognizer()
            let model = CanvasModel()
            model.add(line(1, text: "two", mock))
            model.add(line(0, text: "one", mock))
            let indexer = makeIndexer(model, mock)
            var updates = 0
            indexer.onUpdate = { _ in updates += 1 }
            await indexer.flushNow()
            XCTAssertEqual(indexer.cache?.text, "one\ntwo")
            XCTAssertEqual(indexer.cache?.recognitionVersion, 1)
            XCTAssertEqual(updates, 1)
            XCTAssertEqual(mock.calls.count, 2)
        }
        do {
            let mock = MockHandwritingRecognizer()
            let model = CanvasModel()
            let indexer = makeIndexer(model, mock, delay: 0.2)
            for i in 0..<3 {
                model.add(line(i, text: "l\(i)", mock))
                try await Task.sleep(nanoseconds: 50_000_000)
            }
            XCTAssertTrue(mock.calls.isEmpty)
            try await waitUntil { indexer.cache?.lines.count == 3 }
            XCTAssertEqual(mock.calls.count, 3)
            XCTAssertEqual(indexer.cache?.lines.count, 3)
        }
    }

    func test_indexer_cacheVersion_reusesOnlyValidResults() async {
        do {
            let mock = MockHandwritingRecognizer()
            let model = CanvasModel()
            model.add(line(0, text: "a", mock))
            let indexer = makeIndexer(model, mock)
            await indexer.flushNow()
            model.add(line(1, text: "b", mock))
            await indexer.flushNow()
            XCTAssertEqual(mock.calls.count, 2)
            XCTAssertEqual(indexer.cache?.text, "a\nb")
            await indexer.flushNow()
            XCTAssertEqual(mock.calls.count, 2)
        }
        do {
            let mock = MockHandwritingRecognizer()
            let model = CanvasModel()
            let s = line(0, text: "fresh", mock)
            model.add(s)
            let stored = HandwritingCache(recognitionVersion: 1, lines: [
                .init(digest: HandwritingCache.digest(of: [s]), strokeIDs: [s.id], bounds: s.bounds, text: "cached")])
            let indexer = makeIndexer(model, mock, cache: stored)
            await indexer.flushNow()
            XCTAssertTrue(mock.calls.isEmpty)
            XCTAssertEqual(indexer.cache?.text, "cached")
        }
        do {
            let mock = MockHandwritingRecognizer()
            let model = CanvasModel()
            let s = line(0, text: "fresh", mock)
            model.add(s)
            let stored = HandwritingCache(recognitionVersion: 99, lines: [
                .init(digest: HandwritingCache.digest(of: [s]), strokeIDs: [s.id], bounds: s.bounds, text: "stale")])
            let indexer = makeIndexer(model, mock, cache: stored)
            await indexer.flushNow()
            XCTAssertEqual(mock.calls.count, 1)
            XCTAssertEqual(indexer.cache?.text, "fresh")
            XCTAssertEqual(indexer.cache?.recognitionVersion, 1)
        }
    }

    func test_indexer_editsAndRemovals_refreshCache() async {
        do {
            let mock = MockHandwritingRecognizer()
            let model = CanvasModel()
            model.add(line(0, text: "a", mock))
            model.add(line(1, text: "b", mock))
            let late = line(2, text: "c", mock)
            mock.latency = 50_000_000
            var added = false
            // The recognizer runs off the main actor; edit the model from it as a user would.
            mock.onCall = { [unowned model] in
                Task { @MainActor in
                    if !added { added = true; model.add(late) }
                }
            }
            let indexer = makeIndexer(model, mock)
            await indexer.flushNow()
            XCTAssertEqual(indexer.cache?.text, "a\nb\nc")
            // First line recognized once; the abandoned pass kept its finished work.
            XCTAssertEqual(mock.calls.count, 3)
        }
        do {
            let mock = MockHandwritingRecognizer()
            let model = CanvasModel()
            let a = line(0, text: "a", mock), b = line(1, text: "b", mock)
            model.add(a); model.add(b)
            let indexer = makeIndexer(model, mock)
            await indexer.flushNow()
            model.remove(ids: [a.id])
            await indexer.flushNow()
            XCTAssertEqual(indexer.cache?.text, "b")
            XCTAssertEqual(mock.calls.count, 2)
            model.remove(ids: [b.id])
            await indexer.flushNow()
            XCTAssertEqual(indexer.cache?.lines, [])
        }
    }

    func test_indexer_missingResults_avoidsRepeatedRecognition() async {
        do {
            let mock = MockHandwritingRecognizer()
            let model = CanvasModel()
            let a = line(0, text: "a", mock)
            mock.nilFor = [a.id]
            model.add(a)
            let indexer = makeIndexer(model, mock)
            await indexer.flushNow()
            XCTAssertEqual(indexer.cache?.lines.map(\.text), [""])
            await indexer.flushNow()
            XCTAssertEqual(mock.calls.count, 1)
        }
        do {
            let model = CanvasModel()
            model.add(inkStroke(CGRect(x: 0, y: 0, width: 20, height: 30)))
            let indexer = makeIndexer(model, nil)
            await indexer.flushNow()
            XCTAssertNil(indexer.cache)
        }
    }

    func test_indexer_modelHooks_preserveUpdates() async {
        do {
            let mock = MockHandwritingRecognizer()
            let model = CanvasModel()
            var before = 0, after = 0
            model.onChange = { _ in before += 1 }
            let indexer = makeIndexer(model, mock)
            let installed = model.onChange
            model.onChange = { r in installed?(r); after += 1 }   // a later hook that chains too
            model.add(line(0, text: "a", mock))
            await indexer.flushNow()
            XCTAssertEqual(before, 1)
            XCTAssertEqual(after, 1)
            XCTAssertEqual(indexer.cache?.text, "a")
        }
        do {
            let mock = MockHandwritingRecognizer()
            let model = CanvasModel()
            let a = line(0, text: "a", mock)
            model.add(a)
            let indexer = makeIndexer(model, mock)
            await indexer.flushNow()
            model.onStrokesChange?([a.id])
            await indexer.flushNow()
            XCTAssertEqual(indexer.cache?.text, "a")
        }
    }
}

#if DEBUG

final class GlyphCaptureTests: XCTestCase {
    private var directory: URL!
    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: directory) }
    private let ink = Stroke(points: [StrokePoint(x: 12.25, y: -3, t: 0), StrokePoint(x: 13, y: 6, t: 0.125)],
                             color: RGBA(r: 0.2, g: 0.4, b: 0.8, a: 0.7), width: 2.5)
    private let cell = CGRect(x: 10, y: -5, width: 32, height: 40)

    func test_glyphCapture_recordResumeAndRedo_preservesSamples() throws {
        let capture = try GlyphCapture(directory: directory, labels: ["-", "−"])
        try capture.save([ink], cell: cell)
        let first = try XCTUnwrap(capture.files["-"]?.first)
        let data = try Data(contentsOf: first)
        let record = try JSONDecoder().decode(GlyphCapture.Record.self, from: data)
        XCTAssertEqual(record.label, "-")
        XCTAssertEqual(record.codepoints, ["U+002D"])
        XCTAssertEqual(record.writer, "ayush")
        XCTAssertEqual(record.split, "test")
        XCTAssertEqual(record.strokes, [[[12.25, -3, 0], [13, 6, 0.125]]])
        XCTAssertEqual(record.cell, [10, -5, 32, 40])
        XCTAssertEqual(record.styles[0].width, 2.5)
        XCTAssertEqual(record.styles[0].color, ink.color)
        for _ in 0..<4 { try capture.save([ink], cell: cell) }
        XCTAssertEqual(capture.count, 5)
        XCTAssertEqual(capture.label, "−")
        XCTAssertEqual(capture.sampleNumber, 1)
        XCTAssertEqual(Set(capture.files["-"]!).count, 5)
        XCTAssertEqual(try Data(contentsOf: first), data)
        try Data("{}".utf8).write(to: directory.appendingPathComponent("invalid.json"))
        let resumed = try GlyphCapture(directory: directory, labels: ["-", "−"])
        XCTAssertEqual(resumed.count, 5)
        XCTAssertEqual(resumed.label, "−")
        try resumed.save([ink], cell: cell)
        let last = try XCTUnwrap(resumed.files["−"]?.last)
        try resumed.redoLast()
        XCTAssertFalse(FileManager.default.fileExists(atPath: last.path))
        XCTAssertEqual(resumed.count, 5)
        XCTAssertEqual(resumed.label, "−")
        XCTAssertEqual(resumed.sampleNumber, 1)
        XCTAssertEqual(CleanGlyphs.labels.count, 158)
        XCTAssertEqual(GlyphCapture.codepoints("−"), ["U+2212"])
    }

    func test_glyphCapture_invalidAndFailedWrites_keepPosition() throws {
        let capture = try GlyphCapture(directory: directory, labels: ["x"])
        XCTAssertThrowsError(try capture.save([], cell: cell))
        XCTAssertEqual(capture.count, 0)
        try FileManager.default.removeItem(at: directory)
        try Data().write(to: directory) // deterministic ENOTDIR, even with elevated privileges
        XCTAssertThrowsError(try capture.save([ink], cell: cell))
        XCTAssertEqual(capture.label, "x")
        XCTAssertEqual(capture.sampleNumber, 1)
        XCTAssertEqual(capture.count, 0)
    }

    func test_glyphCapture_explicitSave_restoresCanvasWithoutNoteEdits() throws {
        let settings = CanvasSettings()
        settings.handwritingToText = true
        settings.scribeMath = true
        settings.width = 3.75
        settings.tool = .pointer
        let model = CanvasModel()
        model.add(ink)
        model.undoManager.removeAllActions()
        let view = CanvasView(model: model, settings: settings)
        view.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        let panel = WritingPanelView(model: model, toolController: view.toolController)
        view.writingPanel = panel
        view.startGlyphCapture(directory: directory)
        XCTAssertTrue(view.isCapturingGlyphs)
        XCTAssertEqual(settings.inputMode, .write)
        XCTAssertFalse(settings.handwritingToText)
        let captureCell = try XCTUnwrap(panel.cell)
        view.saveGlyphCaptureSample() // empty is ignored
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).count, 0)
        view.toolController.strokeSink?(ink)
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        XCTAssertEqual(view.pendingLetter, [ink]) // idle must not commit
        XCTAssertEqual(model.strokes, [ink])
        XCTAssertFalse(model.undoManager.canUndo)
        settings.inputMode = .pen // safe while capture is active; never flushes the draft
        settings.tool = .eraser
        XCTAssertTrue(view.penKeyMonitor.keyDown(keyCode: PenKeyMonitor.spaceKeyCode, isRepeat: false))
        XCTAssertTrue(view.penKeyDraws)
        XCTAssertTrue(settings.penIsDown)
        view.penKeyMonitor.cancel()
        settings.tool = .pointer
        XCTAssertTrue(view.penKeyMonitor.keyDown(keyCode: PenKeyMonitor.spaceKeyCode, isRepeat: false))
        view.penKeyMonitor.cancel()
        XCTAssertEqual(view.toolController.toolOverride, .pen)
        view.undo(nil)
        view.delete(nil)
        XCTAssertEqual(view.pendingLetter, [ink])
        try FileManager.default.removeItem(at: directory)
        try Data().write(to: directory)
        view.saveGlyphCaptureSample()
        XCTAssertEqual(view.pendingLetter, [ink])
        try FileManager.default.removeItem(at: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        view.saveGlyphCaptureSample()
        XCTAssertTrue(view.pendingLetter.isEmpty)
        let capture = try GlyphCapture(directory: directory)
        XCTAssertEqual(capture.count, 1)
        let saved = try XCTUnwrap(capture.files[CleanGlyphs.labels[0]]?.first)
        let record = try JSONDecoder().decode(GlyphCapture.Record.self, from: Data(contentsOf: saved))
        XCTAssertEqual(record.strokes, [[[12.25, -3, 0], [13, 6, 0.125]]])
        XCTAssertEqual(record.cell, [captureCell.rect.minX, captureCell.rect.minY, captureCell.rect.width, captureCell.rect.height])
        view.redoLastGlyphCaptureSample()
        XCTAssertEqual(try GlyphCapture(directory: directory).count, 0)
        view.stopGlyphCapture()
        XCTAssertFalse(view.isCapturingGlyphs)
        XCTAssertEqual(settings.inputMode, .pen)
        XCTAssertTrue(settings.handwritingToText)
        XCTAssertTrue(settings.scribeMath)
        XCTAssertEqual(settings.tool, .pointer)
        XCTAssertEqual(settings.width, 3.75)
        XCTAssertEqual(model.strokes, [ink])
        XCTAssertFalse(model.undoManager.canUndo)
        XCTAssertNil(panel.cell)
    }

    func test_glyphCapture_cancel_restoresCellWithoutChangingNote() throws {
        let settings = CanvasSettings()
        settings.handwritingToText = false
        let model = CanvasModel()
        let view = CanvasView(model: model, settings: settings)
        view.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        let panel = WritingPanelView(model: model, toolController: view.toolController)
        view.writingPanel = panel
        settings.inputMode = .write
        let original = try XCTUnwrap(panel.cell)
        view.startGlyphCapture(directory: directory)
        XCTAssertNotEqual(panel.cell, original)
        view.toolController.strokeSink?(ink)
        view.stopGlyphCapture()
        XCTAssertEqual(panel.cell, original)
        XCTAssertEqual(settings.inputMode, .write)
        XCTAssertTrue(view.pendingLetter.isEmpty)
        XCTAssertTrue(model.strokes.isEmpty)
        XCTAssertFalse(model.undoManager.canUndo)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).count, 0)
        view.startGlyphCapture(directory: directory)
        XCTAssertTrue(view.isCapturingGlyphs)
        view.stopGlyphCapture()
        XCTAssertEqual(panel.cell, original)
    }

    func test_glyphCapture_touchAndPenKey_ignoreToolbarToolChanges() throws {
        let settings = CanvasSettings()
        let model = CanvasModel()
        let scroll = CanvasScrollView(model: model, settings: settings)
        scroll.frame = CGRect(x: 0, y: 0, width: 560, height: 680)
        scroll.tile()
        let view = scroll.canvasView
        view.toolController.smoothingEnabled = false
        view.startGlyphCapture(directory: directory)
        defer { view.stopGlyphCapture() }
        view.handleTouches([], timestamp: 0)  // the summoning finger has lifted
        let rect = try XCTUnwrap(view.writingPanel?.cell?.rect)
        for (index, tool) in [Tool.eraser, .pointer].enumerated() {
            settings.tool = tool
            let start = Double(index * 10)
            view.handleTouches([TouchSample(id: 1, normalized: CGPoint(x: 0.4, y: 0.5))], timestamp: start + 1)
            XCTAssertTrue(view.penKeyMonitor.keyDown(keyCode: PenKeyMonitor.spaceKeyCode, isRepeat: false))
            view.handleTouches([TouchSample(id: 1, normalized: CGPoint(x: 0.6, y: 0.5))], timestamp: start + 3)
            view.handleTouches([TouchSample(id: 1, normalized: CGPoint(x: 0.65, y: 0.5))], timestamp: start + 3.5)
            XCTAssertTrue(view.penKeyMonitor.keyUp(keyCode: PenKeyMonitor.spaceKeyCode))
            view.handleTouches([], timestamp: start + 4)
            XCTAssertEqual(view.pendingLetter.count, index + 1)
            let stroke = view.pendingLetter[index]
            XCTAssertEqual(stroke.points.count, 2)
            XCTAssertEqual(stroke.points[0].x, rect.minX + 0.6 * rect.width, accuracy: 1e-9)
            XCTAssertEqual(stroke.points[1].x, rect.minX + 0.65 * rect.width, accuracy: 1e-9)
            XCTAssertEqual(stroke.points[0].y, rect.midY, accuracy: 1e-9)
            XCTAssertEqual(stroke.points.map(\.t), [0, 0.5])
            XCTAssertTrue(model.strokes.isEmpty)
            XCTAssertTrue(model.textBlocks.isEmpty)
            XCTAssertFalse(model.undoManager.canUndo)
        }
        let raw = view.pendingLetter.map { $0.points.map { [$0.x, $0.y, $0.t] } }
        view.saveGlyphCaptureSample()
        XCTAssertTrue(view.pendingLetter.isEmpty)
        let resumed = try GlyphCapture(directory: directory)
        XCTAssertEqual(resumed.count, 1)
        let url = try XCTUnwrap(resumed.files[CleanGlyphs.labels[0]]?.first)
        let saved = try JSONDecoder().decode(GlyphCapture.Record.self, from: Data(contentsOf: url))
        XCTAssertEqual(saved.strokes, raw)
        XCTAssertEqual(saved.styles.count, 2)
        XCTAssertEqual(model.strokes.count, 0)
        XCTAssertEqual(model.textBlocks.count, 0)
    }

    func test_glyphCapture_pendingInkOrSave_refusesCapture() throws {
        let view = CanvasView(model: CanvasModel(), settings: CanvasSettings())
        view.pendingLetter = [ink]
        view.startGlyphCapture(directory: directory)
        XCTAssertFalse(view.isCapturingGlyphs)
        XCTAssertEqual(view.pendingLetter, [ink])
        view.pendingLetter = []
        view.startGlyphCapture(directory: directory)
        view.toolController.strokeSink?(ink)
        view.toolController.handle(PenEvent(phase: .began, point: CGPoint(x: 1, y: 2), timestamp: 10))
        view.saveGlyphCaptureSample()
        XCTAssertEqual(view.pendingLetter, [ink])
        XCTAssertEqual(try GlyphCapture(directory: directory).count, 0)
        view.stopGlyphCapture()
        XCTAssertTrue(view.pendingLetter.isEmpty)
    }
}
#endif
