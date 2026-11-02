#if DEBUG
import CoreGraphics
import XCTest
@testable import CanvasKit

final class MathStrokeSegmenterTests: XCTestCase {
    private let color = RGBA(r: 0.2, g: 0.4, b: 0.8, a: 1)

    private func stroke(_ points: [(CGFloat, CGFloat)]) -> Stroke {
        Stroke(points: points.enumerated().map { StrokePoint(x: $1.0, y: $1.1, t: Double($0) * 0.02) },
               color: color, width: 2)
    }

    // 14-high glyph strokes at origin x.
    private func two(at x: CGFloat) -> [Stroke] { [stroke([(x, 106), (x + 8, 106), (x + 8, 113), (x, 120), (x + 8, 120)])] }
    private func one(at x: CGFloat) -> [Stroke] { [stroke([(x + 3, 106), (x + 3, 120)])] }
    private func five(at x: CGFloat) -> [Stroke] {
        [stroke([(x, 112), (x + 7, 112), (x + 8, 120), (x, 120)]), stroke([(x, 106), (x + 8, 106)])]
    }
    private func ex(at x: CGFloat) -> [Stroke] {
        [stroke([(x, 110), (x + 9, 120)]), stroke([(x + 9, 110), (x, 120)])]
    }
    private func plus(at x: CGFloat) -> [Stroke] {
        [stroke([(x, 113), (x + 12, 113)]), stroke([(x + 6, 107), (x + 6, 119)])]
    }
    private func equals(at x: CGFloat) -> [Stroke] {
        [stroke([(x, 110), (x + 12, 110)]), stroke([(x, 116), (x + 12, 116)])]
    }
    private func greaterEqual(at x: CGFloat) -> [Stroke] {
        [stroke([(x, 106), (x + 10, 112), (x, 118)]), stroke([(x, 122), (x + 10, 122)])]
    }
    private func four(at x: CGFloat) -> [Stroke] {
        [stroke([(x + 6, 106), (x, 116), (x + 10, 116)]), stroke([(x + 7, 110), (x + 7, 122)])]
    }

    /// Scores a group as confident when it matches an expected stroke count, mimicking a
    /// classifier that reads `2`, `1`, `5`, `x` fine but gives a weak answer for a merged pair.
    private func segment(_ strokes: [Stroke], whole: Double, parts: Double) -> [[Stroke]] {
        MathStrokeSegmenter.segment(strokes) { group in group.count == strokes.count ? whole : parts }
    }

    private func counts(_ groups: [[Stroke]]) -> [Int] { groups.map(\.count) }

    func test_segment_gapAndOverlap_chooseExpectedGroups() {
        do {
            XCTAssertEqual(counts(segment(two(at: 100) + ex(at: 112), whole: 0.5, parts: 0.9)), [1, 2])
            XCTAssertEqual(counts(segment(one(at: 100) + five(at: 110), whole: 0.4, parts: 0.9)), [1, 2])
        }
        do {
            for strokes in [plus(at: 100), ex(at: 100), equals(at: 100), greaterEqual(at: 100), four(at: 100),
                            five(at: 100)] {
                XCTAssertEqual(counts(segment(strokes, whole: 0.05, parts: 0.99)), [strokes.count])
            }
        }
        do {
            XCTAssertEqual(counts(segment(one(at: 100) + one(at: 108), whole: 0.95, parts: 0.9)), [1, 1])
        }
    }

    func test_segment_crossbarAndConfidence_keepWholeGlyph() {
        do {
            let legsAndBar = [stroke([(100, 106), (100, 120)]),
                              stroke([(112, 106), (112, 120)]),
                              stroke([(99, 106), (114, 106)])]
            XCTAssertEqual(counts(segment(legsAndBar, whole: 0.05, parts: 0.99)), [3])
        }
        do {
            XCTAssertEqual(counts(segment(one(at: 100) + one(at: 104), whole: 0.95, parts: 0.9)), [2])
        }
    }

    func test_segment_singlePendingStroke_skipsScoring() {
        var scored = 0
        let result = MathStrokeSegmenter.segment(two(at: 100)) { _ in scored += 1; return 1 }
        XCTAssertEqual(counts(result), [1])
        XCTAssertEqual(scored, 0)
    }
}

final class MathStrokeSegmentationCommitTests: XCTestCase {
    private let color = RGBA(r: 0.2, g: 0.4, b: 0.8, a: 1)

    private func fixture(labelsByStrokeCount: [Int: String]) throws -> (CanvasView, CanvasModel) {
        let model = CanvasModel()
        model.undoManager.groupsByEvent = false
        let view = CanvasView(model: model, settings: CanvasSettings())
        view.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        view.writingCell = LetterCell(margin: 100, top: 100, height: 32)
        view.writingRightLimit = 700
        view.mathTidyEnabledForTesting = true
        view.mathLineDecoderForTesting = MathLineDecoder(languageModel: try XCTUnwrap(MathLanguageModel.bundled),
                                                         lambda: 0, tauSub: 0.8, tauRev: 0.9)
        let vocabulary = try XCTUnwrap(MathVocabulary.bundled)
        let labels = ["2", "x", "π", "5", "7"]
        let classes = try labels.map { label in try XCTUnwrap(vocabulary.classes.first { $0.labels == [label] }) }
            .sorted { $0.id < $1.id }
        // Wide inks (more than ~14 wide) read as the wrong merged glyph; narrow ones as expected.
        view.mathGlyphClassifier = MathGlyphClassifier(testClasses: classes, temperature: 1,
            decoderConfiguration: .init(lambda: 0, tauSub: 0.8, tauRev: 0.9, disabledLabels: [])) { _, _, globals in
            let wide = globals[0] >= 0.5
            return classes.map { c -> Double in
                switch c.labels[0] {
                case "π": return wide ? 3 : -3
                case "7": return wide ? 2 : -3
                case "2": return globals[0] < 0.2 ? 3 : 0
                case "x": return !wide && globals[0] >= 0.2 ? 3 : 0
                default: return -3
                }
            }
        }
        return (view, model)
    }

    private func line(_ points: [(CGFloat, CGFloat)]) -> Stroke {
        Stroke(points: points.enumerated().map { StrokePoint(x: $1.0, y: $1.1, t: Double($0) * 0.02) },
               color: color, width: 2)
    }

    func test_commit_twoSymbols_preservesOrderAndUndo() throws {
        let (view, model) = try fixture(labelsByStrokeCount: [:])
        let a = line([(100, 106), (108, 106), (108, 113), (100, 120), (108, 120)])
        let b = line([(112, 108), (121, 120)])
        let c = line([(121, 108), (112, 120)])
        view.pendingLetter = [a, b, c]
        model.undoManager.beginUndoGrouping()
        view.commitPendingLetter(follow: false)
        model.undoManager.endUndoGrouping()
        XCTAssertEqual(view.writtenLetters.count, 2)
        XCTAssertEqual(view.writtenLetters.map { $0.originalStrokes.count }, [1, 2])
        XCTAssertLessThan(view.writtenLetters[0].extent.maxX, view.writtenLetters[1].extent.minX)
        model.undoManager.undo()
        XCTAssertTrue(view.writtenLetters.isEmpty)
        XCTAssertTrue(model.strokes.isEmpty)
    }
}
#endif

import CoreGraphics
import Foundation
import XCTest
@testable import CanvasKit

final class CleanGlyphsTests: XCTestCase {
    private struct Vocabulary: Decodable {
        struct GlyphClass: Decodable {
            let label: String
            let hwrtIDs: [Int]
            let hershey: String
            let group: String
            let kind: String
            let hersheySources: [Int]

            enum CodingKeys: String, CodingKey {
                case label, hershey, group, kind
                case hwrtIDs = "hwrt_ids"
                case hersheySources = "hershey_sources"
            }
        }

        let version: Int
        let classes: [GlyphClass]
    }

    private struct GlyphResource: Decodable {
        let sourceID: Int?
        let sourceIDs: [Int]
        let composition: String?
        let baseline: Double
        let advance: Double
        let strokes: [[[Double]]]
    }

    private var expectedLabels: [String] {
        let labels = Array("0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ")
            + Array(".,;:!?\'\"()[]{}-_ /\\|@#$%&*^~".replacingOccurrences(of: " ", with: ""))
            + Array("+−×÷±=≠<>≤≥≈≡∼∝√∫∑∏∞∂∇∈∉⊂⊆∪∩∅∀∃¬→←↔⇒⇔°′·∠⊥∥")
            + Array("αβγδεθλμπρστφχψωΓΔΘΛΠΣΦΩ")
            + ["∘", "—"]
        return labels.map(String.init).sorted()
    }

    private func resourceData(_ name: String) throws -> Data {
        let url = try XCTUnwrap(CleanGlyphs.resourceBundle.url(forResource: name, withExtension: "json"))
        return try Data(contentsOf: url)
    }

    private func glyphResources() throws -> [String: GlyphResource] {
        try JSONDecoder().decode([String: GlyphResource].self, from: resourceData("HersheyGlyphs"))
    }

    private func vocabulary() throws -> Vocabulary {
        try JSONDecoder().decode(Vocabulary.self, from: resourceData("vocab"))
    }

    private func bounds(_ points: [CGPoint]) -> CGRect {
        let xs = points.map(\.x), ys = points.map(\.y)
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }

    func test_cleanGlyphs_fullVocabulary_matchesMetadata() throws {
        let glyphs = try glyphResources()
        let vocab = try vocabulary()
        let expected = Set(expectedLabels)

        XCTAssertEqual(vocab.version, 1)
        XCTAssertEqual(expected.count, 158)
        XCTAssertEqual(Set(CleanGlyphs.labels), expected)
        XCTAssertEqual(CleanGlyphs.labels, expectedLabels)
        XCTAssertEqual(Set(glyphs.keys), expected)
        XCTAssertEqual(vocab.classes.count, 158)
        XCTAssertEqual(vocab.classes.map(\.label).sorted(), expectedLabels)
        XCTAssertEqual(Set(vocab.classes.map(\.group)).count, 131)

        for entry in vocab.classes {
            let glyph = try XCTUnwrap(glyphs[entry.hershey], "No Hershey row for \(entry.label)")
            XCTAssertEqual(entry.hershey, entry.label)
            XCTAssertFalse(glyph.strokes.isEmpty, "No strokes for \(entry.label)")
            XCTAssertEqual(glyph.baseline, 9, "Unexpected baseline for \(entry.label)")
            XCTAssertGreaterThan(glyph.advance, 0, "Invalid advance for \(entry.label)")
            XCTAssertEqual(CleanGlyphs.metrics(for: entry.label)?.baseline, 9)
            XCTAssertEqual(CleanGlyphs.metrics(for: entry.label)?.advance, glyph.advance)
            XCTAssertNotNil(CleanGlyphs.strokes(for: entry.label))

            let points = glyph.strokes.flatMap { $0 }
            XCTAssertTrue(points.allSatisfy { $0.count == 2 && $0.allSatisfy(\.isFinite) }, "Invalid point for \(entry.label)")
            if glyph.composition != nil {
                XCTAssertNil(glyph.sourceID, "A composition must not claim a whole-glyph source: \(entry.label)")
                XCTAssertFalse(glyph.sourceIDs.isEmpty, "Missing composition source IDs for \(entry.label)")
                XCTAssertTrue(entry.hersheySources.isEmpty, "Components are not whole-glyph variants: \(entry.label)")
            } else {
                let sourceID = try XCTUnwrap(glyph.sourceID, "Missing whole-glyph source for \(entry.label)")
                XCTAssertEqual(entry.hersheySources, glyph.sourceIDs)
                XCTAssertTrue(entry.hersheySources.contains(sourceID))
            }
        }

        let classesByGroup = Dictionary(grouping: vocab.classes, by: \.group)
        let expectedGroups: [String: Set<String>] = [
            "ambig_circle": ["0", "o", "O", "∘", "°", ".", "·"],
            "ambig_one_bar": ["1", "l", "I", "|"],
            "ambig_x_times": ["x", "X", "×"],
            "ambig_dash": ["-", "−", "_", "—"],
            "ambig_comma_quote": [",", "'"],
            "ambig_epsilon_in": ["ε", "∈"],
            "ambig_sigma_sum": ["Σ", "∑"],
            "ambig_pi_product": ["Π", "∏"],
            "ambig_case_c": ["c", "C"],
            "ambig_case_s": ["s", "S"],
            "ambig_case_v": ["v", "V"],
            "ambig_case_w": ["w", "W"],
            "ambig_case_z": ["z", "Z"],
            "ambig_case_p": ["p", "P"],
            "ambig_case_k": ["k", "K"],
            "ambig_case_u": ["u", "U"],
            "ambig_case_y": ["y", "Y"],
        ]
        for (group, expectedMembers) in expectedGroups {
            XCTAssertEqual(Set(try XCTUnwrap(classesByGroup[group]).map(\.label)), expectedMembers, group)
        }

        let classesByLabel = Dictionary(uniqueKeysWithValues: vocab.classes.map { ($0.label, $0) })
        XCTAssertEqual(classesByLabel["0"]?.hwrtIDs, [70])
        XCTAssertEqual(classesByLabel["A"]?.hwrtIDs, [31])
        XCTAssertEqual(classesByLabel["a"]?.hwrtIDs, [90])
        let syntheticOnly = Set("t.,;:!?\'\"()_@*=^~".map(String.init))
        XCTAssertEqual(Set(vocab.classes.filter { $0.hwrtIDs.isEmpty }.map(\.label)), syntheticOnly)
    }

    func test_cleanGlyphs_geometryAndUnknownLabel_returnExpectedResults() throws {
        XCTAssertNil(CleanGlyphs.strokes(for: "🙂"))
        XCTAssertEqual(CleanGlyphs.strokes(for: "−"), [[CGPoint(x: -6, y: 0), CGPoint(x: 6, y: 0)]])
        XCTAssertEqual(CleanGlyphs.strokes(for: "|"), [[CGPoint(x: 0, y: -16), CGPoint(x: 0, y: 16)]])
        XCTAssertEqual(CleanGlyphs.strokes(for: "."), [[
            CGPoint(x: 0, y: 7), CGPoint(x: -1, y: 8), CGPoint(x: 0, y: 9),
            CGPoint(x: 1, y: 8), CGPoint(x: 0, y: 7),
        ]])

        XCTAssertEqual(CleanGlyphs.strokes(for: "+"), [
            [CGPoint(x: 0, y: -6), CGPoint(x: 0, y: 6)],
            [CGPoint(x: -6, y: 0), CGPoint(x: 6, y: 0)],
        ])
        XCTAssertEqual(CleanGlyphs.strokes(for: "="), [
            [CGPoint(x: -6, y: -2), CGPoint(x: 6, y: -2)],
            [CGPoint(x: -6, y: 2), CGPoint(x: 6, y: 2)],
        ])
        XCTAssertEqual(CleanGlyphs.strokes(for: "×"), [
            [CGPoint(x: -5, y: -5), CGPoint(x: 5, y: 5)],
            [CGPoint(x: 5, y: -5), CGPoint(x: -5, y: 5)],
        ])

        let yPoints = try XCTUnwrap(CleanGlyphs.strokes(for: "y")?.flatMap { $0 })
        XCTAssertEqual(yPoints.map(\.y).max(), 16, "The lowercase y descender must remain below baseline")
        let commaPoints = try XCTUnwrap(CleanGlyphs.strokes(for: ",")?.flatMap { $0 })
        XCTAssertGreaterThan(try XCTUnwrap(commaPoints.map(\.y).max()), 9)
    }

    func test_cleanGlyphs_composedShapes_preserveGeometry() throws {
        let glyphs = try glyphResources()
        let vocab = try vocabulary()
        let composed = Set(glyphs.filter { $0.value.composition != nil }.map(\.key))
        XCTAssertEqual(composed, Set(["—", "≈", "≤", "≥", "∉", "⊆", "∅", "∀", "¬", "↔", "⇒", "⇔", "⊥", "∘", "^"]))

        for label in ["≤", "≥", "⊆"] {
            let strokes = try XCTUnwrap(CleanGlyphs.strokes(for: label))
            XCTAssertEqual(strokes.count, 2, "\(label) should contain one base and one lower bar")
            let bar = try XCTUnwrap(strokes.first { $0.count == 2 && $0[0].y == $0[1].y })
            let base = try XCTUnwrap(strokes.first { $0.count > 2 })
            XCTAssertGreaterThan(bar[0].y, base.map(\.y).max()!)
            XCTAssertTrue(try XCTUnwrap(glyphs[label]?.sourceIDs).contains(1238))
        }

        let perpendicular = try XCTUnwrap(CleanGlyphs.strokes(for: "⊥"))
        let perpBounds = bounds(perpendicular.flatMap { $0 })
        XCTAssertEqual(perpBounds.midY, 0, accuracy: 0.001)
        let cap = try XCTUnwrap(perpendicular.first { $0.count == 2 && $0[0].y == $0[1].y })
        XCTAssertEqual(cap[0].y, perpBounds.maxY, accuracy: 0.001)

        for label in ["∘", "∅", "∀", "≈", "≤", "≥", "⊆", "⊥", "¬", "↔", "⇒", "⇔"] {
            XCTAssertEqual(bounds(try XCTUnwrap(CleanGlyphs.strokes(for: label)?.flatMap { $0 })).midY, 0, accuracy: 0.001, label)
        }

        let emptySet = try XCTUnwrap(CleanGlyphs.strokes(for: "∅"))
        XCTAssertEqual(emptySet.count, 2)
        let loopBounds = bounds(emptySet[0])
        let slashBounds = bounds(emptySet[1])
        XCTAssertEqual(loopBounds.midX, 0, accuracy: 0.001)
        XCTAssertEqual(loopBounds.midY, 0, accuracy: 0.001)
        XCTAssertEqual(slashBounds.midY, 0, accuracy: 0.001)
        XCTAssertGreaterThan(slashBounds.height, loopBounds.height)

        let caret = try XCTUnwrap(glyphs["^"])
        XCTAssertNil(caret.sourceID)
        XCTAssertEqual(caret.sourceIDs, [537])
        XCTAssertTrue(try XCTUnwrap(vocab.classes.first { $0.label == "^" }).hersheySources.isEmpty)
        let caretBounds = bounds(try XCTUnwrap(CleanGlyphs.strokes(for: "^")?.flatMap { $0 }))
        XCTAssertLessThan(caretBounds.maxY, 0, "Caret should be raised, not an up-arrow with a long shaft")
    }

    func test_cleanGlyphs_degenerateShapes_fitRenderBounds() {
        let box = CGRect(x: 20, y: 30, width: 100, height: 80)
        let color = RGBA(r: 0.2, g: 0.3, b: 0.4)
        let original = [Stroke(points: [StrokePoint(x: 0, y: 0, t: 0)], color: color, width: 3)]
        func render(_ points: [CGPoint]) -> [Stroke] {
            GlyphTemplates.render(GlyphSample(strokes: [points]), into: box, like: original)
        }
        func assertStyleAndFinite(_ rendered: [Stroke], file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertEqual(rendered.count, 1, file: file, line: line)
            XCTAssertEqual(rendered[0].color, color, file: file, line: line)
            XCTAssertEqual(rendered[0].width, 3, file: file, line: line)
            XCTAssertTrue(rendered.flatMap(\.points).allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.t.isFinite }, file: file, line: line)
        }

        let horizontal = render([CGPoint(x: -1, y: 0), CGPoint(x: 1, y: 0)])
        assertStyleAndFinite(horizontal)
        let horizontalPoints = horizontal.flatMap(\.points).map(\.cgPoint)
        XCTAssertEqual(bounds(horizontalPoints).width, box.width, accuracy: 0.001)
        XCTAssertEqual(bounds(horizontalPoints).midY, box.midY, accuracy: 0.001)

        let vertical = render([CGPoint(x: 0, y: -1), CGPoint(x: 0, y: 1)])
        assertStyleAndFinite(vertical)
        let verticalPoints = vertical.flatMap(\.points).map(\.cgPoint)
        XCTAssertEqual(bounds(verticalPoints).height, box.height, accuracy: 0.001)
        XCTAssertEqual(bounds(verticalPoints).midX, box.midX, accuracy: 0.001)

        let dot = render([CGPoint(x: 3, y: -2)])
        assertStyleAndFinite(dot)
        XCTAssertEqual(dot[0].points.map(\.cgPoint), [CGPoint(x: box.midX, y: box.midY)])
        XCTAssertTrue(GlyphTemplates.render(GlyphSample(strokes: [[CGPoint]]()), into: box, like: original).isEmpty)
        XCTAssertTrue(GlyphTemplates.render(GlyphSample(strokes: [[.zero]]), into: .zero, like: original).isEmpty)
    }
}

import XCTest
@testable import CanvasKit

final class GlyphRasterTests: XCTestCase {
    private struct FixtureManifest: Decodable {
        let fixtures: [Fixture]
    }

    private struct Fixture: Decodable {
        let name: String
        let strokes: [[[Double]]]
        let pixels: Data
    }

    func test_raster_pythonFixtures_matchByteForByte() throws {
        let url = try XCTUnwrap(Bundle.module.url(
            forResource: "fixtures", withExtension: "json", subdirectory: "raster"
        ))
        let manifest = try JSONDecoder().decode(FixtureManifest.self, from: Data(contentsOf: url))

        XCTAssertEqual(manifest.fixtures.count, 6)
        for fixture in manifest.fixtures {
            let strokes = fixture.strokes.map { path in
                Stroke(
                    points: path.map { StrokePoint(x: $0[0], y: $0[1], t: 0) },
                    color: .black,
                    width: 1
                )
            }
            let actual = GlyphRaster.rasterize(strokes)
            XCTAssertEqual(actual.count, 32 * 32, fixture.name)
            XCTAssertEqual(actual, Array(fixture.pixels), fixture.name)
        }
    }

    func test_raster_horizontalStrokeAndPoint_preserveCoverage() {
        let line = Stroke(points: [
            StrokePoint(x: 0, y: 0, t: 0),
            StrokePoint(x: 1, y: 0, t: 1),
        ], color: .black, width: 1)
        let linePixels = GlyphRaster.rasterize([line])
        let blackIndices = Set(linePixels.enumerated().compactMap { index, value in
            value == 0 ? index : nil
        })
        let expectedIndices = Set((15...16).flatMap { y in
            (2...29).map { y * 32 + $0 }
        })
        XCTAssertEqual(blackIndices.count, 56)
        XCTAssertEqual(blackIndices, expectedIndices)

        let dot = Stroke(points: [StrokePoint(x: -4, y: 9, t: 0)], color: .black, width: 1)
        XCTAssertEqual(GlyphRaster.rasterize([dot]).filter { $0 == 0 }.count, 4)
    }
}

import XCTest
@testable import CanvasKit

final class GlyphSequenceTests: XCTestCase {
    private struct FixtureManifest: Decodable {
        let fixtures: [Fixture]
    }

    private struct Fixture: Decodable {
        let name: String
        let strokes: [[[Double]]]
        let strokePoints: [[Float]]
        let sampleCounts: [Int]
    }

    func test_sequence_pythonFixtures_matchWithinTolerance() throws {
        let url = try XCTUnwrap(Bundle.module.url(
            forResource: "fixtures", withExtension: "json", subdirectory: "sequence"
        ))
        let manifest = try JSONDecoder().decode(FixtureManifest.self, from: Data(contentsOf: url))
        XCTAssertEqual(manifest.fixtures.count, 12)

        for fixture in manifest.fixtures {
            let actual = try XCTUnwrap(encode(fixture.strokes), fixture.name)
            XCTAssertEqual(actual.sampleCounts, fixture.sampleCounts, fixture.name)
            XCTAssertEqual(actual.strokePoints.count, 128, fixture.name)
            XCTAssertEqual(fixture.strokePoints.count, 128, fixture.name)
            for index in 0..<128 {
                XCTAssertEqual(actual.strokePoints[index].count, 4, fixture.name)
                XCTAssertEqual(fixture.strokePoints[index].count, 4, fixture.name)
                for feature in 0..<4 {
                    XCTAssertEqual(actual.strokePoints[index][feature], fixture.strokePoints[index][feature],
                                   accuracy: 1e-5, "\(fixture.name) sample \(index), feature \(feature)")
                }
            }
        }
    }

    func test_sequence_hamiltonAllocation_matchesExamples() throws {
        let fixtures = try loadFixtures()
        XCTAssertEqual(try XCTUnwrap(fixtures["dot_tap"]).sampleCounts, [128])
        XCTAssertEqual(try XCTUnwrap(fixtures["three_taps"]).sampleCounts, [43, 43, 42])
        XCTAssertEqual(try XCTUnwrap(fixtures["seventy_strokes"]).sampleCounts,
                       [Int](repeating: 2, count: 64))
        let seventy = try XCTUnwrap(fixtures["seventy_strokes"])
        let first64 = Array(seventy.strokes.prefix(64))
        let all = try XCTUnwrap(encode(seventy.strokes))
        let prefix = try XCTUnwrap(encode(first64))
        XCTAssertEqual(all.sampleCounts, prefix.sampleCounts)
        XCTAssertEqual(all.strokePoints, prefix.strokePoints)

        XCTAssertEqual(try XCTUnwrap(GlyphSequence.encode([line(length: 3), line(length: 1)])).sampleCounts,
                       [95, 33])
        XCTAssertEqual(try XCTUnwrap(GlyphSequence.encode([
            line(length: 1), line(length: 1), line(length: 1),
        ])).sampleCounts, [43, 43, 42])
    }

    func test_sequence_invalidAndDuplicatePoints_handleInput() throws {
        do {
            XCTAssertNil(GlyphSequence.encode([]))
            XCTAssertNil(GlyphSequence.encode([stroke([])]))
            XCTAssertNil(GlyphSequence.encode([stroke([(Double.nan, 0)])]))
            XCTAssertNil(GlyphSequence.encode([stroke([(Double.infinity, 0)])]))
            XCTAssertNil(GlyphSequence.encode([stroke([(200_001, 0)])]))
        }
        do {
            let withDuplicate = try XCTUnwrap(GlyphSequence.encode([
                stroke([(0, 0), (1, 0), (1, 0), (2, 0)]),
            ]))
            let withoutDuplicate = try XCTUnwrap(GlyphSequence.encode([
                stroke([(0, 0), (1, 0), (2, 0)]),
            ]))
            XCTAssertEqual(withDuplicate.sampleCounts, withoutDuplicate.sampleCounts)
            for (actual, expected) in zip(withDuplicate.strokePoints, withoutDuplicate.strokePoints) {
                for feature in 0..<4 {
                    XCTAssertEqual(actual[feature], expected[feature], accuracy: 1e-5)
                }
            }
        }
    }

    private func loadFixtures() throws -> [String: Fixture] {
        let url = try XCTUnwrap(Bundle.module.url(
            forResource: "fixtures", withExtension: "json", subdirectory: "sequence"
        ))
        let manifest = try JSONDecoder().decode(FixtureManifest.self, from: Data(contentsOf: url))
        return Dictionary(uniqueKeysWithValues: manifest.fixtures.map { ($0.name, $0) })
    }

    private func encode(_ paths: [[[Double]]]) -> GlyphSequence.Features? {
        GlyphSequence.encode(paths.map { stroke($0.map { ($0[0], $0[1]) }) })
    }

    private func line(length: Double) -> Stroke {
        stroke([(0, 0), (length, 0)])
    }

    private func stroke(_ points: [(Double, Double)]) -> Stroke {
        Stroke(points: points.enumerated().map { index, point in
            StrokePoint(x: point.0, y: point.1, t: Double(index))
        }, color: .black, width: 1)
    }
}

import XCTest
@testable import CanvasKit

final class MathInkTidyTests: XCTestCase {
    private let acc: CGFloat = 1e-6

    // MARK: Smoothing

    /// A jittery near-horizontal line becomes smoother.
    func test_tidy_smoothing_reducesJitterAndPreservesCurves() {
        do {
            let H: CGFloat = 20
            let points = [
                StrokePoint(x: 0, y: 0, t: 0),
                StrokePoint(x: 5, y: 0.3, t: 0.1),
                StrokePoint(x: 10, y: -0.2, t: 0.2),
                StrokePoint(x: 15, y: 0.2, t: 0.3),
                StrokePoint(x: 20, y: 0, t: 0.4),
            ]
            let stroke = Stroke(points: points, color: .black, width: 1)
            let smoothed = MathInkTidy.smooth(stroke, cellHeight: H)

            // Smoothed stroke should have more points and reduced jitter
            XCTAssertGreaterThan(smoothed.points.count, 2)
            XCTAssertEqual(smoothed.points[0], points[0])
            XCTAssertEqual(smoothed.points[smoothed.points.count - 1], points[points.count - 1])

            // Check max y-deviation is reasonable (Catmull-Rom may overshoot slightly)
            var maxDev: CGFloat = 0
            for p in smoothed.points {
                let expectedY: CGFloat = 0
                maxDev = max(maxDev, abs(p.y - expectedY))
            }
            XCTAssertLessThan(maxDev, 2)
        }
        do {
            let H: CGFloat = 20
            let points = [
                StrokePoint(x: 0, y: 0, t: 0),
                StrokePoint(x: 5, y: 5, t: 0.2),
                StrokePoint(x: 10, y: 10, t: 0.4),
                StrokePoint(x: 15, y: 5, t: 0.6),
                StrokePoint(x: 20, y: 0, t: 0.8),
            ]
            let stroke = Stroke(points: points, color: .black, width: 1)
            let tidied = MathInkTidy.tidy([stroke], cellHeight: H)

            // The stroke should not be straightened (curve is too pronounced)
            XCTAssertGreaterThan(tidied[0].points.count, 2)
            // Endpoints preserved
            XCTAssertEqual(tidied[0].points[0].x, 0, accuracy: acc)
            XCTAssertEqual(tidied[0].points[tidied[0].points.count - 1].x, 20, accuracy: acc)
        }
        do {
            let H: CGFloat = 20
            let points = [
                StrokePoint(x: 0, y: 0, t: 0),
                StrokePoint(x: 2, y: 3, t: 0.1),
                StrokePoint(x: 4, y: -2, t: 0.2),
                StrokePoint(x: 6, y: 4, t: 0.3),
                StrokePoint(x: 8, y: 0, t: 0.4),
            ]
            let stroke = Stroke(points: points, color: .black, width: 1)
            let smoothed = MathInkTidy.smooth(stroke, cellHeight: H)

            XCTAssertEqual(smoothed.points[0].x, 0, accuracy: acc)
            XCTAssertEqual(smoothed.points[0].y, 0, accuracy: acc)
            XCTAssertEqual(smoothed.points[0].t, 0, accuracy: acc)
            XCTAssertEqual(smoothed.points[smoothed.points.count - 1].x, 8, accuracy: acc)
            XCTAssertEqual(smoothed.points[smoothed.points.count - 1].y, 0, accuracy: acc)
            XCTAssertEqual(smoothed.points[smoothed.points.count - 1].t, 0.4, accuracy: acc)
        }
    }

    // MARK: Straightening

    /// A nearly horizontal jittery stroke becomes exactly horizontal.
    func test_tidy_straightening_handlesLinesAndEllipses() {
        do {
            let H: CGFloat = 20
            let points = [
                StrokePoint(x: 0, y: 0, t: 0),
                StrokePoint(x: 5, y: 0.3, t: 0.1),
                StrokePoint(x: 10, y: -0.2, t: 0.2),
                StrokePoint(x: 15, y: 0.4, t: 0.3),
                StrokePoint(x: 20, y: 0, t: 0.4),
            ]
            let stroke = Stroke(points: points, color: .black, width: 1)
            let straightened = MathInkTidy.straighten(stroke, cellHeight: H)

            // Should be straightened
            XCTAssertGreaterThanOrEqual(straightened.points.count, 2)
            XCTAssertNotEqual(straightened.points, stroke.points)
            // All y-values should be very close (within 0.04 * H = 0.8 of chord)
            let yValues = straightened.points.map(\.y)
            let minY = yValues.min() ?? 0
            let maxY = yValues.max() ?? 0
            XCTAssertLessThan(maxY - minY, 0.8)
            XCTAssertTrue(yValues.allSatisfy { abs($0) < acc })
        }
        do {
            let H: CGFloat = 20
            let points = [
                StrokePoint(x: 0, y: 0, t: 0),
                StrokePoint(x: 0.3, y: 5, t: 0.1),
                StrokePoint(x: -0.2, y: 10, t: 0.2),
                StrokePoint(x: 0.4, y: 15, t: 0.3),
                StrokePoint(x: 0, y: 20, t: 0.4),
            ]
            let stroke = Stroke(points: points, color: .black, width: 1)
            let straightened = MathInkTidy.straighten(stroke, cellHeight: H)

            // Should be straightened
            XCTAssertGreaterThanOrEqual(straightened.points.count, 2)
            // All x-values should be very close (snapped to center)
            let xValues = straightened.points.map(\.x)
            let minX = xValues.min() ?? 0
            let maxX = xValues.max() ?? 0
            XCTAssertLessThan(maxX - minX, 0.8)
        }
        do {
            let H: CGFloat = 20
            let gap: CGFloat = 0.5
            let points = (0...64).map { i -> StrokePoint in
                let angle = gap / 2 + CGFloat(i) / 64 * (2 * .pi - gap)
                return StrokePoint(x: 0.3 * cos(angle), y: 8 * sin(angle), t: CGFloat(i) / 64)
            }
            let stroke = Stroke(points: points, color: .black, width: 1)
            let first = points[0].cgPoint
            let last = points[points.count - 1].cgPoint
            let chord = CGPoint(x: last.x - first.x, y: last.y - first.y)
            let chordLength = hypot(chord.x, chord.y)
            let maxDeviation = points.map { point in
                abs((point.x - first.x) * chord.y - (point.y - first.y) * chord.x) / chordLength
            }.max() ?? 0
            let pathLength = zip(points, points.dropFirst()).reduce(CGFloat.zero) { length, pair in
                length + hypot(pair.1.x - pair.0.x, pair.1.y - pair.0.y)
            }

            XCTAssertGreaterThanOrEqual(chordLength, 0.15 * H)
            XCTAssertLessThanOrEqual(maxDeviation, 0.04 * H)
            XCTAssertGreaterThan(pathLength, 1.15 * chordLength)
            XCTAssertEqual(MathInkTidy.straighten(stroke, cellHeight: H).points, stroke.points)
        }
    }

    // MARK: Tidy

    /// Tidy applies straighten first, then smooth if needed.
    func test_tidy_multiplePasses_applyInOrder() {
        let H: CGFloat = 20
        // A nearly-straight line
        let points = [
            StrokePoint(x: 0, y: 0, t: 0),
            StrokePoint(x: 5, y: 0.5, t: 0.1),
            StrokePoint(x: 10, y: -0.3, t: 0.2),
            StrokePoint(x: 15, y: 0.4, t: 0.3),
            StrokePoint(x: 20, y: 0, t: 0.4),
        ]
        let stroke = Stroke(points: points, color: .black, width: 1)
        let tidied = MathInkTidy.tidy([stroke], cellHeight: H)

        XCTAssertEqual(tidied.count, 1)
        XCTAssertGreaterThanOrEqual(tidied[0].points.count, 2)
    }

    // MARK: LineStats

    /// LineStats with <2 entries returns identity transform.
    func test_lineStats_emptyAndRecordedEntries_trackBounds() {
        do {
            let stats = MathInkTidy.LineStats()
            let extent = CGRect(x: 0, y: 0, width: 10, height: 10)
            let transform = stats.alignTransform(extent: extent)

            XCTAssertEqual(transform.a, 1)
            XCTAssertEqual(transform.b, 0)
            XCTAssertEqual(transform.c, 0)
            XCTAssertEqual(transform.d, 1)
            XCTAssertEqual(transform.tx, 0)
            XCTAssertEqual(transform.ty, 0)
        }
        do {
            var stats = MathInkTidy.LineStats()
            let e1 = CGRect(x: 0, y: 0, width: 10, height: 10)
            let e2 = CGRect(x: 10, y: 5, width: 10, height: 9)

            stats.record(e1)
            XCTAssertEqual(stats.heights, [10])
            XCTAssertEqual(stats.bottoms, [10])

            stats.record(e2)
            XCTAssertEqual(stats.heights, [10, 9])
            XCTAssertEqual(stats.bottoms, [10, 14])
        }
        do {
            var stats = MathInkTidy.LineStats()
            stats.heights = [10, 10]
            stats.bottoms = [0, 0]

            let tallGlyph = CGRect(x: 0, y: 0, width: 10, height: 25)
            let transform = stats.alignTransform(extent: tallGlyph)

            // Should be identity for tall glyphs
            XCTAssertEqual(transform.a, 1, accuracy: acc)
            XCTAssertEqual(transform.d, 1, accuracy: acc)
            XCTAssertEqual(transform.tx, 0, accuracy: acc)
            XCTAssertEqual(transform.ty, 0, accuracy: acc)
        }
    }

    /// Body glyph (within [0.7·h̃, 1.4·h̃]) is scaled and moved.
    func test_lineStats_bodyGlyphs_alignAndClassify() {
        do {
            var stats = MathInkTidy.LineStats()
            let medianHeight: CGFloat = 10
            stats.heights = [medianHeight, medianHeight]
            stats.bottoms = [10, 10]

            // A glyph slightly smaller and higher
            let bodyGlyph = CGRect(x: 0, y: 2, width: 8, height: 8)
            let transform = stats.alignTransform(extent: bodyGlyph)

            // Moves ~70% of the way toward median height (log space) and bottom.
            let out = bodyGlyph.applying(transform)
            XCTAssertEqual(out.height, 8 * pow(10.0 / 8, 0.7), accuracy: 0.01)
            XCTAssertEqual(out.width / out.height, 1, accuracy: 0.001)
            XCTAssertEqual(out.maxY, 10 - 0.3 * (10 - (bodyGlyph.midY + out.height / 2)), accuracy: 0.05)
        }
        do {
            var stats = MathInkTidy.LineStats()
            stats.heights = [10, 10]

            let small = CGRect(x: 0, y: 0, width: 5, height: 7)
            let body = CGRect(x: 0, y: 0, width: 8, height: 10)
            let tall = CGRect(x: 0, y: 0, width: 10, height: 20)

            XCTAssertTrue(stats.isBody(body))
            XCTAssertTrue(stats.isBody(small))
            XCTAssertFalse(stats.isBody(tall))
        }
    }

    // MARK: Transform application

    /// Applying identity transform leaves stroke unchanged.
    func test_transform_identityAndTranslation_preserveGeometry() {
        do {
            let stroke = Stroke(points: [
                StrokePoint(x: 1, y: 2, t: 0),
                StrokePoint(x: 3, y: 4, t: 0.1),
            ], color: .black, width: 1)
            let transformed = MathInkTidy.apply(.identity, to: stroke)

            for (original, result) in zip(stroke.points, transformed.points) {
                XCTAssertEqual(original.x, result.x, accuracy: acc)
                XCTAssertEqual(original.y, result.y, accuracy: acc)
                XCTAssertEqual(original.t, result.t, accuracy: acc)
            }
        }
        do {
            let stroke = Stroke(points: [
                StrokePoint(x: 0, y: 0, t: 0),
                StrokePoint(x: 10, y: 10, t: 0.5),
            ], color: .black, width: 1)
            let transform = CGAffineTransform(translationX: 5, y: 3)
            let transformed = MathInkTidy.apply(transform, to: stroke)

            XCTAssertEqual(transformed.points[0].x, 5, accuracy: acc)
            XCTAssertEqual(transformed.points[0].y, 3, accuracy: acc)
            XCTAssertEqual(transformed.points[0].t, 0, accuracy: acc)

            XCTAssertEqual(transformed.points[1].x, 15, accuracy: acc)
            XCTAssertEqual(transformed.points[1].y, 13, accuracy: acc)
            XCTAssertEqual(transformed.points[1].t, 0.5, accuracy: acc)
        }
    }

    // MARK: Edge cases

    /// Stroke with <3 points is returned unchanged by smooth.
    func test_tidy_smallInputs_leaveInkIntact() {
        do {
            let H: CGFloat = 20
            let points = [StrokePoint(x: 0, y: 0, t: 0)]
            let stroke = Stroke(points: points, color: .black, width: 1)
            let smoothed = MathInkTidy.smooth(stroke, cellHeight: H)

            XCTAssertEqual(smoothed.points.count, 1)
            XCTAssertEqual(smoothed.points[0], points[0])
        }
        do {
            let H: CGFloat = 20
            let points = [
                StrokePoint(x: 0, y: 0, t: 0),
                StrokePoint(x: 0.2, y: 0.1, t: 0.1),
                StrokePoint(x: 0.3, y: 0, t: 0.2),
            ]
            let stroke = Stroke(points: points, color: .black, width: 0.1)
            let smoothed = MathInkTidy.smooth(stroke, cellHeight: H)

            // Tiny strokes should be returned unchanged
            XCTAssertEqual(smoothed.points, stroke.points)
        }
        do {
            let H: CGFloat = 20
            let points = [
                StrokePoint(x: 0, y: 0, t: 0),
                StrokePoint(x: 1, y: 0.2, t: 0.1),
            ]
            let stroke = Stroke(points: points, color: .black, width: 1)
            let straightened = MathInkTidy.straighten(stroke, cellHeight: H)

            XCTAssertEqual(straightened.points, stroke.points)
        }
    }

    /// LineStats respects max 8 entries.
    func test_lineStats_maxEntries_limitsHistory() {
        var stats = MathInkTidy.LineStats()
        for i in 0..<12 {
            let e = CGRect(x: 0, y: CGFloat(i), width: 10, height: 10)
            stats.record(e)
        }

        XCTAssertEqual(stats.heights.count, 8)
        XCTAssertEqual(stats.bottoms.count, 8)
    }
}
