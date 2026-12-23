import Foundation

/// The finger counts the arbiter recognizes as taps. Raw values are persisted (they are also the tap slots'
/// binding keys).
public enum TrackpadTapGesture: String, CaseIterable, Codable, Identifiable, Sendable {
    case threeFingerTap, fourFingerTap
    public var id: String { rawValue }
    public var fingers: Int {
        switch self {
        case .threeFingerTap: 3
        case .fourFingerTap: 4
        }
    }
}

/// The page's sections, and the arbiter gesture each slot needs.
public enum TrackpadGestureGroup: String, CaseIterable, Identifiable, Sendable {
    case tap, rotation, pinch, side
    public var id: String { rawValue }
}

/// A slot an action is assigned to. Raw values are persisted binding keys: never rename one. The two taps keep
/// the keys 1.3.4 stored.
public enum TrackpadGesture: String, CaseIterable, Codable, Identifiable, Sendable {
    case threeFingerTap, fourFingerTap
    case rotateClockwise, rotateCounterClockwise
    case pinchClose, pinchOpen
    /// Named by the physical direction while `invertSwipe` is off.
    case swipeLeft, swipeRight
    case fourFingerTapLeftHalf, fourFingerTapRightHalf
    /// Pressing the trackpad down with three fingers: a physical click, not a tap.
    case threeFingerClick

    public var id: String { rawValue }

    public var group: TrackpadGestureGroup {
        switch self {
        case .threeFingerTap, .fourFingerTap, .threeFingerClick: .tap
        case .rotateClockwise, .rotateCounterClockwise: .rotation
        case .pinchClose, .pinchOpen: .pinch
        case .swipeLeft, .swipeRight, .fourFingerTapLeftHalf, .fourFingerTapRightHalf: .side
        }
    }

    /// Recognized as a tap, whatever its group.
    public var isTap: Bool {
        switch self {
        case .threeFingerTap, .fourFingerTap, .fourFingerTapLeftHalf, .fourFingerTapRightHalf: true
        default: false
        }
    }
}

/// How finely rotation steps: degrees the fingers turn per step.
public enum TrackpadRotationSensitivity: String, CaseIterable, Codable, Identifiable, Sendable {
    case low, medium, high
    public var id: String { rawValue }
    public var degreesPerStep: Double {
        switch self {
        case .low: 45
        case .medium: 30
        case .high: 20
        }
    }
    public var localizedTitle: String {
        switch self {
        case .low: String(localized: "Düşük")
        case .medium: String(localized: "Normal")
        case .high: String(localized: "Yüksek")
        }
    }
}

/// Four fingers to the left and right: a horizontal swipe, or a tap on the left or right half for people whose
/// four-finger swipe already moves between Spaces.
public enum TrackpadSideGesture: String, CaseIterable, Codable, Identifiable, Sendable {
    case swipe, halfTaps
    public var id: String { rawValue }
    public var localizedTitle: String {
        switch self {
        case .swipe: String(localized: "Kaydırarak")
        case .halfTaps: String(localized: "Yarıya dokunarak")
        }
    }
}

/// An action to run for a recognized gesture; `repeats` is the number of rotation steps (1 otherwise).
public struct TrackpadGestureCommand: Equatable, Sendable {
    public let gesture: TrackpadGesture
    public let binding: MouseButtonBinding
    public let repeats: Int
}

/// What each trackpad gesture does. Off by default. A gesture acts only when its slot holds an action: new slots
/// start absent, so turning the switch on (or updating from 1.3.4, which stored only the taps) never starts rotation,
/// pinch or swipe actions nobody chose. Per-app profiles and excluded apps work as for mouse buttons.
public struct TrackpadGestureSettings: DefaultedSettings, Equatable, Sendable {
    public var enabled = false
    public var bindings: [String: MouseButtonBinding] = [TrackpadGesture.threeFingerTap.rawValue: .init(.middleClick)]
    /// Missing key inherits the global binding; explicit .native opts out for that gesture.
    public var profiles: [String: [String: MouseButtonBinding]] = [:]
    public var excludedBundleIDs: [String] = []
    /// 2 or 3.
    public var pinchFingers = 2
    public var rotationSensitivity = TrackpadRotationSensitivity.medium
    /// Keep stepping while the fingers keep turning; otherwise one step per touch.
    public var continuousRotation = true
    public var sideGesture = TrackpadSideGesture.swipe
    /// A physical swipe to the right runs the `swipeLeft` slot and the other way round.
    public var invertSwipe = false
    /// Hold back macOS's own pinch-to-zoom while a two-finger pinch is MacPocket's in the frontmost app.
    public var blockSystemZoom = false
    /// Hold back macOS's four-finger swipe between Spaces while a swipe is MacPocket's in the frontmost app.
    public var blockSystemSpacesSwipe = false
    /// A light haptic when a recognized rotation, pinch or swipe runs its action (taps end with the fingers lifted).
    public var hapticFeedback = false
    /// How far the fingers must spread or close before a pinch counts.
    public var pinchDistance = TrackpadGestureDistance.normal
    /// How far four fingers must travel sideways before a swipe counts.
    public var swipeDistance = TrackpadGestureDistance.normal
    public static let storageKey = "MacPocket.trackpadGestures.settings"
    static let maximumStoredBytes = 1_048_576

    public init() {}

    /// Whether the slot takes part under the current side-gesture choice. The whole-trackpad four-finger tap
    /// gives way to the half taps: one tap never means two things.
    public func isActive(_ gesture: TrackpadGesture) -> Bool {
        switch gesture {
        case .fourFingerTap, .swipeLeft, .swipeRight: sideGesture == .swipe
        case .fourFingerTapLeftHalf, .fourFingerTapRightHalf: sideGesture == .halfTaps
        default: true
        }
    }

    /// The binding that acts in `application` now: nothing while off, in an excluded app or for an inactive slot.
    public func binding(for gesture: TrackpadGesture, application: String?) -> MouseButtonBinding {
        guard enabled, isActive(gesture), application.map({ !excludedBundleIDs.contains($0) }) ?? true else { return .init(.native) }
        return application.flatMap { profiles[$0]?[gesture.rawValue] } ?? bindings[gesture.rawValue] ?? .init(.native)
    }

    public func explicitBinding(for gesture: TrackpadGesture, application: String?) -> MouseButtonBinding? {
        if let application { return profiles[application]?[gesture.rawValue] }
        return bindings[gesture.rawValue]
    }

    public mutating func set(_ binding: MouseButtonBinding?, for gesture: TrackpadGesture, application: String?) {
        if let application { profiles[application, default: [:]][gesture.rawValue] = binding }
        else { bindings[gesture.rawValue] = binding }
    }

    /// The slot behind a physical swipe direction.
    public func swipeGesture(for direction: TrackpadSwipeDirection) -> TrackpadGesture {
        switch (direction, invertSwipe) {
        case (.left, false), (.right, true): .swipeLeft
        case (.right, false), (.left, true): .swipeRight
        }
    }

    public func gesture(for event: TrackpadGestureEvent) -> (gesture: TrackpadGesture, repeats: Int) {
        switch event {
        case .tap(.threeFingerTap, _): (.threeFingerTap, 1)
        case .tap(.fourFingerTap, let half):
            (sideGesture == .swipe ? .fourFingerTap : half == .left ? .fourFingerTapLeftHalf : .fourFingerTapRightHalf, 1)
        case .rotation(let clockwise, let steps): (clockwise ? .rotateClockwise : .rotateCounterClockwise, max(steps, 1))
        case .pinch(let direction, _): (direction == .close ? .pinchClose : .pinchOpen, 1)
        case .swipe(let direction): (swipeGesture(for: direction), 1)
        }
    }

    /// What to run for a recognized gesture in `application`; nil when nothing executable is assigned there.
    public func command(for event: TrackpadGestureEvent, application: String?) -> TrackpadGestureCommand? {
        let (gesture, repeats) = gesture(for: event)
        let binding = binding(for: gesture, application: application)
        return binding.isExecutable ? TrackpadGestureCommand(gesture: gesture, binding: binding, repeats: repeats) : nil
    }

    /// Whether the slot can act in some app: active, with an executable binding globally or in the profile of an
    /// app that is not switched off (excluded apps keep their profiles, which act nowhere then). Ignores the main
    /// switch, so the page can warn about conflicts before it is turned on.
    public func isAssigned(_ gesture: TrackpadGesture) -> Bool {
        guard isActive(gesture) else { return false }
        let key = gesture.rawValue
        if bindings[key]?.isExecutable == true { return true }
        let excluded = Set(excludedBundleIDs)
        return profiles.contains { !excluded.contains($0.key) && $0.value[key]?.isExecutable == true }
    }

    public func isAssigned(_ group: TrackpadGestureGroup) -> Bool {
        TrackpadGesture.allCases.contains { $0.group == group && isAssigned($0) }
    }

    /// The recognizer for these settings, or nil when nothing could act (then the contact stream is not needed).
    /// Only gestures something is assigned to take part, so an unused gesture never competes with the others.
    public func arbiterConfiguration(aspect: Double = TrackpadGestureArbiter.Configuration.defaultAspect) -> TrackpadGestureArbiter.Configuration? {
        guard enabled else { return nil }
        let taps = TrackpadGesture.allCases.contains { $0.isTap && isAssigned($0) }
        let rotation = isAssigned(.rotation), pinch = isAssigned(.pinch)
        let swipe = isAssigned(.swipeLeft) || isAssigned(.swipeRight)
        guard taps || rotation || pinch || swipe else { return nil }
        return .init(taps: taps, rotation: rotation, pinch: pinch, swipe: swipe, pinchFingers: pinchFingers,
                     degreesPerStep: rotationSensitivity.degreesPerStep, continuousRotation: continuousRotation, aspect: aspect,
                     pinchRatio: pinchDistance.pinchRatio, swipeTravel: swipeDistance.swipeTravel)
    }

    /// The system responses to hold back in some app: the option is on, the motion is the one the system answers
    /// (two-finger pinch, four-finger swipe) and its slot has an action somewhere. Empty means no tap is needed.
    public var blockedSystemMotions: Set<TrackpadSystemMotion> {
        guard enabled else { return [] }
        return Set(TrackpadSystemMotion.allCases.filter { motion in
            switch motion {
            case .zoom: blockSystemZoom && pinchFingers == 2
            case .spacesSwipe: blockSystemSpacesSwipe
            }
        }.filter { motion in motion.slots.contains { isAssigned($0) } })
    }

    /// Whether three-finger presses of the trackpad are watched: the click is not recognized by the arbiter but by
    /// an event tap that needs live finger counts. Never while the system's three-finger drag is on: the drag makes
    /// left-button events that nothing tells apart from a press, so every drag would be converted.
    public func convertsClicks(systemThreeFingerDrag: Bool) -> Bool {
        !systemThreeFingerDrag && enabled && isAssigned(.threeFingerClick)
    }

    public static func load(from defaults: UserDefaults) -> Self {
        guard let data = defaults.data(forKey: storageKey), data.count <= maximumStoredBytes,
              let settings = decodeKeepingStoredValues(from: data) else { return .init() }
        return settings.sanitized()
    }

    /// Unknown slots, empty or oversized app identifiers and out-of-range values dropped, the lists bounded and
    /// sorted: what `load` and an import keep of a decoded value.
    func sanitized() -> Self {
        var settings = self
        func valid(_ dictionary: [String: MouseButtonBinding]) -> [String: MouseButtonBinding] {
            dictionary.filter { TrackpadGesture(rawValue: $0.key) != nil }
        }
        settings.bindings = valid(settings.bindings)
        settings.profiles = settings.profiles.filter { !$0.key.isEmpty && $0.key.utf8.count <= 512 }
            .sorted { $0.key < $1.key }.prefix(Self.maximumProfiles).reduce(into: [:]) { $0[$1.key] = valid($1.value) }
        settings.excludedBundleIDs = Array(Set(settings.excludedBundleIDs.filter { !$0.isEmpty && $0.utf8.count <= 512 })).sorted().prefix(256).map { $0 }
        if settings.pinchFingers != 3 { settings.pinchFingers = 2 }
        return settings
    }

    public static let maximumProfiles = 128

    public func save(to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.storageKey) }
    }
}

/// Another use of the same motion. A warning, not an error: both happen.
public enum TrackpadGestureConflict: String, CaseIterable, Identifiable, Sendable {
    /// System "Look up & data detectors: tap with three fingers".
    case systemLookUp
    /// System "Zoom in or out" (two-finger pinch).
    case systemZoom
    /// System "Rotate".
    case systemRotation
    /// A system three-finger swipe or three-finger drag, against a three-finger pinch.
    case systemThreeFingerMotion
    /// System "Swipe between full-screen applications" with four fingers.
    case systemSpacesSwipe
    /// System three-finger drag: the three-finger click is inactive while it is on.
    case systemThreeFingerDrag
    /// MacPocket's own Window Switcher on a four-finger horizontal swipe; both read the same contacts.
    case windowSwitcherSwipe

    public var id: String { rawValue }

    public var group: TrackpadGestureGroup {
        switch self {
        case .systemLookUp, .systemThreeFingerDrag: .tap
        case .systemZoom, .systemThreeFingerMotion: .pinch
        case .systemRotation: .rotation
        case .systemSpacesSwipe, .windowSwitcherSwipe: .side
        }
    }

    /// The one row the conflict concerns, shown under it; nil when it concerns the whole group.
    public var gesture: TrackpadGesture? {
        switch self {
        case .systemLookUp: .threeFingerTap
        case .systemThreeFingerDrag: .threeFingerClick
        default: nil
        }
    }

    /// Fixed in System Settings › Trackpad; the Window Switcher's gesture is a MacPocket setting.
    public var isSystemSetting: Bool { self != .windowSwitcherSwipe }

    public var localizedMessage: String {
        switch self {
        case .systemLookUp: String(localized: "Sistemin üç parmakla dokunma ayarı da açık; ikisi birlikte tetiklenir.")
        case .systemZoom: String(localized: "Sistemin iki parmakla yakınlaştırması da açık; uygulama ayrıca yakınlaşır.")
        case .systemRotation: String(localized: "Sistemin döndürme hareketi de açık; fotoğraf ve haritalar ayrıca döner.")
        case .systemThreeFingerMotion: String(localized: "Sistemde üç parmakla kaydırma veya sürükleme açık; üç parmakla kıstırma onlarla karışabilir.")
        case .systemSpacesSwipe: String(localized: "Sistem dört parmakla masaüstleri arasında geçiyor. Yarıya dokunmayı seçmen önerilir.")
        case .systemThreeFingerDrag: String(localized: "Sistemin üç parmakla sürükleme ayarı açıkken bu hareket çalışmaz.")
        case .windowSwitcherSwipe: String(localized: "Pencere Geçişi de dört parmakla yatay kaydırmayı kullanıyor; ikisi birlikte çalışır.")
        }
    }
}

/// The system's own uses of the same gestures, read from the trackpad preference domains
/// (`com.apple.AppleMultitouchTrackpad`, `com.apple.driver.AppleBluetoothMultitouch.trackpad`). A key missing from
/// every domain counts as off: nothing is known about it.
public enum TrackpadSystemGestures {
    public static let preferenceDomains = ["com.apple.AppleMultitouchTrackpad", "com.apple.driver.AppleBluetoothMultitouch.trackpad"]
    /// Non-zero when "Look up & data detectors: tap with three fingers" is on.
    public static let threeFingerTapKey = "TrackpadThreeFingerTapGesture"
    /// 1 when "Zoom in or out" is on.
    public static let pinchKey = "TrackpadPinch"
    /// 1 when "Rotate" is on.
    public static let rotateKey = "TrackpadRotate"
    /// 1 when "Use trackpad for dragging: three finger drag" is on.
    public static let threeFingerDragKey = "TrackpadThreeFingerDrag"
    /// Non-zero when a horizontal or vertical three-finger swipe (pages, full-screen apps, Mission Control) is on.
    public static let threeFingerHorizontalSwipeKey = "TrackpadThreeFingerHorizSwipeGesture"
    public static let threeFingerVerticalSwipeKey = "TrackpadThreeFingerVertSwipeGesture"
    /// 2 when "Swipe between full-screen applications" uses four fingers.
    public static let fourFingerHorizontalSwipeKey = "TrackpadFourFingerHorizSwipeGesture"
    public static let keys = [threeFingerTapKey, pinchKey, rotateKey, threeFingerDragKey, threeFingerHorizontalSwipeKey,
                              threeFingerVerticalSwipeKey, fourFingerHorizontalSwipeKey]

    /// Whether "Use trackpad for dragging: three finger drag" is on in any trackpad domain.
    public static func threeFingerDragIsOn(_ preferences: [[String: Any]]) -> Bool {
        preferences.contains { ($0[threeFingerDragKey] as? Int).map { $0 != 0 } ?? false }
    }

    public static func conflicts(with settings: TrackpadGestureSettings, preferences: [[String: Any]],
                                 switcher: SwitcherGestureOptions = .init()) -> Set<TrackpadGestureConflict> {
        func any(_ key: String, _ matches: (Int) -> Bool) -> Bool { preferences.contains { ($0[key] as? Int).map(matches) ?? false } }
        func on(_ key: String) -> Bool { any(key) { $0 != 0 } }
        let swipes = settings.isAssigned(.swipeLeft) || settings.isAssigned(.swipeRight)
        let pinch = settings.isAssigned(.pinch)
        var conflicts = Set<TrackpadGestureConflict>()
        if settings.isAssigned(.threeFingerTap), on(threeFingerTapKey) { conflicts.insert(.systemLookUp) }
        if settings.isAssigned(.threeFingerClick), threeFingerDragIsOn(preferences) { conflicts.insert(.systemThreeFingerDrag) }
        let zoomHeldBack = settings.blockSystemZoom && TrackpadSystemMotion.zoom.slots.allSatisfy { settings.isAssigned($0) }
        if pinch, settings.pinchFingers == 2, on(pinchKey), !zoomHeldBack { conflicts.insert(.systemZoom) }
        if pinch, settings.pinchFingers == 3,
           on(threeFingerDragKey) || on(threeFingerHorizontalSwipeKey) || on(threeFingerVerticalSwipeKey) {
            conflicts.insert(.systemThreeFingerMotion)
        }
        if settings.isAssigned(.rotation), on(rotateKey) { conflicts.insert(.systemRotation) }
        if swipes, any(fourFingerHorizontalSwipeKey, { $0 == 2 }) { conflicts.insert(.systemSpacesSwipe) }
        if swipes, switcher.enabled, switcher.fingers == 4, switcher.axis == .horizontal { conflicts.insert(.windowSwitcherSwipe) }
        return conflicts
    }
}
