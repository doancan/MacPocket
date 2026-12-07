import Foundation

/// How far a pinch or a four-finger swipe must go before it counts: named steps, not a free slider, as for rotation.
/// Raw values are persisted.
public enum TrackpadGestureDistance: String, CaseIterable, Codable, Identifiable, Sendable {
    case short, normal, long
    public var id: String { rawValue }

    /// Spread ratio a pinch must reach. Normal is the arbiter's default; short still needs a clear change of spread.
    public var pinchRatio: Double {
        switch self {
        case .short: 1.15
        case .normal: TrackpadGestureArbiter.pinchRatio
        case .long: 1.4
        }
    }

    /// Horizontal travel, in trackpad heights, that completes a swipe: about 0.8, 1.2 and 1.8 cm on a built-in
    /// trackpad. Short stays twice the decision travel, so classifying a swipe never also completes it.
    public var swipeTravel: Double {
        switch self {
        case .short: 0.10
        case .normal: TrackpadGestureArbiter.swipeTravel
        case .long: 0.22
        }
    }

    public var localizedTitle: String {
        switch self {
        case .short: String(localized: "Kısa")
        case .normal: String(localized: "Normal")
        // A key of its own: "Uzun" alone is already the menu bar's "Tall".
        case .long: String(localized: "TrackpadDistance.long", defaultValue: "Uzun")
        }
    }
}

// MARK: - Pause

/// How long "Duraklat" holds every trackpad gesture back.
public enum TrackpadGesturePauseDuration: String, CaseIterable, Identifiable, Sendable {
    case fifteenMinutes, oneHour, untilResumed
    public var id: String { rawValue }

    /// nil: until the person resumes.
    public var seconds: TimeInterval? {
        switch self {
        case .fifteenMinutes: 15 * 60
        case .oneHour: 60 * 60
        case .untilResumed: nil
        }
    }

    public var localizedTitle: String {
        switch self {
        case .fifteenMinutes: String(localized: "15 dakika")
        case .oneHour: String(localized: "1 saat")
        case .untilResumed: String(localized: "Yeniden açana dek")
        }
    }
}

/// A pause of every trackpad gesture. Stored on its own, outside the settings: it is a moment's state, so it is
/// neither exported nor reset with the settings, and an undo of a settings change never resumes or pauses.
public enum TrackpadGesturePause: Codable, Equatable, Sendable {
    case until(Date)
    case untilResumed

    public static let storageKey = "MacPocket.trackpadGestures.pause"
    /// A stored end further ahead than the longest pause (plus a minute of slack) comes from a clock that was set
    /// back: it would hold the gestures back for longer than anyone chose, so it is not believed.
    static let maximumAhead = TrackpadGesturePauseDuration.oneHour.seconds! + 60

    public static func starting(_ duration: TrackpadGesturePauseDuration, at now: Date) -> Self {
        duration.seconds.map { .until(now.addingTimeInterval($0)) } ?? .untilResumed
    }

    /// When the pause ends by itself; nil until the person resumes.
    public var end: Date? {
        switch self {
        case .until(let date): date
        case .untilResumed: nil
        }
    }

    public func isActive(at now: Date) -> Bool {
        switch self {
        case .until(let date): date > now && date.timeIntervalSince(now) <= Self.maximumAhead
        case .untilResumed: true
        }
    }

    /// The pause still in effect at `now`; nil when none is stored, it ended or it cannot be read.
    public static func load(from defaults: UserDefaults, now: Date) -> Self? {
        guard let data = defaults.data(forKey: storageKey), data.count <= 1_024,
              let pause = try? JSONDecoder().decode(Self.self, from: data), pause.isActive(at: now) else { return nil }
        return pause
    }

    public static func save(_ pause: Self?, to defaults: UserDefaults) {
        if let pause, let data = try? JSONEncoder().encode(pause) { defaults.set(data, forKey: storageKey) }
        else { defaults.removeObject(forKey: storageKey) }
    }
}

// MARK: - Quick setup and profiles

public extension TrackpadGestureSettings {
    /// One click to a useful set: three-finger tap middle-clicks, rotation moves between tabs, pinching closes a tab and
    /// spreading reopens one (or opens a new tab when there is nothing to reopen), and the side gestures bring in the sidebars. The sidebars use half taps when the
    /// system's four-finger swipe already moves between Spaces, so the two never fight. Swipes are assigned by
    /// physical direction (content follows the fingers: a swipe to the right brings in the left sidebar), whatever
    /// "Yönü ters çevir" says. Turns the switch on; profiles, exclusions and the other options stay.
    mutating func applyRecommended(systemSpacesSwipe: Bool) {
        enabled = true
        let assignments: [(TrackpadGesture, MouseButtonAction)] = [
            (.threeFingerTap, .middleClick),
            (.rotateClockwise, .nextTab), (.rotateCounterClockwise, .previousTab),
            (.pinchClose, .closeTab), (.pinchOpen, .reopenOrNewTab),
        ]
        for (gesture, action) in assignments { bindings[gesture.rawValue] = .init(action) }
        if systemSpacesSwipe {
            sideGesture = .halfTaps
            bindings[TrackpadGesture.fourFingerTapLeftHalf.rawValue] = .init(.leftSidebar)
            bindings[TrackpadGesture.fourFingerTapRightHalf.rawValue] = .init(.rightSidebar)
        } else {
            sideGesture = .swipe
            bindings[swipeGesture(for: .right).rawValue] = .init(.leftSidebar)
            bindings[swipeGesture(for: .left).rawValue] = .init(.rightSidebar)
        }
    }

    /// What the slot is set to for `application` as the page shows it: the profile's own choice, else the global one.
    /// Unlike `binding(for:application:)` it ignores the main switch, exclusions and the side-gesture choice.
    func assignedBinding(for gesture: TrackpadGesture, application: String?) -> MouseButtonBinding {
        application.flatMap { profiles[$0]?[gesture.rawValue] } ?? bindings[gesture.rawValue] ?? .init(.native)
    }

    /// How many gestures the app's profile sets for itself, an explicit "Değiştirme" included; slots the current
    /// side-gesture choice leaves out are not counted, since they do nothing now.
    func overriddenGestureCount(for application: String) -> Int {
        TrackpadGesture.allCases.filter { isActive($0) && profiles[application]?[$0.rawValue] != nil }.count
    }

    /// The apps with a profile, sorted by identifier as stored.
    var profiledApplications: [String] { profiles.keys.sorted() }

    /// Copies `source`'s profile to `target`, replacing what `target` had. False when there is nothing to copy, the
    /// two are the same app or the profile limit is reached.
    @discardableResult
    mutating func copyProfile(from source: String, to target: String) -> Bool {
        guard source != target, !target.isEmpty, target.utf8.count <= 512, let profile = profiles[source],
              profiles[target] != nil || profiles.count < Self.maximumProfiles else { return false }
        profiles[target] = profile
        return true
    }
}

// MARK: - Import and export

/// Why an import was refused. Nothing is changed when it is.
public enum TrackpadGestureImportError: Error, Equatable, Sendable {
    case tooLarge
    /// Not JSON, or not an object.
    case unreadable
    /// JSON, but not a MacPocket trackpad gesture export.
    case notTrackpadSettings
    /// Written by a newer MacPocket in a format this one does not know.
    case newerVersion(Int)
    /// The right file, but a value in it is not valid.
    case invalidSettings

    public var localizedMessage: String {
        switch self {
        case .tooLarge: String(localized: "Dosya bir trackpad ayarları dosyası için çok büyük.")
        case .unreadable: String(localized: "Dosya okunamadı; geçerli bir JSON dosyası değil.")
        case .notTrackpadSettings: String(localized: "Bu dosya MacPocket trackpad ayarlarını içermiyor.")
        case .newerVersion: String(localized: "Bu dosya MacPocket’in daha yeni bir sürümüyle oluşturulmuş. MacPocket’i güncelleyip yeniden dene.")
        case .invalidSettings: String(localized: "Dosyadaki trackpad ayarlarından bazıları geçersiz.")
        }
    }
}

/// The trackpad gesture settings alone, as a JSON file with a format name and a version:
/// `{"format": "MacPocket.trackpadGestures", "version": 1, "settings": {…}}`. The settings object uses the stored
/// format, so a file stays readable as long as stored settings are.
public enum TrackpadGestureSettingsDocument {
    public static let format = "MacPocket.trackpadGestures"
    public static let version = 1
    public static let fileExtension = "json"
    /// The same limit as stored settings.
    public static let maximumBytes = TrackpadGestureSettings.maximumStoredBytes

    private struct Envelope: Codable {
        let format: String
        let version: Int
        let settings: TrackpadGestureSettings
    }

    public static func encode(_ settings: TrackpadGestureSettings) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(Envelope(format: format, version: version, settings: settings))
    }

    /// Strict: the envelope must name this format and a version this build reads, and every value present must
    /// decode to a valid value. A key missing from the settings (a file from an older version) takes its default;
    /// bindings for slots MacPocket does not know, empty or oversized app identifiers and entries past the stored
    /// limits are dropped as on load, since a newer version may add slots.
    public static func decode(_ data: Data) throws(TrackpadGestureImportError) -> TrackpadGestureSettings {
        guard data.count <= maximumBytes else { throw .tooLarge }
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw .unreadable }
        // A JSON true or 1.5 bridges to an Int too; only a whole number counts as a version.
        guard object["format"] as? String == format, let number = object["version"] as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID(), let fileVersion = Int(exactly: number.doubleValue), fileVersion >= 1,
              let stored = object["settings"] as? [String: Any] else { throw .notTrackpadSettings }
        guard fileVersion <= version else { throw .newerVersion(fileVersion) }
        guard let defaultsData = try? JSONEncoder().encode(TrackpadGestureSettings()),
              let defaults = (try? JSONSerialization.jsonObject(with: defaultsData)) as? [String: Any],
              let complete = try? JSONSerialization.data(withJSONObject: defaults.merging(stored) { _, file in file }),
              let settings = try? JSONDecoder().decode(TrackpadGestureSettings.self, from: complete),
              [2, 3].contains(settings.pinchFingers) else { throw .invalidSettings }
        return settings.sanitized()
    }
}
