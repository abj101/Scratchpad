import AppKit
import CoreGraphics
import CoreML
import Darwin
import Foundation
import XCTest
@testable import CanvasKit

final class MathGlyphClassifierTests: XCTestCase {
    private struct Fixture: Decodable {
        struct Image: Decodable {
            let validation_index: Int
            let raster_base64: String
            let pytorch_probabilities: [Double]
        }
        let groups: [String]
        let images: [Image]
    }

    /// The bundled resource is the v2 export; PyTorch/native parity was gated at export time.
    func test_classifier_modelAndManifest_loadExpectedConfiguration() throws {
        do {
            let classifier = MathGlyphClassifier.shared
            XCTAssertTrue(classifier.isAvailable)
            XCTAssertEqual(classifier.runtimeVersion, 2)
            let ink = [stroke([(0, 0), (6, 30)])]
            let labels = classifier.labelLikelihoods(
                strokes: ink, bounds: CGRect(x: 0, y: 0, width: 6, height: 30),
                context: SymbolResolver.Context(mode: .math))
            XCTAssertFalse(labels.isEmpty)
            XCTAssertLessThanOrEqual(labels.count, 5)
            XCTAssertEqual(labels.values.reduce(0, +), 1, accuracy: 1e-9)
        }
        do {
            let bundle = CleanGlyphs.resourceBundle
            let manifestURL = try XCTUnwrap(bundle.url(forResource: "MathGlyphs-manifest", withExtension: "json"))
            var manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any])
            manifest.removeValue(forKey: "tauFill")
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            try FileManager.default.copyItem(at: try XCTUnwrap(bundle.url(forResource: "MathGlyphs", withExtension: "mlmodelc")),
                                             to: directory.appendingPathComponent("MathGlyphs.mlmodelc"))
            try JSONSerialization.data(withJSONObject: manifest).write(to: directory.appendingPathComponent("MathGlyphs-manifest.json"))
            let classifier = MathGlyphClassifier(testRuntimeAt: directory)
            XCTAssertTrue(classifier.isAvailable)
            XCTAssertEqual(classifier.decoderConfiguration.tauFill, classifier.decoderConfiguration.tauRev)
        }
    }

    func test_classifier_confidenceAndJunk_keepAmbiguousInk() throws {
        do {
            let data = Data(#"{"version":2,"classes":[{"id":"glyph_u0078","labels":["x"]},{"id":"junk","labels":["<unk>"]}],"labels":[{"label":"<unk>","class":"junk","kind":"junk","hershey":"","latex":[]}]}"#.utf8)
            let vocabulary = try JSONDecoder().decode(MathVocabulary.self, from: data)
            XCTAssertEqual(vocabulary.labels.first?.kind, "junk")
            XCTAssertEqual(vocabulary.labels.first?.latex, [])
            let classifier = MathGlyphClassifier(testClasses: vocabulary.classes, temperature: 1) { _, _, _ in
                [0, 10]
            }
            let likelihoods = classifier.labelLikelihoods(
                strokes: [stroke([(0, 0), (10, 5)])], bounds: CGRect(x: 0, y: 0, width: 10, height: 5),
                context: mathContext)
            XCTAssertEqual(likelihoods.max(by: { $0.value < $1.value })?.key, "<unk>")
            let decoder = MathLineDecoder(languageModel: try XCTUnwrap(MathLanguageModel.bundled), lambda: 0)
            let result = decoder.decode([
                MathLineDecoder.Symbol(labelLikelihoods: likelihoods),
                MathLineDecoder.Symbol(labelLikelihoods: ["+": 1]),
            ])
            XCTAssertEqual(result.substitution?.label, "+")
            XCTAssertTrue(result.revisions.isEmpty)
            XCTAssertNil(decoder.decode([MathLineDecoder.Symbol(labelLikelihoods: likelihoods)]).substitution)
            XCTAssertNil(MathFunctionNames.letters(in: likelihoods))
            XCTAssertFalse(MathFunctionNames.canRecognize([likelihoods], isBlob: true))
            XCTAssertFalse(MathFunctionNames.isLetter("<unk>"))
        }
        do {
            let bounds = CGRect(x: 0, y: 80, width: 18, height: 18)
            let context = SymbolResolver.Context(medianHeight: 20, baseline: 100, mode: .math)
            let groups = ["ambig_circle", "glyph_u0032"]
            let ink = [Stroke(points: [StrokePoint(x: 0, y: 0, t: 0), StrokePoint(x: 10, y: 10, t: 0.1)],
                              color: .black, width: 2)]
            let confident = MathGlyphClassifier(testGroups: groups, disabledLabels: ["0"]) { _ in
                ["ambig_circle": 0.95, "glyph_u0032": 0.05]
            }
            XCTAssertNil(confident.resolve(ink, originalBounds: bounds, context: context))
            let uncertain = MathGlyphClassifier(testGroups: groups) { _ in
                ["ambig_circle": 0.8, "glyph_u0032": 0.2]
            }
            XCTAssertNil(uncertain.resolve(ink, originalBounds: bounds, context: context))
            let lowMargin = MathGlyphClassifier(testGroups: groups) { _ in
                ["ambig_circle": 0.6, "glyph_u0032": 0.4]
            }
            XCTAssertNil(lowMargin.resolve(ink, originalBounds: bounds, context: context))
        }
    }

    func test_classifier_v2ProbabilitiesAndGeometry_resolveLabels() throws {
        do {
            let classes = try XCTUnwrap(MathVocabulary.bundled?.classes)
            let byID = Dictionary(uniqueKeysWithValues: classes.enumerated().map { ($0.element.id, $0.offset) })
            // Everything else scores below `) + /`, so ties among zero logits don't pick the top five.
            var logits = [Double](repeating: -1, count: classes.count)
            for id in ["glyph_u0029", "glyph_u002B", "glyph_u002F"] { logits[try XCTUnwrap(byID[id])] = 0 }
            logits[try XCTUnwrap(byID["glyph_u0021"])] = 4
            logits[try XCTUnwrap(byID["glyph_u0028"])] = 2
            logits[try XCTUnwrap(byID["bar"])] = 1
            let classifier = MathGlyphClassifier(testClasses: classes, temperature: 2) { _, _, _ in logits }

            let labels = classifier.labelLikelihoods(
                strokes: [stroke([(0, 0), (10, 5)])], bounds: CGRect(x: 0, y: 0, width: 10, height: 5),
                context: SymbolResolver.Context(mode: .text)  // neutral bar split keeps `+ ) /` in the top five
            )
            XCTAssertEqual(Set(labels.keys), ["!", "(", ")", "+", "/"])
            XCTAssertEqual(labels.values.reduce(0, +), 1, accuracy: 1e-12)

            let raw = classes.indices.map { exp(logits[$0] / 2) }
            let denominator = raw.reduce(0, +)
            let retained = (raw[try XCTUnwrap(byID["glyph_u0021"])]
                + raw[try XCTUnwrap(byID["glyph_u0028"])]
                + raw[try XCTUnwrap(byID["glyph_u0029"])]
                + raw[try XCTUnwrap(byID["glyph_u002B"])]
                + raw[try XCTUnwrap(byID["glyph_u002F"])]) / denominator
            XCTAssertEqual(try XCTUnwrap(labels["!"]),
                           raw[try XCTUnwrap(byID["glyph_u0021"])] / denominator / retained,
                           accuracy: 1e-12)
            XCTAssertEqual(labels["!"]! / labels[")"]!, exp(2), accuracy: 1e-12)
        }
        do {
            let classes = try XCTUnwrap(MathVocabulary.bundled?.classes)
            let ringIndex = try XCTUnwrap(classes.firstIndex { $0.id == "ring" })
            let logits = classes.indices.map { $0 == ringIndex ? 10.0 : -1_000.0 }
            let classifier = MathGlyphClassifier(testClasses: classes, temperature: 1) { _, _, _ in logits }
            let bounds = CGRect(x: 0, y: 80, width: 8, height: 8)
            let context = SymbolResolver.Context(medianHeight: 20, baseline: 100, mode: .math)

            let likelihoods = classifier.labelLikelihoods(
                strokes: [stroke([(0, 0), (8, 8)])], bounds: bounds, context: context
            )
            let expected = SymbolResolver.memberWeights(class: "ring", bounds: bounds, context: context)
            XCTAssertEqual(Set(likelihoods.keys), Set(["0", "o", "°", "O"]))
            for (label, weight) in expected {
                XCTAssertEqual(try XCTUnwrap(likelihoods[label]), weight, accuracy: 1e-12)
            }
        }
    }

    func test_classifier_legacyVocabulary_mapsSupportedMembers() throws {
        do {
            let groups = ["ambig_x_times", "glyph_u0032"]
            let classifier = MathGlyphClassifier(testGroups: groups, disabledLabels: ["2", "x"]) { _ in
                ["ambig_x_times": 0.5, "glyph_u0032": 0.5]
            }
            let likelihoods = classifier.labelLikelihoods(
                strokes: [stroke([(0, 0), (10, 5)])], bounds: CGRect(x: 0, y: 0, width: 10, height: 5),
                context: mathContext
            )

            XCTAssertEqual(try XCTUnwrap(likelihoods["x"]), 0.5, accuracy: 1e-12)
            XCTAssertEqual(try XCTUnwrap(likelihoods["2"]), 0.5, accuracy: 1e-12)
            XCTAssertNil(likelihoods["×"])
            XCTAssertEqual(likelihoods.values.reduce(0, +), 1, accuracy: 1e-12)
            XCTAssertTrue(classifier.decoderConfiguration.disabledLabels.isEmpty)
        }
        do {
            let circle = MathGlyphClassifier(testGroups: ["ambig_circle"]) { _ in
                ["ambig_circle": 1]
            }
            let bounds = CGRect(x: 0, y: 0, width: 10, height: 10)
            let context = SymbolResolver.Context(mode: .math)
            let likelihoods = circle.labelLikelihoods(
                strokes: [stroke([(0, 0), (10, 10)])], bounds: bounds, context: context
            )
            XCTAssertEqual(Set(likelihoods.keys), Set([".", "·", "0", "o", "°"]))
            let dot = SymbolResolver.memberWeights(class: "dot", bounds: bounds, context: context)
            let ring = SymbolResolver.memberWeights(class: "ring", bounds: bounds, context: context)
            for (label, weight) in dot.merging(ring, uniquingKeysWith: { first, _ in first }) {
                XCTAssertEqual(try XCTUnwrap(likelihoods[label]), weight / 2, accuracy: 1e-12)
            }

            let unmapped = MathGlyphClassifier(testGroups: ["ambig_pi_product"]) { _ in
                ["ambig_pi_product": 1]
            }
            XCTAssertTrue(unmapped.labelLikelihoods(
                strokes: [stroke([(0, 0), (10, 10)])], bounds: bounds, context: context
            ).isEmpty)
        }
    }

    func test_classifier_v2Globals_useRawPointBounds() throws {
        let horizontal = [stroke([(0, 0), (12, 0)])]
        let vertical = [stroke([(0, 0), (0, 12)])]
        let dots = [stroke([(0, 0)]), stroke([(2, 1)]), stroke([(1, 0)])]
        let thick = [stroke([(0, 0), (12, 0)], width: 40)]

        let horizontalGlobals = try globals(for: horizontal)
        let verticalGlobals = try globals(for: vertical)
        let dotsGlobals = try globals(for: dots)
        let thickGlobals = try globals(for: thick)
        XCTAssertEqual(horizontalGlobals[0], Float(1.0 / 6.0), accuracy: 1e-7)
        XCTAssertEqual(horizontalGlobals[1], 1, accuracy: 1e-7)
        XCTAssertEqual(verticalGlobals[0], Float(1.0 / 6.0), accuracy: 1e-7)
        XCTAssertEqual(verticalGlobals[1], -1, accuracy: 1e-7)
        XCTAssertEqual(dotsGlobals[0], 0.5, accuracy: 1e-7)
        XCTAssertEqual(dotsGlobals[1], Float(Darwin.log(2.0) / 3), accuracy: 1e-7)
        XCTAssertEqual(thickGlobals, horizontalGlobals)
    }

    func test_classifier_dummyModelDirectory_producesPredictions() throws {
        guard let directory = ProcessInfo.processInfo.environment["MATH_GLYPH_DUMMY_DIR"] else {
            throw XCTSkip("Set MATH_GLYPH_DUMMY_DIR to the exported dummy model directory.")
        }
        let classifier = MathGlyphClassifier(testRuntimeAt: URL(fileURLWithPath: directory))
        XCTAssertTrue(classifier.isAvailable, "The dummy manifest or 3-input Core ML model failed validation.")
        XCTAssertEqual(classifier.decoderConfiguration.lambda, 0.6, accuracy: 1e-12)
        let likelihoods = classifier.labelLikelihoods(
            strokes: [stroke([(0, 0), (10, 5)])], bounds: CGRect(x: 0, y: 0, width: 10, height: 5),
            context: mathContext
        )
        XCTAssertEqual(likelihoods.count, 5)
        XCTAssertEqual(likelihoods.values.reduce(0, +), 1, accuracy: 1e-6)
    }

    private var mathContext: SymbolResolver.Context {
        SymbolResolver.Context(medianHeight: 20, baseline: 100, mode: .math)
    }

    private func stroke(_ coordinates: [(Double, Double)], width: Double = 2) -> Stroke {
        Stroke(points: coordinates.enumerated().map { index, point in
            StrokePoint(x: point.0, y: point.1, t: Double(index) * 0.01)
        }, color: .black, width: width)
    }

    private func globals(for strokes: [Stroke]) throws -> [Float] {
        let classes = try XCTUnwrap(MathVocabulary.bundled?.classes)
        var capturedGlobals: [Float]?
        let classifier = MathGlyphClassifier(testClasses: classes, temperature: 1) { _, _, globals in
            capturedGlobals = globals
            return [Double](repeating: 0, count: classes.count)
        }
        _ = classifier.labelLikelihoods(strokes: strokes, bounds: CGRect(x: 0, y: 0, width: 500, height: 400),
                                        context: mathContext)
        return try XCTUnwrap(capturedGlobals)
    }
}

final class GlyphRecognizerTests: XCTestCase {
    /// Deterministic generator (SplitMix64) so jitter is reproducible.
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    // MARK: Synthetic symbols (unit ≈ cell height 40, y-down)

    private static func line(_ a: CGPoint, _ b: CGPoint, _ n: Int = 16) -> [CGPoint] {
        (0...n).map { i in
            let t = CGFloat(i) / CGFloat(n)
            return CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
        }
    }

    private static let shapes: [String: (strokes: [[CGPoint]], height: Double)] = [
        "1": ([line(CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 30))], 0.75),
        "−": ([line(CGPoint(x: 0, y: 0), CGPoint(x: 18, y: 0))], 0.05),
        "7": ([line(CGPoint(x: 0, y: 0), CGPoint(x: 18, y: 0)) + line(CGPoint(x: 18, y: 0), CGPoint(x: 6, y: 30)).dropFirst()], 0.75),
        "x": ([line(CGPoint(x: 0, y: 0), CGPoint(x: 16, y: 18)), line(CGPoint(x: 16, y: 0), CGPoint(x: 0, y: 18))], 0.45),
        "+": ([line(CGPoint(x: 0, y: 9), CGPoint(x: 18, y: 9)), line(CGPoint(x: 9, y: 0), CGPoint(x: 9, y: 18))], 0.45),
        "0": ([(0...40).map { i in
            let a = CGFloat(i) / 40 * 2 * .pi
            return CGPoint(x: 10 * sin(a), y: -15 * cos(a))
        }], 0.75),
    ]

    /// `label`'s shape with per-point jitter, a random scale and slant, as handwriting varies.
    private func variant(_ label: String, _ rng: inout Seeded, jitter: CGFloat = 1.2) -> GlyphSample {
        let shape = Self.shapes[label]!
        let scale = CGFloat.random(in: 0.85...1.15, using: &rng)
        let slant = CGFloat.random(in: -0.12...0.12, using: &rng)
        let strokes = shape.strokes.map { s in
            s.map { p in
                CGPoint(x: (p.x + slant * p.y) * scale + .random(in: -jitter...jitter, using: &rng),
                        y: p.y * scale + .random(in: -jitter...jitter, using: &rng))
            }
        }
        return GlyphSample(strokes: strokes, relativeHeight: shape.height * Double(scale))
    }

    private func trainedRecognizer(_ rng: inout Seeded) -> GlyphRecognizer {
        var templates: [String: [GlyphSample]] = [:]
        for label in Self.shapes.keys.sorted() { templates[label] = (0..<3).map { _ in variant(label, &rng) } }
        return GlyphRecognizer(templates: templates)
    }

    // MARK: Recognition

    func test_recognizer_freshAndAmbiguousInk_returnsExpectedConfidence() {
        do {
            var rng = Seeded(state: 1)
            let recognizer = trainedRecognizer(&rng)
            for label in Self.shapes.keys.sorted() {
                for _ in 0..<10 {
                    let r = recognizer.classify(variant(label, &rng))
                    XCTAssertEqual(r?.label, label)
                    if let r { XCTAssertTrue(GlyphRecognizer.isConfident(r), "\(label): \(r)") }
                }
            }
        }
        do {
            var rng = Seeded(state: 2)
            let recognizer = trainedRecognizer(&rng)
            var minus = variant("−", &rng)
            minus.relativeHeight = 0.75 // shape alone must keep it from reading as "1"
            XCTAssertNotEqual(recognizer.classify(minus)?.label, "1")
        }
        do {
            var rng = Seeded(state: 3)
            let recognizer = trainedRecognizer(&rng)
            let scribble = (0..<30).map { _ in CGPoint(x: .random(in: 0...20, using: &rng), y: .random(in: 0...30, using: &rng)) }
            let r = recognizer.classify(GlyphSample(strokes: [scribble], relativeHeight: 0.75))
            XCTAssertNotNil(r)
            if let r { XCTAssertFalse(GlyphRecognizer.isConfident(r), "\(r)") }
        }
    }

    func test_recognizer_missingTemplatesOrInk_returnsNil() {
        XCTAssertNil(GlyphRecognizer().classify(GlyphSample(strokes: [[.zero, CGPoint(x: 1, y: 1)]])))
        var rng = Seeded(state: 4)
        XCTAssertNil(trainedRecognizer(&rng).classify(GlyphSample(strokes: [[CGPoint]]())))
    }

    // MARK: Token mean

    func test_recognizer_templateMeans_alignStrokeVariants() {
        do {
            var rng = Seeded(state: 5)
            let clean = GlyphRecognizer.cloud(Self.shapes["7"]!.strokes)!
            let samples = (0..<3).map { _ in variant("7", &rng, jitter: 2) }
            let mean = GlyphTemplates.mean(of: samples)!
            let meanDistance = GlyphRecognizer.distance(GlyphRecognizer.cloud(mean.strokes)!, clean)
            for s in samples {
                XCTAssertLessThan(meanDistance, GlyphRecognizer.distance(GlyphRecognizer.cloud(s.strokes)!, clean))
            }
        }
        do {
            var rng = Seeded(state: 6)
            var samples = (0..<3).map { _ in variant("1", &rng, jitter: 0.5) }
            samples[2].strokes[0].reverse()
            let mean = GlyphTemplates.mean(of: samples)!
            // A collapsed mean (strokes cancelling out) would be far shorter than one unit.
            let ys = mean.strokes[0].map(\.y)
            XCTAssertGreaterThan(ys.max()! - ys.min()!, 0.9)
        }
    }

    // MARK: Rendering

    func test_recognizer_freshStrokes_fitRenderBox() {
        var rng = Seeded(state: 7)
        let mean = GlyphTemplates.mean(of: (0..<3).map { _ in variant("7", &rng) })!
        let box = CGRect(x: 100, y: 50, width: 24, height: 32)
        let original = [Stroke(points: [StrokePoint(x: 0, y: 0, t: 0), StrokePoint(x: 1, y: 1, t: 0.1)],
                               color: .black, width: 2)]
        let rendered = GlyphTemplates.render(mean, into: box, like: original)
        XCTAssertFalse(rendered.isEmpty)
        let ink = rendered.flatMap(\.points)
        let ys = ink.map(\.y), xs = ink.map(\.x)
        XCTAssertEqual(ys.max()! - ys.min()!, box.height, accuracy: 0.5)
        XCTAssertEqual((ys.max()! + ys.min()!) / 2, box.midY, accuracy: 0.5)
        XCTAssertEqual((xs.max()! + xs.min()!) / 2, box.midX, accuracy: 0.5)
        XCTAssertTrue(Set(rendered.map(\.id)).isDisjoint(with: original.map(\.id)))
        XCTAssertTrue(rendered.allSatisfy { $0.width == 2 })
        for s in rendered { XCTAssertEqual(s.points.map(\.t), s.points.map(\.t).sorted()) }
    }
}

#if DEBUG

final class MathRevisionTests: XCTestCase {
    private let decoderConfiguration = MathGlyphClassifier.DecoderConfiguration(
        lambda: 0.6, tauSub: 0.8, tauRev: 0.9, disabledLabels: [])

    private struct Fixture {
        let view: CanvasView
        let model: CanvasModel
    }

    private func fixture(decoder: MathLineDecoder? = nil) throws -> Fixture {
        let settings = CanvasSettings()
        settings.handwritingToText = false
        settings.inputMode = .write
        let model = CanvasModel()
        model.undoManager.groupsByEvent = false
        let view = CanvasView(model: model, settings: settings)
        view.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        view.writingCell = LetterCell(margin: 100, top: 100, height: 32)
        view.writingRightLimit = 700
        view.mathTidyEnabledForTesting = true
        if let decoder {
            view.mathLineDecoderForTesting = decoder
        } else {
            view.mathLineDecoderForTesting = MathLineDecoder(
                languageModel: try XCTUnwrap(MathLanguageModel.bundled), lambda: 0.6,
                tauSub: 0.8, tauRev: 0.9)
        }
        return Fixture(view: view, model: model)
    }

    private func classifier(_ probabilities: [String: Double]) throws -> MathGlyphClassifier {
        let vocabulary = try XCTUnwrap(MathVocabulary.bundled)
        let labels = probabilities.keys.sorted()
        let classes = try labels.map { label in
            // This fixture specifies exact label probabilities. Restrict shared
            // classes (x/X, s/S, dot) to the requested member for this decoder test.
            let glyph = try XCTUnwrap(vocabulary.classes.first { $0.labels.contains(label) })
            return MathVocabulary.GlyphClass(id: glyph.id, labels: [label])
        }
        let logits = labels.map { log(probabilities[$0]!) }
        return MathGlyphClassifier(testClasses: classes, temperature: 1,
                                   decoderConfiguration: decoderConfiguration) { _, _, _ in logits }
    }

    @discardableResult
    private func commit(_ labelProbabilities: [String: Double], in fixture: Fixture) throws -> CanvasView.WrittenLetter {
        fixture.view.mathGlyphClassifier = try classifier(labelProbabilities)
        let x = fixture.view.writingCell?.cursorX ?? 110
        fixture.view.pendingLetter = [Stroke(
            points: [StrokePoint(x: x, y: 106, t: 0), StrokePoint(x: x + 6, y: 116, t: 0.1)],
            color: RGBA(r: 0.2, g: 0.4, b: 0.8, a: 1), width: 2)]
        fixture.model.undoManager.beginUndoGrouping()
        fixture.view.commitPendingLetter(follow: false)
        fixture.model.undoManager.endUndoGrouping()
        return try XCTUnwrap(fixture.view.writtenLetters.last)
    }

    func test_revision_contextAndUndo_preserveEquationHistory() throws {
        do {
            // Stub context: the bundled model no longer commits an ambiguous x/dot, so pin the context.
            let languageModel = model(conditions: [
                (["<s>", "<s>", "2"], ["x": 0.5, "·": 0.5]),
                (["<s>", "2", "x"], ["+": 0.9999]),
                (["<s>", "2", "·"], ["+": 0.0001]),
            ])
            let fixture = try fixture(decoder: MathLineDecoder(languageModel: languageModel, lambda: 0.6,
                                                               tauSub: 0.8, tauRev: 0.9))
            _ = try commit(["2": 1], in: fixture)
            _ = try commit(["x": 0.1, "·": 0.9], in: fixture)
            _ = try commit(["+": 1], in: fixture)

            XCTAssertEqual(fixture.view.writtenLetters.map(\.displayed), ["2", "x", "+"])
            XCTAssertEqual(fixture.model.strokes.count, fixture.view.writtenLetters.reduce(0) { $0 + $1.ids.count })
        }
        do {
            let likelihoods = ["x": 0.1, "·": 0.9]
            let ratio = pow((0.95 / 0.05) / (likelihoods["x"]! / likelihoods["·"]!), 1 / 0.6)
            let plusAfterX = ratio / (1 + ratio)
            let plusAfterDot = 1 / (1 + ratio)
            let languageModel = model(conditions: [
                (["<s>", "<s>", "2"], ["x": 0.5, "·": 0.5]),
                (["<s>", "2", "x"], ["+": plusAfterX]),
                (["<s>", "2", "·"], ["+": plusAfterDot]),
            ])
            let decoder = MathLineDecoder(languageModel: languageModel, lambda: 0.6,
                                          tauSub: 0.8, tauRev: 0.9)
            let fixture = try fixture(decoder: decoder)

            _ = try commit(["2": 1], in: fixture)
            let ambiguous = try commit(likelihoods, in: fixture)
            XCTAssertEqual(ambiguous.displayed, "·")
            let beforeRevisionInk = fixture.model.strokes

            _ = try commit(["+": 1], in: fixture)
            XCTAssertEqual(fixture.view.writtenLetters.map(\.displayed), ["2", "x", "+"])
            let symbols = fixture.view.writtenLetters.map {
                MathLineDecoder.Symbol(labelLikelihoods: $0.likelihoods, displayedLabel: $0.displayed)
            }
            let result = decoder.decode(symbols, newestIndex: 2, revisionIndices: [1, 0])
            XCTAssertEqual(result.marginals[1]["x"] ?? 0, 0.95, accuracy: 1e-8)

            fixture.model.undoManager.undo()
            XCTAssertEqual(fixture.view.writtenLetters.map(\.displayed), ["2", "·"])
            XCTAssertEqual(fixture.model.strokes.count, beforeRevisionInk.count)
            for stroke in beforeRevisionInk { XCTAssertTrue(fixture.model.strokes.contains(stroke)) }
        }
        do {
            let xLikelihood = 0.1, dotLikelihood = 0.9
            let ratio = pow((0.95 / 0.05) / (xLikelihood / dotLikelihood), 1 / 0.6)
            let sAfterX = ratio / (1 + ratio)
            let sAfterDot = 1 / (1 + ratio)
            let languageModel = model(conditions: [
                (["<s>", "<s>", "2"], ["x": 0.5, "·": 0.5]),
                (["<s>", "2", "x"], ["=": 0.5]),
                (["<s>", "2", "·"], ["=": 0.5]),
                (["2", "x", "="], ["3": 0.5]),
                (["2", "·", "="], ["3": 0.5]),
                (["x", "=", "3"], ["s": sAfterX]),
                (["·", "=", "3"], ["s": sAfterDot]),
            ])
            let decoder = MathLineDecoder(languageModel: languageModel, lambda: 0.6,
                                          tauSub: 0.8, tauRev: 0.9)
            let fixture = try fixture(decoder: decoder)

            _ = try commit(["2": 1], in: fixture)
            _ = try commit(["x": xLikelihood, "·": dotLikelihood], in: fixture)
            XCTAssertEqual(fixture.view.writtenLetters[1].displayed, "·")
            _ = try commit(["=": 1], in: fixture)
            _ = try commit(["3": 1], in: fixture)
            XCTAssertEqual(fixture.view.writtenLetters[1].displayed, "·")
            _ = try commit(["s": 1], in: fixture)

            XCTAssertEqual(fixture.view.writtenLetters.map(\.displayed), ["2", "·", "=", "3", "s"])
            let symbols = fixture.view.writtenLetters.map {
                MathLineDecoder.Symbol(labelLikelihoods: $0.likelihoods, displayedLabel: $0.displayed)
            }
            let hypothetical = decoder.decode(symbols, newestIndex: 4, revisionIndices: [1])
            XCTAssertEqual(hypothetical.revisions.first?.index, 1)
            XCTAssertEqual(hypothetical.revisions.first?.label, "x")
            XCTAssertGreaterThan(hypothetical.marginals[1]["x"] ?? 0, 0.9)
            XCTAssertEqual(fixture.view.writtenLetters[1].displayed, "·",
                           "The app only revises k−1 and k−2; k−3 stays as rendered.")
        }
    }

    private func model(conditions: [([String], [String: Double])]) -> MathLanguageModel {
        let vocabulary = ["<s>", "<unk>", "0", "2", "3", "=", "·", "+", "s", "x"]
        let base = 1 / Double(vocabulary.count)
        var ngrams = Dictionary(uniqueKeysWithValues: vocabulary.map { (key([], $0), [log10(base), 0]) })
        for (context, probabilities) in conditions {
            for (label, probability) in probabilities {
                ngrams[key(context, label)] = [log10(probability), 0]
            }
        }
        return MathLanguageModel(vocab: vocabulary, ngrams: ngrams)
    }

    private func key(_ context: [String], _ label: String) -> String {
        context.joined(separator: "\u{001f}") + "\u{001e}" + label
    }
}
#endif

#if DEBUG

final class MathGlyphCommitTests: XCTestCase {
    private func setup(group: String) -> (CanvasView, CanvasModel) {
        let model = CanvasModel()
        model.undoManager.groupsByEvent = false
        let view = CanvasView(model: model, settings: CanvasSettings())
        view.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        view.writingCell = LetterCell(margin: 100, top: 100, height: 32)
        view.writingRightLimit = 700
        view.mathTidyEnabledForTesting = true
        view.mathGlyphClassifier = MathGlyphClassifier(testGroups: [group, "glyph_u0033"]) { _ in
            [group: 0.98, "glyph_u0033": 0.02]
        }
        return (view, model)
    }

    private func v2Classifier(labels: [String], logits: [Double],
                              disabledLabels: Set<String> = []) throws -> MathGlyphClassifier {
        let vocabulary = try XCTUnwrap(MathVocabulary.bundled)
        let classes = try labels.map { label in
            try XCTUnwrap(vocabulary.classes.first { $0.labels == [label] })
        }
        return MathGlyphClassifier(testClasses: classes, temperature: 1,
                                   decoderConfiguration: .init(lambda: 0, tauSub: 0.8, tauRev: 0.9,
                                                               disabledLabels: disabledLabels)) { _, _, _ in logits }
    }

    private func ink(x: CGFloat = 110, y: CGFloat = 106, height: CGFloat = 10) -> Stroke {
        Stroke(points: [StrokePoint(x: x, y: y, t: 0),
                        StrokePoint(x: x + 6, y: y + height, t: 0.1)],
               color: RGBA(r: 0.2, g: 0.4, b: 0.8, a: 1), width: 2)
    }

    private func commit(_ view: CanvasView, _ model: CanvasModel, _ stroke: Stroke) {
        view.pendingLetter = [stroke]
        model.undoManager.beginUndoGrouping()
        view.commitPendingLetter(follow: false)
        model.undoManager.endUndoGrouping()
    }

    func test_commit_recognizedGlyph_storesResultAndSupportsUndo() throws {
        let (view, model) = setup(group: "glyph_u0032")
        let original = ink()
        commit(view, model, original)
        let letter = try XCTUnwrap(view.writtenLetters.last)
        XCTAssertEqual(letter.originalStrokes, [original])
        XCTAssertEqual(letter.label, "2")
        XCTAssertTrue(model.strokes.isEmpty)
        XCTAssertEqual(view.mathResolverStats?.heights.count, 1)

        model.undoManager.undo()
        XCTAssertTrue(model.strokes.isEmpty)
        XCTAssertTrue(view.writtenLetters.isEmpty)
        XCTAssertNil(view.mathResolverStats)
        model.undoManager.redo()
        XCTAssertEqual(view.writtenLetters.last?.originalStrokes, [original])
        XCTAssertEqual(view.mathResolverStats?.heights.count, 1)
    }

    func test_commit_caseAndGeometry_preserveRecognitionContext() throws {
        do {
            let (view, model) = setup(group: "ambig_case_c")
            commit(view, model, ink())
            commit(view, model, ink(x: 145))
            XCTAssertEqual(view.writtenLetters.map(\.label), ["c", "c"])
            XCTAssertTrue(view.mathResolverStats?.heights.isEmpty ?? true)
        }
        do {
            let (view, model) = setup(group: "glyph_u0065")
            view.mathGlyphClassifier = try v2Classifier(labels: ["e"], logits: [40])
            commit(view, model, ink())
            XCTAssertEqual(view.writtenLetters.last?.label, "e")
            XCTAssertEqual(view.mathLineStats?.heights.count, 1)
            XCTAssertTrue(view.mathResolverStats?.heights.isEmpty ?? true)

            view.mathGlyphClassifier = MathGlyphClassifier(testGroups: ["ambig_case_c", "glyph_u0033"]) { _ in
                ["ambig_case_c": 0.98, "glyph_u0033": 0.02]
            }
            commit(view, model, ink(x: 145))
            XCTAssertEqual(view.writtenLetters.last?.label, "c")
            XCTAssertTrue(view.mathResolverStats?.heights.isEmpty ?? true)
        }
        do {
            let (view, model) = setup(group: "glyph_u0032")
            commit(view, model, ink())
            let baseline = try XCTUnwrap(view.mathLineStats?.baseline)
            commit(view, model, ink(x: 145, y: 110, height: 8))
            let second = try XCTUnwrap(view.writtenLetters.last)
            XCTAssertEqual(second.originalStrokes.first?.points.map(\.x), [145, 151])
            XCTAssertEqual(second.originalStrokes.first?.points.map(\.y), [110, 118])
            XCTAssertEqual(try XCTUnwrap(view.mathLineStats?.baseline), 119, accuracy: 1e-8)
            XCTAssertNotEqual(try XCTUnwrap(view.mathLineStats?.baseline), baseline)
            XCTAssertTrue(model.strokes.isEmpty)
        }
    }

    func test_commit_mathMode_resolvesBarAndRingAsDigits() throws {
        do {
            // Math input prefers digits for the merged bar and ring classes (neutral splits left
            // both unresolved before); the glyph still commits through the same path.
            // Legacy-v1 stub only: since F5, `l` is its own v2 class, so ambig_one_bar may resolve to `l`.
            let (view, model) = setup(group: "ambig_one_bar")
            commit(view, model, ink(height: 10))
            XCTAssertTrue(["1", "l"].contains(view.writtenLetters.last?.label ?? ""))
            let (ringView, ringModel) = setup(group: "ambig_circle")
            commit(ringView, ringModel, ink(height: 10))
            XCTAssertEqual(ringView.writtenLetters.last?.label, "0")
        }
        do {
            let vocabulary = try XCTUnwrap(MathVocabulary.bundled)
            for (classID, expected) in [("ring", "0"), ("bar", "1")] {
                let glyphClass = try XCTUnwrap(vocabulary.classes.first { $0.id == classID })
                let (view, model) = setup(group: "glyph_u0032")
                view.mathGlyphClassifier = MathGlyphClassifier(
                    testClasses: [glyphClass], temperature: 1,
                    decoderConfiguration: .init(lambda: 0.6, tauSub: 0.8, tauRev: 0.9, disabledLabels: [])) { _, _, _ in [4] }
                commit(view, model, ink())
                XCTAssertEqual(view.writtenLetters.last?.displayed, expected, classID)
            }
        }
    }

    func test_commit_deleteAndUndo_restoreResolverState() throws {
        let (view, model) = setup(group: "glyph_u0032")
        let first = ink(), second = ink(x: 145, height: 11)
        commit(view, model, first)
        let firstHeight = try XCTUnwrap(view.mathResolverStats?.medianHeight)
        commit(view, model, second)
        model.undoManager.beginUndoGrouping()
        view.deleteLastLetter()
        model.undoManager.endUndoGrouping()
        XCTAssertEqual(view.writtenLetters.count, 1)
        XCTAssertEqual(view.mathResolverStats?.medianHeight, firstHeight)
        model.undoManager.undo()
        XCTAssertEqual(view.writtenLetters.count, 2)
        XCTAssertEqual(view.writtenLetters.last?.originalStrokes, [second])
    }

    func test_commit_pendingAndRecognizedInk_preserveState() throws {
        do {
            let (view, model) = setup(group: "glyph_u0032")
            let original = ink()
            commit(view, model, original)
            XCTAssertTrue(view.writtenLetters.last?.ids.isEmpty ?? false)
            XCTAssertEqual(view.writtenLetters.last?.originalStrokes, [original])
            XCTAssertTrue(model.strokes.isEmpty)
        }
        do {
            for (labels, logits, disabled) in [
                (["2", "3", "4"], [0.0, 0.0, 0.0], Set<String>()),
            ] {
                let (view, model) = setup(group: "glyph_u0032")
                view.mathGlyphClassifier = try v2Classifier(labels: labels, logits: logits,
                                                            disabledLabels: disabled)
                let original = ink()
                commit(view, model, original)
                XCTAssertEqual(view.unresolvedMathStrokes, [original])
                XCTAssertEqual(view.pendingLetter, [original])
                XCTAssertTrue(model.strokes.isEmpty)
                XCTAssertTrue(view.mathLineStats?.heights.isEmpty ?? true)
                XCTAssertTrue(view.mathResolverStats?.heights.isEmpty ?? true)
            }
        }
        do {
            let (view, model) = setup(group: "glyph_u0032")
            let original = Stroke(points: [StrokePoint(x: 110, y: 106, t: 0),
                                           StrokePoint(x: 112, y: 106.4, t: 0.1),
                                           StrokePoint(x: 114, y: 105.7, t: 0.2),
                                           StrokePoint(x: 117, y: 106, t: 0.3)],
                                  color: .black, width: 2)
            let expected = GlyphRaster.rasterize([original])
            let tidied = GlyphRaster.rasterize(MathInkTidy.tidy([original], cellHeight: 32))
            XCTAssertNotEqual(expected, tidied)
            var classified = false
            view.mathGlyphClassifier = MathGlyphClassifier(testGroups: ["glyph_u0032", "glyph_u0033"]) { pixels in
                XCTAssertEqual(pixels, expected)
                classified = true
                return ["glyph_u0032": 0.8, "glyph_u0033": 0.2]
            }
            commit(view, model, original)
            XCTAssertTrue(classified)
            XCTAssertEqual(view.writtenLetters.last?.originalStrokes, [original])
        }
    }
}
#endif
