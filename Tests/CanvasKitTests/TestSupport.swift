import AppKit
import XCTest
@testable import CanvasKit

@MainActor
private let configureTestApplication: Void = {
    precondition(CanvasRuntime.isHeadless, "Desktop input must be isolated before creating test windows")
    _ = NSApplication.shared.setActivationPolicy(.prohibited)
}()

// Keep AppKit's responder chain and layout without ever presenting the window.
private final class TestWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
        guard place == .out else { return XCTFail("Tests must not present windows") }
        super.order(place, relativeTo: otherWin)
    }
}

@MainActor
func makeOffscreenWindow(for view: NSView) -> NSWindow {
    _ = configureTestApplication
    let window = TestWindow(contentRect: NSRect(origin: NSPoint(x: -10_000, y: -10_000), size: view.frame.size),
                          styleMask: .borderless, backing: .buffered, defer: false)
    window.alphaValue = 0
    window.ignoresMouseEvents = true
    window.isReleasedWhenClosed = false
    window.hasShadow = false
    window.contentView = view
    return window
}

@MainActor
func waitUntil(timeout: Duration = .seconds(6), file: StaticString = #filePath, line: UInt = #line,
               _ condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now + timeout
    while !condition() {
        guard ContinuousClock.now < deadline else {
            throw TestTimeout(description: "Condition timed out at \(file):\(line)")
        }
        try await Task.sleep(for: .milliseconds(10))
    }
}

private struct TestTimeout: Error, CustomStringConvertible {
    let description: String
}

@MainActor
func flush(_ editor: MathLiveEditorView) async {
    await withCheckedContinuation { continuation in editor.flush { continuation.resume() } }
}
