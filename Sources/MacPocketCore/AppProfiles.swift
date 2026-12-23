import Foundation

/// Which apps a profile list shows.
public enum AppProfileFilter: String, CaseIterable, Identifiable, Sendable {
    case all, profiled, excluded
    public var id: String { rawValue }

    public var localizedTitle: String {
        switch self {
        case .all: String(localized: "Tümü")
        case .profiled: String(localized: "Özel profil")
        case .excluded: String(localized: "Dokunulmayan")
        }
    }
}

/// Per-app settings on top of global ones, as Trackpad gestures and the mouse keep them: a profile holds
/// only what the app changes and inherits the rest, and an app on the excluded list gets nothing at all.
///
/// The app list joins profiles and excluded apps: one row per app MacPocket treats differently. An app's switch is
/// its place on the excluded list, so the two never disagree. Switching an app off keeps its profile untouched, so
/// switching it back on brings the same assignments back; off, nothing acts there, not even the global ones.
public protocol AppProfileSettings {
    /// What one app changes.
    associatedtype Profile
    /// A profile that changes nothing yet.
    static var emptyProfile: Profile { get }
    var profiles: [String: Profile] { get set }
    var excludedBundleIDs: [String] { get set }
    /// At most this many profiles, as `load` keeps.
    static var maximumProfiles: Int { get }
    /// At most this many apps stay switched off, as `load` keeps.
    static var maximumExcludedApplications: Int { get }
    /// How many assignments or settings the app's profile sets for itself, an explicit "Değiştirme" included.
    func overriddenCount(for application: String) -> Int
    /// The apps the list shows, sorted by identifier as stored: those with a profile or switched off.
    var listedApplications: [String] { get }
}

public extension AppProfileSettings where Profile == [String: MouseButtonBinding] {
    static var emptyProfile: Profile { [:] }
}

public extension AppProfileSettings {
    /// The apps with a profile or switched off, sorted by identifier as stored.
    var listedApplications: [String] { Array(Set(profiles.keys).union(excludedBundleIDs)).sorted() }

    /// Whether assignments act in `application` at all: false while it is on the excluded list.
    func appEnabled(in application: String) -> Bool { !excludedBundleIDs.contains(application) }

    /// Switches assignments in `application` on or off, keeping its profile. False when it cannot be switched off
    /// (an empty or oversized identifier, or the list is full).
    @discardableResult
    mutating func setAppEnabled(_ enabled: Bool, in application: String) -> Bool {
        if enabled {
            excludedBundleIDs.removeAll { $0 == application }
            return true
        }
        guard !application.isEmpty, application.utf8.count <= 512 else { return false }
        if excludedBundleIDs.contains(application) { return true }
        guard excludedBundleIDs.count < Self.maximumExcludedApplications else { return false }
        // Sorted like the stored list, so the order never jumps after a relaunch.
        excludedBundleIDs = (excludedBundleIDs + [application]).sorted()
        return true
    }

    /// Adds an empty profile for `application`; false when the profile limit is reached. An existing profile stays.
    @discardableResult
    mutating func addProfile(for application: String) -> Bool {
        guard profiles[application] == nil else { return true }
        guard !application.isEmpty, application.utf8.count <= 512, profiles.count < Self.maximumProfiles else { return false }
        profiles[application] = Self.emptyProfile
        return true
    }

    /// Copies `source`'s profile to `target`, replacing what `target` had. False when there is nothing to copy, the
    /// two are the same app or the profile limit is reached.
    @discardableResult
    mutating func copyProfile(from source: String, to target: String) -> Bool {
        guard source != target, !target.isEmpty, target.utf8.count <= 512, let profile = profiles[source],
              profiles[target] != nil || profiles.count < Self.maximumProfiles else { return false }
        profiles[target] = profile
        return true
    }

    /// Which row of the list decides what happens in `application`: its own (a profile, or switched off), else the
    /// global assignments (nil).
    func governingApplication(for application: String?) -> String? {
        guard let application, profiles[application] != nil || !appEnabled(in: application) else { return nil }
        return application
    }

    /// The listed apps the filter keeps whose name or identifier holds every word of `query`, folded as the
    /// command bar folds (case, diacritics, dotless ı), sorted by the name the person sees, then by identifier.
    func applications(_ filter: AppProfileFilter, matching query: String, name: (String) -> String) -> [String] {
        let words = CommandSearch.normalize(query).split(separator: " ").map(String.init)
        let named = listedApplications.map { (id: $0, name: name($0)) }
        return named.filter { application in
            switch filter {
            case .all: break
            case .profiled: guard profiles[application.id] != nil else { return false }
            case .excluded: guard !appEnabled(in: application.id) else { return false }
            }
            guard !words.isEmpty else { return true }
            let text = CommandSearch.normalize(application.name + " " + application.id)
            return words.allSatisfy(text.contains)
        }
        .sorted { lhs, rhs in
            switch lhs.name.localizedStandardCompare(rhs.name) {
            case .orderedAscending: true
            case .orderedDescending: false
            case .orderedSame: lhs.id < rhs.id
            }
        }
        .map(\.id)
    }
}

extension TrackpadGestureSettings: AppProfileSettings {
    public static let maximumExcludedApplications = 256
}
