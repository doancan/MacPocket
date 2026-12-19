import AppKit
import MacPocketCore
import SwiftUI

/// Owns the switcher's windows: the card panel with its reused hosting view, the click-through preview of the
/// selected window, and the monitor for clicks outside the panel. The controller decides what to show and when;
/// this type orders the windows in and out.
@MainActor
final class SwitcherPanelPresenter {
    private let makePanel: @MainActor () -> NSPanel
    private(set) var panel: NSPanel?
    /// Reused across sessions; each session replaces only the root view (new `.id`, fresh state).
    private var hostingView: NSHostingView<WindowSwitcherPanelRoot>?
    private var previewPanel: SwitcherPreviewPanel?
    private var outsideClickMonitor: Any?

    init(makePanel: @escaping @MainActor () -> NSPanel) {
        self.makePanel = makePanel
    }

    var isVisible: Bool { panel?.isVisible == true }
    var isKey: Bool { panel?.isKeyWindow == true }
    var isPreviewVisible: Bool { previewPanel?.isVisible == true }
    var requestedClosingFade: Bool { panel?.animationBehavior == .utilityWindow }

    /// Creates the panel on first use and readies it for ordering in.
    func prepare() {
        if panel == nil { panel = makePanel() }
        // Closing may have left the window-server fade behaviour set; ordering in uses our own fade.
        panel?.animationBehavior = .none
        panel?.ignoresMouseEvents = false
    }

    func place(size: CGSize, centeredIn area: NSRect) {
        guard let panel else { return }
        let frame = NSRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
    }

    /// Orders the panel in with `root`, fading in over `openingDuration`; `orderedIn` runs once the panel is
    /// ordered in, before the fade.
    func show(_ root: WindowSwitcherPanelRoot, theme: SwitcherTheme, openingDuration duration: TimeInterval, orderedIn: () -> Void) {
        switch theme {
        case .system: panel?.appearance = nil
        case .light: panel?.appearance = NSAppearance(named: .aqua)
        case .dark: panel?.appearance = NSAppearance(named: .darkAqua)
        }
        installRoot(root)
        NSAnimationContext.runAnimationGroup { context in context.duration = 0; panel?.animator().alphaValue = duration > 0 ? 0 : 1 }
        panel?.makeKeyAndOrderFront(nil)
        orderedIn()
        if duration > 0 { NSAnimationContext.runAnimationGroup { $0.duration = duration; panel?.animator().alphaValue = 1 } }
    }

    /// One hosting view per panel, as AppKit/SwiftUI guidance recommends for reused content: a session swaps
    /// the root view instead of rebuilding the hosting view, renderer and layer tree. The panel frame is set
    /// explicitly by `place`, so the hosting view needs no size constraints (`sizingOptions = []`).
    func installRoot(_ root: WindowSwitcherPanelRoot) {
        if let hostingView, panel?.contentView === hostingView {
            hostingView.rootView = root
        } else {
            let view = NSHostingView(rootView: root)
            view.sizingOptions = []
            hostingView = view
            panel?.contentView = view
        }
    }

    /// Brings the panel back to key after an action that may have moved focus elsewhere.
    func refocus() { panel?.makeKeyAndOrderFront(nil) }

    /// AppKit orders the panel out (and releases key status) synchronously; with `.utilityWindow` the window
    /// server then fades its last frame on the GPU. The previous owned snapshot re-rendered the whole panel on the
    /// CPU (`cacheDisplay`, blurring every card shadow): ~390 ms on the main thread with 24 windows.
    func hide(fadesOut: Bool) {
        panel?.animationBehavior = fadesOut ? .utilityWindow : .none
        panel?.orderOut(nil)
    }

    // MARK: Outside clicks

    func watchOutsideClicks(_ onClick: @escaping @MainActor () -> Void) {
        guard outsideClickMonitor == nil else { return }
        // Clicks inside the panel are local events; anything reaching this monitor landed elsewhere.
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { _ in
            Task { @MainActor in onClick() }
        }
    }

    func stopWatchingOutsideClicks() {
        if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) }
        outsideClickMonitor = nil
    }

    // MARK: Preview

    func showPreview(_ image: NSImage, at frame: NSRect, animationDuration: TimeInterval) {
        if previewPanel == nil { previewPanel = SwitcherPreviewPanel() }
        previewPanel?.show(image, at: frame, animationDuration: animationDuration)
    }

    func hidePreview() { previewPanel?.orderOut(nil) }

    // MARK: Panels

    /// Non-activating: the app in front stays active, so nothing flickers and MacPocket's own windows
    /// never come forward. The panel still becomes key to receive navigation and search keys.
    static func makeCardPanel() -> NSPanel {
        let panel = SwitcherCardPanel(contentRect: .zero, styleMask: [.borderless, .fullSizeContentView, .nonactivatingPanel],
                                      backing: .buffered, defer: false)
        panel.title = String(localized: "MacPocket · Pencere Geçişi")
        panel.setAccessibilityLabel(String(localized: "MacPocket pencere geçişi"))
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient]
        return panel
    }
}

/// The panel's root: a new `session` id gives each opening fresh view state inside the reused hosting view.
struct WindowSwitcherPanelRoot: View {
    let overlay: WindowSwitcherOverlayView
    let colorScheme: ColorScheme?
    let session: UUID
    var body: some View { overlay.preferredColorScheme(colorScheme).id(session) }
}

@MainActor
private final class SwitcherCardPanel: OverlayPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Click-through, borderless window that draws the selected window's image over its real frame.
@MainActor
final class SwitcherPreviewPanel: OverlayPanel {
    private let imageView = NSImageView()

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        ignoresMouseEvents = true
        level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue - 1)
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient, .ignoresCycle]
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.wantsLayer = true
        imageView.layer?.cornerRadius = 10
        imageView.layer?.masksToBounds = true
        imageView.alphaValue = 0.94
        contentView = imageView
        setAccessibilityElement(false)
    }

    func show(_ image: NSImage, at frame: NSRect, animationDuration: TimeInterval = 0) {
        imageView.image = image
        setFrame(frame, display: true)
        NSAnimationContext.runAnimationGroup { $0.duration = 0; animator().alphaValue = animationDuration > 0 ? 0 : 1 }
        orderFront(nil)
        if animationDuration > 0 { NSAnimationContext.runAnimationGroup { $0.duration = animationDuration; animator().alphaValue = 1 } }
    }
}
