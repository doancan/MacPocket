import Foundation

/// A pause in clipboard history: copies made meanwhile are not recorded. Pauses always end on their own (a time
/// or the next copy) and are never saved, so quitting MacPocket ends one too.
public enum ClipboardPause: Equatable, Sendable {
    /// The next copy is skipped, then recording goes on.
    case untilNextCopy
    case until(Date)

    public static func lasting(_ duration: Duration, from now: Date) -> ClipboardPause {
        .until(now.addingTimeInterval(TimeInterval(duration.components.seconds)))
    }

    public func isOver(at now: Date) -> Bool {
        switch self {
        case .untilNextCopy: false
        case .until(let end): now >= end
        }
    }

    /// For a copy made at `now`: whether it is left out of the history, and the pause that remains afterwards.
    public func handleCopy(at now: Date) -> (skip: Bool, remaining: ClipboardPause?) {
        switch self {
        case .untilNextCopy: (true, nil)
        case .until(let end): now < end ? (true, self) : (false, nil)
        }
    }
}
