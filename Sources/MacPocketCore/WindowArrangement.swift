import CoreGraphics
import Foundation

/// One connected display, by its stable UUID, with its frame in points.
public struct ArrangementDisplay: Equatable, Sendable {
    public let id: String
    public let frame: CGRect

    public init(id: String, frame: CGRect) {
        self.id = id
        self.frame = frame
    }
}

/// The name of a set of displays as they are arranged: the same monitors placed differently are another setup.
public enum WindowArrangementSetup {
    public static func key(_ displays: [ArrangementDisplay]) -> String {
        displays.map { display in
            let frame = display.frame.integral
            return "\(display.id)@\(Int(frame.minX)),\(Int(frame.minY)),\(Int(frame.width))x\(Int(frame.height))"
        }
        .sorted()
        .joined(separator: "|")
    }
}

/// A window's place, in Accessibility coordinates (top-left origin of the primary display, y down).
public struct ArrangedWindow: Codable, Equatable, Sendable {
    public let bundleID: String
    public let title: String
    public let frame: CGRect

    public init(bundleID: String, title: String, frame: CGRect) {
        self.bundleID = bundleID
        self.title = title
        self.frame = frame
    }
}

/// Where the windows were for one display setup.
public struct WindowArrangement: Codable, Equatable, Sendable {
    public let setup: String
    public let windows: [ArrangedWindow]
    public let savedAt: Date

    public init(setup: String, windows: [ArrangedWindow], savedAt: Date) {
        self.setup = setup
        self.windows = windows
        self.savedAt = savedAt
    }
}

/// The last arrangement of each recent display setup. Kept on this Mac only.
public struct WindowArrangementStore: Codable, Equatable, Sendable {
    public private(set) var arrangements: [WindowArrangement] = []

    /// Enough for home, office and a projector or two; the least recently saved setup goes first.
    public static let limit = 8
    public static let storageKey = "MacPocket.windowLayout.arrangements"

    public init() {}

    public func arrangement(for setup: String) -> WindowArrangement? {
        arrangements.first { $0.setup == setup }
    }

    public mutating func save(_ arrangement: WindowArrangement) {
        arrangements.removeAll { $0.setup == arrangement.setup }
        arrangements.append(arrangement)
        arrangements.sort { $0.savedAt > $1.savedAt }
        if arrangements.count > Self.limit { arrangements.removeLast(arrangements.count - Self.limit) }
    }

    public static func load(from defaults: UserDefaults) -> WindowArrangementStore {
        defaults.data(forKey: storageKey).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? Self()
    }

    public func save(to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.storageKey) }
    }
}

/// Which open windows go back where, from a saved arrangement.
public enum WindowArrangementPlan {
    public struct Move: Equatable, Sendable {
        /// Index into the current windows.
        public let index: Int
        public let frame: CGRect

        public init(index: Int, frame: CGRect) {
            self.index = index
            self.frame = frame
        }
    }

    /// Windows of the same app with the same title match first, in order; the app's other windows then match its
    /// other saved places front to back (a browser's title follows its tab). Excluded apps, windows already in
    /// place and places no display shows anymore are left alone.
    public static func moves(saved: [ArrangedWindow], current: [ArrangedWindow], displays: [CGRect], excluded: Set<String>) -> [Move] {
        var available = Array(saved.indices)
        var matched: [Int: Int] = [:]
        for (index, window) in current.enumerated() where !excluded.contains(window.bundleID) {
            guard let position = available.firstIndex(where: { saved[$0].bundleID == window.bundleID && saved[$0].title == window.title }) else { continue }
            matched[index] = available.remove(at: position)
        }
        for (index, window) in current.enumerated() where !excluded.contains(window.bundleID) && matched[index] == nil {
            guard let position = available.firstIndex(where: { saved[$0].bundleID == window.bundleID }) else { continue }
            matched[index] = available.remove(at: position)
        }
        return matched.keys.sorted().compactMap { index in
            guard let savedIndex = matched[index] else { return nil }
            let target = saved[savedIndex].frame
            guard !isSame(target, current[index].frame), isReachable(target, on: displays) else { return nil }
            return Move(index: index, frame: target)
        }
    }

    /// Within a point: apps round frames to whole points or pixels.
    static func isSame(_ first: CGRect, _ second: CGRect) -> Bool {
        abs(first.minX - second.minX) <= 1 && abs(first.minY - second.minY) <= 1
            && abs(first.width - second.width) <= 1 && abs(first.height - second.height) <= 1
    }

    /// Enough of the title bar on a display to grab the window.
    static let reachableWidth: CGFloat = 40
    static let titleBarHeight: CGFloat = 28

    /// `frame` and `displays` in Accessibility coordinates.
    public static func isReachable(_ frame: CGRect, on displays: [CGRect]) -> Bool {
        let titleBar = CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: min(frame.height, titleBarHeight))
        return displays.contains { display in
            let overlap = display.intersection(titleBar)
            return !overlap.isNull && overlap.width >= reachableWidth
        }
    }
}

/// When an arrangement is read and when windows are put back. macOS has already moved the windows when it reports a
/// display change, so only a read from a steady setup is kept.
public enum WindowArrangementTiming {
    public enum AfterSettling: Equatable, Sendable {
        case restoreThenResume
        /// A restore is due but a Save is still running: keep it pending and ask again, so the periodic snapshot
        /// cannot save macOS's scattered positions over the setup's arrangement meanwhile.
        case waitForIdle
        case resume
    }

    /// Once the displays have settled, windows go back when the set of displays is not the one from before the change,
    /// or when the Mac woke from sleep (macOS may have moved windows while the displays were off). A notification that
    /// leaves the same displays changes nothing, so windows the user moved by hand stay where they are. A restore
    /// never starts over a running Save; it waits for it.
    public static func afterSettling(hasSavedArrangement: Bool, setupBefore: String, setupNow: String,
                                     wokeFromSleep: Bool, busy: Bool = false) -> AfterSettling {
        guard hasSavedArrangement, wokeFromSleep || setupBefore != setupNow else { return .resume }
        return busy ? .waitForIdle : .restoreThenResume
    }

    /// A read is kept only when no display change began while it ran, the displays are the ones it started with and
    /// it found windows.
    public static func keepsRead(startedIn started: UInt64, finishedIn finished: UInt64, setupAtStart: String, setupNow: String,
                                 windowCount: Int) -> Bool {
        started == finished && setupAtStart == setupNow && windowCount > 0
    }
}
