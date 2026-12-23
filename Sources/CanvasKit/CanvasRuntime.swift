import AppKit

/// Keep the XCTest process isolated from the user's desktop, even before a view has a window.
enum CanvasRuntime {
    static let isHeadless = NSClassFromString("XCTestCase") != nil || ProcessInfo.processInfo.processName == "xctest"
    static let pasteboard = isHeadless ? NSPasteboard.withUniqueName() : NSPasteboard.general
}
