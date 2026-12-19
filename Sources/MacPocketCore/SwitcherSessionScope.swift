import Foundation

/// A narrowing chosen inside an open switcher panel, on top of the shortcut's own filters. It lasts for one
/// session: the next summon starts from all windows again, and the shortcut is never changed.
public struct SwitcherSessionScope: Equatable, Sendable {
    /// Where the listed windows are; each step narrows the one before: the Spaces on screen, then the one on the
    /// panel's display.
    public enum Location: String, CaseIterable, Sendable {
        case all, visibleSpaces, currentDisplay
        public var localizedTitle: String {
            switch self {
            case .all: String(localized: "Tüm konumlar")
            case .visibleSpaces: String(localized: "Görünür masaüstleri")
            case .currentDisplay: String(localized: "Bu ekrandaki masaüstü")
            }
        }
    }

    /// The application a narrowed list keeps: one running instance, so a reused process ID does not match.
    public struct Application: Equatable, Sendable {
        public let processID: Int32
        public let launchedAt: Date?
        public let name: String
        public init(processID: Int32, launchedAt: Date?, name: String) {
            self.processID = processID
            self.launchedAt = launchedAt
            self.name = name
        }
        public init(_ window: SwitchableWindow) {
            self.init(processID: window.processID, launchedAt: window.launchedAt, name: window.application)
        }
        func owns(_ window: SwitchableWindow) -> Bool {
            window.processID == processID && window.launchedAt == launchedAt
        }
    }

    public private(set) var application: Application?
    public private(set) var location: Location = .all

    public init(application: Application? = nil, location: Location = .all) {
        self.application = application
        self.location = location
    }

    public var isNarrowed: Bool { application != nil || location != .all }

    /// Keeps only `window`'s application, or goes back to every application when the list is already narrowed to
    /// one. Without a window (an empty list) only the way back is possible.
    public mutating func toggleApplication(of window: SwitchableWindow?) {
        if application != nil { application = nil } else if let window { application = Application(window) }
    }

    /// All → visible Spaces → this display → all. A step that would list the same windows as the current one is
    /// skipped: "this display" with one display, or a step the shortcut's own `base` filter already applies.
    public mutating func cycleLocation(displayCount: Int, base: WindowListFilter) {
        let current = Self.narrowing(base, to: location)
        var next = location
        repeat { next = Self.location(after: next, displayCount: displayCount) }
        while next != .all && Self.narrowing(base, to: next) == current
        location = next
    }

    private static func location(after location: Location, displayCount: Int) -> Location {
        switch location {
        case .all: .visibleSpaces
        case .visibleSpaces: displayCount > 1 ? .currentDisplay : .all
        case .currentDisplay: .all
        }
    }

    /// A chosen location lists exactly what it names, even when the shortcut lists the other Spaces.
    private static func narrowing(_ filter: WindowListFilter, to location: Location) -> WindowListFilter {
        var narrowed = filter
        switch location {
        case .all: break
        case .visibleSpaces: narrowed.spaceScope = .visible
        case .currentDisplay:
            narrowed.spaceScope = .visible
            narrowed.currentScreenOnly = true
        }
        return narrowed
    }

    /// The shortcut's filter with this scope applied. A narrowed application lists all of its windows, even when
    /// the shortcut shows one window per application.
    public func narrowing(_ filter: WindowListFilter) -> WindowListFilter {
        var narrowed = Self.narrowing(filter, to: location)
        if application != nil { narrowed.grouping = .allWindows }
        return narrowed
    }

    /// The windows the scope keeps, in their order.
    public func apply(_ windows: [SwitchableWindow]) -> [SwitchableWindow] {
        guard let application else { return windows }
        return windows.filter(application.owns)
    }

    /// What the panel shows while narrowed, such as "Safari · This Display"; nil for all windows.
    public var localizedDescription: String? {
        var parts: [String] = []
        if let application { parts.append(application.name) }
        if location != .all { parts.append(location.localizedTitle) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
