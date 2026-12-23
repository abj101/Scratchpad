import CoreGraphics

/// Classifies math symbols as body text, superscripts or subscripts by the writing-cell zone they were written in.
enum MathScript {
    enum Role: Equatable {
        case body
        case superscript
        case `subscript`
        /// Middle-zone ink: stay in the current lane (body or whichever script is open).
        case inherit
    }

    /// Writing-cell zones as fractions of the cell height: upper (superscript) above `upperEdge`,
    /// lower (subscript) below `lowerEdge`, body between. The panel draws its dotted lines here too.
    static let upperEdge: CGFloat = 0.3
    static let lowerEdge: CGFloat = 0.7

    /// How far past the lower guide (in cell heights) ink must reach to count as a descender,
    /// and how far above it a tailless glyph must stop. Tuning knobs for real trackpad ink.
    static let descenderReach: CGFloat = 0.06
    static let tailClearance: CGFloat = 0.05
    /// Likelihood multipliers: a descender favours g/q over 9; a stem stopping short favours 9.
    static let descenderBoost = 4.0
    static let tailPenalty = 0.5

    /// Reweights g/q against 9 by whether the ink drops below the lower guide line, which the
    /// size-normalised classifier cannot see. Body-lane ink only; the total likelihood is kept.
    static func descenderWeighted(_ likelihoods: [String: Double], ys: [CGFloat],
                                  cell: LetterCell) -> [String: Double] {
        let tailed: Set<String> = ["g", "q"]
        guard likelihoods["9"] != nil, !tailed.isDisjoint(with: likelihoods.keys),
              let top = ys.min(), let bottom = ys.max(), cell.height > 0 else { return likelihoods }
        let topF = (top - cell.top) / cell.height, bottomF = (bottom - cell.top) / cell.height
        // Ink that starts below the band is subscript-sized, not a body glyph with a tail.
        guard topF < lowerEdge - 0.1 else { return likelihoods }
        let below = bottomF - lowerEdge
        let (tail, nine): (Double, Double) = below >= descenderReach ? (descenderBoost, 1 / descenderBoost)
            : below <= -tailClearance ? (tailPenalty, 1) : (1, 1)
        guard tail != 1 || nine != 1 else { return likelihoods }
        var weighted = likelihoods
        for (label, value) in likelihoods {
            weighted[label] = value * (tailed.contains(label) ? tail : label == "9" ? nine : 1)
        }
        let scale = likelihoods.values.reduce(0, +) / max(weighted.values.reduce(0, +), .leastNonzeroMagnitude)
        return weighted.mapValues { $0 * scale }
    }

    /// 0 vs o cut-offs. Width/height is scale-free; height is a share of the writing cell.
    /// Measured on Ayush's captures: o ≈ 0.23 tall and 0.84–1.0 wide-ratio, 0 ≈ 0.5–0.65 and 0.4–0.55.
    static let roundAspect: CGFloat = 0.7
    static let narrowAspect: CGFloat = 0.6
    static let shortHeight: CGFloat = 0.4
    static let tallHeight: CGFloat = 0.45
    /// Below this height a ring is degree-sized: left to the resolver.
    static let degreeHeight: CGFloat = 0.15
    /// Share of the 0/o mass given to o when the ink reads as o, and to 0 when it reads as 0.
    static let ringOShare = 0.85
    static let ringZeroShare = 0.97

    /// Splits the merged 0/o score by shape and, in the body lane, height in the cell.
    /// Cues that disagree leave the scores alone for the language model to decide.
    static func ringWeighted(_ likelihoods: [String: Double], extent: CGRect, cell: LetterCell,
                             inScriptLane: Bool) -> [String: Double] {
        let zero = likelihoods["0", default: 0], oh = likelihoods["o", default: 0]
        let mass = zero + oh
        let top = likelihoods.max { $0.value < $1.value }?.key
        // Both present means the score came from the merged 0/o class; a model sure of one is left alone.
        guard let top, ["0", "o"].contains(top), likelihoods["0"] != nil, likelihoods["o"] != nil,
              mass >= likelihoods["°", default: 0],
              extent.height > 0, cell.height > 0 else { return likelihoods }
        let heightF = extent.height / cell.height
        guard heightF >= degreeHeight else { return likelihoods }
        let aspect = extent.width / extent.height
        var votes: Set<String> = []
        if aspect >= roundAspect { votes.insert("o") } else if aspect <= narrowAspect { votes.insert("0") }
        if !inScriptLane {
            if heightF <= shortHeight { votes.insert("o") } else if heightF >= tallHeight { votes.insert("0") }
        }
        guard votes.count == 1, let winner = votes.first else { return likelihoods }
        let share = winner == "o" ? ringOShare : ringZeroShare
        var weighted = likelihoods
        weighted[winner] = share * mass
        weighted[winner == "o" ? "0" : "o"] = (1 - share) * mass
        return weighted
    }

    /// A straight stroke bends at most this share of its length and leans at most this run/rise.
    static let straightBend: CGFloat = 0.12
    static let uprightLean: CGFloat = 0.35

    /// One straight, upright stroke is a 1: Ayush writes l cursive, and a tall line is no dot.
    /// Moves l and dot scores to 1 so the split never leaves the stroke below the commit floor.
    static func straightStrokeWeighted(_ likelihoods: [String: Double], strokes: [[CGPoint]],
                                       cell: LetterCell) -> [String: Double] {
        guard strokes.count == 1, let points = strokes.first, let first = points.first, let last = points.last,
              likelihoods["1"] != nil, cell.height > 0 else { return likelihoods }
        let dx = last.x - first.x, dy = last.y - first.y, length = hypot(dx, dy)
        guard length >= degreeHeight * cell.height, abs(dx) <= uprightLean * abs(dy) else { return likelihoods }
        let bend = points.map { abs(($0.x - first.x) * dy - ($0.y - first.y) * dx) / length }.max() ?? 0
        guard bend <= straightBend * length else { return likelihoods }
        var weighted = likelihoods
        for label in ["l", ".", "·"] {
            weighted["1", default: 0] += weighted.removeValue(forKey: label) ?? 0
        }
        return weighted
    }

    /// The zone holding most of the ink's points (ties go to the middle). Marks that are always body
    /// (`.`, `·`, low or raised kinds) count as middle ink, so they stay in the current lane.
    static func zoneRole(ys: [CGFloat], cell: LetterCell, label: String, kind: String) -> Role {
        var up = 0, down = 0, mid = 0
        let body = ["raised", "low"].contains(kind) || ["°", "·", "′", ".", ","].contains(label)
        for y in ys {
            let f = (y - cell.top) / cell.height
            if body { mid += 1 } else if f < upperEdge { up += 1 } else if f > lowerEdge { down += 1 } else { mid += 1 }
        }
        if up > mid, up >= down { return .superscript }
        if down > mid { return .subscript }
        return .inherit
    }
}
