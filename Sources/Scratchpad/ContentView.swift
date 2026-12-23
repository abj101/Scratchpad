import SwiftUI
import AppKit
import Combine
import CanvasKit

private extension CanvasSettings {
    var chromeColorScheme: ColorScheme { backgroundColor.prefersLightForeground ? .dark : .light }
}

struct ContentView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var canvasHandle: CanvasHandle
    @StateObject private var chromeState = WindowChromeState()
    @State private var layoutChangeToken = UUID()

    var body: some View {
        NoteWindowChrome(state: chromeState) { detail }
            // A scrap of paper: opens small, and shrinks small.
            .frame(minWidth: NoteWindow.windowWidth, idealWidth: NoteWindow.windowWidth, maxWidth: .infinity,
                   minHeight: NoteWindow.windowHeight, idealHeight: NoteWindow.windowHeight, maxHeight: .infinity)
            .background(InitialWindowSize(width: NoteWindow.windowWidth, height: NoteWindow.windowHeight))
            .background(AutoHideTrafficLights(state: chromeState))
            .task { appState.start() }
            .onAppear {
                chromeState.toggleSettings = { [appState] in SettingsWindow.toggle(appState: appState) }
                chromeState.rename = { [appState] name in
                    if let url = appState.session?.url { appState.rename(url, to: name) }
                }
                chromeState.newNote = { [appState] in appState.createNote(in: appState.currentFolder) }
                chromeState.libraryView = { [appState] in AnyView(LibraryPopover(appState: appState, library: appState.library)) }
            }
            .alert("Scratchpad", isPresented: errorBinding) {
                Button("OK") {}
            } message: {
                Text(appState.errorMessage ?? "")
            }
    }

    @ViewBuilder private var detail: some View {
        if let session = appState.session {
            CanvasRepresentable(model: session.model, settings: canvasHandle.settings,
                                viewport: session.initialViewport, layout: session.layout,
                                cachedScrollView: session.scrollViews[session.layout]) { scrollView in
                session.scrollView = scrollView
                canvasHandle.scrollView = scrollView
            }
            .id("\(session.id)-\(session.layout.rawValue)-\(layoutChangeToken)")
            .onReceive(session.model.$layout.dropFirst()) { _ in layoutChangeToken = UUID() }
            .canvasGlassBorder()
            // Sits under the chrome so a click anywhere but the color / width menu
            // (including the toolbar it is anchored to) simply closes that menu.
            .overlay { ToolMenuClickCatcher(settings: canvasHandle.settings) }
            // Over the canvas only: the band and ring around it belong to the window (`NoteWindowChrome`).
            .overlay { EdgeToolBar(settings: canvasHandle.settings, handle: canvasHandle) }
            .overlay { FloatingChrome(settings: canvasHandle.settings, handle: canvasHandle) }
            // At the note's bottom, below the writing panel, wherever the panel is placed.
            .navigationTitle(session.name)
        } else {
            Color.clear.navigationTitle("Scratchpad")
        }
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { appState.errorMessage != nil },
                set: { if !$0 { appState.errorMessage = nil } })
    }
}

/// The canvas starts as a square of `side` points, less the title band. The window adds the glass
/// ring around it: a margin on three sides and the band on top.
enum NoteWindow {
    static let side: CGFloat = 240
    static let titleBand: CGFloat = 32
    static var contentHeight: CGFloat { side - titleBand }
    static var windowWidth: CGFloat { side + 2 * WindowEdgeBorder.margin }
    static var windowHeight: CGFloat { contentHeight + WindowEdgeBorder.margin + WindowEdgeBorder.topBand }
}

/// Sizes the window once, the first time this version runs: the window had been
/// restored at its old full-screen-ish size, which isn't a scrap of paper. After
/// that, the size is whatever the user last left it at.
private struct InitialWindowSize: NSViewRepresentable {
    let width: CGFloat
    let height: CGFloat

    func makeNSView(context: Context) -> NSView { SizerView(size: NSSize(width: width, height: height)) }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class SizerView: NSView {
        private static let key = "initialWindowSize.v7"
        let size: NSSize

        init(size: NSSize) {
            self.size = size
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            // Remembers the size (and position) the window was last closed at.
            window.setFrameAutosaveName("MainWindow")
            // SwiftUI applies its own frame just after the window appears; go after it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                guard let self, let window = self.window else { return }
                // The minimum is the square, so the note can't narrow past what its height can follow.
                window.contentMinSize = self.size
                guard !UserDefaults.standard.bool(forKey: Self.key) else { return }
                UserDefaults.standard.set(true, forKey: Self.key)
                window.setContentSize(self.size)
                window.center()
            }
        }
    }
}

/// Shared show/hide for the panel that drops under the tool bar. The color / width
/// menu and the text formatting bar swap places, so both use this and a single
/// animation curve to read as one cross-fade instead of two mismatched moves.
private extension AnyTransition {
    static var floatingPanel: AnyTransition { .opacity.combined(with: .offset(y: -8)) }
}

/// The canvas edge the tool bar sits on. The bar, its labels and the panels beside it all follow it.
enum ToolEdge: String {
    case top, bottom, left, right

    init(stored: String) { self = ToolEdge(rawValue: stored) ?? .top }
    var isVertical: Bool { self == .left || self == .right }
}

private struct ToolEdgeKey: EnvironmentKey {
    static let defaultValue = ToolEdge.top
}

extension EnvironmentValues {
    /// Set by the tool bar and the floating panels so every piece of chrome lays itself out for its edge.
    var toolEdge: ToolEdge {
        get { self[ToolEdgeKey.self] }
        set { self[ToolEdgeKey.self] = newValue }
    }
}

/// Everything floating over the canvas: the find bar, and the color / width menu or the text
/// formatting bar, which sit beside the tool bar on whichever canvas edge it is on.
struct FloatingChrome: View {
    @ObservedObject var settings: CanvasSettings
    let handle: CanvasHandle
    @AppStorage("toolbarEdge") private var storedEdge = "left"
    @AppStorage("showToolbarShortcutLabels") private var showsLabels = false
    /// Thickness of the tool bar's strip along its edge: the 28 pt icons with 8 pt around them,
    /// plus the shortcut label beside or under each icon when those are shown.
    private var toolZone: CGFloat { showsLabels ? 56 : 44 }

    private var edge: ToolEdge { ToolEdge(stored: storedEdge) }
    private var findExtra: CGFloat {
        settings.find.isVisible ? FloatingChromeLayout.findBarHeight + FloatingChromeLayout.spacing : 0
    }

    var body: some View {
        ZStack {
            FindBar(find: settings.find, handle: handle, settings: settings)
                // Below the tool bar on a top edge; clear of the title band on the others.
                .padding(.top, FloatingChromeLayout.topPadding + (edge == .top ? toolZone : 0))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            panel
                .environment(\.toolEdge, edge)
                .background(ArrowCursorRegion())
                .padding(panelInsets)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: panelAlignment)
        }
        .environment(\.colorScheme, settings.chromeColorScheme)
        .animation(.spring(duration: 0.32, bounce: 0.12), value: settings.isEditingText)
        .animation(.spring(duration: 0.32, bounce: 0.12), value: settings.isTextOptionsOpen)
        .animation(.easeInOut(duration: 0.2), value: settings.tool)
        .animation(.easeInOut(duration: 0.15), value: settings.find.isVisible)
        // Same spring as the formatting bar it swaps with, so the two panels move
        // together rather than one snapping while the other eases.
        .animation(.spring(duration: 0.32, bounce: 0.12), value: settings.toolMenu)
        .onAppear { reportChrome() }
        .onChange(of: reserve) { reportChrome() }
    }

    @ViewBuilder private var panel: some View {
        if let menu = settings.toolMenu {
            FloatingToolMenuView(settings: settings, menu: menu)
                .id(menu)
                .transition(.floatingPanel)
        } else if formattingBarShown {
            FormattingBar(settings: settings, handle: handle)
                .transition(.floatingPanel)
        }
    }

    /// Centred on the bar's own axis, so a side panel lines up with a side bar and a top or
    /// bottom panel with a top or bottom bar.
    private var panelAlignment: Alignment {
        switch edge {
        case .top: .top
        case .bottom: .bottom
        case .left: .leading
        case .right: .trailing
        }
    }

    /// Just outside the tool bar's zone, on the canvas side; a margin on the other sides.
    private var panelInsets: EdgeInsets {
        let margin = FloatingChromeLayout.topPadding
        let beside = toolZone + 4
        switch edge {
        case .top: return EdgeInsets(top: margin + beside + findExtra, leading: margin, bottom: margin, trailing: margin)
        case .bottom: return EdgeInsets(top: margin, leading: margin, bottom: beside, trailing: margin)
        case .left: return EdgeInsets(top: margin + findExtra, leading: beside, bottom: margin, trailing: margin)
        case .right: return EdgeInsets(top: margin + findExtra, leading: margin, bottom: margin, trailing: beside)
        }
    }

    private var formattingBarShown: Bool {
        settings.toolMenu == nil
            && (settings.isTextOptionsOpen || (settings.isEditingText && settings.showTextOptionsWhileEditing))
    }

    /// What the writing area keeps clear of the chrome, in the canvas's coordinates. It follows the tool
    /// bar only, and only while the bar is showing: a top or left bar pushes the text in, and a right or
    /// bottom bar narrows the column or lifts the page's end. The menus and panels never change it.
    private var reserve: ChromeInsets {
        let gap = FloatingChromeLayout.spacing / 2
        let bar = settings.isToolBarShown ? toolZone + gap : 0
        switch edge {
        case .top:
            // The find bar hangs under the top bar, so it sets the room while it is open.
            let find = settings.find.isVisible ? FloatingChromeLayout.topPadding + toolZone + FloatingChromeLayout.findBarHeight + gap : 0
            return ChromeInsets(top: max(bar, find))
        case .left:
            return ChromeInsets(left: bar)
        case .right:
            return ChromeInsets(right: bar)
        case .bottom:
            return ChromeInsets(bottom: bar)
        }
    }

    private func reportChrome() {
        handle.scrollView?.canvasView.setChromeInsets(reserve)
    }
}


/// Catches clicks outside the floating color / width menu and closes it. Placed
/// beneath the chrome, so clicking the toolbar (or the menu's own badge) still
/// works normally. The text formatting bar is intentionally not covered.
private struct ToolMenuClickCatcher: View {
    @ObservedObject var settings: CanvasSettings

    var body: some View {
        if settings.toolMenu != nil {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture {
                    settings.toolMenu = nil
                }
        }
    }
}

/// In-note Find (⌘F): query field, "n of m", previous / next, close.
/// Return = next, Shift-Return = previous, Esc closes.
private struct FindBar: View {
    @ObservedObject var find: FindModel
    let handle: CanvasHandle
    @ObservedObject var settings: CanvasSettings
    @FocusState private var focused: Bool

    private var canvas: CanvasView? { handle.scrollView?.canvasView }

    var body: some View {
        if find.isVisible {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Find in note", text: $find.query)
                    .textFieldStyle(.plain)
                    .scratchpadWritingToolsAffordance(enabled: settings.writingToolsEnabled)
                    .frame(width: 150)
                    .focused($focused)
                    .help("Find in note (⌘F)")
                    .onKeyPress(.return) {
                        if NSEvent.modifierFlags.contains(.shift) { canvas?.findPrevious() } else { canvas?.findNext() }
                        return .handled
                    }
                    .onExitCommand { canvas?.hideFind() }
                Text(find.status)
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 54, alignment: .trailing)
                ToolButton(symbol: "chevron.up", help: "Previous (⇧⌘G)", isOn: false) { canvas?.findPrevious() }
                    .disabled(find.count == 0)
                ToolButton(symbol: "chevron.down", help: "Next (⌘G)", isOn: false) { canvas?.findNext() }
                    .disabled(find.count == 0)
                ToolButton(symbol: "xmark", help: "Close (Esc)", isOn: false) { canvas?.hideFind() }
            }
            .padding(.leading, 12)
            .padding(.trailing, 6)
            .frame(height: FloatingChromeLayout.findBarHeight)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().stroke(Color.primary.opacity(0.08), lineWidth: 1))
            .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
            .transition(.opacity.combined(with: .offset(y: -6)))
            .onAppear { focused = true }
            .onChange(of: find.focusToken) { focused = true }
        }
    }
}

extension CanvasSettings {
    /// The pen color applies to text: in Writing mode or while editing text.
    var colorsText: Bool { inputMode.usesLetterCell || isEditingText }
}

extension View {
    func canvasGlassBorder() -> some View { modifier(CanvasGlassBorder()) }

    @ViewBuilder
    func scratchpadWritingToolsAffordance(enabled: Bool) -> some View {
        if #available(macOS 15.4, *) {
            writingToolsAffordanceVisibility(enabled ? .automatic : .hidden)
        } else {
            self
        }
    }
}

/// The canvas's outline, concentric with the window's corners (see `NoteWindowChrome`): the writing
/// surface clipped 2 pt inside it, with native glass showing in that rim.
private struct CanvasGlassBorder: ViewModifier {
    @Environment(\.canvasCornerRadius) private var radius

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if #available(macOS 26, *) {
            content.modifier(CanvasInnerClip()).glassEffect(.regular, in: shape)
        } else {
            content.clipShape(shape)
        }
    }
}

/// The writing surface's own clip: 2 pt inside the canvas outline, its corners concentric with it.
private struct CanvasInnerClip: ViewModifier {
    @Environment(\.canvasCornerRadius) private var radius

    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content.clipShape(RoundedRectangle(cornerRadius: max(0, radius - 2), style: .continuous)).padding(2)
        } else {
            content.clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
    }
}

/// Tools, the Writing mode and the stroke options, as bare icons on the canvas edge.
/// One divider splits the tools from the options; everything else is spaced evenly.
struct ToolBar: View {
    @ObservedObject var settings: CanvasSettings
    let edge: ToolEdge

    private var isWriting: Bool { settings.inputMode.usesLetterCell }

    /// Writing mode runs the Pen tool underneath, but it is its own choice: while
    /// it is on, only the Writing button reads as selected.
    private func isSelected(_ tool: Tool) -> Bool { !isWriting && settings.tool == tool }

    var body: some View {
        let vertical = edge.isVertical
        // A side bar of seven icons must fit between the window's rounded corners, so it packs edge to edge.
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        layout {
            ToolButton(symbol: "cursorarrow", help: "Select (1)", shortcut: "1", isOn: isSelected(.pointer)) { settings.selectTool(.pointer) }
            ToolButton(symbol: "pencil.tip", help: "Pen (2)", shortcut: "2", isOn: isSelected(.pen)) { settings.toggleTool(.pen) }
            ToolButton(symbol: "eraser", help: "Eraser (3)", shortcut: "3", isOn: isSelected(.eraser)) { settings.toggleTool(.eraser) }
            ToolButton(symbol: "pencil.line", help: "Writing mode (4)", shortcut: "4", isOn: isWriting) { settings.toggleWritingMode() }

            Divider().frame(width: vertical ? 18 : nil, height: vertical ? nil : 18)

            ToolButton(symbol: "textformat", help: "Text options (Q)", shortcut: "Q", isOn: settings.isTextOptionsOpen) { settings.isTextOptionsOpen.toggle() }
            StrokeBadge(settings: settings, menu: .color)
            StrokeBadge(settings: settings, menu: .width)
        }
        .environment(\.toolEdge, edge)
    }
}

/// The tool bar on the canvas edge chosen in Settings (top, bottom, left or right), faded in while
/// the pointer is near that edge or a color / width menu or the text options are open. No backing: bare icons.
private struct EdgeToolBar: View {
    @ObservedObject var settings: CanvasSettings
    let handle: CanvasHandle
    @AppStorage("toolbarEdge") private var storedEdge = "left"
    @AppStorage("alwaysShowTools") private var alwaysShowTools = false
    @AppStorage("showToolbarShortcutLabels") private var showsLabels = false
    @State private var near = false
    @State private var hideWork: DispatchWorkItem?

    /// Hover zone thickness across the edge.
    private static let zone: CGFloat = 44

    /// The bar's strip along its edge, labels included (matches `FloatingChrome.toolZone`).
    private var toolZone: CGFloat { showsLabels ? 56 : 44 }

    private var edge: ToolEdge { ToolEdge(stored: storedEdge) }
    private var shown: Bool { alwaysShowTools || near || settings.toolMenu != nil || settings.isTextOptionsOpen }
    private var alignment: Alignment {
        switch edge {
        case .right: .trailing
        case .bottom: .bottom
        case .top: .top
        case .left: .leading
        }
    }

    /// Shows at once; hides after a pause, so a brief slip off the edge doesn't snatch the bar away.
    private func setNear(_ on: Bool) {
        hideWork?.cancel()
        if on { near = true; return }
        let work = DispatchWorkItem { near = false }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
    }

    var body: some View {
        ToolBar(settings: settings, edge: edge)
            .padding((Self.zone - 28) / 2)
            .focusable(false) // never take keyboard focus from the canvas, which needs the pen key
            // Reveal and cursor zones follow the tools, with the same gap on every side.
            .background { if shown { ArrowCursorRegion() } }
            .opacity(shown ? 1 : 0)
            .allowsHitTesting(shown)
            .background(HoverRegion(reach: { handle.scrollView?.canvasView.toolCursorRadius ?? 0 }) { setNear($0) })
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
            .background(alignment: alignment) {
                ToolBarBackdrop(edge: edge, zone: toolZone, color: Color(nsColor: settings.backgroundColor.nsColor), shown: shown)
            }
            .environment(\.colorScheme, settings.chromeColorScheme)
            .animation(.easeInOut(duration: 0.25), value: shown)
            .onAppear { settings.isToolBarShown = shown }
            .onChange(of: shown) { settings.isToolBarShown = shown }
            // Entering Writing mode warps and locks the pointer, so no exit event ever arrives: drop the
            // hover state by hand or the bar stays stuck on.
            .onChange(of: settings.inputMode) {
                hideWork?.cancel()
                near = false
                // The click on the bar may have moved focus off the canvas, which the pen key and trackpad need.
                DispatchQueue.main.async {
                    if let canvas = handle.scrollView?.canvasView { canvas.window?.makeFirstResponder(canvas) }
                }
            }
    }
}

/// The strip under a shown tool bar: solid in the note's own colour, so the bar never shows the text
/// through it, fading out over a short run so text that scrolls under the bar dissolves into it. It is
/// clipped to the note's own outline, so it never reaches past the rounded edge of the canvas.
private struct ToolBarBackdrop: View {
    let edge: ToolEdge
    let zone: CGFloat
    let color: Color
    let shown: Bool

    private static let fade: CGFloat = 12

    var body: some View {
        let length = zone + Self.fade
        let fill = LinearGradient(
            stops: [.init(color: color, location: zone / length), .init(color: color.opacity(0), location: 1)],
            startPoint: start, endPoint: end)
        // Fills the window, so the clip below matches the canvas outline, then pins the strip to its edge.
        ZStack(alignment: placement) {
            Rectangle()
                .fill(fill)
                .frame(width: edge.isVertical ? length : nil, height: edge.isVertical ? nil : length)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: placement)
        // Clip, then inset: the same order and shape as `canvasGlassBorder`, so the strip ends exactly
        // at the canvas's rounded corners instead of spilling into the glass rim around them.
        .modifier(CanvasInnerClip())
        .opacity(shown ? 1 : 0)
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.25), value: shown)
    }

    private var placement: Alignment {
        switch edge {
        case .top: .top
        case .bottom: .bottom
        case .left: .leading
        case .right: .trailing
        }
    }

    /// From the bar's edge out toward the note.
    private var start: UnitPoint {
        switch edge {
        case .top: .top
        case .bottom: .bottom
        case .left: .leading
        case .right: .trailing
        }
    }

    private var end: UnitPoint {
        switch edge {
        case .top: .bottom
        case .bottom: .top
        case .left: .trailing
        case .right: .leading
        }
    }
}

/// A tool's icon with its shortcut below it on a top or bottom bar, and on the window-edge side of it
/// on a side bar: left of the icon on a left bar, right of it on a right bar.
private struct ToolIconLabel<Icon: View>: View {
    @Environment(\.toolEdge) private var edge
    let label: String?
    @ViewBuilder let icon: () -> Icon

    var body: some View {
        let labelFirst = edge == .left
        let layout = edge.isVertical ? AnyLayout(HStackLayout(spacing: 2)) : AnyLayout(VStackLayout(spacing: 2))
        layout {
            if labelFirst { labelText }
            icon()
            if !labelFirst { labelText }
        }
    }

    @ViewBuilder private var labelText: some View {
        if let label {
            Text(label)
                .font(.system(size: 7, weight: .regular))
                .foregroundStyle(Color.primary.opacity(0.55))
                .fixedSize()
                // A fixed cross-axis size keeps the bar's thickness the same for every label.
                .frame(width: edge.isVertical ? 10 : nil, height: edge.isVertical ? nil : 10)
                .accessibilityHidden(true)
        }
    }
}

private struct ToolButton: View {
    let symbol: String
    let help: String
    var shortcut: String? = nil
    let isOn: Bool
    let action: () -> Void
    @State private var hovering = false
    @AppStorage("showToolbarShortcutLabels") private var showsLabel = false

    var body: some View {
        Button(action: action) {
            ToolIconLabel(label: showsLabel ? shortcut : nil) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(isOn ? Color.white : Color.primary.opacity(0.75))
                    .frame(width: 28, height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(isOn ? Color.accentColor : (hovering ? Color.primary.opacity(0.08) : .clear))
                    )
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
    }
}

/// Toolbar values show as whole numbers; the value underneath keeps its precision.
private extension Double {
    var compactLabel: String { String(Int(rounded())) }
}

private struct AnimatedNumber: View {
    let value: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Text(value.compactLabel)
            .monospacedDigit()
            .contentTransition(.numericText(value: value))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: value)
    }
}

/// Color and width stay available regardless of the selected tool.
private struct StrokeBadge: View {
    @ObservedObject var settings: CanvasSettings
    let menu: FloatingToolMenu
    @State private var hovering = false
    @AppStorage("showToolbarShortcutLabels") private var showsLabel = false

    var body: some View {
        let isOn = settings.toolMenu == menu
        Button { settings.toggleToolMenu(menu) } label: {
            ToolIconLabel(label: showsLabel ? (menu == .color ? "W" : "E") : nil) {
                VStack(spacing: 3) {
                    if menu == .color, settings.colorsText {
                        // Writing mode: the color is the text color, so show a letter in it.
                        Image(systemName: "character")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(Color(nsColor: settings.color.nsColor))
                            .shadow(color: isOn ? .white : .primary.opacity(0.25), radius: 0.5)
                    } else if menu == .color {
                        Circle()
                            .fill(Color(nsColor: settings.color.nsColor))
                            .frame(width: 16, height: 16)
                            .overlay(Circle().stroke(isOn ? Color.white : Color.primary.opacity(0.15), lineWidth: isOn ? 1.5 : 0.5))
                    } else {
                        AnimatedNumber(value: settings.width)
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundStyle(isOn ? Color.white : Color.secondary)
                        Capsule()
                            .fill(isOn ? Color.white : Color(nsColor: settings.color.nsColor))
                            .frame(width: 20, height: 1 + settings.widthPreviewFraction * 5)
                            .overlay(Capsule().stroke(Color.white, lineWidth: 0))
                    }
                }
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(isOn ? Color.accentColor : (hovering ? Color.primary.opacity(0.08) : .clear))
                )
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .background {
            if menu == .width {
                ScrollStepRegion { delta, precise in settings.adjustWidthForScroll(delta: delta, precise: precise) }
            }
        }
        .help(menu == .color ? "Color (W)" : "Width (E) · Hold E and scroll to adjust")
    }
}

/// Native cursor rectangles keep controls independent of canvas redraws and hover animations.
private struct ArrowCursorRegion: NSViewRepresentable {
    func makeNSView(context: Context) -> ArrowCursorView { ArrowCursorView() }
    func updateNSView(_ view: ArrowCursorView, context: Context) {}
}

/// Reports the pointer entering and leaving its bounds without intercepting clicks.
/// SwiftUI's `onHover` never fires over a `Menu`'s label (the menu's own control
/// swallows it), so the style and size controls track the pointer with a real
/// `NSTrackingArea` instead.
private struct HoverRegion: NSViewRepresentable {
    var reach: (() -> CGFloat)? = nil
    let onChange: (Bool) -> Void

    func makeNSView(context: Context) -> RegionView { RegionView(reach: reach, onChange: onChange) }
    func updateNSView(_ view: RegionView, context: Context) {
        view.reach = reach
        view.onChange = onChange
        if reach != nil {
            DispatchQueue.main.async { [weak view] in view?.checkProximity() }
        }
    }

    final class RegionView: NSView {
        var onChange: (Bool) -> Void
        private var area: NSTrackingArea?
        private var inside = false
        var reach: (() -> CGFloat)?
        private var monitor: Any?

        init(reach: (() -> CGFloat)?, onChange: @escaping (Bool) -> Void) {
            self.reach = reach
            self.onChange = onChange
            super.init(frame: .zero)
            if reach != nil {
                monitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .mouseEntered, .mouseExited, .scrollWheel, .magnify]) { [weak self] event in
                    self?.checkProximity()
                    return event
                }
            }
        }
        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }

        func checkProximity() {
            guard let window, let content = window.contentView, let reach else { return }
            let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            let radius = reach()
            let region = bounds.insetBy(dx: -radius, dy: -radius)
            let inWindow = content.bounds.contains(content.convert(window.mouseLocationOutsideOfEventStream, from: nil))
            report(window.isKeyWindow && inWindow && region.contains(point))
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
        /// Clicks belong to the control this sits behind.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let area { removeTrackingArea(area) }
            let area = NSTrackingArea(rect: .zero,
                                      options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                      owner: self, userInfo: nil)
            addTrackingArea(area)
            self.area = area
        }
        override func mouseEntered(with event: NSEvent) {
            if reach != nil { checkProximity() } else { report(true) }
        }
        override func mouseExited(with event: NSEvent) {
            if reach != nil { checkProximity() } else { report(false) }
        }

        private func report(_ value: Bool) {
            guard inside != value else { return }
            inside = value
            onChange(value)
        }
    }
}

/// Observe wheel input over a control without intercepting its clicks or forwarding
/// scroll to the canvas. `step` gets the vertical delta and whether it is precise.
private struct ScrollStepRegion: NSViewRepresentable {
    let step: (Double, Bool) -> Void
    func makeNSView(context: Context) -> ScrollView { ScrollView(step: step) }
    func updateNSView(_ view: ScrollView, context: Context) { view.step = step }

    final class ScrollView: NSView {
        var step: (Double, Bool) -> Void
        private var monitor: Any?
        init(step: @escaping (Double, Bool) -> Void) {
            self.step = step
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, let window = self.window, event.window === window,
                      self.bounds.contains(self.convert(event.locationInWindow, from: nil)),
                      abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX) else { return event }
                self.step(Double(event.scrollingDeltaY), event.hasPreciseScrollingDeltas)
                return nil
            }
        }
    }
}

/// Closes the floating color / width menu on Escape. Attached to the menu itself,
/// so it only exists while the menu is shown; the text formatting bar is unaffected.
private struct EscapeDismissMonitor: NSViewRepresentable {
    let onDismiss: () -> Void

    func makeNSView(context: Context) -> MonitorView { MonitorView(onDismiss: onDismiss) }
    func updateNSView(_ view: MonitorView, context: Context) { view.onDismiss = onDismiss }

    final class MonitorView: NSView {
        var onDismiss: () -> Void
        private var monitor: Any?

        init(onDismiss: @escaping () -> Void) {
            self.onDismiss = onDismiss
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        /// Never intercept clicks; only watches keys.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, event.window === self.window,
                      event.keyCode == PenKeyMonitor.escapeKeyCode else { return event }
                self.onDismiss()
                return nil
            }
        }
        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
}

private struct FloatingToolMenuView: View {
    @ObservedObject var settings: CanvasSettings
    let menu: FloatingToolMenu
    @Environment(\.toolEdge) private var edge

    @State private var selectedColorSlot: Int?

    /// Every color row shares these columns, so swatches, saved slots and the code rows' dots line up.
    private static let columns = 5

    private var panelWidth: CGFloat {
        switch (menu, edge.isVertical) {
        case (.color, _): 180
        case (.width, false): 200
        case (.width, true): 84
        }
    }

    /// The width slider runs up the panel beside a side bar, with the pen preview standing beside it.
    private var verticalWidth: some View {
        VStack(spacing: 6) {
            AnimatedNumber(value: settings.width)
                .monospacedDigit().foregroundStyle(.secondary)
            HStack(spacing: 8) {
                VerticalSlider(value: $settings.width, range: CanvasSettings.widthRange)
                    .frame(width: 22, height: 110)
                    .help("Pen width ([ / ])")
                Capsule()
                    .fill(Color(nsColor: settings.color.nsColor))
                    .frame(width: 1 + settings.widthPreviewFraction * 21)
                    .frame(width: 22, height: 110)
            }
        }
    }

    private var editingColor: Binding<RGBA> {
        Binding(get: {
            selectedColorSlot.flatMap { settings.savedColors[$0] } ?? settings.color
        }, set: { value in
            if let slot = selectedColorSlot { settings.savedColors[slot] = value }
            settings.color = value
        })
    }

    private static let colors: [(name: String, color: RGBA)] = [
        ("Black", .black), ("Blue", .blue), ("Red", .red), ("Green", .green), ("Orange", .orange),
        ("Gray", RGBA(r: 0.5, g: 0.5, b: 0.5)), ("Purple", RGBA(r: 0.55, g: 0.3, b: 0.75)),
        ("Pink", RGBA(r: 0.9, g: 0.35, b: 0.6)), ("Yellow", RGBA(r: 0.95, g: 0.8, b: 0.2)),
        ("White", RGBA(r: 1, g: 1, b: 1)),
    ]

    private var content: some View {
        VStack(alignment: .leading, spacing: 6) {
            if menu == .color {
                Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                    ColorCodeRow(title: "Color", showsTitle: false, color: editingColor,
                                 submitHelp: selectedColorSlot == nil
                                    ? "Hex or RGB (Return to apply)"
                                    : "Hex or RGB (Return to save this slot)",
                                 focusOnAppear: selectedColorSlot != nil, resetKey: selectedColorSlot,
                                 symbol: settings.colorsText ? "character" : "scribble.variable")
                    ForEach(Array(stride(from: 0, to: Self.colors.count, by: Self.columns)), id: \.self) { start in
                        GridRow {
                            ForEach(Self.colors[start..<min(start + Self.columns, Self.colors.count)], id: \.name) { swatch in
                                Button {
                                    selectedColorSlot = nil
                                    settings.color = swatch.color
                                } label: {
                                    Circle()
                                        .fill(Color(nsColor: swatch.color.nsColor))
                                        .frame(width: 16, height: 16)
                                        .overlay(Circle().stroke(Color.primary.opacity(0.12), lineWidth: 0.5))
                                        .overlay(Circle().stroke(settings.color == swatch.color ? Color.primary.opacity(0.5) : .clear, lineWidth: 1.5).padding(-3))
                                        .frame(maxWidth: .infinity)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help(swatch.name)
                                .accessibilityLabel(swatch.name)
                                .accessibilityAddTraits(settings.color == swatch.color ? [.isSelected] : [])
                            }
                        }
                    }
                    GridRow {
                        ForEach(0..<CanvasSettings.savedColorSlotCount, id: \.self) { slot in
                            Button {
                                selectedColorSlot = slot
                                if let color = settings.savedColors[slot] { settings.color = color }
                            } label: {
                                Circle()
                                    .fill(settings.savedColors[slot].map { Color(nsColor: $0.nsColor) } ?? Color.clear)
                                    .frame(width: 16, height: 16)
                                    .overlay(Circle().stroke(Color.primary.opacity(0.2),
                                        style: StrokeStyle(lineWidth: 0.5, dash: settings.savedColors[slot] == nil ? [3, 2] : [])))
                                    .overlay {
                                        if settings.savedColors[slot] == nil {
                                            Image(systemName: "plus").font(.system(size: 8)).foregroundStyle(.secondary)
                                        }
                                    }
                                    .overlay(Circle().stroke(selectedColorSlot == slot ? Color.primary.opacity(0.5) : .clear, lineWidth: 1.5).padding(-3))
                                    .frame(maxWidth: .infinity)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("Click to use or edit · Enter a hex or RGB value above and press Return to save")
                            .accessibilityLabel("Saved color slot \(slot + 1): \(settings.savedColors[slot]?.hexCode ?? "Empty")")
                            .accessibilityAddTraits(selectedColorSlot == slot ? [.isSelected] : [])
                        }
                    }
                    ColorCodeRow(title: "BG", color: $settings.backgroundColor, opaque: true)
                }
            } else if edge.isVertical {
                verticalWidth
            } else {
                HStack {
                    Text("Width").foregroundStyle(.secondary)
                    Spacer()
                    AnimatedNumber(value: settings.width)
                        .monospacedDigit().foregroundStyle(.secondary)
                        .frame(width: 40, alignment: .trailing)
                }
                Slider(value: $settings.width, in: CanvasSettings.widthRange)
                    .tint(.accentColor)   // filled track, so it reads against the material
                    .help("Pen width ([ / ])")
                Capsule()
                    .fill(Color(nsColor: settings.color.nsColor))
                    .frame(height: 1 + settings.widthPreviewFraction * 21)
                    .frame(maxWidth: .infinity)
                    .frame(height: 22)
            }
        }
        .padding(8)
    }

    var body: some View {
        // Scrolls rather than clips when the canvas is shorter than the menu.
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }.scrollIndicators(.hidden)
        }
        .frame(maxWidth: panelWidth)
        .fixedSize(horizontal: false, vertical: true)
        .font(.system(size: 12))
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .stroke(Color.primary.opacity(0.08), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
        .onKeyPress(.escape) {
            settings.toolMenu = nil
            return .handled
        }
        .background(EscapeDismissMonitor { settings.toolMenu = nil })
        .environment(\.colorScheme, settings.chromeColorScheme)
    }
}

/// A native vertical slider. SwiftUI's `Slider` only runs sideways, and rotating it turns the
/// picture but not its hit testing, so drags land in the wrong place.
private struct VerticalSlider: NSViewRepresentable {
    @Binding var value: Double
    let range: ClosedRange<Double>

    func makeCoordinator() -> Coordinator { Coordinator(value: $value) }

    func makeNSView(context: Context) -> NSSlider {
        let slider = NSSlider(value: value, minValue: range.lowerBound, maxValue: range.upperBound,
                              target: context.coordinator, action: #selector(Coordinator.changed(_:)))
        slider.isVertical = true
        slider.trackFillColor = .controlAccentColor   // filled track, so it reads against the material
        return slider
    }

    func updateNSView(_ slider: NSSlider, context: Context) {
        context.coordinator.value = $value
        if slider.doubleValue != value { slider.doubleValue = value }
    }

    final class Coordinator: NSObject {
        var value: Binding<Double>
        init(value: Binding<Double>) { self.value = value }
        @objc func changed(_ slider: NSSlider) { value.wrappedValue = slider.doubleValue }
    }
}

private struct ColorCodeRow: View {
    let title: String
    var showsTitle = true
    @Binding var color: RGBA
    var opaque = false
    var submitHelp = "Hex or RGB (Return to apply)"
    var focusOnAppear = false
    /// A new key rebuilds the field (refocusing it when `focusOnAppear`). Not `.id` on the row, which would hide the `GridRow` from the grid.
    var resetKey: Int?
    /// Shown in the color instead of the dot: what the color applies to.
    var symbol: String?
    @State private var code = ""
    @State private var invalid = false

    /// A row of the color menu's grid: the dot in the first column, the code field across the rest.
    var body: some View {
        GridRow {
            Group {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color(nsColor: color.nsColor))
                        .shadow(color: .primary.opacity(0.25), radius: 0.5)
                } else {
                    Circle()
                        .fill(Color(nsColor: color.nsColor))
                        .frame(width: 16, height: 16)
                        .overlay(Circle().stroke(Color.primary.opacity(0.15), lineWidth: 0.5))
                }
            }
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)
                .onAppear { code = color.hexCode }
                .onChange(of: color) { code = color.hexCode; invalid = false }
                .onChange(of: code) { invalid = false }
            HStack(spacing: 6) {
                if showsTitle {
                    Text(title).foregroundStyle(.secondary)
                        .fixedSize()
                }
                ColorCodeField(text: $code, focusOnAppear: focusOnAppear) {
                    guard var value = RGBA(colorCode: code) else {
                        invalid = true
                        return
                    }
                    if opaque { value.a = 1 }
                    color = value
                    code = value.hexCode
                    invalid = false
                }
                .frame(maxWidth: .infinity)
                .accessibilityLabel(title + " code")
            }
            .frame(height: 16)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6)
                .stroke(invalid ? Color.red.opacity(0.6) : Color.primary.opacity(0.08), lineWidth: 0.5))
            .help(submitHelp)
            .id(resetKey)
            .gridCellColumns(4)
        }
        if invalid {
            Text("Enter a valid hex or RGB color").font(.system(size: 10)).foregroundStyle(.red)
        }
    }
}

/// Use the same native single-line cell for display and editing to keep its baseline stable.
private struct ColorCodeField: NSViewRepresentable {
    @Environment(\.colorScheme) private var colorScheme
    @Binding var text: String
    var focusOnAppear = false
    let submit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .monospacedSystemFont(ofSize: 10, weight: .regular)
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = context.coordinator
        field.target = context.coordinator
        field.action = #selector(Coordinator.commit)
        field.placeholderString = "Hex or RGB"
        if focusOnAppear {
            DispatchQueue.main.async { [weak field] in
                guard let field, let window = field.window, window.isKeyWindow else { return }
                window.makeFirstResponder(field)
                field.selectText(nil)
            }
        }
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        field.appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)
        field.textColor = .labelColor
        if field.stringValue != text { field.stringValue = text }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: ColorCodeField
        init(_ parent: ColorCodeField) { self.parent = parent }
        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.stringValue
        }
        @objc func commit() { parent.submit() }
    }
}

/// Text formatting controls. Every action goes to the editing text view through
/// `CanvasView.performTextAction`; the style, alignment and list menus and the size field read the
/// caret back from `settings` so they show what is actually in effect. The controls wrap onto
/// more rows when the canvas is too narrow for one.
struct FormattingBar: View {
    @ObservedObject var settings: CanvasSettings
    let handle: CanvasHandle
    @Environment(\.toolEdge) private var edge

    private var style: ParagraphStyleKind { settings.editingTextStyle ?? .body }

    /// Controls run across a top or bottom bar and down a side bar, like the tool bar they sit beside.
    private var barLayout: AnyLayout {
        edge.isVertical ? AnyLayout(VStackLayout(spacing: 3)) : AnyLayout(HStackLayout(spacing: 6))
    }
    private var groupLayout: AnyLayout {
        edge.isVertical ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
    }

    /// `.natural` (the default) lays out like left, so one alignment always reads as current.
    private var alignmentSymbol: String {
        switch settings.editingAlignment {
        case .center: "text.aligncenter"
        case .right: "text.alignright"
        default: "text.alignleft"
        }
    }

    private func send(_ action: Selector) {
        handle.scrollView?.canvasView.performTextAction(action)
    }

    private func menu<L: View>(_ help: String, _ entries: [FormatMenuEntry], @ViewBuilder label: @escaping () -> L) -> some View {
        FormatMenu(help: help, entries: entries, send: send, label: label)
    }

    private var textGroup: some View {
        groupLayout {
            menu("Paragraph style · \(style.displayName)",
                 Self.styles.map { FormatMenuEntry(title: $0.kind.displayName, checked: $0.kind == style, action: $0.action) }) {
                // Body shows as ¶, beside the H1–H3 the headings show.
                Group {
                    if style == .body { Image(systemName: "paragraphsign") } else { Text(style.displayName) }
                }
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
            }

            FontSizeControl(settings: settings, handle: handle)
        }
    }

    private var markGroup: some View {
        groupLayout {
            FormatButton(symbol: "bold", help: "Bold (⌘B)", isOn: settings.editingIsBold) { send(TextFormatting.boldSelector) }
            FormatButton(symbol: "italic", help: "Italic (⌘I)", isOn: settings.editingIsItalic) { send(TextFormatting.italicSelector) }
            FormatButton(symbol: "underline", help: "Underline (⌘U)", isOn: settings.editingIsUnderline) { send(#selector(NSText.underline(_:))) }
        }
    }

    private var blockGroup: some View {
        groupLayout {
            menu("Alignment", [
                FormatMenuEntry(title: "Left", symbol: "text.alignleft", checked: alignmentSymbol == "text.alignleft", action: #selector(NSText.alignLeft(_:))),
                FormatMenuEntry(title: "Center", symbol: "text.aligncenter", checked: alignmentSymbol == "text.aligncenter", action: #selector(NSText.alignCenter(_:))),
                FormatMenuEntry(title: "Right", symbol: "text.alignright", checked: alignmentSymbol == "text.alignright", action: #selector(NSText.alignRight(_:))),
            ]) { Image(systemName: alignmentSymbol) }
            menu("List", [
                FormatMenuEntry(title: "Bullet list", symbol: "list.bullet", action: TextFormatting.bulletListSelector),
                FormatMenuEntry(title: "Numbered list", symbol: "list.number", action: TextFormatting.numberListSelector),
            ]) { Image(systemName: "list.bullet") }
            FormatButton(help: "Add link (⌘K)", action: { send(TextFormatting.addLinkSelector) }) { LinkGlyph() }
        }
    }

    private static let styles: [(kind: ParagraphStyleKind, action: Selector)] = [
        (.heading(1), TextFormatting.heading1Selector),
        (.heading(2), TextFormatting.heading2Selector),
        (.heading(3), TextFormatting.heading3Selector),
        (.body, TextFormatting.bodySelector),
    ]

    var body: some View {
        // One line at every width the window allows; the groups are packed, not spread out.
        barLayout { textGroup; markGroup; blockGroup }
            .fixedSize()
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: FloatingChromeLayout.formattingBarHeight / 2, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: FloatingChromeLayout.formattingBarHeight / 2, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1))
        .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
    }
}

/// A horizontal chain link; the SF Symbol is drawn on a diagonal and looks off beside the other icons.
private struct LinkGlyph: View {
    var body: some View {
        // 13 pt across, the width of the alignment and list glyphs beside it.
        HStack(spacing: -2.5) {
            Capsule().stroke(lineWidth: 1.2).frame(width: 7.75, height: 4.5)
            Capsule().stroke(lineWidth: 1.2).frame(width: 7.75, height: 4.5)
        }
        .frame(width: 13, height: 10)
    }
}

private struct FormatMenuEntry {
    let title: String
    var symbol: String?
    var checked = false
    let action: Selector
}

/// A formatting button that opens a native menu; the glyph shows the current choice. The menu opens
/// away from the tool bar (right of a left bar, left of a right bar, above a bottom bar), so it never covers it.
private struct FormatMenu<Label: View>: View {
    let help: String
    let entries: [FormatMenuEntry]
    let send: (Selector) -> Void
    @ViewBuilder let label: () -> Label
    @Environment(\.toolEdge) private var edge
    @State private var anchor = MenuAnchor.Box()

    var body: some View {
        FormatButton(help: help, action: pop, label: label)
            .background(MenuAnchor(box: anchor))
    }

    private func pop() {
        guard let view = anchor.view else { return }
        let target = Target(send: send, actions: entries.map(\.action))
        let menu = NSMenu()
        menu.autoenablesItems = false
        for (i, entry) in entries.enumerated() {
            let item = NSMenuItem(title: entry.title, action: #selector(Target.fire(_:)), keyEquivalent: "")
            item.target = target
            item.tag = i
            item.state = entry.checked ? .on : .off
            item.image = entry.symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
            menu.addItem(item)
        }
        let b = view.bounds, size = menu.size, gap: CGFloat = 6
        let origin: NSPoint = switch edge {   // the menu's top-left, in the anchor's unflipped space
        case .left: NSPoint(x: b.maxX + gap, y: b.maxY)
        case .right: NSPoint(x: b.minX - size.width - gap, y: b.maxY)
        case .bottom: NSPoint(x: b.minX, y: b.maxY + size.height + gap)
        case .top: NSPoint(x: b.minX, y: b.minY - gap)
        }
        menu.popUp(positioning: nil, at: origin, in: view)
    }

    private final class Target: NSObject {
        let send: (Selector) -> Void
        let actions: [Selector]
        init(send: @escaping (Selector) -> Void, actions: [Selector]) { self.send = send; self.actions = actions }
        @objc func fire(_ item: NSMenuItem) { send(actions[item.tag]) }
    }
}

/// An empty view behind a control, so an AppKit menu can be placed relative to it.
private struct MenuAnchor: NSViewRepresentable {
    final class Box { weak var view: NSView? }
    let box: Box

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        box.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) { box.view = view }
}

/// One size and one hover pill for every control in the formatting bar.
private enum FormatControl {
    static let size: CGFloat = 22

    static func pill(_ lit: Bool, on: Bool = false) -> some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(on ? Color.accentColor : (lit ? Color.primary.opacity(0.1) : .clear))
    }
}

/// Font size for the text being edited: an A-with-arrows icon and a borderless point
/// size field. Type a number, or scroll over the field to step it.
private struct FontSizeControl: View {
    @ObservedObject var settings: CanvasSettings
    let handle: CanvasHandle
    /// The pointer over the icon or the gap (SwiftUI hover) and over the native field
    /// (its own region). Either one lights the pill, so moving between them never blinks.
    @State private var overControl = false
    @State private var overField = false
    /// The field is being typed in, so the pill stays lit until editing ends.
    @State private var editingField = false

    private var size: Double { settings.editingFontSize ?? settings.defaultFontSize }

    var body: some View {
        // The size sits under its icon, like the width badge in the tool bar.
        VStack(spacing: 0) {
            Image(systemName: "textformat.size")
                .font(.system(size: 8, weight: .medium))
                .foregroundStyle(Color.primary.opacity(0.8))
                .frame(height: 9)
                .accessibilityHidden(true)
            // Fixed width, so stepping 9 → 10 never reflows the bar; "72" is the widest value.
            FontSizeField(size: size, onEditing: { editingField = $0 }) { handle.scrollView?.canvasView.setEditingTextFontSize($0) }
                .frame(width: FormatControl.size, height: FormatControl.size - 9)
                .overlay {
                    if !editingField {
                        AnimatedNumber(value: size)
                            .font(.system(size: 11))
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .background(ScrollStepRegion { delta, precise in step(by: delta, precise: precise) })
                .background(HoverRegion { overField = $0 })
        }
        // The same pill as every other formatting control, so the control reads and reacts the same way.
        .frame(width: FormatControl.size, height: FormatControl.size)
        .background(FormatControl.pill(overControl || overField || editingField))
        .contentShape(Rectangle())
        .onHover { overControl = $0 }
        .help("Font size · type or scroll to change")
    }

    /// Whole points, at least one per scroll event in its direction.
    private func step(by delta: Double, precise: Bool) {
        let next = size - delta * (precise ? 0.5 : 1)
        handle.scrollView?.canvasView.setEditingTextFontSize(next.rounded(delta > 0 ? .down : .up))
    }
}

/// Borderless, background-less point-size cell. Return or leaving the field applies
/// the typed size; the size shown tracks the caret while the field is not being edited.
private struct FontSizeField: NSViewRepresentable {
    let size: Double
    let onEditing: (Bool) -> Void
    let submit: (Double) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = SelectAllField()
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        // SwiftUI draws the animated value until the native editor takes over.
        field.textColor = .clear
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.alignment = .center
        field.delegate = context.coordinator
        field.target = context.coordinator
        field.action = #selector(Coordinator.commit(_:))
        field.stringValue = size.compactLabel
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        // Leave the text alone mid-edit; otherwise track the caret's size.
        let text = size.compactLabel
        guard field.currentEditor() == nil, field.stringValue != text else { return }
        field.stringValue = text
    }

    /// A click selects the whole size, so typing replaces it. Done after `super`, whose
    /// field-editor tracking would otherwise drop the caret where the click landed.
    final class SelectAllField: NSTextField {
        override func mouseDown(with event: NSEvent) {
            super.mouseDown(with: event)
            currentEditor()?.selectAll(nil)
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: FontSizeField
        init(_ parent: FontSizeField) { self.parent = parent }

        func controlTextDidBeginEditing(_ notification: Notification) {
            let field = notification.object as? NSTextField
            field?.textColor = .labelColor
            (field?.currentEditor() as? NSTextView)?.textColor = .labelColor
            parent.onEditing(true)
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return parent.onEditing(false) }
            field.textColor = .clear
            // Applied before the overlay returns, so it shows the new size rather than counting up from the old one.
            apply(field.stringValue)
            parent.onEditing(false)
        }

        @objc func commit(_ sender: Any?) {
            guard let field = sender as? NSTextField else { return }
            apply(field.stringValue)
        }

        private func apply(_ text: String) {
            guard let value = Double(text.trimmingCharacters(in: .whitespaces)), value.isFinite else { return }
            parent.submit(value)
        }
    }
}

/// A formatting toggle. The on state uses the toolbar tool buttons' accent fill
/// with a white glyph, so a toggle reads exactly like a selected tool.
private struct FormatButton<Label: View>: View {
    let help: String
    /// On when the caret's text already carries this format (bold, alignment, …).
    var isOn = false
    let action: () -> Void
    @ViewBuilder let label: () -> Label
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            label()
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isOn ? Color.white : Color.primary.opacity(0.8))
                .frame(width: FormatControl.size, height: FormatControl.size)
                .background(FormatControl.pill(hovering, on: isOn))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
    }
}

extension FormatButton where Label == Image {
    init(symbol: String, help: String, isOn: Bool = false, action: @escaping () -> Void) {
        self.init(help: help, isOn: isOn, action: action) { Image(systemName: symbol) }
    }
}

struct CanvasRepresentable: NSViewRepresentable {
    let model: CanvasModel
    let settings: CanvasSettings
    let viewport: Viewport?
    let layout: NoteLayout
    let cachedScrollView: CanvasScrollView?
    let onScrollView: (CanvasScrollView) -> Void

    func makeNSView(context: Context) -> CanvasScrollView {
        let scrollView = cachedScrollView ?? CanvasScrollView(model: model, settings: settings, viewport: viewport, layout: layout)
        scrollView.canvasView.prepareForPresentation()
        onScrollView(scrollView)
        DispatchQueue.main.async {
            guard !settings.isEditingText else { return }
            if layout == .document, settings.tool == .pointer {
                scrollView.canvasView.focusDocumentBody()
            } else {
                scrollView.window?.makeFirstResponder(scrollView.canvasView)
            }
        }
        return scrollView
    }

    func updateNSView(_ nsView: CanvasScrollView, context: Context) {}
}
