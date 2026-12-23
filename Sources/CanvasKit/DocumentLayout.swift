import AppKit

/// Geometry shared by the flowing document body and its scroll view.
/// Room the floating chrome keeps clear of the writing area, in canvas points. `top` and `left` are
/// where the text may start; `right` and `bottom` are how far in from those edges it must stop.
public struct ChromeInsets: Equatable {
    public var top: CGFloat
    public var left: CGFloat
    public var bottom: CGFloat
    public var right: CGFloat

    public init(top: CGFloat = 0, left: CGFloat = 0, bottom: CGFloat = 0, right: CGFloat = 0) {
        self.top = top
        self.left = left
        self.bottom = bottom
        self.right = right
    }
}

public enum DocumentLayout {
    public static let sideMargin: CGFloat = 28
    /// The text starts right below the window's top band while the formatting bar is closed.
    public static let topInset: CGFloat = FloatingChromeLayout.topZoneHeight
    /// How far the text slides down while the formatting bar is open: the bar and its gap.
    public static let formattingBarDrop: CGFloat = FloatingChromeLayout.formattingBarHeight + FloatingChromeLayout.spacing

    public static func columnWidth(viewportWidth: CGFloat) -> CGFloat {
        max(0, viewportWidth - sideMargin * 2)
    }

    /// Keep the document at least viewport-sized; scrolling begins when content
    /// extends a line below the viewport, avoiding a scroll range for the
    /// document body's empty or single-line baseline height.
    public static func documentHeight(contentBottom: CGFloat, viewportHeight: CGFloat,
                                       bodySize: CGFloat = TextFormatting.bodySize) -> CGFloat {
        let minimumOverflow = bodySize * 1.5
        guard contentBottom > viewportHeight + minimumOverflow else { return max(0, viewportHeight) }
        return max(max(contentBottom, 0), max(viewportHeight, 0))
    }
}
