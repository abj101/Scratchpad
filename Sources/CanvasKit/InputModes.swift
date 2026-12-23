import AppKit

// MARK: - Input mode settings
//
// Phase 2 contract. Every source converts its own coordinates to world space and
// emits PenEvents into a PenEventSink (the ToolController). Nothing downstream
// knows which source sent them.

/// How trackpad/mouse input becomes ink.
public enum InputMode: String, CaseIterable, Codable {
    /// Relative: the cursor moves normally; while the pen key is down, motion draws.
    case pen
    /// Absolute: the whole trackpad maps to the visible canvas region.
    case tablet
    /// Absolute onto a word-sized writing box that advances along a ruled line.
    case write
    /// Write mode's letter cell, but the handwriting only shows in the panel and
    /// is recognized into a text block.
    case scribe

    public var displayName: String {
        switch self {
        case .pen: "Pen"
        case .tablet: "Absolute"
        case .write: "Write"
        case .scribe: "Scribe"
        }
    }

    /// Tablet, Write and Scribe modes share the absolute trackpad source, cursor lock and Esc exit.
    public var usesTabletInput: Bool { self == .tablet || usesLetterCell }

    /// Write and Scribe map the trackpad onto one letter-sized cell shown in the panel.
    public var usesLetterCell: Bool { self == .write || self == .scribe }

    /// Scribe needs a handwriting recognizer (macOS 27+); the other modes always work.
    public var isAvailable: Bool { self != .scribe || HandwritingRecognizers.system() != nil }
}

/// The keyboard key that puts the pen down in Pen and Absolute modes.
public enum PenKey: String, CaseIterable, Codable {
    case space, option, fn

    public var displayName: String {
        switch self {
        case .space: "Space"
        case .option: "Option"
        case .fn: "Fn"
        }
    }
}

/// What happens to recognized text in Write mode. Math is independent.
public enum WritingAssistance: String, CaseIterable, Codable {
    /// Recognized characters as they are; spaces only from the trackpad button.
    case off
    /// Spaces between words and after punctuation. Never changes a letter.
    case spaces
    /// Spaces, capitals, spelling corrections and sentence proofreading.
    case full

    public var displayName: String {
        switch self {
        case .off: "Off"
        case .spaces: "Spaces only"
        case .full: "Spaces and corrections"
        }
    }
}

/// Where letters are written on the trackpad, with the buttons around that area.
public enum WritingHand: String, CaseIterable, Codable {
    /// The area sits bottom right, with Next and Close at the left.
    case left
    /// The whole height, with Next at the left and Close at the top right.
    case center
    /// The area sits bottom left, with Next and Close at the right.
    case right

    public var displayName: String {
        switch self {
        case .left: "Left-handed"
        case .center: "Centered"
        case .right: "Right-handed"
        }
    }
}

/// A two- or three-finger swipe on the trackpad while writing.
public enum WritingSwipe: String, CaseIterable, Codable {
    case twoLeft, twoRight, twoUp, twoDown, threeLeft, threeRight, threeUp, threeDown

    public static let twoFinger: [WritingSwipe] = [.twoLeft, .twoRight, .twoUp, .twoDown]
    public static let threeFinger: [WritingSwipe] = [.threeLeft, .threeRight, .threeUp, .threeDown]

    public var directionName: String {
        switch self {
        case .twoLeft, .threeLeft: "Swipe left"
        case .twoRight, .threeRight: "Swipe right"
        case .twoUp, .threeUp: "Swipe up"
        case .twoDown, .threeDown: "Swipe down"
        }
    }

    /// The swipe of `fingers` fingers along (`dx`, `dy`), y up. Nil for another count or a diagonal.
    init?(fingers: Int, dx: CGFloat, dy: CGFloat) {
        guard fingers == 2 || fingers == 3, max(abs(dx), abs(dy)) >= 1.5 * min(abs(dx), abs(dy)) else { return nil }
        let set = fingers == 2 ? Self.twoFinger : Self.threeFinger
        self = abs(dx) > abs(dy) ? (dx < 0 ? set[0] : set[1]) : (dy > 0 ? set[2] : set[3])
    }
}

/// What a trackpad button or swipe does while writing.
public enum WritingAction: String, CaseIterable, Codable {
    case none, space, delete, newLine, toggleMath, close

    public var displayName: String {
        switch self {
        case .none: "Nothing"
        case .space: "Space / Next"
        case .delete: "Delete"
        case .newLine: "New line"
        case .toggleMath: "Switch text / math"
        case .close: "Close writing"
        }
    }
}

/// Screen-bottom alignment, or a writing panel attached to the note.
public enum WritingPanelPlacement: String, CaseIterable, Codable {
    case left, middle, right, attached

    public var displayName: String { rawValue.capitalized }
}

public enum PenActivation: String, CaseIterable, Codable {
    /// Pen is down while the key is held.
    case hold
    /// Each press flips the pen.
    case toggle

    public var displayName: String {
        switch self {
        case .hold: "Hold"
        case .toggle: "Toggle"
        }
    }
}

public extension InputMode {
    /// Short toolbar hint for keyboard-controlled drawing.
    func hint(penKey: PenKey, activation: PenActivation) -> String? {
        let verb = usesLetterCell ? "write" : "draw"
        let action = activation == .hold ? "Hold \(penKey.displayName) to \(verb)"
                                         : "Press \(penKey.displayName) to toggle pen"
        switch self {
        case .pen: return "\(action) · Esc lifts pen"
        case .tablet: return "\(action) · Esc to exit"
        case .write: return "\(action) · → next word · Return new line · Esc to exit"
        case .scribe: return "\(action) · → or Tab ends a word · Return new line · Delete · Esc to exit"
        }
    }
}

// MARK: - Pen transitions

/// Output of `PenKeyMonitor`, input to every `PenInputSource`.
public enum PenTransition: Equatable {
    /// Pen key pressed (Hold) or toggled on.
    case down
    /// Pen key released (Hold) or toggled off: finish any stroke normally.
    case up
    /// Esc, window/app resigning, or a pen-key/activation change: pen up and
    /// discard any stroke in progress.
    case cancelled
}

// MARK: - Touch samples

/// One touching finger, independent of NSTouch so tablet logic is unit-testable.
public struct TouchSample: Equatable {
    /// Stable per-finger identity (wrap `NSTouch.identity` as `AnyHashable(identity as! NSObject)`).
    public var id: AnyHashable
    /// 0...1 on each axis, origin bottom-left (as `NSTouch.normalizedPosition`).
    public var normalized: CGPoint
    /// Physical trackpad size in points; `.zero` if unknown.
    public var deviceSize: CGSize
    /// The system takes it for a resting thumb or palm.
    public var isResting: Bool

    public init(id: AnyHashable, normalized: CGPoint, deviceSize: CGSize = .zero, isResting: Bool = false) {
        self.id = id; self.normalized = normalized; self.deviceSize = deviceSize; self.isResting = isResting
    }
}

// MARK: - Input source protocol

/// A non-click input source (relative pen, tablet). Owned and driven by
/// `CanvasView`, which forwards pen transitions from its `PenKeyMonitor`.
public protocol PenInputSource: AnyObject {
    /// Receives world-space PenEvents.
    var sink: PenEventSink? { get set }
    /// True between an emitted `.began` and the matching `.ended`/`.cancelled`.
    var isDrawing: Bool { get }

    /// Called when this source becomes the active mode.
    func activate(in view: CanvasView)
    /// Called when leaving this mode or tearing down. Must emit `.cancelled` if
    /// drawing and release every resource it acquired. Idempotent.
    func deactivate()

    /// Pen key state changed.
    func penChanged(_ transition: PenTransition, timestamp: TimeInterval)
    /// Abort any stroke in progress (emits `.cancelled` if drawing); pen state is untouched.
    func cancelStroke(timestamp: TimeInterval)
}
