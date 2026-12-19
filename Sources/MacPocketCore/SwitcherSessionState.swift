import Foundation

/// One switcher session's phase: closed, waiting for a fresh window scan, or ready. While a scan is pending,
/// navigation is queued as intent and replayed on the fresh list, and a choice waits for the scan unless the
/// cached list can be trusted. Showing the panel is independent of the phase: a quick tap chooses without it.
public struct SwitcherSessionState: Equatable, Sendable {
    /// Where the selection starts once the scan arrives.
    public enum Origin: Equatable, Sendable {
        /// A new session: the window after the application that was in front (before it when `backwards`).
        /// `foregroundPID` is nil when the session did not start from the application in front.
        case opening(foregroundPID: Int32?, backwards: Bool)
        /// A rescan inside an open session keeps the selected window when it is still listed.
        case retaining(String?)
    }

    public struct Preparation: Equatable, Sendable {
        public var origin: Origin
        public var pendingNavigation: [WindowNavigationIntent] = []
        public var commitWhenReady = false
    }

    public enum Phase: Equatable, Sendable {
        case idle
        case preparing(session: UUID, Preparation)
        case ready(session: UUID)
    }

    public enum CommitDecision: Equatable, Sendable {
        /// No session is open.
        case ignored
        case now
        /// The choice is made when the scan finishes.
        case whenReady
    }

    public private(set) var phase: Phase = .idle

    public init() {}

    public var sessionID: UUID? {
        switch phase {
        case .idle: nil
        case .preparing(let session, _), .ready(let session): session
        }
    }

    public var isPreparing: Bool {
        if case .preparing = phase { return true }
        return false
    }

    /// Opens a session that waits for its first scan.
    public mutating func begin(_ session: UUID, foregroundPID: Int32?, backwards: Bool) {
        phase = .preparing(session: session, Preparation(origin: .opening(foregroundPID: foregroundPID, backwards: backwards)))
    }

    /// Opens a session over a list that needs no scan.
    public mutating func beginReady(_ session: UUID) {
        phase = .ready(session: session)
    }

    /// The environment changed under an open session: wait for a rescan that keeps `selection`. A session already
    /// waiting keeps its origin, queued navigation and pending choice.
    public mutating func rescan(retaining selection: String?) {
        guard case .ready(let session) = phase else { return }
        phase = .preparing(session: session, Preparation(origin: .retaining(selection)))
    }

    /// Queues navigation while a scan is pending; returns false when the session is ready to move directly.
    public mutating func queue(_ intent: WindowNavigationIntent) -> Bool {
        guard case .preparing(let session, var preparation) = phase else { return false }
        preparation.pendingNavigation.append(intent)
        phase = .preparing(session: session, preparation)
        return true
    }

    /// The selection the pending scan resolves to in `windows`: the origin, then the queued navigation replayed.
    /// Nil when no scan is pending or `windows` is empty.
    public func pendingSelection(in windows: [SwitchableWindow], columns: Int) -> String? {
        guard case .preparing(_, let preparation) = phase else { return nil }
        let base: String?
        switch preparation.origin {
        case .opening(let foregroundPID, let backwards):
            base = WindowSwitchSelection.initial(windows, foregroundPID: foregroundPID, backwards: backwards)
        case .retaining(let id): base = WindowSwitchSelection.refreshed(windows, preserving: id)
        }
        return WindowSwitchSelection.applying(preparation.pendingNavigation, to: windows, preserving: base, columns: columns)
    }

    /// A choice made while a scan is pending waits for it unless the cached list is usable: nonempty and
    /// scanned in the current Space/display environment.
    public mutating func requestCommit(cachedListUsable: Bool) -> CommitDecision {
        switch phase {
        case .idle: return .ignored
        case .ready: return .now
        case .preparing(let session, var preparation):
            if cachedListUsable { return .now }
            preparation.commitWhenReady = true
            phase = .preparing(session: session, preparation)
            return .whenReady
        }
    }

    /// The scan finished; returns whether a choice was waiting for it.
    public mutating func finishPreparation() -> Bool {
        guard case .preparing(let session, let preparation) = phase else { return false }
        phase = .ready(session: session)
        return preparation.commitWhenReady
    }

    public mutating func end() {
        phase = .idle
    }
}
