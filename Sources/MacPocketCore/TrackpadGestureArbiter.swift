import Foundation

/// The half of the trackpad a tap landed on, split at the middle of its width.
public enum TrackpadHalf: String, Sendable {
    case left, right
}

public enum TrackpadPinchDirection: String, Sendable {
    /// Fingers moving together (pinch in).
    case close
    /// Fingers moving apart (spread out).
    case open
}

public enum TrackpadSwipeDirection: String, Sendable {
    case left, right
}

/// How the arbiter reads a device's current touch session: what MacPocket's motion is, so far.
public enum TrackpadSessionClaim: Hashable, Sendable {
    /// Fingers are down and the motion is not classified yet.
    case pending
    /// Classified as one of these gestures; stays so after the gesture fired, until every finger lifts.
    case rotation, pinch, swipe
    /// Not a gesture MacPocket recognizes here (a scroll, a system gesture, a changed finger set).
    case other
}

public enum TrackpadGestureEvent: Equatable, Sendable {
    case tap(TrackpadTapGesture, half: TrackpadHalf)
    /// `steps` is at least 1: how many `degreesPerStep` turns this frame completed; always 1 without continuous rotation.
    case rotation(clockwise: Bool, steps: Int)
    case pinch(TrackpadPinchDirection, fingers: Int)
    case swipe(TrackpadSwipeDirection)

    /// The session reading the gesture belongs to; nil for taps.
    var kind: TrackpadSessionClaim? {
        switch self {
        case .tap: nil
        case .rotation: .rotation
        case .pinch: .pinch
        case .swipe: .swipe
        }
    }
}

/// Pure per-device gesture recognizer over trackpad contact frames. It tells apart taps, two-finger rotation,
/// pinch/spread and four-finger horizontal swipes, and gives up on anything else (scrolling, system gestures).
///
/// A touch session runs from the first finger down to the frame where all fingers are up. Its motion is split
/// into common translation, change of spread and turning around the centroid; once one of them clearly dominates
/// the session is classified and stays classified until every finger lifts, so a rotation never also pinches,
/// a scroll never rotates and a swipe never taps. Only gestures enabled in the configuration take part: a
/// disabled gesture neither fires nor competes with the others. Each device must first report all fingers up,
/// so a gesture that began before listening started never fires.
///
/// Coordinates are the contact stream's: normalized 0...1 per side, y growing upwards. Tap rules use them as
/// they are; rotation, pinch and swipe stretch x by `Configuration.aspect` so that distances and angles match
/// the physical surface. Motion distances below are in units of the trackpad's height.
public struct TrackpadGestureArbiter: Sendable {
    public struct Configuration: Equatable, Sendable {
        public static let degreesPerStepRange: ClosedRange<Double> = 15...45
        public static let defaultDegreesPerStep = 30.0
        public static let aspectRange: ClosedRange<Double> = 1...2.5
        /// Width over height of a typical built-in trackpad.
        public static let defaultAspect = 1.6
        /// Kept above 1.1, where resting fingers drift, and below a spread a hand still reaches comfortably.
        public static let pinchRatioRange: ClosedRange<Double> = 1.1...1.6
        /// Kept above `decisionTravel`: a swipe is never completed by the motion that classifies it.
        public static let swipeTravelRange: ClosedRange<Double> = 0.08...0.3

        public let taps: Bool
        public let rotation: Bool
        public let pinch: Bool
        public let swipe: Bool
        /// 2 or 3; anything else falls back to 2.
        public let pinchFingers: Int
        public let degreesPerStep: Double
        /// Keep stepping while the fingers keep turning; otherwise at most one step per touch session.
        public let continuousRotation: Bool
        /// Physical width over height of the trackpad, to undo the distortion of normalized coordinates.
        public let aspect: Double
        /// Spread ratio a pinch must reach (`TrackpadGestureArbiter.pinchRatio` by default).
        public let pinchRatio: Double
        /// Horizontal travel that completes a four-finger swipe (`TrackpadGestureArbiter.swipeTravel` by default).
        public let swipeTravel: Double

        public init(taps: Bool = false, rotation: Bool = false, pinch: Bool = false, swipe: Bool = false,
                    pinchFingers: Int = 2, degreesPerStep: Double = defaultDegreesPerStep,
                    continuousRotation: Bool = true, aspect: Double = defaultAspect,
                    pinchRatio: Double = TrackpadGestureArbiter.pinchRatio, swipeTravel: Double = TrackpadGestureArbiter.swipeTravel) {
            self.taps = taps
            self.rotation = rotation
            self.pinch = pinch
            self.swipe = swipe
            self.pinchFingers = pinchFingers == 3 ? 3 : 2
            self.degreesPerStep = degreesPerStep.isFinite ? degreesPerStep.clamped(to: Self.degreesPerStepRange) : Self.defaultDegreesPerStep
            self.continuousRotation = continuousRotation
            self.aspect = aspect.isFinite ? aspect.clamped(to: Self.aspectRange) : Self.defaultAspect
            self.pinchRatio = pinchRatio.isFinite ? pinchRatio.clamped(to: Self.pinchRatioRange) : TrackpadGestureArbiter.pinchRatio
            self.swipeTravel = swipeTravel.isFinite ? swipeTravel.clamped(to: Self.swipeTravelRange) : TrackpadGestureArbiter.swipeTravel
        }

        public static let tapsOnly = Configuration(taps: true)
    }

    /// Longest touch that still counts as a tap, in seconds.
    public static let maximumTapDuration = 0.25
    /// Largest distance any finger may travel during a tap, in normalized units (0...1 per side).
    public static let tapMovementThreshold = 0.04
    /// Net motion a session needs before it is classified, about 4 mm on a built-in trackpad. Clearly above the
    /// jitter of resting fingers, small enough that a deliberate gesture is recognized almost at once.
    public static let decisionTravel = 0.05
    /// Translation must beat the shape change (spread or turn) by this factor to count as a scroll or swipe.
    /// Rotating or pinching around one resting finger moves the centroid exactly as far as the shape changes,
    /// so a factor of 2 keeps those pivot gestures out while two parallel fingers are far beyond it.
    public static let translationDominance = 2.0
    /// Rotation and pinch must beat each other by this factor; real hands always mix a little of both.
    public static let shapeDominance = 1.5
    /// A session that moved this far without a clear winner is left alone until all fingers lift.
    public static let undecidedTravelLimit = 0.15
    /// Default spread ratio a pinch must reach (`Configuration.pinchRatio`): 1.25 apart (open) or 1/1.25 together (close). A quarter is a clear
    /// intent yet reachable with fingers that start close together.
    public static let pinchRatio = 1.25
    /// Default horizontal centroid travel that completes a four-finger swipe (`Configuration.swipeTravel`), about 1.2 cm on a built-in trackpad.
    public static let swipeTravel = 0.15
    /// A swipe must be this many times more horizontal than vertical.
    public static let swipeAxisDominance = 2.0
    /// Below this mean distance from the centroid the spread ratio is not meaningful.
    static let minimumSpread = 0.01
    static let maximumContacts = 10

    public let configuration: Configuration
    private var devices: [UInt64: Device] = [:]

    public init(configuration: Configuration) { self.configuration = configuration }

    /// `contacts` nil means an undecodable frame, [] a genuine all-fingers-up frame. Returns the gestures this
    /// frame completed; at most one today.
    public mutating func process(device key: UInt64, contacts: [SwitcherGestureContact]?, timestamp: Double) -> [TrackpadGestureEvent] {
        // Mutated in place: a copy taken out of the dictionary would copy the session's finger buffers every frame.
        devices[key, default: Device()].process(contacts, at: timestamp, configuration: configuration)
    }

    /// The device's current touch session; nil while no fingers are down on it, or before it first reported all
    /// fingers up.
    public func claim(device key: UInt64) -> TrackpadSessionClaim? {
        devices[key]?.session?.motion.claim
    }

    /// The device's current touch reports no `gesture` (rotation, pinch or swipe) until every finger lifts: the
    /// person asked macOS for that motion instead. Nothing happens without a touch under way.
    public mutating func silence(_ gesture: TrackpadSessionClaim, device key: UInt64) {
        devices[key]?.session?.silenced.insert(gesture)
    }

    /// At most `maximumContacts` distinct fingers, all on the surface. Pairwise, without allocating: there are at
    /// most ten.
    private static func isValid(_ contacts: [SwitcherGestureContact]) -> Bool {
        guard contacts.count <= maximumContacts else { return false }
        for (index, contact) in contacts.enumerated() {
            guard contact.x.isFinite, contact.y.isFinite, (0...1).contains(contact.x), (0...1).contains(contact.y),
                  !contacts[..<index].contains(where: { $0.id == contact.id }) else { return false }
        }
        return true
    }

    private struct Device: Sendable {
        var armed = false
        var lastTimestamp = -Double.infinity
        var session: Session?

        mutating func process(_ contacts: [SwitcherGestureContact]?, at timestamp: Double, configuration: Configuration) -> [TrackpadGestureEvent] {
            guard let contacts, TrackpadGestureArbiter.isValid(contacts), timestamp.isFinite, timestamp >= lastTimestamp else {
                self = Device()
                return []
            }
            lastTimestamp = timestamp
            guard armed else {
                armed = contacts.isEmpty
                return []
            }
            if contacts.isEmpty {
                defer { session = nil }
                guard configuration.taps, let tap = session?.tap.completed(at: timestamp) else { return [] }
                return [tap]
            }
            if session == nil { session = Session(tap: TapTracker(start: timestamp)) }
            return session?.track(contacts, at: timestamp, configuration: configuration) ?? []
        }
    }

    private struct Session: Sendable {
        var tap: TapTracker
        var motion = MotionTracker()
        var silenced: Set<TrackpadSessionClaim> = []

        mutating func track(_ contacts: [SwitcherGestureContact], at timestamp: Double, configuration: Configuration) -> [TrackpadGestureEvent] {
            tap.track(contacts, at: timestamp)
            var events = motion.track(contacts, configuration: configuration)
            if !silenced.isEmpty { events.removeAll { event in event.kind.map(silenced.contains) ?? false } }
            if motion.isClaimed { tap.cancelled = true }
            return events
        }
    }
}

// MARK: - Tap

/// A tap is fingers landing and lifting again quickly without moving; the most fingers seen decides the count.
private struct TapTracker: Sendable {
    private struct Origin: Sendable {
        let id: Int32
        let x: Double
        let y: Double
    }

    let start: Double
    /// Where each finger landed; a handful of entries, searched linearly.
    private var origins: [Origin] = []
    var mostFingers = 0
    var half = TrackpadHalf.left
    var cancelled = false

    init(start: Double) { self.start = start }

    mutating func track(_ contacts: [SwitcherGestureContact], at timestamp: Double) {
        if contacts.count > mostFingers {
            mostFingers = contacts.count
            let centroidX = contacts.reduce(0) { $0 + $1.x } / Double(contacts.count)
            half = centroidX < 0.5 ? .left : .right
        }
        for contact in contacts {
            guard let origin = origins.first(where: { $0.id == contact.id }) else {
                origins.append(Origin(id: contact.id, x: contact.x, y: contact.y))
                continue
            }
            if hypot(contact.x - origin.x, contact.y - origin.y) > TrackpadGestureArbiter.tapMovementThreshold { cancelled = true }
        }
        if mostFingers > 4 || timestamp - start > TrackpadGestureArbiter.maximumTapDuration { cancelled = true }
    }

    func completed(at timestamp: Double) -> TrackpadGestureEvent? {
        guard !cancelled, timestamp - start <= TrackpadGestureArbiter.maximumTapDuration,
              let gesture = TrackpadTapGesture.allCases.first(where: { $0.fingers == mostFingers }) else { return nil }
        return .tap(gesture, half: half)
    }
}

// MARK: - Rotation, pinch, swipe

private struct SurfacePoint: Sendable {
    var x: Double
    var y: Double
    static func - (lhs: SurfacePoint, rhs: SurfacePoint) -> SurfacePoint { SurfacePoint(x: lhs.x - rhs.x, y: lhs.y - rhs.y) }
    var length: Double { hypot(x, y) }
    var angle: Double { atan2(y, x) }
}

/// One finger in physical (aspect-corrected) units. A finger set is an array of at most ten with distinct ids,
/// searched linearly: cheaper than hashing, and its buffer is reused from frame to frame.
private struct SurfaceFinger: Sendable {
    let id: Int32
    let point: SurfacePoint
}

private extension Array where Element == SurfaceFinger {
    func point(of id: Int32, near index: Int) -> SurfacePoint? {
        // Fingers usually keep their place in the driver's list; look there first.
        if indices.contains(index), self[index].id == id { return self[index].point }
        return first { $0.id == id }?.point
    }

    func contains(id: Int32) -> Bool { contains { $0.id == id } }

    /// Same fingers, in any order (ids are distinct within a set).
    func hasSameFingers(as other: [SurfaceFinger]) -> Bool {
        count == other.count && allSatisfy { other.contains(id: $0.id) }
    }

    var centroid: SurfacePoint {
        var x = 0.0, y = 0.0
        for finger in self {
            x += finger.point.x
            y += finger.point.y
        }
        let count = Double(Swift.max(self.count, 1))
        return SurfacePoint(x: x / count, y: y / count)
    }

    func meanDistance(from center: SurfacePoint) -> Double {
        var total = 0.0
        for finger in self { total += (finger.point - center).length }
        return total / Double(Swift.max(self.count, 1))
    }

    /// Replaces the contents, keeping the buffer.
    mutating func assign(_ other: [SurfaceFinger]) {
        removeAll(keepingCapacity: true)
        append(contentsOf: other)
    }
}

private struct MotionTracker: Sendable {
    private enum Phase: Sendable {
        /// Watching, not yet classified.
        case undecided
        case rotation
        case pinch
        case swipe
        /// Not ours (a scroll, a system gesture, a changed finger set) or already fired: quiet until all lift.
        case finished
    }

    private var phase = Phase.undecided
    /// The finger set's position when it was last re-anchored.
    private var anchors: [SurfaceFinger] = []
    private var previous: [SurfaceFinger] = []
    /// This frame's fingers; swapped with `previous` after each frame so neither buffer is reallocated.
    private var current: [SurfaceFinger] = []
    /// Signed turn of the fingers around their centroid since the anchors, in radians, counter-clockwise positive.
    private var turn = 0.0
    /// Part of `turn` already reported as rotation steps.
    private var reportedTurn = 0.0

    /// What the session was classified as. A claimed gesture keeps its claim after it fired.
    private(set) var claim = TrackpadSessionClaim.pending

    /// Whether the session was classified as one of our gestures; such a session is never also a tap.
    var isClaimed: Bool {
        switch claim {
        case .rotation, .pinch, .swipe: true
        case .pending, .other: false
        }
    }

    private mutating func finish() {
        phase = .finished
        if claim == .pending { claim = .other }
    }

    mutating func track(_ contacts: [SwitcherGestureContact], configuration: TrackpadGestureArbiter.Configuration) -> [TrackpadGestureEvent] {
        guard phase != .finished else { return [] }
        current.removeAll(keepingCapacity: true)
        for contact in contacts { current.append(SurfaceFinger(id: contact.id, point: SurfacePoint(x: contact.x * configuration.aspect, y: contact.y))) }
        guard current.hasSameFingers(as: anchors) else {
            fingersChanged()
            return []
        }
        turn += Self.turnStep(from: previous, to: current)
        swap(&previous, &current)
        let fingers = previous.count
        let motion = MotionSample(anchors: anchors, points: previous, turn: turn)
        if phase == .undecided { classify(motion, fingers: fingers, configuration: configuration) }
        switch phase {
        case .rotation: return rotationSteps(configuration)
        case .pinch: return pinchEvent(motion, fingers: fingers, ratio: configuration.pinchRatio)
        case .swipe: return swipeEvent(motion, travel: configuration.swipeTravel)
        case .undecided, .finished: return []
        }
    }

    /// While undecided, a finger joining re-anchors (staggered landing). A finger leaving or being replaced,
    /// or any change once classified, ends the session's gestures: the remaining fingers of an uneven lift must
    /// not read as a rotation or pinch. The new finger set is in `current`.
    private mutating func fingersChanged() {
        let lost = !anchors.allSatisfy { current.contains(id: $0.id) }
        guard phase == .undecided, !lost || anchors.count < 2, current.count <= 4 else {
            finish()
            return
        }
        anchors.assign(current)
        previous.assign(current)
        turn = 0
    }

    private mutating func classify(_ motion: MotionSample, fingers: Int, configuration: TrackpadGestureArbiter.Configuration) {
        typealias Arbiter = TrackpadGestureArbiter
        guard fingers >= 2 else { return }
        let rotationEnabled = configuration.rotation && fingers == 2
        let pinchEnabled = configuration.pinch && fingers == configuration.pinchFingers
        let swipeEnabled = configuration.swipe && fingers == 4
        let translation = motion.translation.length
        // Any shape change keeps a motion from being a scroll or swipe, whether or not its gesture is enabled.
        if translation >= Arbiter.decisionTravel,
           translation >= Arbiter.translationDominance * max(abs(motion.arc), abs(motion.spreadChange)) {
            claim(swipeEnabled ? .swipe : .finished)
            return
        }
        // Between rotation and pinch only enabled gestures compete, so a disabled one cannot claim the other's motion.
        let arc = rotationEnabled ? abs(motion.arc) : 0
        let spread = pinchEnabled ? abs(motion.spreadChange) : 0
        if arc >= Arbiter.decisionTravel, arc >= Arbiter.shapeDominance * spread {
            claim(.rotation)
        } else if spread >= Arbiter.decisionTravel, spread >= Arbiter.shapeDominance * arc {
            claim(.pinch)
        } else if max(translation, abs(motion.arc), abs(motion.spreadChange)) >= Arbiter.undecidedTravelLimit {
            finish()
        }
    }

    private mutating func claim(_ classified: Phase) {
        switch classified {
        case .rotation: claim = .rotation
        case .pinch: claim = .pinch
        case .swipe: claim = .swipe
        case .undecided, .finished: claim = .other
        }
        phase = classified
    }

    private mutating func rotationSteps(_ configuration: TrackpadGestureArbiter.Configuration) -> [TrackpadGestureEvent] {
        let stepAngle = configuration.degreesPerStep * .pi / 180
        let pending = turn - reportedTurn
        let steps = Int(abs(pending) / stepAngle)
        guard steps > 0 else { return [] }
        // Keep the remainder so reversing direction needs a full step back, not a hair.
        reportedTurn += (pending < 0 ? -1 : 1) * Double(steps) * stepAngle
        guard configuration.continuousRotation else {
            phase = .finished
            return [.rotation(clockwise: pending < 0, steps: 1)]
        }
        return [.rotation(clockwise: pending < 0, steps: steps)]
    }

    private mutating func pinchEvent(_ motion: MotionSample, fingers: Int, ratio pinchRatio: Double) -> [TrackpadGestureEvent] {
        let ratio = motion.spread / max(motion.anchorSpread, TrackpadGestureArbiter.minimumSpread)
        let direction: TrackpadPinchDirection
        if ratio >= pinchRatio {
            direction = .open
        } else if ratio <= 1 / pinchRatio {
            direction = .close
        } else {
            return []
        }
        phase = .finished
        return [.pinch(direction, fingers: fingers)]
    }

    /// The axis is judged as the hand travels, not at the decision: a swipe may start slightly diagonal, and a
    /// hand that turns vertical is no swipe, however far it went sideways.
    private mutating func swipeEvent(_ motion: MotionSample, travel: Double) -> [TrackpadGestureEvent] {
        typealias Arbiter = TrackpadGestureArbiter
        let horizontal = abs(motion.translation.x), vertical = abs(motion.translation.y)
        let horizontalDominates = horizontal >= Arbiter.swipeAxisDominance * vertical
        if vertical >= Arbiter.decisionTravel, !horizontalDominates {
            phase = .finished
            return []
        }
        guard horizontal >= travel, horizontalDominates else { return [] }
        phase = .finished
        return [.swipe(motion.translation.x < 0 ? .left : .right)]
    }

    /// Mean change of each finger's angle around the centroid between two frames, weighted by its distance from
    /// the centroid so a finger sitting on the centroid (whose angle is noise) does not count.
    private static func turnStep(from old: [SurfaceFinger], to new: [SurfaceFinger]) -> Double {
        guard !old.isEmpty else { return 0 }
        let oldCentroid = old.centroid, newCentroid = new.centroid
        var weighted = 0.0, totalWeight = 0.0
        for (index, finger) in new.enumerated() {
            guard let before = old.point(of: finger.id, near: index) else { continue }
            let from = before - oldCentroid, to = finger.point - newCentroid
            let weight = min(from.length, to.length)
            guard weight > TrackpadGestureArbiter.minimumSpread else { continue }
            weighted += weight * remainder(to.angle - from.angle, 2 * .pi)
            totalWeight += weight
        }
        return totalWeight > 0 ? weighted / totalWeight : 0
    }
}

/// Net motion of a finger set since its anchors, in physical (aspect-corrected) units.
private struct MotionSample {
    let translation: SurfacePoint
    /// Mean distance of the fingers from their centroid, now and at the anchors.
    let spread: Double
    let anchorSpread: Double
    /// Distance each finger travelled along its circle around the centroid, signed like the turn.
    let arc: Double

    var spreadChange: Double { spread - anchorSpread }

    init(anchors: [SurfaceFinger], points: [SurfaceFinger], turn: Double) {
        let anchorCentroid = anchors.centroid, centroid = points.centroid
        translation = centroid - anchorCentroid
        anchorSpread = anchors.meanDistance(from: anchorCentroid)
        spread = points.meanDistance(from: centroid)
        arc = turn * (spread + anchorSpread) / 2
    }
}

private extension Double {
    func clamped(to range: ClosedRange<Double>) -> Double { Swift.min(Swift.max(self, range.lowerBound), range.upperBound) }
}
