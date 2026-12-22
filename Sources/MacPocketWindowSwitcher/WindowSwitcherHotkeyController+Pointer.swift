import AppKit
import MacPocketCore

/// Mouse and trackpad over the panel: scrolling moves the selection, a middle click closes the window under the
/// pointer, and a right click keeps the panel open for the card's menu.
extension WindowSwitcherHotkeyController {
    static let pointerEvents: Set<NSEvent.EventType> = [.scrollWheel, .rightMouseDown, .otherMouseDown]
    /// The middle button; other extra buttons keep their own meaning.
    static let middleMouseButton = 2
    /// The coordinate space the cards report their frames in: the panel's content, top-left origin.
    nonisolated static let panelCoordinateSpace = "switcher.panel"

    /// Returns whether the event was used. Events outside an open session's panel pass through untouched.
    func handlePointer(_ event: NSEvent) -> Bool {
        guard sessionID != nil, let panel = presenter.panel, event.window === panel else { return false }
        switch event.type {
        case .scrollWheel:
            scrollSelection(event)
            return true
        case .rightMouseDown:
            // The card's menu takes the pointer: releasing the held keys while it is open must not choose.
            if let content = panel.contentView, card(at: Self.panelPoint(event.locationInWindow, in: content)) != nil {
                keepOpenForPointer()
            }
            return false
        case .otherMouseDown:
            guard event.buttonNumber == Self.middleMouseButton else { return false }
            if let content = panel.contentView { closeCard(at: Self.panelPoint(event.locationInWindow, in: content)) }
            return true
        default:
            return false
        }
    }

    /// Closes the window whose card is at `point` (panel coordinates), when it can be closed. Found from the cards'
    /// frames at the moment of the click, so a card that slid under a still pointer is the one closed.
    func closeCard(at point: CGPoint) {
        guard let id = card(at: point),
              model.filtered.first(where: { $0.id == id })?.canClose == true else { return }
        act(.close, on: id)
    }

    private func card(at point: CGPoint) -> String? {
        SwitcherCardHit.card(at: point, frames: cardFrames, viewport: cardViewport)
    }

    /// Window coordinates (bottom-left origin) to the panel content's top-left space the cards report in.
    static func panelPoint(_ location: NSPoint, in content: NSView) -> CGPoint {
        let local = content.convert(location, from: nil)
        return CGPoint(x: local.x, y: content.isFlipped ? local.y : content.bounds.height - local.y)
    }

    private func scrollSelection(_ event: NSEvent) {
        let sample = SwitcherScrollSample(deltaX: event.scrollingDeltaX, deltaY: event.scrollingDeltaY,
                                          precise: event.hasPreciseScrollingDeltas, began: event.phase.contains(.began),
                                          ended: !event.phase.isDisjoint(with: [.ended, .cancelled]),
                                          momentum: !event.momentumPhase.isEmpty)
        let steps = scrollStepper.steps(for: sample)
        guard steps != 0 else { return }
        step(backwards: steps < 0, by: abs(steps))
    }

    /// Holding the opening keys no longer decides: the panel stays until a choice, Esc or a click outside.
    func keepOpenForPointer() {
        guard !heldModifiers.isEmpty else { return }
        heldModifiers = []
        modifierTimer?.invalidate()
        modifierTimer = nil
    }

    /// Called by each card as its frame in the panel changes; nil when the card leaves the grid. A late report
    /// from the previous session's grid is ignored.
    func cardFrameChanged(_ id: String, frame: CGRect?, session: UUID) {
        guard session == model.thumbnailSessionID else { return }
        cardFrames[id] = frame
    }

    /// The visible part of the scrolling grid, in the same space as the card frames.
    func cardViewportChanged(_ frame: CGRect?, session: UUID) {
        guard session == model.thumbnailSessionID else { return }
        cardViewport = frame
    }
}
