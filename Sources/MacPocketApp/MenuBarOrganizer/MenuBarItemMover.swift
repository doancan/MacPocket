import CoreGraphics
import MacPocketCore

/// The system edge of a synthetic ⌘-drag: posting events and moving the pointer.
@MainActor protocol MenuBarEventPosting: AnyObject {
    /// Global top-left coordinates; nil when it can't be read.
    var pointerLocation: CGPoint? { get }
    /// - Returns: false when macOS refused to create or post the event.
    func post(_ event: MenuBarDragEvent) -> Bool
    func movePointer(to point: CGPoint)
    /// Bounds of the display under `point`, global top-left coordinates.
    func displayBounds(containing point: CGPoint) -> CGRect?
}

enum MenuBarMoveError: Error, Equatable {
    case eventRejected
    case pointerUnavailable
}

/// Plays a `MenuBarDragPlan` with short pauses so the menu bar sees a real drag. Whatever happens (cancel,
/// a refused event), the item is put back, the button is lifted, ⌘ is cleared and the pointer goes back where it was.
@MainActor struct MenuBarItemMover {
    /// The menu bar needs the button held a moment before it starts a drag, and a moment to settle the drop.
    static let holdDelay = Duration.milliseconds(150)
    static let stepDelay = Duration.milliseconds(12)

    let poster: any MenuBarEventPosting
    let sleep: @MainActor (Duration) async throws -> Void

    func perform(_ plan: MenuBarDragPlan) async throws {
        var posted = 0
        defer {
            for event in plan.release(afterPosting: posted) { _ = poster.post(event) }
            if posted > 0 { poster.movePointer(to: plan.restorePointer) }
        }
        for (index, event) in plan.events.enumerated() {
            try Task.checkCancellation()
            guard poster.post(event) else { throw MenuBarMoveError.eventRejected }
            posted += 1
            let isLastDrag = index + 1 < plan.events.count && plan.events[index + 1].kind == .mouseUp
            try await sleep(event.kind == .mouseDown || isLastDrag ? Self.holdDelay : Self.stepDelay)
        }
    }
}

/// Posts to the HID event tap, where the menu bar reads real mouse input. Needs the Accessibility permission.
@MainActor final class CGMenuBarEventPoster: MenuBarEventPosting {
    private let source = CGEventSource(stateID: .hidSystemState)

    var pointerLocation: CGPoint? { CGEvent(source: nil)?.location }

    func post(_ event: MenuBarDragEvent) -> Bool {
        let flags: CGEventFlags = event.command ? .maskCommand : []
        let created: CGEvent?
        switch event.kind {
        case .mouseDown: created = CGEvent(mouseEventSource: source, mouseType: .leftMouseDown, mouseCursorPosition: event.location, mouseButton: .left)
        case .mouseDragged: created = CGEvent(mouseEventSource: source, mouseType: .leftMouseDragged, mouseCursorPosition: event.location, mouseButton: .left)
        case .mouseUp: created = CGEvent(mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: event.location, mouseButton: .left)
        case .flagsCleared:
            created = CGEvent(source: source)
            created?.type = .flagsChanged
        }
        guard let created else { return false }
        created.flags = flags
        created.post(tap: .cghidEventTap)
        return true
    }

    func movePointer(to point: CGPoint) {
        CGWarpMouseCursorPosition(point)
        // A warp briefly detaches the pointer from the mouse; reattach so the next movement isn't swallowed.
        CGAssociateMouseAndMouseCursorPosition(1)
    }

    func displayBounds(containing point: CGPoint) -> CGRect? {
        var display: CGDirectDisplayID = 0
        var count: UInt32 = 0
        guard CGGetDisplaysWithPoint(point, 1, &display, &count) == .success, count > 0 else { return nil }
        return CGDisplayBounds(display)
    }
}
