import AppKit

@MainActor
private let configureTestApplication: Void = {
    _ = NSApplication.shared.setActivationPolicy(.prohibited)
}()

@MainActor
func makeOffscreenWindow(for view: NSView) -> NSWindow {
    _ = configureTestApplication
    let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -10_000, y: -10_000), size: view.frame.size),
                          styleMask: .borderless, backing: .buffered, defer: false)
    window.alphaValue = 0
    window.ignoresMouseEvents = true
    window.isReleasedWhenClosed = false
    window.hasShadow = false
    window.contentView = view
    return window
}
