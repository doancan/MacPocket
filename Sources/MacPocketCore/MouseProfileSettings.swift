import Foundation

/// One app's profile for the mouse: what it changes about the buttons and about scrolling. nil where it has none.
public struct MouseAppProfile: Equatable, Sendable {
    public var buttons: [String: MouseButtonBinding]?
    public var scrolling: MouseScrollOverrides?

    public init(buttons: [String: MouseButtonBinding]? = nil, scrolling: MouseScrollOverrides? = nil) {
        self.buttons = buttons
        self.scrolling = scrolling
    }
}

/// The button and scroll settings seen as one list of apps, so an app has one profile on both tabs of the Fare page.
/// The two stay stored apart, each with its own module; adding, copying and removing a profile covers both. An app's
/// switch belongs to the tab it is on: people already keep separate lists of apps whose buttons, or whose scrolling,
/// MacPocket leaves alone.
public struct MouseProfileSettings: Equatable, Sendable, AppProfileSettings {
    public enum Area: Sendable { case buttons, scrolling }

    public var buttons: MouseButtonSettings
    public var scrolling: MouseScrollSettings
    /// The tab whose app switches are shown.
    public let area: Area

    public init(buttons: MouseButtonSettings, scrolling: MouseScrollSettings, area: Area) {
        self.buttons = buttons
        self.scrolling = scrolling
        self.area = area
    }

    public static let emptyProfile = MouseAppProfile(buttons: [:], scrolling: MouseScrollOverrides())
    public static let maximumProfiles = 128
    public static let maximumExcludedApplications = 256

    public var profiles: [String: MouseAppProfile] {
        get {
            Set(buttons.profiles.keys).union(scrolling.profiles.keys).reduce(into: [:]) {
                $0[$1] = MouseAppProfile(buttons: buttons.profiles[$1], scrolling: scrolling.profiles[$1])
            }
        }
        set {
            buttons.profiles = newValue.compactMapValues(\.buttons)
            scrolling.profiles = newValue.compactMapValues(\.scrolling)
        }
    }

    public var excludedBundleIDs: [String] {
        get { area == .buttons ? buttons.excludedBundleIDs : scrolling.excludedBundleIDs }
        set {
            switch area {
            case .buttons: buttons.excludedBundleIDs = newValue
            case .scrolling: scrolling.excludedBundleIDs = newValue
            }
        }
    }

    /// Every app either tab treats differently, so both tabs show the same list.
    public var listedApplications: [String] { Array(Set(buttons.listedApplications).union(scrolling.listedApplications)).sorted() }

    public func overriddenCount(for application: String) -> Int {
        buttons.overriddenCount(for: application) + scrolling.overriddenCount(for: application)
    }
}
