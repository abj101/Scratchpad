import AppKit
import CoreGraphics
import XCTest
@testable import CanvasKit

final class MathFractionTests: XCTestCase {
    private func letter(_ label: String?, _ x: CGFloat, _ y: CGFloat = 90,
                        _ width: CGFloat = 10, _ height: CGFloat = 12,
                        space: Bool = false, body: Bool = true) -> MathFraction.Item {
        .letter(MathFraction.Letter(id: UUID(), label: label,
                                    extent: CGRect(x: x, y: y, width: width, height: height),
                                    startsAfterWordSpace: space, isBody: body))
    }

    private func ref(_ item: MathFraction.Item) -> MathFraction.Letter {
        guard case .letter(let letter) = item else { fatalError("Expected a letter") }
        return letter
    }

    private func labels(_ items: [MathFraction.Item]) -> [String?] {
        items.map { item in if case .letter(let letter) = item { letter.label } else { nil } }
    }

    private func assertRectEqual(_ actual: CGRect, _ expected: CGRect, accuracy: CGFloat = 1e-8) {
        XCTAssertEqual(actual.minX, expected.minX, accuracy: accuracy)
        XCTAssertEqual(actual.minY, expected.minY, accuracy: accuracy)
        XCTAssertEqual(actual.width, expected.width, accuracy: accuracy)
        XCTAssertEqual(actual.height, expected.height, accuracy: accuracy)
    }

    private func row(_ items: [MathFraction.Item] = [], height: CGFloat = 32, top: CGFloat = 100,
                     heights: [CGFloat] = [], bottoms: [CGFloat] = []) -> MathFraction.Row {
        MathFraction.Row(items: items, cell: LetterCell(margin: 10, top: top, height: height),
                         lineStats: .init(heights: heights, bottoms: bottoms))
    }

    func test_mathFraction_slashTrigger_usesTopRankedLabelKeyAndNestingLimit() {
        XCTAssertTrue(MathFraction.shouldTrigger(.slashKey, nestingDepth: 0))
        XCTAssertFalse(MathFraction.shouldTrigger(.slashKey, nestingDepth: 0, hasPendingInk: true))
        // The decoder's top-ranked label decides, whatever its posterior.
        XCTAssertTrue(MathFraction.shouldTrigger(.recognized(label: "/", posterior: 0.8), nestingDepth: 1))
        XCTAssertTrue(MathFraction.shouldTrigger(.recognized(label: "/", posterior: 0.05), nestingDepth: 1))
        XCTAssertFalse(MathFraction.shouldTrigger(.recognized(label: "−", posterior: 0.99), nestingDepth: 0))
        XCTAssertFalse(MathFraction.shouldTrigger(.recognized(label: "/", posterior: 0.99), nestingDepth: 2))
    }

    func test_fractionOperand_context_respectsOperatorsAndParentheses() {
        do {
            let terms = [letter("2", 0), letter("+", 12), letter("3", 24), letter("x", 36)]
            let operand = MathFraction.operand(in: row(terms))
            XCTAssertEqual(labels(Array(row(terms).items[operand.range])), ["3", "x"])

            let product = [letter("a", 0), letter("·", 12), letter("b", 24)]
            let productOperand = MathFraction.operand(in: row(product))
            XCTAssertEqual(labels(Array(row(product).items[productOperand.range])), ["b"])

            let power = [letter("x", 0), letter("2", 12, 80, 6, 6, body: false)]
            let powerOperand = MathFraction.operand(in: row(power))
            XCTAssertEqual(labels(Array(row(power).items[powerOperand.range])), ["x", "2"])

            let spaced = [letter("a", 0), letter("b", 40, space: true)]
            let spacedOperand = MathFraction.operand(in: row(spaced))
            XCTAssertEqual(spacedOperand.range, 1..<2)
        }
        do {
            let grouped = [letter("(", 0), letter("x", 12), letter("+", 24), letter("1", 36), letter(")", 48)]
            let groupRow = row(grouped)
            let group = MathFraction.operand(in: groupRow)
            XCTAssertEqual(group.range, 0..<5)
            XCTAssertEqual(group.removedParenthesisIDs, [ref(grouped[0]).id, ref(grouped[4]).id])
            XCTAssertEqual(labels(grouped.enumerated().filter { !group.removedParenthesisIDs.contains(ref($0.element).id) }.map(\.element)), ["x", "+", "1"])

            let attached = [letter("s", 0), letter("i", 10), letter("n", 20), letter("(", 30), letter("x", 40), letter(")", 50)]
            let attachedOperand = MathFraction.operand(in: row(attached))
            XCTAssertTrue(attachedOperand.removedParenthesisIDs.isEmpty)
            XCTAssertEqual(attachedOperand.range, 0..<6)

            let prefixed = [letter("2", 0), letter("(", 12), letter("x", 24), letter("+", 36), letter("1", 48), letter(")", 60)]
            let prefixedOperand = MathFraction.operand(in: row(prefixed))
            XCTAssertTrue(prefixedOperand.removedParenthesisIDs.isEmpty)
            XCTAssertEqual(prefixedOperand.range, 0..<6)

            let afterOperator = [letter("a", 0), letter("+", 12), letter("(", 24), letter("x", 36), letter(")", 48)]
            let afterOperatorOperand = MathFraction.operand(in: row(afterOperator))
            XCTAssertEqual(afterOperatorOperand.range, 2..<5)
            XCTAssertEqual(afterOperatorOperand.removedParenthesisIDs, [ref(afterOperator[2]).id, ref(afterOperator[4]).id])
        }
        do {
            let empty = row()
            let atStart = MathFraction.operand(in: empty)
            let startPlan = MathFraction.insertion(parent: empty, operand: atStart, barID: UUID())
            XCTAssertTrue(atStart.isEmpty)
            XCTAssertEqual(startPlan.activeSlot, .numerator)
            XCTAssertEqual(startPlan.fraction.bar.end.x - startPlan.fraction.bar.start.x, 0.9 * 0.4 * empty.cell.height, accuracy: 1e-8)
            XCTAssertEqual(startPlan.activeCell.cursorX, empty.cell.cursorX)
            XCTAssertEqual(MathFraction.handle(.down, in: .numerator, fraction: startPlan.fraction,
                                                parent: empty),
                           .move(to: .denominator, cursorX: startPlan.fraction.denominator.cell.cursorX))

            let withOperator = row([letter("+", 10)])
            let afterOperator = MathFraction.operand(in: withOperator)
            let plan = MathFraction.insertion(parent: withOperator, operand: afterOperator)
            XCTAssertTrue(afterOperator.isEmpty)
            XCTAssertEqual(plan.parentItems.count, 2)
            XCTAssertEqual(plan.activeSlot, .numerator)
        }
    }

    func test_mathFraction_fallbackAndRecorded_metricsAreExact() {
        let fallback = row()
        let fallbackMetrics = MathFraction.metrics(parent: fallback, left: 20, numeratorWidth: 10,
                                                    denominatorWidth: 4, barID: UUID())
        XCTAssertEqual(fallback.cellBaseline, 122.4, accuracy: 1e-8)
        XCTAssertEqual(fallbackMetrics.barY, 116, accuracy: 1e-8)
        XCTAssertEqual(fallbackMetrics.numeratorBaseline, 112.16, accuracy: 1e-8)
        XCTAssertEqual(fallbackMetrics.denominatorBaseline, 130.08, accuracy: 1e-8)
        XCTAssertEqual(fallbackMetrics.bar.end.x, 33.84, accuracy: 1e-8)

        let measured = row(height: 32, heights: [20, 24], bottoms: [100, 104])
        let metrics = MathFraction.metrics(parent: measured, left: 30, numeratorWidth: 20,
                                           denominatorWidth: 10, barID: UUID())
        XCTAssertEqual(metrics.barY, 92, accuracy: 1e-8)
        XCTAssertEqual(metrics.numeratorBaseline, 84.8, accuracy: 1e-8)
        XCTAssertEqual(metrics.denominatorBaseline, 118.4, accuracy: 1e-8)
        XCTAssertEqual(metrics.bar.end.x, 57.2, accuracy: 1e-8)
        XCTAssertEqual(metrics.numeratorOriginX, 33.6, accuracy: 1e-8)
        XCTAssertEqual(metrics.denominatorOriginX, 38.6, accuracy: 1e-8)
    }

    func test_mathFraction_slotCellsAndStats_areIndependentAndScaled() {
        let parent = MathFraction.Row(
            items: [], cell: LetterCell(margin: 10, top: 100, height: 32),
            lineStats: .init(heights: [10], bottoms: [125]),
            resolverStats: .init(heights: [12], bottoms: [126]))
        let metrics = MathFraction.metrics(parent: parent, left: 10, numeratorWidth: 0,
                                           denominatorWidth: 0, hasOperand: false, barID: UUID())
        let slots = MathFraction.slotRows(parent: parent, metrics: metrics)
        XCTAssertEqual(slots.numerator.cell.height, 25.6, accuracy: 1e-8)
        XCTAssertEqual(slots.numerator.cellBaseline, metrics.numeratorBaseline, accuracy: 1e-8)
        XCTAssertEqual(slots.denominator.cellBaseline, metrics.denominatorBaseline, accuracy: 1e-8)
        XCTAssertEqual(slots.numerator.lineStats.heights, [8])
        XCTAssertEqual(slots.numerator.lineStats.baseline ?? 0, 114.24, accuracy: 1e-8)
        XCTAssertEqual(slots.numerator.resolverStats.heights[0], 9.6, accuracy: 1e-8)
        XCTAssertEqual(slots.numerator.resolverStats.baseline ?? 0, 115.04, accuracy: 1e-8)

        var updated = slots.denominator.lineStats
        updated.record(CGRect(x: 12, y: 50, width: 4, height: 6))
        XCTAssertEqual(updated.heights.count, 2)
        XCTAssertEqual(slots.denominator.lineStats.heights.count, 1)
    }

    func test_mathFraction_insertion_returnsScaleTransformsPinnedSlashAndRestorableSnapshot() throws {
        let source = [letter("(", 10), letter("x", 20), letter("+", 30), letter("1", 40), letter(")", 50)]
        let slashItem = letter("/", 65)
        var items = source
        items.append(slashItem)
        let parent = row(items)
        let slash = ref(slashItem)
        let operand = MathFraction.operand(in: parent, before: items.count - 1)
        let plan = MathFraction.insertion(parent: parent, operand: operand, slash: slash,
                                         slashIndex: items.count - 1, barID: UUID())
        XCTAssertEqual(plan.parentItems.count, 1)
        guard case .fraction(let fraction) = plan.parentItems[0] else { return XCTFail("Expected a fraction item") }
        XCTAssertEqual(labels(fraction.numerator.items), ["x", "+", "1"])
        XCTAssertEqual(plan.removedParenthesisIDs, [ref(source[0]).id, ref(source[4]).id])
        XCTAssertEqual(fraction.bar.start.x, 10, accuracy: 1e-8)
        XCTAssertEqual(plan.activeSlot, .denominator)
        XCTAssertEqual(Set(plan.transforms.map(\.letterID)), Set([ref(source[1]).id, ref(source[2]).id, ref(source[3]).id]))
        let transform = try XCTUnwrap(plan.transforms.first { $0.letterID == ref(source[1]).id }).affine
        let transformedBaseline = CGPoint(x: 20 * transform.a + 122.4 * transform.c + transform.tx,
                                          y: 20 * transform.b + 122.4 * transform.d + transform.ty)
        XCTAssertEqual(transformedBaseline.y, fraction.numerator.cellBaseline, accuracy: 1e-8)
        XCTAssertEqual(fraction.undoSnapshot?.parentItems, items)
        XCTAssertEqual(fraction.undoSnapshot?.slash?.id, slash.id)
    }

    func test_mathFraction_slashAfterThreeX_movesThreeXIntoNumerator() {
        let items = [letter("3", 10), letter("x", 22), letter("/", 36)]
        var cell = LetterCell(margin: 10, top: 100, height: 32)
        cell.cursorX = ref(items[2]).extent.maxX + LetterCell.letterGap * cell.height
        let parent = MathFraction.Row(items: items, cell: cell)
        let operand = MathFraction.operand(in: parent, before: 2)
        let plan = MathFraction.insertion(parent: parent, operand: operand,
                                         slash: ref(items[2]), slashIndex: 2)
        XCTAssertEqual(labels(plan.fraction.numerator.items), ["3", "x"])
        XCTAssertEqual(plan.activeSlot, .denominator)
        XCTAssertTrue(MathFraction.shouldTrigger(.recognized(label: "/", posterior: 0.95),
                                                  nestingDepth: 0))
    }

    func test_mathFraction_relayout_expandsForWiderDenominatorAndRecentersBothRows() {
        let parent = row(height: 20)
        let numeratorItem = letter("x", 10, 90, 20, 8)
        let denominatorItem = letter("1", 0, 120, 30, 8)
        let barID = UUID()
        let numerator = MathFraction.Row(items: [numeratorItem], cell: LetterCell(margin: 10, top: 80, height: 16))
        let denominator = MathFraction.Row(items: [denominatorItem], cell: LetterCell(margin: 0, top: 110, height: 16))
        let fraction = MathFraction.Fraction(numerator: numerator, denominator: denominator,
                                             bar: .init(id: barID, start: CGPoint(x: 10, y: 90), end: CGPoint(x: 34, y: 90)))
        let layout = MathFraction.relayout(fraction, parent: parent)
        XCTAssertEqual(layout.metrics.bar.end.x - layout.metrics.bar.start.x, 30 + 0.3 * 8, accuracy: 1e-8)
        let targetMid = layout.metrics.bar.bounds.midX
        XCTAssertEqual(numerator.bounds.midX + layout.letterTranslations[ref(numeratorItem).id]!.dx,
                       targetMid, accuracy: 1e-8)
        XCTAssertEqual(denominator.bounds.midX + layout.letterTranslations[ref(denominatorItem).id]!.dx,
                       targetMid, accuracy: 1e-8)
        XCTAssertEqual(layout.numeratorCell.margin, numerator.cell.margin + layout.letterTranslations[ref(numeratorItem).id]!.dx, accuracy: 1e-8)
    }

    func test_mathFraction_nestedBarsCellsAndStats_followOuterTransformsAndRelayout() throws {
        let innerNumID = UUID(), innerDenID = UUID(), innerBarID = UUID()
        let innerNum = MathFraction.Row(items: [letter("1", 14)],
                                        cell: LetterCell(margin: 14, top: 60, height: 16),
                                        lineStats: .init(heights: [5, 6], bottoms: [70, 72]), id: innerNumID)
        let innerDen = MathFraction.Row(items: [letter("2", 14, 90)],
                                        cell: LetterCell(margin: 14, top: 90, height: 16),
                                        lineStats: .init(heights: [5, 6], bottoms: [100, 102]), id: innerDenID)
        let innerBar = MathFraction.Bar(id: innerBarID, start: CGPoint(x: 10, y: 85), end: CGPoint(x: 30, y: 85))
        let inner = MathFraction.Fraction(numerator: innerNum, denominator: innerDen, bar: innerBar)
        let parent = row([.fraction(inner)])
        let operand = MathFraction.operand(in: parent)
        let plan = MathFraction.insertion(parent: parent, operand: operand, barID: UUID())
        let outer = plan.fraction
        let affine = try XCTUnwrap(plan.barTransforms[innerBarID])
        XCTAssertTrue(plan.nestedRows[innerNumID] != nil)
        XCTAssertTrue(plan.nestedRows[innerDenID] != nil)
        guard case .fraction(let transformedInner) = outer.numerator.items[0] else {
            return XCTFail("Expected the nested fraction to remain structured")
        }
        let expectedBarStart = CGPoint(x: innerBar.start.x * affine.a + innerBar.start.y * affine.c + affine.tx,
                                       y: innerBar.start.x * affine.b + innerBar.start.y * affine.d + affine.ty)
        XCTAssertEqual(transformedInner.bar.start, expectedBarStart)
        XCTAssertEqual(transformedInner.numerator.cell.height, innerNum.cell.height * 0.8, accuracy: 1e-8)
        XCTAssertEqual(transformedInner.numerator.lineStats.heights[0], 4, accuracy: 1e-8)

        var denominator = outer.denominator
        denominator.items = [letter("7", 80, 130, 50, 8)]
        let layout = MathFraction.relayout(.init(numerator: outer.numerator, denominator: denominator,
                                                 bar: outer.bar, undoSnapshot: outer.undoSnapshot), parent: parent)
        XCTAssertNotEqual(layout.barTranslations[innerBarID]?.dx, 0)
        XCTAssertTrue(layout.nestedRows[innerNumID] != nil)
        guard case .fraction(let recenteredInner) = layout.fraction.numerator.items[0] else {
            return XCTFail("Expected nested fraction after relayout")
        }
        XCTAssertEqual(recenteredInner.bar.start.x - transformedInner.bar.start.x,
                       try XCTUnwrap(layout.barTranslations[innerBarID]).dx, accuracy: 1e-8)
        XCTAssertEqual(layout.fraction.numerator.cellBaseline, outer.numerator.cellBaseline, accuracy: 1e-8)
    }

    func test_mathFraction_nestedDissolve_restoresIntoOuterSlotAndMapsNewLetters() throws {
        let source = [letter("x", 20, 90)]
        let slash = letter("/", 34, 90)
        let sourceItems = source + [slash]
        var parentCell = LetterCell(margin: 10, top: 80, height: 32)
        parentCell.cursorX = ref(slash).extent.maxX + LetterCell.letterGap * parentCell.height
        let innerParent = MathFraction.Row(items: sourceItems, cell: parentCell,
                                            lineStats: .init(heights: [10, 12], bottoms: [100, 102]))
        let innerOperand = MathFraction.operand(in: innerParent, before: sourceItems.count - 1)
        let innerPlan = MathFraction.insertion(parent: innerParent, operand: innerOperand,
                                                slash: ref(slash), slashIndex: sourceItems.count - 1)

        let outerParent = MathFraction.Row(items: [.fraction(innerPlan.fraction)], cell: parentCell,
                                            lineStats: innerParent.lineStats)
        let outerOperand = MathFraction.operand(in: outerParent)
        let outerPlan = MathFraction.insertion(parent: outerParent, operand: outerOperand)
        guard case .fraction(var nested) = outerPlan.fraction.numerator.items[0] else {
            return XCTFail("Expected the original fraction to be nested")
        }
        let nestedSnapshot = try XCTUnwrap(nested.undoSnapshot)
        XCTAssertEqual(nestedSnapshot.parentTransform, outerPlan.fraction.numerator.transform)

        let newLetter = MathFraction.Letter(
            id: UUID(), label: "y",
            extent: CGRect(x: nested.numerator.cell.cursorX,
                           y: nested.numerator.cellBaseline - 8, width: 8, height: 8))
        nested.numerator.items.append(.letter(newLetter))
        let layout = MathFraction.relayout(nested, parent: outerPlan.fraction.numerator)
        nested = layout.fraction
        let currentX = try XCTUnwrap(nested.numerator.items.first { $0.letterIDs.contains(ref(source[0]).id) })
        let currentY = try XCTUnwrap(nested.numerator.items.first { $0.letterIDs.contains(newLetter.id) })

        let dissolve = try XCTUnwrap(MathFraction.dissolve(nested))
        let expectedParentX = try XCTUnwrap(nestedSnapshot.parentItems.first { $0.letterIDs.contains(ref(source[0]).id) })
        let restoredX = try XCTUnwrap(dissolve.parentItems.first { $0.letterIDs.contains(ref(source[0]).id) })
        let restoredY = try XCTUnwrap(dissolve.parentItems.first { $0.letterIDs.contains(newLetter.id) })
        assertRectEqual(restoredX.bounds, expectedParentX.bounds)
        XCTAssertEqual(dissolve.parentCell, nestedSnapshot.parentCell)
        XCTAssertEqual(dissolve.transformsToApply[ref(source[0]).id],
                       dissolve.transformsToApply[newLetter.id])
        assertRectEqual(restoredX.bounds,
                        currentX.bounds.applying(try XCTUnwrap(dissolve.transformsToApply[ref(source[0]).id])))
        assertRectEqual(restoredY.bounds,
                        currentY.bounds.applying(try XCTUnwrap(dissolve.transformsToApply[newLetter.id])))
        XCTAssertEqual(labels(dissolve.parentItems), ["x", "y", "/"])
    }

    func test_mathFraction_relayoutThenDissolve_keepsNewNumeratorLettersAndRestoresParenthesesAndSlash() throws {
        let source = [letter("(", 10), letter("x", 20), letter("+", 30), letter("1", 40), letter(")", 50)]
        let slash = letter("/", 65)
        let parentItems = source + [slash]
        let parent = row(parentItems)
        let operand = MathFraction.operand(in: parent, before: parentItems.count - 1)
        let plan = MathFraction.insertion(parent: parent, operand: operand, slash: ref(slash),
                                         slashIndex: parentItems.count - 1)
        var fraction = plan.fraction
        let newNumerator = letter("z", -20, 95, 50, 8)
        fraction.numerator.items.append(newNumerator)
        let layout = MathFraction.relayout(fraction, parent: parent)
        XCTAssertNotEqual(layout.letterTranslations[ref(newNumerator).id]?.dx, 0)
        fraction = layout.fraction

        let dissolved = try XCTUnwrap(MathFraction.dissolve(fraction))
        let restored = dissolved.parentItems
        XCTAssertEqual(labels(restored), ["(", "x", "+", "1", "z", ")", "/"])
        XCTAssertEqual(restored.map(\.letterIDs).flatMap { $0 }.count, 7)
        XCTAssertTrue(dissolved.transformsToApply[ref(newNumerator).id] != nil)
        XCTAssertEqual(dissolved.slash?.id, ref(slash).id)
        XCTAssertEqual(dissolved.parentItems.first?.letterIDs.first, ref(source[0]).id)
        XCTAssertEqual(dissolved.parentItems.last?.letterIDs.first, ref(slash).id)
        let restoredX = try XCTUnwrap(dissolved.parentItems.first { $0.letterIDs.contains(ref(source[1]).id) })
        guard case .letter(let x) = restoredX else { return XCTFail("Expected the original x") }
        XCTAssertEqual(x.extent.minX, ref(source[1]).extent.minX, accuracy: 1e-8)
        XCTAssertEqual(x.extent.minY, ref(source[1]).extent.minY, accuracy: 1e-8)
        XCTAssertEqual(x.extent.width, ref(source[1]).extent.width, accuracy: 1e-8)
        XCTAssertEqual(x.extent.height, ref(source[1]).extent.height, accuracy: 1e-8)
    }

    func test_mathFraction_dissolve_restoresOriginalItemsTransformsParenSlashStatsAndCursor() throws {
        let source = [letter("(", 10), letter("x", 20), letter(")", 30)]
        let slashItem = letter("/", 45)
        let items = source + [slashItem]
        let parent = MathFraction.Row(items: items, cell: LetterCell(margin: 10, top: 20, height: 30),
                                      lineStats: .init(heights: [10, 12], bottoms: [40, 42]),
                                      resolverStats: .init(heights: [11, 13], bottoms: [41, 43]))
        var committedCell = parent.cell
        committedCell.cursorX = ref(slashItem).extent.maxX + LetterCell.letterGap * parent.cell.height
        let committedParent = MathFraction.Row(items: items, cell: committedCell,
                                               lineStats: parent.lineStats, resolverStats: parent.resolverStats)
        let operand = MathFraction.operand(in: committedParent, before: items.count - 1)
        let plan = MathFraction.insertion(parent: committedParent, operand: operand, slash: ref(slashItem),
                                         slashIndex: items.count - 1)
        let dissolve = try XCTUnwrap(MathFraction.dissolve(plan.fraction))
        XCTAssertEqual(dissolve.parentItems, items)
        let forward = try XCTUnwrap(plan.transforms.first).affine
        XCTAssertEqual(dissolve.transformsToApply[ref(source[1]).id], forward.inverted())
        XCTAssertEqual(dissolve.transformsToApply[ref(source[0]).id], .identity)
        XCTAssertEqual(dissolve.transformsToApply[ref(slashItem).id], .identity)
        XCTAssertEqual(dissolve.slash?.id, ref(slashItem).id)
        XCTAssertEqual(dissolve.removedBarID, plan.fraction.bar.id)
        XCTAssertEqual(dissolve.parentCell, committedParent.cell)
        XCTAssertEqual(dissolve.lineStats, committedParent.lineStats)
        XCTAssertEqual(dissolve.resolverStats, committedParent.resolverStats)
        XCTAssertEqual(dissolve.cursorX, committedParent.cell.cursorX)
    }

    func test_mathFraction_navigationDelete_andLineSpacing() throws {
        let parent = row(height: 32, heights: [10, 12], bottoms: [100, 102])
        let numItem = letter("x", 10)
        let denItem = letter("2", 20)
        let numRow = MathFraction.Row(items: [numItem], cell: LetterCell(margin: 10, top: 70, height: 25.6))
        let denRow = MathFraction.Row(items: [denItem], cell: LetterCell(margin: 20, top: 100, height: 25.6))
        let bar = MathFraction.Bar(id: UUID(), start: CGPoint(x: 10, y: 80), end: CGPoint(x: 40, y: 80))
        let fraction = MathFraction.Fraction(numerator: numRow, denominator: denRow, bar: bar)
        XCTAssertEqual(MathFraction.handle(.down, in: .numerator, fraction: fraction, parent: parent),
                       .move(to: .denominator, cursorX: denRow.cell.cursorX))
        XCTAssertEqual(MathFraction.handle(.up, in: .denominator, fraction: fraction, parent: parent),
                       .move(to: .numerator, cursorX: numRow.cell.cursorX))
        XCTAssertEqual(MathFraction.handle(.delete, in: .numerator, fraction: fraction, parent: parent),
                       .deleteLetter(ref(numItem).id))
        for key in [MathFraction.Key.right, .tab] {
            guard case .leave(let cell, let line, let resolver) = MathFraction.handle(key, in: .denominator, fraction: fraction, parent: parent) else {
                return XCTFail("Expected to leave the fraction")
            }
            XCTAssertEqual(cell.cursorX, bar.maxX + LetterCell.letterGap * parent.cell.height, accuracy: 1e-8)
            XCTAssertEqual(line, parent.lineStats)
            XCTAssertEqual(resolver, parent.resolverStats)
        }
        let emptyDenominator = MathFraction.Fraction(numerator: numRow, denominator: MathFraction.Row(cell: denRow.cell),
                                                     bar: bar, undoSnapshot: .init(parentItems: [],
                                                                                  slash: nil, barID: bar.id, parentCell: parent.cell,
                                                                                  lineStats: parent.lineStats, resolverStats: parent.resolverStats,
                                                                                  operandRange: 0..<0, slashIndex: nil,
                                                                                  removedParenthesisIDs: [],
                                                                                  parentTransform: .identity,
                                                                                  cursorAfterSlash: 42))
        // Empty denominator with a numerator: Delete removes the bar (numerator returns to the parent).
        guard case .dissolve(let plan) = MathFraction.handle(.delete, in: .denominator,
                                                            fraction: emptyDenominator, parent: parent) else {
            return XCTFail("expected dissolve")
        }
        XCTAssertEqual(plan.removedBarID, bar.id)
        XCTAssertNil(plan.slash)
        let empty = MathFraction.Fraction(numerator: MathFraction.Row(cell: numRow.cell),
                                          denominator: MathFraction.Row(cell: denRow.cell), bar: bar)
        for slot in [MathFraction.Slot.numerator, .denominator] {
            XCTAssertEqual(MathFraction.handle(.delete, in: slot, fraction: empty, parent: parent),
                           .deleteFraction(bar.id))
        }
        XCTAssertEqual(MathFraction.nextLineTop(currentTop: 100, lowestInkMaxY: nil, cellHeight: 32), 138.4, accuracy: 1e-8)
        XCTAssertEqual(MathFraction.nextLineTop(currentTop: 100, lowestInkMaxY: 145, cellHeight: 32), 153, accuracy: 1e-8)
    }
}

#if DEBUG

final class MathFractionCommitTests: XCTestCase {
    private struct Fixture {
        let view: CanvasView
        let model: CanvasModel
    }

    private func fixture() throws -> Fixture {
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
        view.mathLineDecoderForTesting = MathLineDecoder(languageModel: try XCTUnwrap(MathLanguageModel.bundled),
                                                         lambda: 0, tauSub: 0.8, tauRev: 0.9)
        return Fixture(view: view, model: model)
    }

    private func classifier(for label: String) throws -> MathGlyphClassifier {
        let vocabulary = try XCTUnwrap(MathVocabulary.bundled)
        let glyphClass = try XCTUnwrap(vocabulary.classes.first { $0.labels == [label] },
                                       "Expected a singleton math class for \(label)")
        return MathGlyphClassifier(testClasses: [glyphClass], temperature: 1,
                                   decoderConfiguration: .init(lambda: 0, tauSub: 0.8, tauRev: 0.9,
                                                               disabledLabels: [])) { _, _, _ in [40] }
    }

    @discardableResult
    private func commit(_ label: String, in fixture: Fixture, x: CGFloat? = nil,
                        y: CGFloat = 106, height: CGFloat = 10) throws -> CanvasView.WrittenLetter {
        fixture.view.mathGlyphClassifier = try classifier(for: label)
        let originX = x ?? (fixture.view.writingCell?.cursorX ?? 110)
        let stroke = Stroke(points: [StrokePoint(x: originX, y: y, t: 0),
                                     StrokePoint(x: originX + 6, y: y + height, t: 0.1)],
                            color: RGBA(r: 0.2, g: 0.4, b: 0.8, a: 1), width: 2)
        fixture.view.pendingLetter = [stroke]
        fixture.view.commitPendingLetter(follow: false)
        return try XCTUnwrap(fixture.view.writtenLetters.last)
    }

    private func key(_ code: UInt16, chars: String = "",
                     modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                       timestamp: 0, windowNumber: 0, context: nil,
                                       characters: chars, charactersIgnoringModifiers: chars,
                                       isARepeat: false, keyCode: code))
    }

    private func fractions(in row: MathFraction.Row?) -> [MathFraction.Fraction] {
        guard let row else { return [] }
        return row.items.flatMap { item -> [MathFraction.Fraction] in
            guard case .fraction(let fraction) = item else { return [] }
            return [fraction] + fractions(in: fraction.numerator) + fractions(in: fraction.denominator)
        }
    }

    private func row(_ id: UUID, in root: MathFraction.Row?) -> MathFraction.Row? {
        guard let root else { return nil }
        if root.id == id { return root }
        for item in root.items {
            guard case .fraction(let fraction) = item else { continue }
            if let found = row(id, in: fraction.numerator) { return found }
            if let found = row(id, in: fraction.denominator) { return found }
        }
        return nil
    }

    func test_mathFractionCommit_recognizedFraction_keepsStructuredRowsAndAddsNoInk() throws {
        let fixture = try fixture()
        let numerator = try commit("3", in: fixture)
        _ = try commit("/", in: fixture)

        let fraction = try XCTUnwrap(fractions(in: fixture.view.mathFractionRoot).first)
        XCTAssertEqual(fraction.numerator.items.flatMap(\.letterIDs), [numerator.id])
        XCTAssertTrue(fraction.denominator.items.isEmpty)
        XCTAssertTrue(fixture.model.strokes.isEmpty)
        XCTAssertTrue(fixture.view.writtenLetters.allSatisfy { $0.ids.isEmpty })
    }

    func test_mathFractionCommit_uncertainRecognition_staysAsOriginalInputWithoutAdvancing() throws {
        let fixture = try fixture()
        let vocabulary = try XCTUnwrap(MathVocabulary.bundled)
        let classes = try ["2", "3", "4"].map { label in
            try XCTUnwrap(vocabulary.classes.first { $0.labels == [label] })
        }
        fixture.view.mathGlyphClassifier = MathGlyphClassifier(
            testClasses: classes, temperature: 1,
            decoderConfiguration: .init(lambda: 0, tauSub: 0.8, tauRev: 0.9, disabledLabels: [])) { _, _, _ in [0, 0, 0] }
        let stroke = Stroke(points: [StrokePoint(x: 110, y: 106, t: 0), StrokePoint(x: 116, y: 116, t: 0.1)],
                            color: .black, width: 2)
        fixture.view.pendingLetter = [stroke]
        fixture.view.commitPendingLetter(follow: false)

        XCTAssertEqual(fixture.view.unresolvedMathStrokes, [stroke])
        XCTAssertEqual(fixture.view.pendingLetter, [stroke])
        XCTAssertTrue(fixture.view.writtenLetters.isEmpty)
        XCTAssertTrue(fixture.model.strokes.isEmpty)
    }

    func test_mathFractionCommit_handwrittenSlash_triggersOnTopRankedLabelNotPosterior() {
        // Top-ranked `/` triggers at any posterior; a non-top-ranked `/` does not.
        XCTAssertTrue(MathFraction.shouldTrigger(.recognized(label: "/", posterior: 0.12),
                                                 nestingDepth: 0))
        XCTAssertFalse(MathFraction.shouldTrigger(.recognized(label: "−", posterior: 0.9),
                                                  nestingDepth: 0))
        XCTAssertFalse(MathFraction.shouldTrigger(.recognized(label: "/", posterior: 0.9),
                                                  nestingDepth: MathFraction.fractionDepthLimit))
        XCTAssertFalse(MathFraction.shouldTrigger(.slashKey, nestingDepth: MathFraction.fractionDepthLimit))
    }

    func test_mathFractionCommit_digitThenSlashPutsThe_pendingDigitInTheNumerator() throws {
        let fixture = try fixture()
        let view = fixture.view
        view.useScribeMathForTesting()
        view.mathGlyphClassifier = try classifier(for: "3")
        let stroke = Stroke(points: [StrokePoint(x: 110, y: 106, t: 0),
                                     StrokePoint(x: 116, y: 116, t: 0.1)],
                            color: RGBA(r: 0.2, g: 0.4, b: 0.8, a: 1), width: 2)
        view.pendingLetter = [stroke]
        XCTAssertTrue(view.handleWritingKey(try key(44, chars: "/")),
                      "The slash key must be handled by Scribe math")

        let digit = try XCTUnwrap(view.writtenLetters.last, "The pending digit commits before the fraction")
        let fraction = try XCTUnwrap(fractions(in: fixture.view.mathFractionRoot).first)
        XCTAssertEqual(fraction.numerator.items.flatMap(\.letterIDs), [digit.id],
                       "The digit just written becomes the numerator, not an empty fraction")
        XCTAssertTrue(fraction.denominator.items.isEmpty)
    }

    func test_mathFractionCommit_deletedTrailingLetter_isNotPulledIntoNextFraction() throws {
        let fixture = try fixture()
        let kept = try commit("a", in: fixture)
        _ = try commit("b", in: fixture)
        fixture.model.undoManager.beginUndoGrouping()
        fixture.view.deleteLastLetter()
        fixture.model.undoManager.endUndoGrouping()
        XCTAssertTrue(fixture.view.handleWritingKey(try key(44, chars: "/")))

        let fraction = try XCTUnwrap(fractions(in: fixture.view.mathFractionRoot).first)
        XCTAssertEqual(fraction.numerator.items.flatMap(\.letterIDs), [kept.id],
                       "The surviving letter fills the numerator; the deleted one must not reappear")
    }
}
#endif

final class MathScriptTests: XCTestCase {
    private let cell = LetterCell(margin: 0, top: 100, height: 40)

    private func role(_ fractions: [CGFloat], label: String = "2", kind: String = "digit") -> MathScript.Role {
        MathScript.zoneRole(ys: fractions.map { 100 + $0 * 40 }, cell: cell, label: label, kind: kind)
    }

    func test_scriptRole_zone_usesInkOrInheritedRole() {
        do {
            XCTAssertEqual(role([0.05, 0.1, 0.2]), .superscript)
            XCTAssertEqual(role([0.8, 0.9, 0.95]), .subscript)
            XCTAssertEqual(role([0.3, 0.5, 0.7]), .inherit)
            // Straddles upper and middle; most points are in the middle.
            XCTAssertEqual(role([0.1, 0.3, 0.4, 0.5]), .inherit)
            XCTAssertEqual(role([0.1, 0.15, 0.2, 0.4]), .superscript)
        }
        do {
            XCTAssertEqual(role([0.4, 0.5]), .inherit)
            XCTAssertEqual(role([0.4, 0.5], label: ".", kind: "low"), .inherit)
            XCTAssertEqual(role([0.9, 0.95], label: ".", kind: "low"), .inherit)
            XCTAssertEqual(role([0.05, 0.1]), .superscript)
            XCTAssertEqual(role([0.9, 0.95]), .subscript)
        }
    }

}

final class MathStructureTests: XCTestCase {
    func test_mathStructure_label_mapsKnownStructures() {
        do {
            XCTAssertEqual(MathStructure.kind(forLabel: "∑"), .summation)
            XCTAssertEqual(MathStructure.kind(forLabel: "∫"), .integral)
            XCTAssertEqual(MathStructure.kind(forLabel: "√"), .squareRoot)
            XCTAssertEqual(MathStructure.kind(forLabel: "lim"), .limit)
            XCTAssertEqual(MathStructure.kind(forLabel: "abs"), .absoluteValue)
        }
        do {
            for label in ["x", "3", "+", "/", "π", "→", "∞", "sin", "<unk>", ""] {
                XCTAssertNil(MathStructure.kind(forLabel: label), "\(label) must stay a plain symbol")
            }
        }
        do {
            // editor.js keys its templates by these names; renaming one silently disables it.
            XCTAssertEqual(MathStructure.Kind.summation.rawValue, "sum")
            XCTAssertEqual(MathStructure.Kind.integral.rawValue, "int")
            XCTAssertEqual(MathStructure.Kind.limit.rawValue, "lim")
            XCTAssertEqual(MathStructure.Kind.absoluteValue.rawValue, "abs")
            XCTAssertEqual(MathStructure.Kind.squareRoot.rawValue, "sqrt")
            XCTAssertEqual(MathStructure.Kind.rootIndex.rawValue, "root")
        }
    }

}

#if DEBUG

/// Answers every function-run recognition with one fixed name, so `lim` reaches the editor.
private actor StructureFunctionRecognizer: HandwritingRecognizer {
    nonisolated static let version = 1
    private let result: String
    private var calls = 0

    init(result: String) { self.result = result }

    func text(for strokes: [Stroke]) async -> String? { calls += 1; return result }
    func search(_ query: String, in strokes: [Stroke]) async -> [HandwritingMatch] { [] }
    func words(in strokes: [Stroke]) async -> [(word: String, match: HandwritingMatch)] { [] }

    func callCount() -> Int { calls }
}

@MainActor final class MathStructureCommitTests: XCTestCase {
    private struct Fixture {
        let view: CanvasView
        let model: CanvasModel
    }

    private func fixture(recognizer: HandwritingRecognizer? = nil) throws -> Fixture {
        _ = NSApplication.shared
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
        view.renderEquationPreview = { _, _, _ in }
        view.mathLineDecoderForTesting = MathLineDecoder(languageModel: try XCTUnwrap(MathLanguageModel.bundled),
                                                         lambda: 0, tauSub: 0.8, tauRev: 0.9)
        return Fixture(view: view, model: model)
    }

    private func classifier(for label: String) throws -> MathGlyphClassifier {
        let vocabulary = try XCTUnwrap(MathVocabulary.bundled)
        let glyphClass = try XCTUnwrap(vocabulary.classes.first { $0.labels.contains(label) },
                                       "Expected a math class for \(label)")
        return MathGlyphClassifier(testClasses: [glyphClass], temperature: 1,
                                   decoderConfiguration: .init(lambda: 0, tauSub: 0.8, tauRev: 0.9,
                                                               disabledLabels: [])) { _, _, _ in [40] }
    }

    @discardableResult
    private func commit(_ label: String, in fixture: Fixture, x: CGFloat? = nil,
                        y: CGFloat = 106, height: CGFloat = 10, width: CGFloat = 6) throws -> CanvasView.WrittenLetter {
        fixture.view.mathGlyphClassifier = try classifier(for: label)
        let originX = x ?? (fixture.view.writingCell?.cursorX ?? 110)
        let stroke = Stroke(points: [StrokePoint(x: originX, y: y, t: 0),
                                     StrokePoint(x: originX + width, y: y + height, t: 0.1)],
                            color: RGBA(r: 0.2, g: 0.4, b: 0.8, a: 1), width: 2)
        fixture.view.pendingLetter = [stroke]
        fixture.view.commitPendingLetter(follow: false)
        return try XCTUnwrap(fixture.view.writtenLetters.last)
    }

    private func editor(in fixture: Fixture) async throws -> MathLiveEditorView {
        let editor = try XCTUnwrap(fixture.view.mathEditorForTesting,
                                   "Handwritten math must mount the equation editor")
        try await waitUntil { editor.isReady }
        XCTAssertTrue(editor.isReady, "Bundled MathLive should load offline")
        return editor
    }

    private func latex(_ editor: MathLiveEditorView, matching predicate: (String) -> Bool,
                       timeout: Double = 5) async throws -> String {
        let deadline = Date().addingTimeInterval(timeout)
        var latest = editor.latex
        while Date() < deadline {
            await flush(editor)
            latest = editor.latex
            if predicate(latest) { return latest }
            try await Task.sleep(for: .milliseconds(25))
        }
        return latest
    }

    func test_mathStructureCommit_handwrittenRoot_keepsItsStructureThroughIndexAndRadicand() async throws {
        let fixture = try fixture()
        _ = try commit("√", in: fixture)
        let editor = try await editor(in: fixture)
        var source = try await latex(editor) { $0.hasPrefix("\\sqrt") }
        XCTAssertTrue(source.hasPrefix("\\sqrt"), "A written root must open its radicand bar: \(source)")

        // A raised symbol written while the caret is in the root is its index.
        _ = try commit("3", in: fixture, y: 98, height: 8)
        source = try await latex(editor) { $0.contains("\\sqrt[3]") }
        XCTAssertEqual(source, #"\sqrt[3]{\placeholder{}}"#,
                       "The raised symbol must become the index and keep the empty radicand: \(source)")

        // The radicand then continues from the caret the index left behind.
        _ = try commit("2", in: fixture)
        source = try await latex(editor) { $0.contains("\\sqrt[3]{2}") }
        XCTAssertEqual(source, #"\sqrt[3]{2}"#, "The radicand must follow the index: \(source)")
    }

    func test_mathStructureCommit_rightArrow_insertsAWordSpaceAndAdvancesTheWritingCell() async throws {
        let fixture = try fixture()
        _ = try commit("2", in: fixture)
        let editor = try await editor(in: fixture)
        _ = try await latex(editor) { $0.contains("2") }
        let before = try XCTUnwrap(fixture.view.writingCell)

        fixture.view.navigateMathEquation("spaceRight")

        var source = ""
        for _ in 0..<200 {
            await flush(editor)
            source = editor.latex
            if source != "2" { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(source, #"2\ "#, "The right arrow at the top level must add a space: \(source)")

        var cell = try XCTUnwrap(fixture.view.writingCell)
        for _ in 0..<200 where cell.cursorX <= before.cursorX {
            try await Task.sleep(for: .milliseconds(25))
            cell = try XCTUnwrap(fixture.view.writingCell)
        }
        XCTAssertGreaterThan(cell.cursorX, before.cursorX, "The space must move the writing cell on")
    }

    func test_mathStructureCommit_revisingTheIndexRewrites_theRootInPlace() async throws {
        let fixture = try fixture()
        _ = try commit("√", in: fixture)
        _ = try commit("3", in: fixture, y: 98, height: 8)
        _ = try commit("x", in: fixture)
        let editor = try await editor(in: fixture)
        _ = try await latex(editor) { $0.contains("\\sqrt[3]{x}") }

        guard fixture.view.writtenLetters.count == 3 else {
            return XCTFail("Expected root, index and radicand as three letters: \(fixture.view.writtenLetters.map(\.displayed))")
        }
        fixture.view.reviseMathLetterForTesting("n", id: fixture.view.writtenLetters[1].id)
        let source = try await latex(editor) { $0.contains("\\sqrt[n]") }
        XCTAssertEqual(source, #"\sqrt[n]{x}"#, "Correcting the index must keep the radicand: \(source)")
    }

    func test_mathStructureCommit_handwrittenSummationLimits_advanceThroughTheEditor() async throws {
        let fixture = try fixture()
        _ = try commit("∑", in: fixture)
        let editor = try await editor(in: fixture)
        var source = try await latex(editor) { $0.hasPrefix("\\sum") }
        XCTAssertTrue(source.hasPrefix("\\sum\\limits"), "A written summation must force its limits over and under: \(source)")

        // Small symbols below the baseline land in the lower limit and share one slot.
        for symbol in ["i", "=", "1"] {
            _ = try commit(symbol, in: fixture, y: 124, height: 8)
        }
        source = try await latex(editor) { $0.contains("_{i=1}") }
        XCTAssertTrue(source.contains("_{i=1}"), "Adjacent limit symbols must share the lower slot: \(source)")

        fixture.view.navigateMathEquation("advance")
        _ = try commit("n", in: fixture, y: 98, height: 8)
        source = try await latex(editor) { $0.contains("^{n}") }
        XCTAssertTrue(source.contains("^{n}"), "Advancing from the lower slot must reach the upper one: \(source)")

        fixture.view.navigateMathEquation("advance")
        _ = try commit("x", in: fixture)
        source = try await latex(editor) { $0.hasSuffix("x") }
        XCTAssertEqual(source, #"\sum\limits_{i=1}^{n}x"#,
                       "Advancing past the upper slot must reach the body: \(source)")
    }

    func test_mathStructureCommit_slashUsesOperandAtCaret() async throws {
        // Compare an explicit closer, an arrow over the auto-closer, and a slash inside it.
        for (input, arrow, numerator) in [("(2x+4)", false, "2x+4"), ("(2x+4", true, "2x+4"),
                                          ("2x", true, "2x"), ("(2x+4", false, "4")] {
            let fixture = try fixture()
            XCTAssertTrue(fixture.view.settings.autoCloseBrackets)
            for label in input { _ = try commit(String(label), in: fixture) }
            if arrow {
                let field = try await editor(in: fixture)
                _ = try await latex(field) { $0.contains(String(input.last!)) }
                fixture.view.navigateMathEquation("right")
            }
            _ = try commit("/", in: fixture, height: 12, width: 8)
            let field = try await editor(in: fixture)
            var source = try await latex(field) { $0.contains("\\frac") }
            let context = "\(input), arrow=\(arrow)"
            if numerator == "4" {
                XCTAssertTrue(source.contains(#"2x+\frac{4}"#), "\(context): \(source)")
            } else {
                XCTAssertTrue(source.hasPrefix("\\frac{\(numerator)}"), "\(context): \(source)")
                _ = try commit("5", in: fixture)
                source = try await latex(field) { $0.contains("{5}") }
                XCTAssertEqual(source, "\\frac{\(numerator)}{5}", context)
            }
        }
    }

    func test_mathStructureCommit_handwrittenLim_opensItsConditionSlot() async throws {
        let recognizer = StructureFunctionRecognizer(result: "lim")
        let fixture = try fixture(recognizer: recognizer)
        for (index, letter) in "lim".enumerated() {
            _ = try commit(String(letter), in: fixture, x: 110 + CGFloat(index) * 11)
        }
        let editor = try await editor(in: fixture)
        var source = try await latex(editor) { $0.contains("\\lim") }
        XCTAssertTrue(source.contains("\\lim_"), "A recognized lim must open its condition slot: \(source)")
        XCTAssertTrue(source.contains("\\to"), "The limit must already name the approach arrow: \(source)")

        // The variable fills the slot before the arrow; the arrow then steps the
        // caret into the approached-value slot, and the value fills it.
        _ = try commit("x", in: fixture, y: 124, height: 8)
        source = try await latex(editor) { $0.contains("\\lim_{x\\to") }
        XCTAssertTrue(source.contains("\\lim_{x\\to"), "The variable must fill below lim: \(source)")

        _ = try commit("→", in: fixture, y: 124, height: 8)
        _ = try commit("0", in: fixture, y: 124, height: 8, width: 4)
        source = try await latex(editor) { $0.contains("\\lim_{x\\to0}") }
        XCTAssertEqual(source, #"\lim_{x\to0}"#, "The limit condition must read variable-to-value: \(source)")
    }

    /// A fast writer's condition ink can commit before the recognizer's `lim` answer
    /// reaches the editor; the condition must still fold into the limit's own slots.
    func test_mathStructureCommit_handwrittenLimitCondition_mayArriveBeforeTheStructure() async throws {
        let recognizer = StructureFunctionRecognizer(result: "lim")
        let fixture = try fixture(recognizer: recognizer)
        for (index, letter) in "lim".enumerated() {
            _ = try commit(String(letter), in: fixture, x: 110 + CGFloat(index) * 11)
        }
        _ = try commit("x", in: fixture, y: 124, height: 8)

        let editor = try await editor(in: fixture)
        var source = try await latex(editor) { $0.contains("\\lim") && $0.contains("x") }
        XCTAssertTrue(source.contains("\\lim_{x"), "The written condition must fold into lim: \(source)")
        XCTAssertFalse(source.contains("_{x}"), "A condition written early must not dangle after lim: \(source)")

        _ = try commit("→", in: fixture, y: 124, height: 8)
        _ = try commit("0", in: fixture, y: 124, height: 8, width: 4)
        source = try await latex(editor) { $0.contains("\\lim_{x\\to0}") }
        XCTAssertEqual(source, #"\lim_{x\to0}"#, "The limit condition must read variable-to-value: \(source)")
    }

    func test_mathStructureCommit_wholeWordLimit_opensItsConditionSlots() async throws {
        let recognizer = StructureFunctionRecognizer(result: "lim")
        let fixture = try fixture(recognizer: recognizer)
        fixture.view.mathGlyphClassifier = try classifier(for: "l")
        let strokes = [
            Stroke(points: [StrokePoint(x: 110, y: 106, t: 0), StrokePoint(x: 110, y: 118, t: 0.1)],
                   color: .black, width: 2),
            Stroke(points: [StrokePoint(x: 110, y: 110, t: 0.2), StrokePoint(x: 145, y: 110, t: 0.3)],
                   color: .black, width: 2),
        ]
        fixture.view.pendingLetter = strokes
        fixture.view.commitPendingLetter(follow: false)
        let editor = try await editor(in: fixture)
        let source = try await latex(editor) { $0.contains("\\lim") }
        XCTAssertTrue(source.contains("\\lim_{"), "Whole-word lim must open its condition: \(source)")
        XCTAssertTrue(source.contains("\\to"), "Whole-word lim must include its approach arrow: \(source)")
    }

    func test_mathStructureCommit_writtenAbs_opensBarsAndKeepsTheArgumentInside() async throws {
        for wholeWord in [false, true] {
            let recognizer = StructureFunctionRecognizer(result: "abs")
            let fixture = try fixture(recognizer: recognizer)
            fixture.view.settings.autoCloseBrackets = false
            if wholeWord {
                fixture.view.mathGlyphClassifier = try classifier(for: "a")
                fixture.view.pendingLetter = [
                    Stroke(points: [StrokePoint(x: 110, y: 106, t: 0), StrokePoint(x: 145, y: 118, t: 0.1)],
                           color: .black, width: 2),
                    Stroke(points: [StrokePoint(x: 110, y: 110, t: 0.2), StrokePoint(x: 145, y: 110, t: 0.3)],
                           color: .black, width: 2),
                ]
                fixture.view.commitPendingLetter(follow: false)
            } else {
                for (index, letter) in "abs".enumerated() {
                    _ = try commit(String(letter), in: fixture, x: 110 + CGFloat(index) * 11)
                }
            }
            let editor = try await editor(in: fixture)
            var source = try await latex(editor) { $0 == "||" }
            XCTAssertEqual(source, "||", "Written abs must open both bars (whole word: \(wholeWord))")
            _ = try commit("x", in: fixture)
            source = try await latex(editor) { $0 == "|x|" }
            XCTAssertEqual(source, "|x|", "The argument must land between the bars")
        }
    }

    func test_mathStructureCommit_sequentialStructureWordsUseRecognized_lettersAtTheNormalCellAdvance() async throws {
        for name in ["abs", "lim"] {
            // No second word recognizer: these letters have already been recognized.
            let fixture = try fixture()
            for letter in name {
                _ = try commit(String(letter), in: fixture)
            }
            let editor = try await editor(in: fixture)
            let source = try await latex(editor) {
                name == "abs" ? $0 == "||" : $0.contains("\\lim_{") && $0.contains("\\to")
            }
            if name == "abs" {
                XCTAssertEqual(source, "||")
            } else {
                XCTAssertTrue(source.contains("\\lim_{") && source.contains("\\to"), source)
            }
        }
    }

    /// Absolute value lives on the `|` label, which the bar class shares with the digit 1.
    /// The suggestion bar is how a written bar is corrected into the delimiter.
    func test_mathStructureCommit_correctedAbsoluteBar_bringsItsCloser() async throws {
        let fixture = try fixture()
        // The bar class reads as the digit; disabling it keeps the later commits from
        // re-revising the corrected delimiter back into a 1.
        fixture.view.mathLineDecoderForTesting = MathLineDecoder(
            languageModel: try XCTUnwrap(MathLanguageModel.bundled),
            lambda: 0, tauSub: 0.8, tauRev: 0.9, disabledLabels: ["1"])
        let bar = try commit("1", in: fixture)
        let editor = try await editor(in: fixture)
        var source = try await latex(editor) { $0 == "1" }
        XCTAssertEqual(source, "1", "The bar class decodes as the digit until corrected: \(source)")

        fixture.view.reviseMathLetterForTesting("|", id: bar.id)
        source = try await latex(editor) { $0.contains("|") }
        XCTAssertEqual(source, "||", "A corrected absolute bar must bring its closing bar: \(source)")

        _ = try commit("x", in: fixture)
        source = try await latex(editor) { $0.contains("|x|") }
        XCTAssertEqual(source, "|x|", "Ink between the bars must stay inside them: \(source)")

        // The closing bar arrives read as a digit; correcting it absorbs the auto bar.
        let closer = try commit("1", in: fixture)
        source = try await latex(editor) { $0.contains("|x1|") }
        XCTAssertEqual(source, "|x1|", "Uncorrected ink must stay between the bars: \(source)")
        fixture.view.reviseMathLetterForTesting("|", id: closer.id)
        source = try await latex(editor) { $0.contains("|x|") && !$0.contains("|x||") }
        XCTAssertEqual(source, "|x|", "The corrected closer must replace the auto bar: \(source)")
    }
}
#endif

final class MathDescenderTests: XCTestCase {
    private let cell = LetterCell(margin: 0, top: 0, height: 100)
    private let likelihoods = ["9": 0.7, "g": 0.2, "q": 0.1]

    func testTailBelowLowerGuideFavoursG() {
        let weighted = MathScript.descenderWeighted(likelihoods, ys: [32, 50, 80], cell: cell)
        XCTAssertGreaterThan(weighted["g"]!, weighted["9"]!)
        XCTAssertEqual(weighted.values.reduce(0, +), 1, accuracy: 1e-9)
    }

    func testStemStoppingAboveGuideKeepsNine() {
        let weighted = MathScript.descenderWeighted(likelihoods, ys: [32, 50, 62], cell: cell)
        XCTAssertGreaterThan(weighted["9"]!, likelihoods["9"]!)
        XCTAssertLessThan(weighted["g"]!, likelihoods["g"]!)
    }

    func testAmbiguousDepthLowInkAndUnrelatedLabelsAreUntouched() {
        XCTAssertEqual(MathScript.descenderWeighted(likelihoods, ys: [32, 72], cell: cell), likelihoods)
        XCTAssertEqual(MathScript.descenderWeighted(likelihoods, ys: [65, 95], cell: cell), likelihoods)
        let noNine = ["g": 0.6, "y": 0.4]
        XCTAssertEqual(MathScript.descenderWeighted(noNine, ys: [32, 90], cell: cell), noNine)
    }
}

final class MathRingTests: XCTestCase {
    private let cell = LetterCell(margin: 0, top: 0, height: 100)
    private let ring = ["0": 0.855, "o": 0.095, "°": 0.05]

    private func weighted(width: CGFloat, height: CGFloat, script: Bool = false,
                          _ likelihoods: [String: Double]? = nil) -> [String: Double] {
        MathScript.ringWeighted(likelihoods ?? ring, extent: CGRect(x: 0, y: 30, width: width, height: height),
                                cell: cell, inScriptLane: script)
    }

    func testShortRoundRingReadsAsO() {
        let w = weighted(width: 22, height: 24)  // Ayush's o: 0.24 tall, aspect ~0.9
        XCTAssertGreaterThan(w["o"]!, w["0"]!)
        XCTAssertEqual(w["o"]! + w["0"]!, 0.95, accuracy: 1e-9)
        XCTAssertEqual(w["°"], 0.05)
    }

    func testTallNarrowRingReadsAsZero() {
        let w = weighted(width: 27, height: 55)  // Ayush's 0: 0.55 tall, aspect ~0.5
        XCTAssertGreaterThan(w["0"]!, ring["0"]!)
        XCTAssertLessThan(w["o"]!, ring["o"]!)
    }

    func testConflictingCuesAndNonRingsAreUntouched() {
        XCTAssertEqual(weighted(width: 50, height: 55), ring)  // round but tall
        XCTAssertEqual(weighted(width: 12, height: 24), ring)  // short but narrow
        XCTAssertEqual(weighted(width: 10, height: 10), ring)  // degree-sized
        let a = ["a": 0.8, "o": 0.1, "0": 0.1]
        XCTAssertEqual(weighted(width: 22, height: 24, a), a)  // top guess is not a ring
        let sureZero = ["0": 0.9, "8": 0.1]
        XCTAssertEqual(weighted(width: 22, height: 24, sureZero), sureZero)  // not the merged 0/o class
    }

    func testScriptLaneUsesShapeOnly() {
        let w = weighted(width: 50, height: 55, script: true)  // round; height ignored in a script
        XCTAssertGreaterThan(w["o"]!, w["0"]!)
    }
}

final class MathStraightStrokeTests: XCTestCase {
    private let cell = LetterCell(margin: 0, top: 0, height: 100)
    private let split = ["1": 0.39, "l": 0.27, ".": 0.14, "|": 0.02]  // a logged stuck stroke

    func testStraightUprightStrokeCommitsAsOne() {
        let line = (0...10).map { CGPoint(x: 50 + CGFloat($0) * 0.8, y: 30 + CGFloat($0) * 3.5) }
        let w = MathScript.straightStrokeWeighted(split, strokes: [line], cell: cell)
        XCTAssertEqual(w["1"]!, 0.80, accuracy: 1e-9)
        XCTAssertNil(w["l"]); XCTAssertNil(w["."])
        XCTAssertEqual(w["|"], 0.02)
    }

    func testCursiveLoopSlashAndDotAreUntouched() {
        let loop = [CGPoint(x: 50, y: 65), CGPoint(x: 60, y: 40), CGPoint(x: 55, y: 30),
                    CGPoint(x: 48, y: 40), CGPoint(x: 52, y: 65), CGPoint(x: 58, y: 62)]
        let slash = [CGPoint(x: 40, y: 65), CGPoint(x: 60, y: 30)]
        let dot = [CGPoint(x: 50, y: 60), CGPoint(x: 50, y: 63)]
        for ink in [loop, slash, dot] {
            XCTAssertEqual(MathScript.straightStrokeWeighted(split, strokes: [ink], cell: cell), split)
        }
        let line = [CGPoint(x: 50, y: 30), CGPoint(x: 50, y: 65)]
        XCTAssertEqual(MathScript.straightStrokeWeighted(split, strokes: [line, line], cell: cell), split)
    }
}
