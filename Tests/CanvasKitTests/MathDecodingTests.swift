import AppKit
import CoreGraphics
import Foundation
import XCTest
@testable import CanvasKit

final class MathLineDecoderTests: XCTestCase {
    private struct Fixture: Decodable {
        struct Input: Decodable {
            let labelLikelihoods: [String: Double]
            let displayedLabel: String?
            let isVirtual: Bool
            let isPinned: Bool
        }

        struct Update: Decodable {
            let index: Int
            let label: String
            let marginal: Double
        }

        struct Alternative: Decodable {
            let label: String
            let marginal: Double
        }

        struct Expected: Decodable {
            let marginals: [[String: Double]]
            let substitution: Update?
            let revisions: [Update]
            let alternatives: [[Alternative]]
        }

        let name: String
        let symbols: [Input]
        let newestIndex: Int?
        let revisionIndices: [Int]?
        let lambda: Double?
        let tauSub: Double?
        let tauRev: Double?
        let tauFill: Double?
        let disabledLabels: [String]?
        let expected: Expected
    }

    func test_decoder_pythonFixtures_matchBundledModel() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "decoder-fixtures", withExtension: "json",
                                                  subdirectory: "decoder"))
        let fixtures = try JSONDecoder().decode([Fixture].self, from: Data(contentsOf: url))
        let model = try XCTUnwrap(MathLanguageModel.bundled)
        XCTAssertEqual(fixtures.count, 18)

        for fixture in fixtures {
            let symbols = fixture.symbols.map {
                MathLineDecoder.Symbol(labelLikelihoods: $0.labelLikelihoods,
                                       displayedLabel: $0.displayedLabel,
                                       isVirtual: $0.isVirtual, isPinned: $0.isPinned)
            }
            let decoder = MathLineDecoder(
                languageModel: model,
                lambda: fixture.lambda ?? 0.6,
                tauSub: fixture.tauSub ?? 0.8,
                tauRev: fixture.tauRev ?? 0.9,
                disabledLabels: Set(fixture.disabledLabels ?? []),
                tauFill: fixture.tauFill
            )
            let actual = decoder.decode(symbols, newestIndex: fixture.newestIndex,
                                        revisionIndices: fixture.revisionIndices)
            XCTAssertEqual(actual.marginals.count, fixture.expected.marginals.count, fixture.name)
            for index in actual.marginals.indices {
                let expected = fixture.expected.marginals[index]
                XCTAssertEqual(Set(actual.marginals[index].keys), Set(expected.keys), fixture.name)
                for (label, probability) in expected {
                    XCTAssertEqual(actual.marginals[index][label]!, probability, accuracy: 1e-9,
                                   "\(fixture.name), token \(index), label \(label)")
                }
            }
            assertEqual(actual.substitution, fixture.expected.substitution, fixture.name)
            XCTAssertEqual(actual.revisions.count, fixture.expected.revisions.count, fixture.name)
            for (actualUpdate, expectedUpdate) in zip(actual.revisions, fixture.expected.revisions) {
                XCTAssertEqual(actualUpdate.index, expectedUpdate.index, fixture.name)
                XCTAssertEqual(actualUpdate.label, expectedUpdate.label, fixture.name)
                XCTAssertEqual(actualUpdate.marginal, expectedUpdate.marginal, accuracy: 1e-9, fixture.name)
            }
            for index in symbols.indices {
                let alternatives = actual.alternatives(at: index)
                let expected = fixture.expected.alternatives[index]
                XCTAssertEqual(alternatives.count, expected.count, fixture.name)
                for (actualItem, expectedItem) in zip(alternatives, expected) {
                    XCTAssertEqual(actualItem.label, expectedItem.label, fixture.name)
                    XCTAssertEqual(actualItem.marginal, expectedItem.marginal, accuracy: 1e-9, fixture.name)
                }
            }
        }
    }

    func test_decoder_languageContext_resolvesAmbiguousGlyphs() throws {
        do {
            let model = try XCTUnwrap(MathLanguageModel.bundled)
            let decoder = MathLineDecoder(languageModel: model)

            let xThenPlus = decoder.decode([
                symbol(["2": 1], displayed: "2"),
                symbol(["x": 0.5, "·": 0.5], displayed: "·"),
                symbol(["+": 1], displayed: "+"),
            ])
            XCTAssertEqual(xThenPlus.revisions.map(\.label), ["x"])

            let ringThenCos = decoder.decode([
                symbol(["c": 1], displayed: "c"),
                symbol(["0": 0.45, "o": 0.45, "°": 0.1], displayed: "0"),
                symbol(["s": 1], displayed: "s"),
            ])
            XCTAssertEqual(ringThenCos.revisions.map(\.label), ["o"])
            let alternatives = ringThenCos.alternatives(at: 1)
            XCTAssertEqual(alternatives.first?.label, "o")
            XCTAssertFalse(alternatives.contains { $0.label == "0" })
        }
        do {
            let start = ["<s>", "<s>", "<s>"]
            let barModel = model(conditions: [
                (start, ["l": 0.999, "1": 0.0005, "|": 0.0005]),
            ])
            let bar = MathLineDecoder(languageModel: barModel).decode([
                symbol(["1": 1.0 / 3, "l": 1.0 / 3, "|": 1.0 / 3], displayed: "1"),
                symbol(["o": 1], displayed: "o"),
                symbol(["g": 1], displayed: "g"),
            ])
            XCTAssertTrue(bar.revisions.contains { $0.index == 0 && $0.label == "l" && $0.marginal >= 0.9 })

            let zeroModel = model(conditions: [
                (["<s>", "<s>", "4"], ["0": 0.999, "o": 0.0005, "°": 0.0005]),
                (["<s>", "4", "0"], ["0": 0.999, "o": 0.0005, "°": 0.0005]),
            ])
            let zeros = MathLineDecoder(languageModel: zeroModel).decode([
                symbol(["4": 1], displayed: "4"),
                symbol(["0": 0.45, "o": 0.45, "°": 0.1], displayed: "o"),
                symbol(["0": 0.45, "o": 0.45, "°": 0.1]),
            ])
            XCTAssertEqual(zeros.revisions.map(\.label), ["0"])
            XCTAssertEqual(zeros.substitution?.label, "0")
            XCTAssertGreaterThanOrEqual(zeros.substitution?.marginal ?? 0, 0.8)
        }
    }

    func test_decoder_revisionThresholds_limitChangesToRecentCommits() throws {
        let model = try XCTUnwrap(MathLanguageModel.bundled)
        let ratio = pow(19.0, 1.0 / 0.6)
        let pX = ratio / (1 + ratio)
        let exact95Model = self.model(conditions: [
            (["<s>", "<s>", "2"], ["x": pX, "·": 1 - pX]),
            (["<s>", "2", "x"], ["+": 0.5]),
            (["<s>", "2", "·"], ["+": 0.5]),
        ])
        let fires = MathLineDecoder(languageModel: exact95Model).decode([
            symbol(["2": 1], displayed: "2"),
            symbol(["x": 0.5, "·": 0.5], displayed: "·"),
            symbol(["+": 1], displayed: "+"),
        ])
        XCTAssertEqual(fires.revisions.first?.label, "x")
        XCTAssertEqual(fires.revisions.first?.marginal ?? 0, 0.95, accuracy: 1e-9)

        let blocked = MathLineDecoder(languageModel: model, lambda: 0).decode([
            symbol(["2": 1], displayed: "2"),
            symbol(["x": 0.8, "·": 0.2], displayed: "·"),
            symbol(["+": 1], displayed: "+"),
        ])
        XCTAssertEqual(blocked.marginals[1]["·"]!, 0.2, accuracy: 1e-12)
        XCTAssertFalse(blocked.revisions.contains { $0.index == 1 })

        let flattened = MathLineDecoder(languageModel: model, lambda: 0).decode([
            symbol(["x": 0.999, "·": 0.001], displayed: "·"),
            MathLineDecoder.Symbol(labelLikelihoods: ["/": 1], isVirtual: true),
            symbol(["0": 0.5, "o": 0.5], displayed: "o"),
            symbol(["x": 0.5, "·": 0.5], displayed: "·"),
            symbol(["+": 1], displayed: "+"),
        ], revisionIndices: [3, 2])
        XCTAssertEqual(flattened.marginals[0]["x"]!, 0.999, accuracy: 1e-12)
        XCTAssertFalse(flattened.revisions.contains { $0.index == 0 })
    }

    private func symbol(_ likelihoods: [String: Double], displayed: String? = nil) -> MathLineDecoder.Symbol {
        MathLineDecoder.Symbol(labelLikelihoods: likelihoods, displayedLabel: displayed)
    }

    private func model(conditions: [([String], [String: Double])]) -> MathLanguageModel {
        let labels = Array("0123456789abcdefghijklmnoprstuvwxyz+−·÷=≠<>≤≥±/!()[]|.,′√∫∑πθΔ∞→°").map(String.init)
        let vocabulary = ["<s>", "<unk>"] + labels
        let base = 1.0 / Double(vocabulary.count)
        var ngrams = Dictionary(uniqueKeysWithValues: vocabulary.map { (key([], $0), [log10(base), 0]) })
        for (context, probabilities) in conditions {
            for (label, probability) in probabilities {
                ngrams[key(context, label)] = [log10(probability), 0]
            }
        }
        return MathLanguageModel(vocab: vocabulary, ngrams: ngrams)
    }

    private func key(_ context: [String], _ word: String) -> String {
        context.joined(separator: "\u{001F}") + "\u{001E}" + word
    }

    private func assertEqual(_ actual: MathLineDecoder.Update?, _ expected: Fixture.Update?,
                             _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual?.index, expected?.index, name, file: file, line: line)
        XCTAssertEqual(actual?.label, expected?.label, name, file: file, line: line)
        if let actual, let expected {
            XCTAssertEqual(actual.marginal, expected.marginal, accuracy: 1e-9, name,
                           file: file, line: line)
        } else {
            XCTAssertEqual(actual == nil, expected == nil, name, file: file, line: line)
        }
    }
}

final class MathLanguageModelTests: XCTestCase {
    private struct Query: Decodable {
        let word: String
        let context: [String]
        let log10p: Double
    }

    private func key(_ context: [String], _ word: String) -> String {
        context.joined(separator: "\u{001F}") + "\u{001E}" + word
    }

    private func smallModel() -> MathLanguageModel {
        let vocab = ["<s>", "<unk>", "a", "b", "c"]
        let ngrams = [
            key([], "a"): [-1.0, -0.7],
            key([], "b"): [-2.0, 0.0],
            key([], "c"): [-3.0, 0.0],
            key([], "<unk>"): [-2.5, 0.0],
            key(["a"], "b"): [-0.2, 0.0],
            key(["b"], "a"): [-1.2, -0.4],
        ]
        return MathLanguageModel(vocab: vocab, ngrams: ngrams)
    }

    private func lineLogProb(_ labels: [String], model: MathLanguageModel) -> Double {
        var context = ["<s>", "<s>", "<s>"]
        var score = 0.0
        for label in labels {
            score += model.logProb(label, context: context)
            context.append(label)
            if context.count > 3 { context.removeFirst() }
        }
        return score
    }

    func test_languageModel_unknownNgrams_backOff() {
        do {
            let model = smallModel()
            XCTAssertEqual(model.logProb("b", context: ["a"]), -0.2, accuracy: 1e-12)
            XCTAssertEqual(model.logProb("c", context: ["a"]), -3.7, accuracy: 1e-12)
            XCTAssertEqual(model.logProb("c", context: ["b", "a"]), -4.1, accuracy: 1e-12)
        }
        do {
            let model = smallModel()
            XCTAssertEqual(model.logProb("not-a-label", context: ["a"]),
                           model.logProb("<unk>", context: ["a"]), accuracy: 1e-12)
            XCTAssertEqual(model.logProb("c", context: ["not-a-label", "a"]),
                           model.logProb("c", context: ["<unk>", "a"]), accuracy: 1e-12)
            XCTAssertEqual(model.logProb("c", context: ["b", "b", "a", "a"]),
                           model.logProb("c", context: ["b", "a", "a"]), accuracy: 1e-12)
        }
    }

    func test_languageModel_pythonFixtures_matchBundledModel() throws {
        let model = try XCTUnwrap(MathLanguageModel.bundled)
        let url = try XCTUnwrap(Bundle.module.url(forResource: "lm-queries", withExtension: "json",
                                                  subdirectory: "lm"))
        let queries = try JSONDecoder().decode([Query].self, from: Data(contentsOf: url))
        XCTAssertEqual(queries.count, 50)
        for query in queries {
            XCTAssertEqual(model.logProb(query.word, context: query.context), query.log10p,
                           accuracy: 1e-9, "\(query.context) → \(query.word)")
        }
        XCTAssertGreaterThan(lineLogProb(["2", "x", "+", "4"], model: model),
                             lineLogProb(["2", "·", "+", "4"], model: model))
    }
}

final class MathVocabularyTests: XCTestCase {
    func test_vocabulary_bundledLabels_matchGlyphResources() throws {
        do {
            let vocabulary = try XCTUnwrap(MathVocabulary.bundled)
            let expected = Set(Array("0123456789") + Array("abcdefghijklmnopqrstuvwxyz")
                               + Array("+−·÷=≠<>≤≥±/!") + Array("()[]{}|") + Array(".,′")
                               + Array("√∫∑πθΔ∞→°") + Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
                               + Array("?:;\"@#&%$*~")).map(String.init)

            XCTAssertEqual(vocabulary.version, 2)
            XCTAssertEqual(vocabulary.classes.count, 88)
            XCTAssertEqual(vocabulary.labels.count, 106)
            XCTAssertEqual(vocabulary.classes.map(\.id), vocabulary.classes.map(\.id).sorted())
            XCTAssertEqual(Set(vocabulary.labels.map(\.label)), Set(expected + ["<unk>"]))
            XCTAssertEqual(Set(vocabulary.labels.map(\.label)).count, vocabulary.labels.count)

            let classes = Dictionary(uniqueKeysWithValues: vocabulary.classes.map { ($0.id, $0.labels) })
            XCTAssertEqual(classes["ring"], ["0", "o", "°", "O"])
            XCTAssertEqual(classes["bar"], ["1", "|", "I"])
            XCTAssertEqual(classes["glyph_u006C"], ["l"])
            XCTAssertEqual(classes["glyph_u0071"], ["q"])
            XCTAssertEqual(classes["glyph_u007B"], ["{"])
            XCTAssertEqual(classes["glyph_u007D"], ["}"])
            XCTAssertEqual(classes["dot"], [".", "·"])
            XCTAssertEqual(classes["tick"], [",", "′"])
            XCTAssertEqual(classes["junk"], ["<unk>"])
            XCTAssertTrue(vocabulary.classes.filter { $0.id != "junk" }.allSatisfy { $0.labels.allSatisfy { $0.count == 1 } })

            let labelClasses = Dictionary(uniqueKeysWithValues: vocabulary.labels.map { ($0.label, $0.classID) })
            for label in expected where !["0", "o", "°", "O", "1", "l", "|", "I", ".", "·", ",", "′"].contains(label) {
                // Capitals that look like their lowercase share its class.
                let shared = "CJKPSUVWXYZ".contains(label)
                let scalar = try XCTUnwrap((shared ? label.lowercased() : label).unicodeScalars.first)
                XCTAssertEqual(labelClasses[label], String(format: "glyph_u%04X", scalar.value), label)
            }
            XCTAssertEqual(vocabulary.labels.first(where: { $0.label == "·" })?.kind, "raised")
            XCTAssertEqual(vocabulary.labels.first(where: { $0.label == "′" })?.kind, "raised")
            XCTAssertEqual(vocabulary.labels.first(where: { $0.label == "." })?.kind, "low")
            XCTAssertEqual(vocabulary.labels.first(where: { $0.label == "," })?.kind, "low")
        }
        do {
            let vocabulary = try XCTUnwrap(MathVocabulary.bundled)
            for label in vocabulary.labels {
                if label.label == "<unk>" {
                    XCTAssertEqual(label.kind, "junk")
                    XCTAssertEqual(label.hershey, "")
                    XCTAssertEqual(label.latex, [])
                    XCTAssertNil(CleanGlyphs.strokes(for: label.label))
                    continue
                }
                XCTAssertNotNil(CleanGlyphs.strokes(for: label.label), "No Hershey glyph for \(label.label)")
                XCTAssertEqual(label.hershey, label.label)
            }
        }
    }
}

final class SymbolResolverTests: XCTestCase {
    private struct ResolverFixture: Decodable {
        struct Context: Decodable {
            let medianHeight: CGFloat?
            let baseline: CGFloat?
            let cellHeight: CGFloat?
            let mode: String?
        }

        let name: String
        let classID: String
        let bounds: [CGFloat]
        let context: Context
        let expected: [String: Double]
    }

    private func context(_ mode: SymbolResolver.Mode = .math, previous: String? = nil,
                         median: CGFloat? = 20, baseline: CGFloat? = 100) -> SymbolResolver.Context {
        SymbolResolver.Context(medianHeight: median, baseline: baseline, mode: mode,
                               previousSymbol: previous)
    }

    private func bounds(height: CGFloat, width: CGFloat = 10, midY: CGFloat = 91) -> CGRect {
        CGRect(x: 0, y: midY - height / 2, width: width, height: height)
    }

    func test_resolver_relativeGeometry_selectsCaseAndCircles() {
        do {
            let groups = ["c", "k", "p", "s", "u", "v", "w", "y", "z"].map { "ambig_case_\($0)" }
            for group in groups {
                XCTAssertEqual(SymbolResolver.resolve(group: group, originalBounds: bounds(height: 12), context: context()),
                               String(group.last!))
                XCTAssertEqual(SymbolResolver.resolve(group: group, originalBounds: bounds(height: 18), context: context()),
                               String(group.last!).uppercased())
                XCTAssertNil(SymbolResolver.resolve(group: group, originalBounds: bounds(height: 15.6), context: context()))
            }
        }
        do {
            XCTAssertEqual(SymbolResolver.resolve(group: "ambig_circle", originalBounds: CGRect(x: 0, y: 95, width: 2, height: 2),
                                                  context: context()), ".")
            XCTAssertEqual(SymbolResolver.resolve(group: "ambig_circle", originalBounds: CGRect(x: 0, y: 87, width: 2, height: 2),
                                                  context: context()), "·")
            XCTAssertEqual(SymbolResolver.resolve(group: "ambig_circle", originalBounds: CGRect(x: 0, y: 80, width: 6, height: 6),
                                                  context: context()), "°")
            XCTAssertEqual(SymbolResolver.resolve(group: "ambig_circle", originalBounds: CGRect(x: 0, y: 82, width: 2, height: 2),
                                                  context: context()), "°")
            XCTAssertEqual(SymbolResolver.resolve(group: "ambig_circle", originalBounds: CGRect(x: 0, y: 87, width: 8, height: 8),
                                                  context: context()), "∘")
            XCTAssertEqual(SymbolResolver.resolve(group: "ambig_circle", originalBounds: CGRect(x: 0, y: 88, width: 12, height: 12),
                                                  context: context()), "o")
            XCTAssertEqual(SymbolResolver.resolve(group: "ambig_circle", originalBounds: CGRect(x: 0, y: 82, width: 18, height: 18),
                                                  context: context()), "0")
            XCTAssertEqual(SymbolResolver.resolve(group: "ambig_circle", originalBounds: CGRect(x: 0, y: 82, width: 18, height: 18),
                                                  context: context(previous: "x")), "0")
            XCTAssertEqual(SymbolResolver.resolve(group: "ambig_circle", originalBounds: CGRect(x: 0, y: 82, width: 18, height: 18),
                                                  context: context(.text)), "O")
            XCTAssertNil(SymbolResolver.resolve(group: "ambig_circle", originalBounds: bounds(height: 15.6), context: context()))
            XCTAssertNil(SymbolResolver.resolve(group: "ambig_circle", originalBounds: CGRect(x: 0, y: 95, width: 2, height: 2),
                                                context: context(baseline: nil)))
        }
        do {
            let fullSizeCircle = CGRect(x: 0, y: 82, width: 18, height: 18)
            XCTAssertNil(SymbolResolver.resolve(group: "ambig_circle", originalBounds: fullSizeCircle,
                                                context: context(), disabledLabels: ["0"]))
        }
    }

    func test_resolver_contextAndBaseline_selectsSymbols() {
        do {
            XCTAssertEqual(SymbolResolver.resolve(group: "ambig_one_bar", originalBounds: bounds(height: 12), context: context()), "l")
            XCTAssertEqual(SymbolResolver.resolve(group: "ambig_one_bar", originalBounds: bounds(height: 18), context: context()), "1")
            XCTAssertEqual(SymbolResolver.resolve(group: "ambig_one_bar", originalBounds: bounds(height: 18), context: context(previous: "2")), "1")
            XCTAssertEqual(SymbolResolver.resolve(group: "ambig_one_bar", originalBounds: CGRect(x: 0, y: 91, width: 2, height: 18),
                                                  context: context()), "|")
            XCTAssertEqual(SymbolResolver.resolve(group: "ambig_one_bar", originalBounds: bounds(height: 18), context: context(.text)), "I")
            XCTAssertNil(SymbolResolver.resolve(group: "ambig_one_bar", originalBounds: bounds(height: 15.6), context: context()))

            XCTAssertEqual(SymbolResolver.resolve(group: "ambig_x_times", originalBounds: bounds(height: 12), context: context()), "x")
            XCTAssertEqual(SymbolResolver.resolve(group: "ambig_x_times", originalBounds: bounds(height: 18), context: context()), "x")
            XCTAssertNil(SymbolResolver.resolve(group: "ambig_x_times", originalBounds: bounds(height: 18), context: context(previous: "2")))
            XCTAssertEqual(SymbolResolver.resolve(group: "ambig_x_times", originalBounds: CGRect(x: 0, y: 87, width: 8, height: 8),
                                                  context: context(previous: "2")), "×")
            XCTAssertEqual(SymbolResolver.resolve(group: "ambig_x_times", originalBounds: bounds(height: 18), context: context(.text)), "X")
            XCTAssertNil(SymbolResolver.resolve(group: "ambig_x_times", originalBounds: bounds(height: 15.6), context: context()))
        }
        do {
            XCTAssertEqual(SymbolResolver.resolve(group: "ambig_dash", originalBounds: CGRect(x: 0, y: 99, width: 12, height: 2),
                                                  context: context()), "_")
            XCTAssertEqual(SymbolResolver.resolve(group: "ambig_dash", originalBounds: CGRect(x: 0, y: 89, width: 12, height: 2),
                                                  context: context()), "−")
            XCTAssertEqual(SymbolResolver.resolve(group: "ambig_dash", originalBounds: CGRect(x: 0, y: 89, width: 12, height: 2),
                                                  context: context(.text)), "-")
            XCTAssertEqual(SymbolResolver.resolve(group: "ambig_dash", originalBounds: CGRect(x: 0, y: 89, width: 32, height: 2),
                                                  context: context(.text)), "—")
            XCTAssertNil(SymbolResolver.resolve(group: "ambig_dash", originalBounds: CGRect(x: 0, y: 89, width: 12, height: 2),
                                                context: context(baseline: nil)))
        }
        do {
            XCTAssertEqual(SymbolResolver.resolve(group: "ambig_comma_quote", originalBounds: CGRect(x: 0, y: 78, width: 3, height: 4),
                                                  context: context()), "'")
            XCTAssertEqual(SymbolResolver.resolve(group: "ambig_comma_quote", originalBounds: CGRect(x: 0, y: 100, width: 4, height: 6),
                                                  context: context()), ",")
            XCTAssertNil(SymbolResolver.resolve(group: "ambig_comma_quote", originalBounds: CGRect(x: 0, y: 95, width: 3, height: 4),
                                                context: context()))
        }
    }

    func test_resolver_modesAndInvalidInput_handleVocabulary() {
        do {
            XCTAssertEqual(SymbolResolver.resolve(group: "ambig_epsilon_in", originalBounds: bounds(height: 14), context: context(previous: "x")), "ε")
            XCTAssertEqual(SymbolResolver.resolve(group: "ambig_epsilon_in", originalBounds: bounds(height: 18), context: context(previous: "+")), "∈")
            XCTAssertEqual(SymbolResolver.resolve(group: "ambig_epsilon_in", originalBounds: bounds(height: 14), context: context(.text, previous: "x")), "ε")
            XCTAssertNil(SymbolResolver.resolve(group: "ambig_epsilon_in", originalBounds: bounds(height: 15.6), context: context()))
            XCTAssertEqual(SymbolResolver.resolve(group: "ambig_sigma_sum", originalBounds: bounds(height: 18), context: context()), "Σ")
            XCTAssertEqual(SymbolResolver.resolve(group: "ambig_sigma_sum", originalBounds: bounds(height: 28, midY: 90), context: context()), "∑")
            XCTAssertEqual(SymbolResolver.resolve(group: "ambig_sigma_sum", originalBounds: bounds(height: 18), context: context(.text)), "Σ")
            XCTAssertEqual(SymbolResolver.resolve(group: "ambig_pi_product", originalBounds: bounds(height: 18), context: context()), "Π")
            XCTAssertEqual(SymbolResolver.resolve(group: "ambig_pi_product", originalBounds: bounds(height: 28, midY: 90), context: context()), "∏")
            XCTAssertEqual(SymbolResolver.resolve(group: "ambig_pi_product", originalBounds: bounds(height: 18), context: context(.text)), "Π")
        }
        do {
            XCTAssertEqual(SymbolResolver.kind(for: "2"), "digit")
            XCTAssertEqual(SymbolResolver.kind(for: "·"), "operator")
            XCTAssertEqual(SymbolResolver.kind(for: "'"), "raised")
            XCTAssertEqual(SymbolResolver.kind(forGroup: "glyph_u0032"), "digit")
            XCTAssertEqual(SymbolResolver.kind(forGroup: "glyph_u002B"), "operator")
            XCTAssertNil(SymbolResolver.kind(forGroup: "ambig_case_c"))
            XCTAssertNil(SymbolResolver.kind(forGroup: "ambig_circle"))
            XCTAssertNil(SymbolResolver.kind(forGroup: "unknown"))
            XCTAssertEqual(SymbolResolver.resolve(group: "glyph_u0032", originalBounds: bounds(height: 12), context: context()), "2")
            XCTAssertNil(SymbolResolver.resolve(group: "glyph_u0032", originalBounds: bounds(height: 12), context: context(), disabledLabels: ["2"]))
            XCTAssertNil(SymbolResolver.resolve(group: "unknown", originalBounds: bounds(height: 12), context: context()))
            XCTAssertNil(SymbolResolver.resolve(group: "ambig_case_c", originalBounds: bounds(height: 12),
                                                context: context(median: nil)))
        }
    }

    func test_resolver_sharedFixtures_matchMemberWeights() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "resolver-fixtures", withExtension: "json",
                                                  subdirectory: "resolver"))
        let fixtures = try JSONDecoder().decode([ResolverFixture].self, from: Data(contentsOf: url))
        XCTAssertEqual(fixtures.count, 24)

        for fixture in fixtures {
            XCTAssertEqual(fixture.bounds.count, 4, fixture.name)
            let bounds = CGRect(x: fixture.bounds[0], y: fixture.bounds[1],
                                width: fixture.bounds[2], height: fixture.bounds[3])
            let context = SymbolResolver.Context(medianHeight: fixture.context.medianHeight,
                                                baseline: fixture.context.baseline,
                                                mode: fixture.context.mode == "text" ? .text : .math)
            if fixture.name.hasSuffix("cell_height_fallback") {
                XCTAssertNil(fixture.context.medianHeight, fixture.name)
                XCTAssertNotNil(fixture.context.cellHeight, fixture.name)
            }
            let actual = SymbolResolver.memberWeights(class: fixture.classID, bounds: bounds, context: context)
            XCTAssertEqual(Set(actual.keys), Set(fixture.expected.keys), fixture.name)
            for (label, expected) in fixture.expected {
                XCTAssertEqual(actual[label]!, expected, accuracy: 1e-9, "\(fixture.name): \(label)")
            }
            XCTAssertEqual(actual.values.reduce(0, +), 1, accuracy: 1e-9, fixture.name)
        }
    }

    func test_resolver_sharedCaseClass_splitsByLineHeight() {
        let c = "glyph_u0063"
        let tall = CGRect(x: 0, y: 80, width: 14, height: 20), short = CGRect(x: 0, y: 88, width: 10, height: 12)
        XCTAssertGreaterThan(SymbolResolver.memberWeights(class: c, bounds: tall, context: context(.text))["C"]!, 0.95)
        XCTAssertGreaterThan(SymbolResolver.memberWeights(class: c, bounds: short, context: context(.text))["c"]!, 0.95)
        // Math: a tall c is only a tie, and without line context it stays lowercase.
        let mathTall = SymbolResolver.memberWeights(class: c, bounds: tall, context: context())
        XCTAssertGreaterThanOrEqual(mathTall["c"]!, mathTall["C"]!)
        XCTAssertEqual(SymbolResolver.memberWeights(class: c, bounds: tall, context: context(median: nil)), ["c": 1])
        XCTAssertEqual(SymbolResolver.memberWeights(class: "glyph_u0041", bounds: short, context: context()), ["A": 1])
    }

    func test_resolver_mathMode_prefersDigits() {
        // No line context (first symbol on a line): the digit dominates.
        let ring = SymbolResolver.memberWeights(class: "ring", bounds: CGRect(x: 0, y: 0, width: 12, height: 14),
                                                context: SymbolResolver.Context(mode: .math))
        XCTAssertGreaterThan(ring["0"]!, 0.8)
        XCTAssertGreaterThan(ring["0"]!, 5 * ring["o"]!)
        let bar = SymbolResolver.memberWeights(class: "bar", bounds: CGRect(x: 0, y: 0, width: 3, height: 14),
                                               context: SymbolResolver.Context(mode: .math))
        XCTAssertGreaterThanOrEqual(bar["1"]!, 0.9)
        XCTAssertEqual(bar.values.reduce(0, +), 1, accuracy: 1e-9)
        // With line context a ring is a digit unless it is small and raised.
        let line = context()
        let plain = SymbolResolver.memberWeights(class: "ring", bounds: CGRect(x: 0, y: 90, width: 12, height: 14), context: line)
        XCTAssertGreaterThan(plain["0"]!, 0.89)
        let degree = SymbolResolver.memberWeights(class: "ring", bounds: CGRect(x: 0, y: 84, width: 5, height: 5), context: line)
        XCTAssertGreaterThan(degree["°"]!, 0.9)
        // Text mode keeps the neutral split.
        let text = SymbolResolver.memberWeights(class: "bar", bounds: .zero, context: context(.text))
        XCTAssertEqual(text["1"]!, 0.5, accuracy: 1e-6)
        XCTAssertEqual(text["|"]!, 0.5, accuracy: 1e-6)
        XCTAssertLessThan(text["I"]!, 1e-6)
        XCTAssertNil(bar["l"])
        XCTAssertEqual(bar, ["1": 0.95, "|": 0.05])
    }

    func test_resolver_singletonClasses_preserveWeights() {
        for (classID, label) in [("glyph_u0071", "q"), ("glyph_u006C", "l")] {
            XCTAssertEqual(SymbolResolver.memberWeights(class: classID, bounds: .zero,
                                                        context: context()), [label: 1])
        }
    }
}

#if DEBUG

private actor ControlledFunctionRecognizer: HandwritingRecognizer {
    nonisolated static let version = 1
    private let result: String?
    private let controlled: Bool
    private(set) var calls: [[UUID]] = []
    private var resultContinuation: CheckedContinuation<String?, Never>?

    init(result: String?, controlled: Bool = false) {
        self.result = result
        self.controlled = controlled
    }

    func text(for strokes: [Stroke]) async -> String? {
        calls.append(strokes.map(\.id))
        guard controlled else { return result }
        return await withCheckedContinuation { resultContinuation = $0 }
    }

    func search(_ query: String, in strokes: [Stroke]) async -> [HandwritingMatch] { [] }
    func words(in strokes: [Stroke]) async -> [(word: String, match: HandwritingMatch)] { [] }

    func callCount() -> Int { calls.count }
    func complete(with text: String?) { resultContinuation?.resume(returning: text); resultContinuation = nil }
}

@MainActor
final class MathFunctionNameTests: XCTestCase {
    private struct Fixture {
        let view: CanvasView
        let model: CanvasModel
    }

    private func fixture(recognizer: ControlledFunctionRecognizer, lambda: Double = 0) throws -> Fixture {
        let settings = CanvasSettings()
        settings.handwritingToText = false
        settings.inputMode = .write
        let model = CanvasModel()
        model.undoManager.groupsByEvent = false
        let view = CanvasView(model: model, settings: settings)
        view.useScribeMathForTesting()
        view.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        view.writingCell = LetterCell(margin: 100, top: 100, height: 32)
        view.writingRightLimit = 700
        view.mathTidyEnabledForTesting = true
        view.mathFunctionRecognizer = recognizer
        view.mathLineDecoderForTesting = MathLineDecoder(
            languageModel: try XCTUnwrap(MathLanguageModel.bundled), lambda: lambda, tauSub: 0.8, tauRev: 0.9)
        return Fixture(view: view, model: model)
    }

    private func classifier(_ label: String) throws -> MathGlyphClassifier {
        let vocabulary = try XCTUnwrap(MathVocabulary.bundled)
        let glyphClass = label == "l" ? MathVocabulary.GlyphClass(id: "glyph_u006C", labels: ["l"])
            : try XCTUnwrap(vocabulary.classes.first { $0.labels.contains(label) })
        return MathGlyphClassifier(testClasses: [glyphClass], temperature: 1,
                                   decoderConfiguration: .init(lambda: 0, tauSub: 0.8, tauRev: 0.9,
                                                               disabledLabels: [])) { _, _, _ in [40] }
    }

    private func batchClassifier(labels: [String], strokes: [Stroke]) throws -> MathGlyphClassifier {
        let vocabulary = try XCTUnwrap(MathVocabulary.bundled)
        let classes = try labels.map { label in
            try XCTUnwrap(vocabulary.classes.first { $0.labels.contains(label) })
        }
        let rasters = strokes.map { GlyphRaster.rasterize([$0]) }
        return MathGlyphClassifier(testClasses: classes, temperature: 1,
                                   decoderConfiguration: .init(lambda: 0, tauSub: 0.8, tauRev: 0.9,
                                                               disabledLabels: [])) { pixels, _, _ in
            guard let index = rasters.firstIndex(of: pixels) else { return Array(repeating: 0, count: classes.count) }
            return classes.indices.map { $0 == index ? 40 : -40 }
        }
    }

    private func ambiguousOneClassifier() throws -> MathGlyphClassifier {
        let vocabulary = try XCTUnwrap(MathVocabulary.bundled)
        let classes = [try XCTUnwrap(vocabulary.classes.first { $0.labels.contains("1") })]
        return MathGlyphClassifier(testClasses: classes, temperature: 1,
                                   decoderConfiguration: .init(lambda: 0, tauSub: 0.8, tauRev: 0.9,
                                                               disabledLabels: [])) { _, _, _ in [40] }
    }

    private func stroke(_ x: CGFloat, _ y: CGFloat = 106, _ dx: CGFloat = 8, _ dy: CGFloat = 10) -> Stroke {
        Stroke(points: [StrokePoint(x: x, y: y, t: 0), StrokePoint(x: x + dx, y: y + dy, t: 0.1)],
               color: RGBA(r: 0.2, g: 0.4, b: 0.8, a: 1), width: 2)
    }

    private func letterStroke(_ label: Character, x: CGFloat) -> Stroke {
        let path: [(CGFloat, CGFloat)]
        switch label {
        case "l": path = [(0, 0), (1, 13)]
        case "o": path = [(1, 1), (5, 0), (8, 3), (7, 8), (3, 10), (0, 7), (1, 1)]
        case "g": path = [(1, 1), (5, 0), (8, 3), (7, 8), (3, 10), (0, 7), (1, 1), (7, 8), (6, 14)]
        case "s": path = [(8, 0), (2, 1), (0, 4), (7, 6), (8, 9), (1, 10)]
        case "i": path = [(2, 1), (3, 12)]
        case "n": path = [(0, 0), (0, 10), (2, 4), (5, 2), (7, 4), (7, 10)]
        case "m": path = [(0, 0), (0, 10), (2, 3), (4, 2), (5, 4), (5, 10), (7, 3), (9, 2), (10, 4), (10, 10)]
        default: path = [(0, 0), (8, 10)]
        }
        return Stroke(points: path.enumerated().map {
            StrokePoint(x: x + $0.element.0, y: 110 + $0.element.1, t: Double($0.offset) * 0.01)
        }, color: RGBA(r: 0.2, g: 0.4, b: 0.8, a: 1), width: 2)
    }

    @discardableResult
    private func commit(_ label: String, at x: CGFloat, in fixture: Fixture) throws -> CanvasView.WrittenLetter {
        fixture.view.mathGlyphClassifier = try classifier(label)
        let ink = stroke(x, 106, label == "i" || label == "l" ? 2 : 8, 10)
        let point = ink.points[0]
        fixture.view.writingStrokeBegan(at: CGPoint(x: point.x, y: point.y))
        fixture.view.writingStrokeFinished(ink)
        fixture.view.commitPendingLetter(follow: false)
        return try XCTUnwrap(fixture.view.writtenLetters.last)
    }

    private func waitForRecognition(_ recognizer: ControlledFunctionRecognizer, in view: CanvasView? = nil) async -> Bool {
        for _ in 0..<400 {
            if await recognizer.callCount() > 0 || view?.writtenLetters.contains(where: \.isFunction) == true {
                try? await Task.sleep(nanoseconds: 25_000_000)
                return true
            }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return false
    }

    func test_functionNames_recognizedSequences_becomeTokens() async throws {
        do {
            for name in ["log", "sin", "lim"] {
                let recognizer = ControlledFunctionRecognizer(result: name)
                let fixture = try fixture(recognizer: recognizer)
                for (index, letter) in name.enumerated() {
                    _ = try commit(String(letter), at: 110 + CGFloat(index) * 11, in: fixture)
                }
                let recognized = await waitForRecognition(recognizer, in: fixture.view)
                XCTAssertTrue(recognized, name)
                let callCount = await recognizer.callCount()
                XCTAssertEqual(callCount, name == "lim" ? 0 : 1, name)
                XCTAssertEqual(fixture.view.writtenLetters.count, 1, name)
                XCTAssertEqual(fixture.view.writtenLetters.first?.displayed, name, name)
                XCTAssertTrue(fixture.view.writtenLetters.first?.isFunction == true, name)
                XCTAssertTrue(fixture.model.strokes.isEmpty, name)
            }
        }
        do {
            let recognizer = ControlledFunctionRecognizer(result: "log")
            let fixture = try fixture(recognizer: recognizer)
            fixture.view.mathGlyphClassifier = try classifier("l")
            let strokes = [stroke(110, 108, 0, 12), stroke(110, 110, 30, 0), stroke(140, 110, 2, 10)]
            let first = strokes[0].points[0]
            fixture.view.writingStrokeBegan(at: CGPoint(x: first.x, y: first.y))
            strokes.forEach { fixture.view.writingStrokeFinished($0) }
            fixture.view.commitPendingLetter(follow: false)
            let recognized = await waitForRecognition(recognizer)
            XCTAssertTrue(recognized)
            let callCount = await recognizer.callCount()
            XCTAssertEqual(callCount, 1)
            XCTAssertEqual(fixture.view.writtenLetters.count, 1)
            XCTAssertEqual(fixture.view.writtenLetters.first?.displayed, "log")
            XCTAssertTrue(fixture.view.writtenLetters.first?.isFunction == true)
            XCTAssertEqual(fixture.view.writtenLetters.first?.originalStrokes.count, 3)
        }
        do {
            for name in ["log", "sin", "lim"] {
                let recognizer = ControlledFunctionRecognizer(result: name)
                let fixture = try fixture(recognizer: recognizer)
                let strokes = Array(name).enumerated().map { letterStroke($0.element, x: 110 + CGFloat($0.offset) * 10) }
                fixture.view.mathGlyphClassifier = try batchClassifier(labels: Array(name).map(String.init), strokes: strokes)
                let first = strokes[0].points[0]
                fixture.view.writingStrokeBegan(at: CGPoint(x: first.x, y: first.y))
                strokes.forEach { fixture.view.writingStrokeFinished($0) }
                fixture.view.commitPendingLetter(follow: false)
                let recognized = await waitForRecognition(recognizer, in: fixture.view)
                XCTAssertTrue(recognized, name)
                XCTAssertEqual(fixture.view.writtenLetters.count, 1, name)
                XCTAssertEqual(fixture.view.writtenLetters.first?.displayed, name, name)
                XCTAssertTrue(fixture.view.writtenLetters.first?.isFunction == true, name)
            }
        }
    }

    func test_functionNames_nonmatchingInk_keepsInput() async throws {
        do {
            let recognizer = ControlledFunctionRecognizer(result: "cat")
            let fixture = try fixture(recognizer: recognizer)
            var originals: [CanvasView.WrittenLetter] = []
            for (index, label) in ["1", "o", "g"].enumerated() {
                fixture.view.mathGlyphClassifier = label == "1" ? try ambiguousOneClassifier() : try classifier(label)
                let ink = stroke(110 + CGFloat(index) * 11)
                let point = ink.points[0]
                fixture.view.writingStrokeBegan(at: CGPoint(x: point.x, y: point.y))
                fixture.view.writingStrokeFinished(ink)
                fixture.view.commitPendingLetter(follow: false)
                originals.append(try XCTUnwrap(fixture.view.writtenLetters.last))
            }
            let recognized = await waitForRecognition(recognizer)
            XCTAssertTrue(recognized)
            let callCount = await recognizer.callCount()
            XCTAssertEqual(callCount, 1)
            XCTAssertEqual(fixture.view.writtenLetters.map(\.id), originals.map(\.id))
            XCTAssertEqual(fixture.view.writtenLetters.map(\.displayed), originals.map(\.displayed))
            XCTAssertFalse(fixture.view.writtenLetters.contains(where: \.isFunction))
        }
        do {
            let matchingRecognizer = ControlledFunctionRecognizer(result: "sinn")
            let matchingFixture = try fixture(recognizer: matchingRecognizer)
            for (index, letter) in "sin".enumerated() {
                _ = try commit(String(letter), at: 110 + CGFloat(index) * 11, in: matchingFixture)
            }
            let didMatch = await waitForRecognition(matchingRecognizer)
            XCTAssertTrue(didMatch)
            let token = try XCTUnwrap(matchingFixture.view.writtenLetters.first)
            XCTAssertTrue(token.isFunction)
            XCTAssertEqual(token.displayed, "sin")
            XCTAssertEqual(token.likelihoods, ["sin": 1])
            let languageModel = try XCTUnwrap(MathLanguageModel.bundled)
            let decoder = MathLineDecoder(languageModel: languageModel)
            let next = MathLineDecoder.Symbol(labelLikelihoods: ["π": 0.5, "x": 0.5])
            let function = MathLineDecoder.Symbol(labelLikelihoods: ["sin": 1], displayedLabel: "sin", isPinned: true)
            let unary = MathLineDecoder.Symbol(labelLikelihoods: ["√": 1], displayedLabel: "√", isPinned: true)
            XCTAssertEqual(decoder.decode([function, next]).marginals[1], decoder.decode([unary, next]).marginals[1])

            let unsupportedRecognizer = ControlledFunctionRecognizer(result: "sit")
            let unsupportedFixture = try fixture(recognizer: unsupportedRecognizer)
            var originals: [CanvasView.WrittenLetter] = []
            for (index, letter) in "siz".enumerated() {
                originals.append(try commit(String(letter), at: 110 + CGFloat(index) * 11, in: unsupportedFixture))
            }
            let didCall = await waitForRecognition(unsupportedRecognizer)
            XCTAssertTrue(didCall)
            XCTAssertEqual(unsupportedFixture.view.writtenLetters.map(\.id), originals.map(\.id))
            XCTAssertFalse(unsupportedFixture.view.writtenLetters.contains(where: \.isFunction))
        }
        do {
            for labels in [["x", "1"], ["2", "x"]] {
                let recognizer = ControlledFunctionRecognizer(result: "sin")
                let fixture = try fixture(recognizer: recognizer)
                for (index, label) in labels.enumerated() {
                    _ = try commit(label, at: 110 + CGFloat(index) * 11, in: fixture)
                }
                try await Task.sleep(nanoseconds: 300_000_000)
                let callCount = await recognizer.callCount()
                XCTAssertEqual(callCount, 0, labels.joined())
            }
        }
    }

    func test_functionNames_delayedRecognition_preservesDeletion() async throws {
        let recognizer = ControlledFunctionRecognizer(result: nil, controlled: true)
        let fixture = try fixture(recognizer: recognizer)
        var originals: [CanvasView.WrittenLetter] = []
        for (index, label) in "log".enumerated() {
            originals.append(try commit(String(label), at: 110 + CGFloat(index) * 11, in: fixture))
        }
        _ = try commit("+", at: 160, in: fixture)
        let recognized = await waitForRecognition(recognizer)
        XCTAssertTrue(recognized)
        fixture.view.invalidateMathRecognitionHistory()
        await recognizer.complete(with: "log")
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertTrue(originals.allSatisfy { old in fixture.view.writtenLetters.contains { $0.id == old.id } })
        XCTAssertFalse(fixture.view.writtenLetters.contains(where: \.isFunction))
        XCTAssertTrue(fixture.model.strokes.isEmpty)
    }
    // MARK: function words via the decoder LM and bar-class letters

    /// Commit `labels` with the ambiguous bar class for "1" and singleton classes otherwise;
    /// the decoder runs with the production lambda, and no Apple recognizer result is available.
    private func writeWithLM(_ labels: [String]) throws -> [String?] {
        let fixture = try fixture(recognizer: ControlledFunctionRecognizer(result: nil), lambda: 0.6)
        for (index, label) in labels.enumerated() {
            fixture.view.mathGlyphClassifier = label == "1" ? try ambiguousOneClassifier() : try classifier(label)
            let ink = stroke(110 + CGFloat(index) * 12, 106, label == "1" ? 2 : 8, label == "1" ? 13 : 10)
            let point = ink.points[0]
            fixture.view.writingStrokeBegan(at: CGPoint(x: point.x, y: point.y))
            fixture.view.writingStrokeFinished(ink)
            fixture.view.commitPendingLetter(follow: false)
        }
        return fixture.view.writtenLetters.map(\.displayed)
    }

    func test_functionNames_barsAndDigits_resolveInContext() async throws {
        do {
            XCTAssertEqual(try writeWithLM(["1", "i", "m"]).map { $0 ?? "ink" }, ["1", "i", "m"])
            XCTAssertEqual(try writeWithLM(["l", "i", "m"]).map { $0 ?? "ink" }, ["l", "i", "m"])
        }
        do {
            XCTAssertEqual(try writeWithLM(["1", "2"]).map { $0 ?? "ink" }, ["1", "2"])
            XCTAssertEqual(try writeWithLM(["1", "+", "2"]).map { $0 ?? "ink" }, ["1", "+", "2"])
            XCTAssertEqual(try writeWithLM(["x", "1"]).map { $0 ?? "ink" }, ["x", "1"])
        }
        do {
            let recognizer = ControlledFunctionRecognizer(result: "lim")
            let fixture = try fixture(recognizer: recognizer)
            func write(_ label: String, _ ink: Stroke) throws {
                fixture.view.mathGlyphClassifier = label == "1" ? try ambiguousOneClassifier() : try classifier(label)
                if label != "." {
                    let point = ink.points[0]
                    fixture.view.writingStrokeBegan(at: CGPoint(x: point.x, y: point.y))
                }
                fixture.view.writingStrokeFinished(ink)
                fixture.view.commitPendingLetter(follow: false)
            }
            try write("1", stroke(110, 106, 2, 13))        // the l, read as a digit
            try write("1", stroke(122, 106, 2, 13))        // the i stem
            try write(".", stroke(123, 100, 1, 1))         // its dot
            try write("m", letterStroke("m", x: 132))
            let recognized = await waitForRecognition(recognizer)
            XCTAssertTrue(recognized)
            XCTAssertEqual(fixture.view.writtenLetters.count, 1)
            XCTAssertEqual(fixture.view.writtenLetters.first?.displayed, "lim")
            XCTAssertTrue(fixture.view.writtenLetters.first?.isFunction == true)
            XCTAssertTrue(fixture.model.strokes.isEmpty)
        }
    }

    func test_functionNames_barAndNumberInput_routesToRecognizer() async throws {
        do {
            for (name, labels) in [("ln", ["1", "n"]), ("log", ["1", "o", "g"])] {
                let recognizer = ControlledFunctionRecognizer(result: name)
                let fixture = try fixture(recognizer: recognizer)
                for (index, label) in labels.enumerated() {
                    fixture.view.mathGlyphClassifier = label == "1" ? try ambiguousOneClassifier() : try classifier(label)
                    let ink = stroke(110 + CGFloat(index) * 12, 106, label == "1" ? 2 : 8, label == "1" ? 13 : 10)
                    fixture.view.writingStrokeBegan(at: CGPoint(x: ink.points[0].x, y: ink.points[0].y))
                    fixture.view.writingStrokeFinished(ink)
                    fixture.view.commitPendingLetter(follow: false)
                }
                let recognized = await waitForRecognition(recognizer)
                XCTAssertTrue(recognized, name)
                XCTAssertEqual(fixture.view.writtenLetters.count, 1, name)
                XCTAssertEqual(fixture.view.writtenLetters.first?.displayed, name, name)
                XCTAssertTrue(fixture.view.writtenLetters.first?.isFunction == true, name)
            }
        }
        do {
            for labels in [["1", "2"], ["1", "+", "2"], ["1", "1"]] {
                let recognizer = ControlledFunctionRecognizer(result: "lim")
                let fixture = try fixture(recognizer: recognizer)
                for (index, label) in labels.enumerated() {
                    fixture.view.mathGlyphClassifier = label == "1" ? try ambiguousOneClassifier() : try classifier(label)
                    let ink = stroke(110 + CGFloat(index) * 12, 106, 2, 13)
                    fixture.view.writingStrokeBegan(at: CGPoint(x: ink.points[0].x, y: ink.points[0].y))
                    fixture.view.writingStrokeFinished(ink)
                    fixture.view.commitPendingLetter(follow: false)
                }
                try await Task.sleep(nanoseconds: 300_000_000)
                let callCount = await recognizer.callCount()
                XCTAssertEqual(callCount, 0, labels.joined())
            }
        }
    }
}
#endif
