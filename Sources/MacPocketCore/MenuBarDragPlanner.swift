import CoreGraphics

/// Where the moved item lands relative to the anchor item.
public enum MenuBarDragPlacement: Equatable, Sendable { case before, after }

public enum MenuBarDragDirection: Equatable, Sendable { case left, right }

/// One synthetic event of a ⌘-drag. Locations are global display coordinates with the origin at the top left
/// of the main display: the space Accessibility frames and `CGEvent` locations share.
public struct MenuBarDragEvent: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case mouseDown, mouseDragged, mouseUp
        /// A modifier change with no modifiers, so ⌘ never stays logically pressed.
        case flagsCleared
    }

    public let kind: Kind
    public let location: CGPoint
    public let command: Bool

    public init(kind: Kind, location: CGPoint, command: Bool) {
        self.kind = kind
        self.location = location
        self.command = command
    }
}

public enum MenuBarDragPlanError: Error, Equatable, Sendable {
    /// A frame or the pointer is empty, infinite or not a number.
    case invalidFrame
    /// The two items are on different displays' menu bars.
    case differentMenuBars
    /// The item already sits there.
    case alreadyInPlace
}

public struct MenuBarDragPlan: Equatable, Sendable {
    /// Down, drags, up, all with ⌘ held.
    public let events: [MenuBarDragEvent]
    public let target: CGPoint
    public let direction: MenuBarDragDirection
    /// Where the pointer was before the drag; it goes back there afterwards.
    public let restorePointer: CGPoint

    /// What to post when the drag ends after `count` events, finished or interrupted, then clear the modifiers.
    /// Safe to call on every path. An interrupted drag (a cancel, a refused event) still holds the item: it is
    /// carried back to where it was grabbed and dropped there, because the menu bar treats any button release as
    /// a drop and would leave it between its old place and the target.
    public func release(afterPosting count: Int) -> [MenuBarDragEvent] {
        guard count > 0 else { return [] }
        guard count < events.count else {
            return [MenuBarDragEvent(kind: .flagsCleared, location: target, command: false)]
        }
        let source = events[0].location
        return [MenuBarDragEvent(kind: .mouseDragged, location: source, command: true),
                MenuBarDragEvent(kind: .mouseUp, location: source, command: false),
                MenuBarDragEvent(kind: .flagsCleared, location: source, command: false)]
    }
}

/// Plans the ⌘-drag that macOS itself uses to reorder status items. The pointer grabs the item at its centre
/// and drops it just past the anchor's edge on the side it should land on: left of `minX` for `.before`,
/// right of `maxX` for `.after`.
///
/// The menu bar reorders live while an item is dragged: the items the pointer passes shift by the dragged
/// item's width. A drop a couple of points past the anchor's edge is on the correct side of both the anchor's
/// and its neighbour's midpoints before and after that shift, so the same edge works whether the item travels
/// left or right. Moving left was verified on macOS 27; moving right follows from the same rule.
public enum MenuBarDragPlanner {
    /// How far past the anchor's edge the pointer drops.
    public static let edgeInset: CGFloat = 2
    /// Items closer than this are neighbours.
    public static let neighbourGap: CGFloat = 8
    public static let stepLength: CGFloat = 12
    public static let minimumSteps = 6
    public static let maximumSteps = 40

    public static func plan(source: CGRect, anchor: CGRect, placement: MenuBarDragPlacement, displayBounds: CGRect?,
                            pointer: CGPoint) throws(MenuBarDragPlanError) -> MenuBarDragPlan {
        guard valid(source), valid(anchor), pointer.x.isFinite, pointer.y.isFinite else { throw .invalidFrame }
        guard sameMenuBar(source, anchor) else { throw .differentMenuBars }
        guard !alreadyInPlace(source: source, anchor: anchor, placement: placement) else { throw .alreadyInPlace }

        let y = source.midY
        var x = placement == .before ? anchor.minX - edgeInset : anchor.maxX + edgeInset
        if let displayBounds, valid(displayBounds) { x = min(max(x, displayBounds.minX + 1), displayBounds.maxX - 1) }
        let start = CGPoint(x: source.midX, y: y), target = CGPoint(x: x, y: y)

        let distance = abs(target.x - start.x)
        let steps = min(maximumSteps, max(minimumSteps, Int((distance / stepLength).rounded(.up))))
        var events = [MenuBarDragEvent(kind: .mouseDown, location: start, command: true)]
        for step in 1...steps {
            let fraction = CGFloat(step) / CGFloat(steps)
            let point = step == steps ? target : CGPoint(x: start.x + (target.x - start.x) * fraction, y: y)
            events.append(MenuBarDragEvent(kind: .mouseDragged, location: point, command: true))
        }
        events.append(MenuBarDragEvent(kind: .mouseUp, location: target, command: true))
        return MenuBarDragPlan(events: events, target: target, direction: target.x < start.x ? .left : .right, restorePointer: pointer)
    }

    /// Whether frames read after the drag show the item where it should be.
    public static func isPlaced(source: CGRect, anchor: CGRect, placement: MenuBarDragPlacement) -> Bool {
        guard valid(source), valid(anchor), sameMenuBar(source, anchor) else { return false }
        return placement == .before ? source.midX < anchor.midX : source.midX > anchor.midX
    }

    private static func valid(_ rect: CGRect) -> Bool {
        !rect.isNull && !rect.isInfinite && [rect.minX, rect.minY, rect.width, rect.height].allSatisfy(\.isFinite)
            && rect.width > 0 && rect.height > 0
    }

    private static func sameMenuBar(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.midY - b.midY) <= max(a.height, b.height) / 2
    }

    private static func alreadyInPlace(source: CGRect, anchor: CGRect, placement: MenuBarDragPlacement) -> Bool {
        if source == anchor { return true }
        switch placement {
        case .before: return anchor.minX >= source.maxX && anchor.minX - source.maxX <= neighbourGap
        case .after: return source.minX >= anchor.maxX && source.minX - anchor.maxX <= neighbourGap
        }
    }
}
