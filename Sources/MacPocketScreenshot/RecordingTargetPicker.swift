import AppKit
import MacPocketCore

/// Lets Screen Recording pick an area or a window on the same frozen screens as a screenshot. Static, so it works
/// while the Screenshot module is off and has no service (ADR 0021).
@MainActor
package enum RecordingTargetPicker {
    /// The open picker; holding it keeps the overlay alive until the person chooses, and stops a second one.
    private static var overlay: ScreenshotSelectionOverlay?

    /// Freezes the screens and waits for a drag (or a window click with `windowMode`). Space switches between area
    /// and window, Return takes the whole display, Esc returns nil.
    package static func pick(windowMode: Bool) async throws -> RecordingTarget? {
        guard overlay == nil else { return nil }
        let screens = try await ScreenshotService.freezeScreens()
        try Task.checkCancellation()
        guard overlay == nil, !screens.isEmpty else { return nil }
        let picker = ScreenshotSelectionOverlay(screens: screens, windows: ScreenshotService.windowsOnScreen(),
                                                startInWindowMode: windowMode, showsModeBar: false, hasPreviousArea: false)
        overlay = picker
        defer { overlay = nil }
        let selection = await withCheckedContinuation { continuation in
            picker.begin { continuation.resume(returning: $0) }
        }
        return selection.flatMap(RecordingTarget.init(selection:))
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
