import CoreGraphics
import Foundation

/// Which window state a switcher card's image shows: one window at one size. The pixel size a capture asked for is
/// tracked by the switcher model, which captures again when the cards grow.
public struct WindowThumbnailKey: Equatable, Sendable {
    let windowID: UInt32?
    let width: Int
    let height: Int

    public init(window: SwitchableWindow) {
        windowID = window.windowID
        width = Self.rounded(window.frame?.width)
        height = Self.rounded(window.frame?.height)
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
        record?.key == key
    }

    /// Whether the card needs a capture. A missing image, or one of another window or size, always does. A live card
    /// refreshes once its image is `liveInterval` old, counting an image from an earlier session as taken when this
    /// session started, so opening does not start with a burst of captures. A snapshot card refreshes an earlier
    /// session's image once.
    public static func needsCapture(_ record: WindowThumbnailRecord?, for key: WindowThumbnailKey, live: Bool,
                                    sessionStartedAt: Date, now: Date) -> Bool {
        guard let record, record.key == key else { return true }
        if live { return now.timeIntervalSince(max(record.capturedAt, sessionStartedAt)) >= liveInterval }
        return record.capturedAt < sessionStartedAt
    }
}
