import AppKit

/// A panel MacPocket shows on its own, from a shortcut, a gesture, a menu bar action or a system event, rather
/// than as part of the main window: HUDs, the shelf, the command bar, the window switcher, screenshot chrome.
///
/// AppKit unhides a hidden app as soon as any of its hidable windows is ordered in, even a non-activating panel
/// shown with `orderFrontRegardless()`. After ⌘H, the brightness indicator alone would bring the main window back.
/// An overlay panel is therefore not hidable: it appears by itself and the app's other windows stay hidden.
/// A non-activating overlay can still become key and take typing while the app is hidden; activating the app
/// cannot be done without unhiding it, so an overlay that activates uses `NSApplication.activateUnlessHidden()`.
open class OverlayPanel: NSPanel {
    override public init(contentRect: NSRect, styleMask style: NSWindow.StyleMask,
                         backing backingStoreType: NSWindow.BackingStoreType, defer flag: Bool) {
        super.init(contentRect: contentRect, styleMask: style, backing: backingStoreType, defer: flag)
        canHide = false
    }
}

extension NSApplication {
    /// Activates MacPocket for an overlay unless the user hid it: activation unhides every window of a hidden app.
    /// A non-activating overlay panel that is made key receives the keyboard either way.
    @MainActor
    public func activateUnlessHidden() {
        guard !isHidden else { return }
        activate(ignoringOtherApps: true)
    }
}
