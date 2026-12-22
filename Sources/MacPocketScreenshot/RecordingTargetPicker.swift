import AppKit
import MacPocketCore

/// Lets Screen Recording pick an area or a window on the same frozen screens as a screenshot. Static, so it works
/// while the Screenshot module is off and has no service (ADR 0021).
@MainActor
package enum RecordingTargetPicker {
    /// Freezes the screens and waits for a drag (or a window click with `windowMode`). Space switches between area
    /// and window, Return takes the whole display, Esc returns nil. Nil also when a screenshot selection is open.
    /// Afterwards the app the person was in, or the app of the picked window, is brought back to the front.
    package static func pick(windowMode: Bool) async throws -> RecordingTarget? {
        guard !ScreenshotSelectionOverlay.isOpen else { return nil }
        let previous = NSWorkspace.shared.frontmostApplication
        let screens = try await ScreenshotService.freezeScreens()
        try Task.checkCancellation()
        guard !ScreenshotSelectionOverlay.isOpen, !screens.isEmpty else { return nil }
        let picker = ScreenshotSelectionOverlay(screens: screens, windows: ScreenshotService.windowsOnScreen(),
                                                startInWindowMode: windowMode, showsModeBar: false, hasPreviousArea: false)
        let selection = await withCheckedContinuation { continuation in
            picker.begin { continuation.resume(returning: $0) }
        }
        let target = selection.flatMap(RecordingTarget.init(selection:))
        let app = appToActivate(after: target, previous: previous?.processIdentifier, windowOwner: windowOwner)
        if let app, app != getpid() { NSRunningApplication(processIdentifier: app)?.activate() }
        return target
    }

    /// The overlay took the focus: give it to the picked window's app, otherwise back to the app that had it.
    static func appToActivate(after target: RecordingTarget?, previous: pid_t?, windowOwner: (CGWindowID) -> pid_t?) -> pid_t? {
        if case .window(let window)? = target, let owner = windowOwner(window) { return owner }
        return previous
    }

    private static func windowOwner(_ window: CGWindowID) -> pid_t? {
        (CGWindowListCopyWindowInfo([.optionIncludingWindow], window) as? [[String: Any]])?.first?[kCGWindowOwnerPID as String] as? pid_t
    }
}

extension RecordingTarget {
    /// Scrolling and the previous area are screenshot-only and can't come from the recording picker.
    init?(selection: ScreenshotSelection) {
        switch selection {
        case let .area(display, rect): self = .area(display: display, rect: rect)
        case let .window(id): self = .window(id)
        case let .fullscreen(display): self = .display(display)
        case .scrolling, .previousArea: return nil
        }
    }
}
