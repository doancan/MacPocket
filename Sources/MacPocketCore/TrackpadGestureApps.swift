import Foundation

/// Which apps the Trackpad page's app list shows.
public enum TrackpadAppFilter: String, CaseIterable, Identifiable, Sendable {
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

/// The app list joins profiles and excluded apps: one row per app MacPocket treats differently. An app's switch is
/// its place on the excluded list, so the two never disagree. Switching an app off keeps its profile untouched, so
/// switching it back on brings the same assignments back; off, nothing acts there, not even the global ones.
public extension TrackpadGestureSettings {
    /// At most this many apps stay switched off, as `load` keeps.
    static let maximumExcludedApplications = 256

    /// The apps with a profile or switched off, sorted by identifier as stored.
    var listedApplications: [String] { Array(Set(profiles.keys).union(excludedBundleIDs)).sorted() }

    /// Whether gestures act in `application` at all: false while it is on the excluded list.
    func gesturesEnabled(in application: String) -> Bool { !excludedBundleIDs.contains(application) }

    /// Switches gestures in `application` on or off, keeping its profile. False when it cannot be switched off
    /// (an empty or oversized identifier, or the list is full).
    @discardableResult
    mutating func setGesturesEnabled(_ enabled: Bool, in application: String) -> Bool {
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

    /// The listed apps the filter keeps whose name or identifier holds every word of `query`, folded as the
    /// command bar folds (case, diacritics, dotless ı), sorted by the name the person sees, then by identifier.
    func applications(_ filter: TrackpadAppFilter, matching query: String, name: (String) -> String) -> [String] {
        let words = CommandSearch.normalize(query).split(separator: " ").map(String.init)
        let named = listedApplications.map { (id: $0, name: name($0)) }
        return named.filter { application in
            switch filter {
            case .all: break
            case .profiled: guard profiles[application.id] != nil else { return false }
            case .excluded: guard !gesturesEnabled(in: application.id) else { return false }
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
