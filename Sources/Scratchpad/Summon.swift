import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Brings the note window forward from any app, and puts it away again. The note is an ordinary window
/// (other windows go over it, clicking another app moves focus there, the system can tile it) unless it is
/// locked in front: then it floats above other windows on every Space until unlocked.
@MainActor enum Summon {
    /// The note window; registered by the window hook when it attaches.
    static weak var window: NSWindow?
    /// Told when the lock changes, to pulse the ring and show the card; set by the window hook.
    static var onLockChange: ((Bool) -> Void)?

    /// Settings toggle: a note locked in front also shows over other apps' full-screen Spaces.
    static let overFullScreenKey = "showOverFullScreen"
    static var showsOverFullScreen: Bool { UserDefaults.standard.object(forKey: overFullScreenKey) as? Bool ?? true }

    /// Floating above other windows on every Space (hold the band or the summon shortcut, or Window > Toggle Lock to Front).
    private(set) static var isLocked = false

    /// The put-away fade in progress, if any; a show bumps `generation`, so an overtaken fade does not
    /// order the window out when it finishes.
    private static var fadingOut: Int?
    private static var generation = 0
    private static let fade: TimeInterval = 0.16
    /// Above `.floating`, which some full-screen apps (players, presentations) sit over.
    private static let lockedLevel = NSWindow.Level.statusBar

    /// The shortcut and the menu bar icon: put away a note that is in front and focused, otherwise bring it forward.
    static func toggle() {
        guard let window else { return }
        if isInFront(window) { putAway(window) } else { show(window) }
    }

    /// What the shortcut treats as "already up": a locked note floating in view (focused or not), or an
    /// unlocked one that is focused on this Space.
    private static func isInFront(_ window: NSWindow) -> Bool {
        guard window.isVisible, window.isOnActiveSpace, fadingOut == nil else { return false }
        return isLocked || (window.isKeyWindow && NSApp.isActive)
    }

    static func toggleLock() { setLocked(!isLocked) }

    // MARK: Hold to lock

    enum HoldPhase { case began, completed, cancelled }
    /// Told as a hold starts and ends, to light the ring; set by the window hook.
    static var onHold: ((HoldPhase) -> Void)?
    private static var holdTimer: Timer?
    static var isHolding: Bool { holdTimer != nil }

    /// Starts a hold (the band pressed, or the shortcut held); kept for `lockHold`, it toggles the lock.
    static func beginHold() {
        guard holdTimer == nil else { return }
        onHold?(.began)
        let timer = Timer(timeInterval: WindowEdgeBorder.lockHold, repeats: false) { _ in
            MainActor.assumeIsolated {
                holdTimer = nil
                onHold?(.completed)
                toggleLock()
            }
        }
        // Common modes: the title bar's drag loop runs while the band is pressed.
        RunLoop.main.add(timer, forMode: .common)
        holdTimer = timer
    }

    /// Ends a hold early; true if it was still running (so nothing was locked).
    @discardableResult static func cancelHold() -> Bool {
        guard let timer = holdTimer else { return false }
        timer.invalidate()
        holdTimer = nil
        onHold?(.cancelled)
        return true
    }

    /// Whether the note was in front when the shortcut went down: a short press then puts it away.
    private static var shortcutFoundInFront = false
    private static var shortcutHeld = false

    /// The summon shortcut went down: bring the note forward now (so the glow shows), and start a hold.
    static func shortcutDown() {
        guard !shortcutHeld, let window else { return }
        shortcutHeld = true
        shortcutFoundInFront = isInFront(window)
        if !shortcutFoundInFront { show(window) }
        beginHold()
    }

    /// Let go before the lock: a press on a note already in front puts it away.
    static func shortcutUp() {
        guard shortcutHeld else { return }
        shortcutHeld = false
        if cancelHold(), shortcutFoundInFront, let window { putAway(window) }
    }

    static func setLocked(_ locked: Bool) {
        guard let window, locked != isLocked else { return }
        isLocked = locked
        applyBehavior(window)
        if locked { window.orderFrontRegardless() }
        onLockChange?(locked)
    }

    /// Level, Space and full-screen behavior for the current lock state. Re-applied from the window hook,
    /// since SwiftUI's window upkeep resets the collection behavior.
    static func applyBehavior(_ window: NSWindow) {
        let level: NSWindow.Level = isLocked ? lockedLevel : .normal
        if window.level != level { window.level = level }
        // The writing panel floats over the note either way, and with it when locked.
        for child in window.childWindows ?? [] {
            let childLevel: NSWindow.Level = isLocked ? lockedLevel : .floating
            if child.level != childLevel { child.level = childLevel }
        }
        var behavior = window.collectionBehavior
        behavior.subtract([.canJoinAllSpaces, .moveToActiveSpace, .fullScreenPrimary, .fullScreenAuxiliary, .fullScreenNone])
        let overFullScreen = showsOverFullScreen && (isLocked || onFullScreenSpace)
        if isLocked || isArriving {
            // On every Space, so it is on yours without switching (a menu bar click doesn't even activate us).
            behavior.insert(.canJoinAllSpaces)
        } else if !window.styleMask.contains(.fullScreen) {
            // Re-summoned later, it comes to the Space you're on instead of taking you to it.
            behavior.insert(.moveToActiveSpace)
        }
        // Auxiliary to sit over another app's full-screen Space; otherwise a normal window with its own full
        // screen and the green button's tiling.
        behavior.insert(overFullScreen ? .fullScreenAuxiliary : isLocked ? .fullScreenNone : .fullScreenPrimary)
        if window.collectionBehavior != behavior { window.collectionBehavior = behavior }
        // macOS only puts a menu-bar-style (accessory) app's windows over another app's full-screen Space. Fixed
        // rather than switched per summon: changing it right before activating can drop the activation.
        let policy: NSApplication.ActivationPolicy = showsOverFullScreen ? .accessory : .regular
        if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
        levelCompanions()
    }

    // MARK: Settings and Notes

    static func isCompanion(_ other: NSWindow) -> Bool {
        other !== window && other.parent == nil && (other.title == "Notes" || other.title == "Settings")
    }

    /// Open where the user can see it, not left behind on another Space.
    static func isShowing(_ companion: NSWindow) -> Bool { companion.isVisible && companion.isOnActiveSpace }

    /// Opens Settings or Notes in the middle of the note's screen and in front of it, on the current Space
    /// (another app's full-screen one too). One already showing stays where it was dragged.
    static func openCompanion(_ companion: NSWindow) {
        companion.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        if companion.isMiniaturized { companion.deminiaturize(nil) }
        // Not AppKit's `center()`, which sits well above the middle.
        if !isShowing(companion), let area = (window?.screen ?? NSScreen.main)?.visibleFrame {
            companion.setFrameOrigin(NSPoint(x: area.midX - companion.frame.width / 2, y: area.midY - companion.frame.height / 2))
        }
        companion.level = companionLevel
        companion.makeKeyAndOrderFront(nil)
    }

    /// One above the note and its writing panel, so clicking the note never buries Settings or Notes.
    private static var companionLevel: NSWindow.Level {
        NSWindow.Level((isLocked ? lockedLevel : .floating).rawValue + 1)
    }

    /// Re-applied as the lock changes and the app comes and goes: behind another app, an unlocked note's
    /// companions drop back to just above the note instead of floating over that app.
    static func levelCompanions() {
        let floats = isLocked || NSApp.isActive
        for companion in NSApp.windows where isCompanion(companion) {
            // Notes hides itself behind another app, so it never needs to drop back.
            let level = floats || companion.hidesOnDeactivate ? companionLevel : .normal
            guard companion.level != level else { continue }
            companion.level = level
            if level == .normal, companion.isVisible, let window, window.isVisible {
                companion.order(.above, relativeTo: window.windowNumber)
            }
        }
    }

    /// Set while a summon brings the note onto the current Space: it joins every Space for a moment, then
    /// settles on the one you're on.
    private static var isArriving = false
    /// The note was last summoned onto another app's full-screen Space.
    private static var onFullScreenSpace = false

    /// Another app fills a screen on the current Space: an on-screen, normal-level window the size of a screen.
    private static func activeSpaceIsFullScreen() -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return false }
        let me = ProcessInfo.processInfo.processIdentifier
        let screens = NSScreen.screens.map(\.frame.size)
        return list.contains { info in
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  (info[kCGWindowOwnerPID as String] as? pid_t) != me,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds) else { return false }
            return screens.contains(rect.size)
        }
    }

    static func show(_ window: NSWindow) {
        generation += 1
        fadingOut = nil
        if window.isMiniaturized { window.deminiaturize(nil) }
        onFullScreenSpace = activeSpaceIsFullScreen()
        isArriving = true
        applyBehavior(window)
        let appearing = !window.isVisible || window.alphaValue < 1
        if !window.isVisible { setAlpha(0, window) }
        SummonStatusItem.setInUse(true)
        NSApp.unhide(nil)
        // In front even if macOS holds back activation (another app keeps focus until it yields).
        window.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)
        if appearing { animate(1, window) }
        // Re-raise onto this Space once the window is in (SwiftUI's upkeep can reset the behavior as it orders
        // in), then let it settle here: no longer on every Space unless locked.
        let id = generation
        for delay in [0.05, 0.3, 0.6] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                MainActor.assumeIsolated {
                    guard generation == id else { return }
                    if delay == 0.6 { isArriving = false }
                    guard fadingOut == nil, window.isVisible else { return }
                    applyBehavior(window)
                    if delay < 0.6 { window.orderFrontRegardless() }
                }
            }
        }
        guard !NSApp.isActive else { return }
        // Activation lands later, and unhiding hands key to whichever window was key before (Settings or
        // Notes); take it back for the note once the app is active, in one step.
        activeObserver.map(NotificationCenter.default.removeObserver)
        activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    activeObserver.map(NotificationCenter.default.removeObserver)
                    activeObserver = nil
                    if window.isVisible { window.makeKeyAndOrderFront(nil) }
                }
            }
        NSApp.activate()
    }

    private static var activeObserver: NSObjectProtocol?

    /// Another app was activated or the Space changed: re-raise a locked note so it stays in front, and
    /// repaint it, since the canvas layer only redraws on request and comes back black after a Space switch.
    static func keepFront() {
        guard isLocked, let window, window.isVisible, fadingOut == nil else { return }
        // Our own activation needs no re-raise (it flickers the note); another app's, or a Space change, does.
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier,
           window.isOnActiveSpace { return }
        applyBehavior(window)
        window.orderFrontRegardless()
        for w in [window] + (window.childWindows ?? []) { w.contentView.map(redraw) }
    }

    private static func redraw(_ view: NSView) {
        view.needsDisplay = true
        view.subviews.forEach(redraw)
    }

    /// Fades the note out, then hides the app so focus goes back to the app that was in front before.
    /// A lock stays: the note comes back locked.
    static func putAway(_ window: NSWindow) {
        let id = generation
        fadingOut = id
        SummonStatusItem.setInUse(false)
        animate(0, window) {
            guard fadingOut == id else { return }
            fadingOut = nil
            window.orderOut(nil)
            setAlpha(1, window)
            NSApp.hide(nil)
        }
    }

    /// The note and its child windows (the writing panel) together.
    private static func setAlpha(_ alpha: CGFloat, _ window: NSWindow) {
        ([window] + (window.childWindows ?? [])).forEach { $0.alphaValue = alpha }
    }

    private static func animate(_ alpha: CGFloat, _ window: NSWindow, then done: (@MainActor () -> Void)? = nil) {
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = fade
            ctx.timingFunction = CAMediaTimingFunction(name: alpha > 0 ? .easeOut : .easeIn)
            ([window] + (window.childWindows ?? [])).forEach { $0.animator().alphaValue = alpha }
        }, completionHandler: { MainActor.assumeIsolated { done?() } })
    }
}

/// The menu bar icon: a click calls the note window forward.
@MainActor enum SummonStatusItem {
    private static var item: NSStatusItem?
    private static let clicks = Clicks()

    static func install() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "long.text.page.and.pencil", accessibilityDescription: "Scratchpad")
        item.button?.target = clicks
        item.button?.action = #selector(Clicks.clicked)
        self.item = item
        setInUse(false)
    }

    /// Dimmed while the note is put away.
    static func setInUse(_ inUse: Bool) { item?.button?.alphaValue = inUse ? 1 : 0.5 }

    private final class Clicks: NSObject {
        // Next turn of the run loop: shown mid-click, the note is swept away when the full-screen app's
        // menu bar slides back up.
        @MainActor @objc func clicked() { DispatchQueue.main.async { MainActor.assumeIsolated { Summon.toggle() } } }
    }
}

/// Closing the note window with its close button or Cmd-W puts it away instead, so the app keeps running
/// (the menu bar icon and shortcut bring it back). Wraps SwiftUI's window delegate and forwards everything
/// but `windowShouldClose` to it.
@MainActor final class CloseToHide: NSObject, NSWindowDelegate {
    private static var current: CloseToHide?
    private let original: NSWindowDelegate?

    static func install(on window: NSWindow) {
        guard !(window.delegate is CloseToHide) else { return }
        let proxy = CloseToHide(original: window.delegate)
        current = proxy
        window.delegate = proxy
    }

    private init(original: NSWindowDelegate?) {
        self.original = original
        super.init()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        Summon.putAway(sender)
        return false
    }

    override func responds(to aSelector: Selector!) -> Bool {
        super.responds(to: aSelector) || (original?.responds(to: aSelector) ?? false)
    }

    override func forwardingTarget(for aSelector: Selector!) -> Any? { original }
}

/// The global shortcut that calls Scratchpad forward, stored in UserDefaults and set in Settings.
@MainActor enum SummonShortcut {
    private static let keyCodeKey = "summonShortcutKeyCode"
    private static let modifiersKey = "summonShortcutModifiers"
    private static let labelKey = "summonShortcutLabel"
    private static var hotKey: EventHotKeyRef?
    private static var handlerInstalled = false

    /// The shortcut's text, such as "⌃⌥Space"; empty when cleared.
    static var label: String { UserDefaults.standard.string(forKey: labelKey) ?? "" }

    /// Registers the saved shortcut, defaulting to Command-' on first launch (and replacing the old ⌃⌥Space default).
    static func register() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: labelKey) == nil || defaults.string(forKey: labelKey) == "⌃⌥Space" {
            defaults.set(Int(kVK_ANSI_Quote), forKey: keyCodeKey)
            defaults.set(Int(cmdKey), forKey: modifiersKey)
            defaults.set("⌘'", forKey: labelKey)
        }
        if let hotKey { UnregisterEventHotKey(hotKey); self.hotKey = nil }
        guard !label.isEmpty else { return }
        if !handlerInstalled {
            // Pressed and released: a tap summons or puts away, a hold locks (see `Summon.shortcutDown`).
            var specs = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                         EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
            InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
                MainActor.assumeIsolated { pressed ? Summon.shortcutDown() : Summon.shortcutUp() }
                return noErr
            }, 2, &specs, nil, nil)
            handlerInstalled = true
        }
        let id = EventHotKeyID(signature: OSType(0x5350_4b59), id: 1)
        RegisterEventHotKey(UInt32(defaults.integer(forKey: keyCodeKey)), UInt32(defaults.integer(forKey: modifiersKey)),
                            id, GetApplicationEventTarget(), 0, &hotKey)
    }

    /// Saves a new shortcut and registers it. An empty `label` clears it.
    static func set(keyCode: Int = 0, modifiers: Int = 0, label: String) {
        let defaults = UserDefaults.standard
        defaults.set(keyCode, forKey: keyCodeKey)
        defaults.set(modifiers, forKey: modifiersKey)
        defaults.set(label, forKey: labelKey)
        register()
    }

    /// The Carbon modifier bits and display text for a key press with `flags`.
    static func encode(_ flags: NSEvent.ModifierFlags, key: String) -> (modifiers: Int, label: String) {
        var carbon = 0
        var label = ""
        if flags.contains(.control) { carbon |= controlKey; label += "⌃" }
        if flags.contains(.option) { carbon |= optionKey; label += "⌥" }
        if flags.contains(.shift) { carbon |= shiftKey; label += "⇧" }
        if flags.contains(.command) { carbon |= cmdKey; label += "⌘" }
        return (carbon, label + (key == " " ? "Space" : key.uppercased()))
    }
}

/// Settings row: click, then press the new shortcut (it needs a modifier). Esc cancels; Clear turns it off.
struct SummonShortcutRecorder: View {
    @State private var label = SummonShortcut.label
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        LabeledContent("Show Scratchpad") {
            HStack(spacing: 6) {
                Button(recording ? "Press shortcut…" : (label.isEmpty ? "None" : label)) {
                    recording ? stop() : start()
                }
                .frame(minWidth: 110)
                if !label.isEmpty && !recording {
                    Button("Clear") {
                        SummonShortcut.set(label: "")
                        label = ""
                    }
                }
            }
        }
        .help("Brings Scratchpad forward from any app, and puts it away when pressed again")
        .onDisappear(perform: stop)
    }

    private func start() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated {
                if event.keyCode == kVK_Escape { stop(); return nil }
                let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
                guard !flags.isDisjoint(with: [.command, .control, .option]),
                      let key = event.charactersIgnoringModifiers, !key.isEmpty else { return nil }
                let encoded = SummonShortcut.encode(flags, key: key)
                SummonShortcut.set(keyCode: Int(event.keyCode), modifiers: encoded.modifiers, label: encoded.label)
                label = encoded.label
                stop()
                return nil
            }
        }
    }

    private func stop() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
    }
}
