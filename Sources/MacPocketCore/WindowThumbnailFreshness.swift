import CoreGraphics
import Foundation

/// What a switcher card's image shows: one window at one size, captured within one pixel budget.
public struct WindowThumbnailKey: Equatable, Sendable {
    let windowID: UInt32?
    let width: Int
    let height: Int
    let pixelWidth: Int
    let pixelHeight: Int

    public init(window: SwitchableWindow, maxPixels: CGSize) {
        windowID = window.windowID
        width = Self.rounded(window.frame?.width)
        height = Self.rounded(window.frame?.height)
        pixelWidth = Self.rounded(maxPixels.width)
        pixelHeight = Self.rounded(maxPixels.height)
    }

    /// An image captured for `self` still serves `requested`: the same window at the same size, at least as detailed.
    public func covers(_ requested: WindowThumbnailKey) -> Bool {
        windowID == requested.windowID && width == requested.width && height == requested.height
            && pixelWidth >= requested.pixelWidth && pixelHeight >= requested.pixelHeight
    }

    private static func rounded(_ value: CGFloat?) -> Int {
        guard let value, value.isFinite else { return 0 }
        return Int(value.rounded())
    }
}

/// A cached card image: when it was captured and what it shows.
public struct WindowThumbnailRecord: Equatable, Sendable {
    public let capturedAt: Date
    public let key: WindowThumbnailKey

    public init(capturedAt: Date, key: WindowThumbnailKey) {
        self.capturedAt = capturedAt
        self.key = key
    }
}

/// When a card's cached image is captured again. Images outlive a session, so opening the switcher shows them at
/// once and captures only what is missing or changed before refreshing the rest.
public enum WindowThumbnailFreshness {
    /// A live card's image is refreshed once it is this old.
    public static let liveInterval: TimeInterval = 1

    /// Whether the cached image shows the window as it is now (its contents may be older).
    public static func isCurrent(_ record: WindowThumbnailRecord?, for key: WindowThumbnailKey) -> Bool {
        record?.key.covers(key) == true
    }

    /// Whether the card needs a capture. A missing or changed image always does. A live card refreshes once its
    /// image is `liveInterval` old, counting an image from an earlier session as taken when this session started, so
    /// opening does not start with a burst of captures. A snapshot card refreshes an earlier session's image once.
    public static func needsCapture(_ record: WindowThumbnailRecord?, for key: WindowThumbnailKey, live: Bool,
                                    sessionStartedAt: Date, now: Date) -> Bool {
        guard let record, record.key.covers(key) else { return true }
        if live { return now.timeIntervalSince(max(record.capturedAt, sessionStartedAt)) >= liveInterval }
        return record.capturedAt < sessionStartedAt
    }
}
