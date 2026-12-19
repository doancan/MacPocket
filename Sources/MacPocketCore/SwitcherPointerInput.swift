import CoreGraphics
import Foundation

/// One scroll event over the switcher panel, reduced to what selection needs.
public struct SwitcherScrollSample: Equatable, Sendable {
    public var deltaX: Double
    public var deltaY: Double
    /// Trackpad and Magic Mouse deltas in points; a wheel's are line counts, one event per notch.
    public var precise: Bool
    /// The fingers touched down and a new scroll began.
    public var began = false
    /// The fingers lifted or the scroll was cancelled.
    public var ended = false
    /// Coasting after the fingers lifted.
    public var momentum = false

    public init(deltaX: Double, deltaY: Double, precise: Bool, began: Bool = false, ended: Bool = false, momentum: Bool = false) {
        self.deltaX = deltaX
        self.deltaY = deltaY
        self.precise = precise
        self.began = began
        self.ended = ended
        self.momentum = momentum
    }
}

/// Turns scrolling over the panel into selection steps: one per wheel notch, and one per `preciseStep` points of
/// trackpad travel. Scrolling down or right moves forward. Momentum is ignored, so the selection stops when the
/// fingers lift, and reversing direction drops the travel collected the other way.
public struct SwitcherScrollStepper: Equatable, Sendable {
    /// Trackpad travel, in points, for one step: a short deliberate swipe moves one or two cards.
    public static let preciseStep: Double = 30

    private var pending: Double = 0

    public init() {}

    /// Signed steps for `sample`: positive moves forward, negative backward.
    public mutating func steps(for sample: SwitcherScrollSample) -> Int {
        if sample.began { pending = 0 }
        defer { if sample.ended { pending = 0 } }
        guard !sample.momentum else { return 0 }
        // Content moves up (negative) when scrolling down; the dominant axis decides, so a slightly diagonal
        // swipe does not step twice.
        let delta = abs(sample.deltaY) >= abs(sample.deltaX) ? sample.deltaY : sample.deltaX
        let forward = -delta
        guard forward != 0, forward.isFinite else { return 0 }
        guard sample.precise else {
            pending = 0
            return forward > 0 ? 1 : -1
        }
        if pending != 0, (pending > 0) != (forward > 0) { pending = 0 }
        pending += forward
        let steps = Int(pending / Self.preciseStep)
        pending -= Double(steps) * Self.preciseStep
        return steps
    }
}

/// Which card a point in the panel falls on, from the cards' frames in the same coordinate space.
public enum SwitcherCardHit {
    /// `viewport` is the visible part of the scrolling grid: a card scrolled out of it, or clipped by it, is not
    /// under the pointer there even though its frame still covers the point.
    public static func card(at point: CGPoint, frames: [String: CGRect], viewport: CGRect?) -> String? {
        guard let viewport, viewport.contains(point) else { return nil }
        return frames.first { $0.value.contains(point) }?.key
    }
}
