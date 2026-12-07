import Foundation

/// The fingers on each trackpad as last reported, how the gesture arbiter reads that touch, and when the report
/// arrived. Times come from one monotonic clock the caller owns; the driver's own frame timestamps are never compared
/// with event times.
public struct TrackpadFingerBoard: Equatable, Sendable {
    /// Older than this, a report says nothing about the fingers now: the stream stops when the fingers lift.
    public static let maximumAge = 0.1
    private struct Reading: Equatable, Sendable {
        let fingers: Int
        let claim: TrackpadSessionClaim?
        let time: Double
    }
    private var readings: [UInt64: Reading] = [:]

    public init() {}

    /// `fingers` nil is a frame that could not be read: that trackpad is unknown until its next frame. `claim` is
    /// the arbiter's reading of the touch, nil while no arbiter runs.
    public mutating func record(device: UInt64, fingers: Int?, claim: TrackpadSessionClaim? = nil, at time: Double) {
        guard let fingers, fingers >= 0, time.isFinite else { readings[device] = nil; return }
        readings[device] = Reading(fingers: fingers, claim: claim, time: time)
    }

    public mutating func reset() { readings = [:] }

    /// The most fingers on any trackpad heard from within `maximumAge` before `now`; nil when none is.
    public func fingers(at now: Double) -> Int? {
        fresh(at: now).map(\.fingers).max()
    }

    /// The touches on trackpads heard from within `maximumAge` before `now`.
    public func touches(at now: Double) -> [TrackpadTouchReading] {
        readings.filter { now >= $0.value.time && now - $0.value.time <= Self.maximumAge }
            .map { TrackpadTouchReading(device: $0.key, fingers: $0.value.fingers, claim: $0.value.claim) }
    }

    private func fresh(at now: Double) -> [Reading] {
        readings.values.filter { now >= $0.time && now - $0.time <= Self.maximumAge }
    }
}

/// One trackpad's touch now: how many fingers, and how the arbiter reads their motion (nil: no arbiter runs).
public struct TrackpadTouchReading: Equatable, Sendable {
    public let device: UInt64
    public let fingers: Int
    public let claim: TrackpadSessionClaim?
    public init(device: UInt64 = 0, fingers: Int, claim: TrackpadSessionClaim?) {
        self.device = device
        self.fingers = fingers
        self.claim = claim
    }
}

/// What a physical three-finger press of the trackpad becomes.
public enum TrackpadClickConversion: Equatable, Sendable {
    /// The left button becomes the middle button, from down to up.
    case middleClick
    /// The left click stays, with ⌥ held.
    case optionClick
    /// The click is swallowed and the action runs once, at the press.
    case perform(MouseButtonBinding)
}

public enum TrackpadClickPolicy {
    public static let fingers = 3

    /// The conversion for a left-button press, or nil to let it through untouched. Anything uncertain passes:
    /// unknown or stale fingers, secure input, an excluded app (its binding is `.native`), an action that cannot run.
    public static func conversion(fingers: Int?, secureInput: Bool, binding: MouseButtonBinding, available: Bool) -> TrackpadClickConversion? {
        guard fingers == Self.fingers, !secureInput, binding.isExecutable, available else { return nil }
        switch binding.effect {
        case .middleClick: return .middleClick
        case .optionClick: return .optionClick
        default: return .perform(binding)
        }
    }
}

/// Pairs a converted press with its drags and release. The decision is made once, at the press, and the
/// release follows it whatever happens in between (fingers lifted, settings changed): a middle-button down always
/// gets a middle-button up.
public struct TrackpadClickPairing: Equatable, Sendable {
    public enum Phase: Sendable { case down, drag, up }
    public enum Output: Equatable, Sendable {
        case pass
        /// Rewrite to the middle button's event of the same phase.
        case middleButton
        /// Keep the left button's event and add ⌥.
        case option
        case swallow
        /// Swallow, and run the action once (only at the press).
        case perform(MouseButtonBinding)
    }
    private enum Held: Equatable, Sendable { case middle, option, swallowed }
    private var held: Held?

    public init() {}

    /// No converted press is waiting for its release.
    public var isIdle: Bool { held == nil }

    /// The middle button is down on the system's side and only this press's release will lift it.
    public var holdsMiddleButton: Bool { held == .middle }

    /// `synthetic` events (MacPocket's own, carrying the marker) pass without touching the state, so a click
    /// MacPocket posts in the middle of a converted one never ends or starts a pairing. `decide` runs only for a
    /// physical press.
    public mutating func handle(_ phase: Phase, synthetic: Bool, decide: () -> TrackpadClickConversion?) -> Output {
        guard !synthetic else { return .pass }
        switch phase {
        case .down:
            // A press while another is held means its release was lost (the tap was off for a moment): start over.
            switch decide() {
            case .middleClick?: held = .middle; return .middleButton
            case .optionClick?: held = .option; return .option
            case .perform(let binding)?: held = .swallowed; return .perform(binding)
            case nil: held = nil; return .pass
            }
        case .drag:
            return output(for: held)
        case .up:
            defer { held = nil }
            return output(for: held)
        }
    }

    public mutating func reset() { held = nil }

    private func output(for held: Held?) -> Output {
        switch held {
        case .middle?: .middleButton
        case .option?: .option
        case .swallowed?: .swallow
        case nil: .pass
        }
    }
}
